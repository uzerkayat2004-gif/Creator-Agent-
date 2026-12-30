"""Local creator-timeline executor. All edits are expressed on the original clock."""
from __future__ import annotations

import array
import hashlib
import html
import json
import math
import os
import re
import shutil
import stat
import subprocess
import tempfile
import time
from contextlib import contextmanager
from fractions import Fraction
from pathlib import Path
from uuid import uuid4

import creator_toolkit as kit


def require(condition, message="Check the timeline and its edit points.", code="bad_timeline"):
    if not condition:
        raise kit.MediaStageError("timeline", message, code)


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()


def file_hash(path, poll=None):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for data in iter(lambda: f.read(2**20), b""):
            if poll:
                poll()
            h.update(data)
    return h.hexdigest()


def atomic_text(path, contents):
    tmp = path.with_name(uuid4().hex + ".part")
    try:
        tmp.write_text(contents, encoding="utf-8")
        # A Windows reader can briefly deny delete sharing while it polls
        # progress. Retry only the atomic replace, never the render or write.
        for delay in (0, .01, .02, .04, .08, .16, .32):
            if delay:
                time.sleep(delay)
            try:
                tmp.replace(path)
                break
            except PermissionError as exc:
                if getattr(exc, "winerror", None) not in (5, 32, 33) or delay == .32:
                    raise
    finally:
        tmp.unlink(missing_ok=True)


def _lock_workspace(owner):
    # A crash releases the lease. Never guess liveness from PID or file age.
    if os.name == "nt":
        import msvcrt
        msvcrt.locking(owner.fileno(), msvcrt.LK_NBLCK, 1)
    else:
        import fcntl
        fcntl.flock(owner, fcntl.LOCK_EX | fcntl.LOCK_NB)


def _plain(path, kind):
    info = path.lstat()
    return (kind(info.st_mode) and
            not getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT)


def _ownership(folder):
    return f"creator-timeline-workspace-v1:{folder.name}".encode("ascii")


def _reclaim(folder):
    # Older tmp directories have no ownership proof. Never recurse or follow
    # links, even inside a marked workspace.
    if not re.fullmatch(r"tmp-creator-[0-9a-f]{32}", folder.name):
        return
    marker = folder/".owner"
    try:
        if (not _plain(folder.parent, stat.S_ISDIR) or not _plain(folder, stat.S_ISDIR)
                or not _plain(marker, stat.S_ISREG) or not marker.lstat().st_size):
            return
        with marker.open("r+b") as owner:
            _lock_workspace(owner)
            expected = _ownership(folder)
            if owner.read(len(expected)+1) != expected:
                return
            files = [p for p in folder.iterdir() if p != marker]
            if not all(_plain(p, stat.S_ISREG) and re.fullmatch(
                    r"(?:graphic|caption)\d+\.png|(?:video|sound|final)\.part|"
                    r"(?:audio|stem|slice)\.pcm|stem\.wav|(?:join|chapters)\.txt", p.name)
                    for p in files):
                return
            for path in files:
                path.unlink()
        marker.unlink()
        folder.rmdir()
    except OSError:
        # In use, inaccessible, or already reclaimed by another worker.
        return


@contextmanager
def _workspace(cache):
    folder = cache/("tmp-creator-"+uuid4().hex)
    folder.mkdir(mode=0o700)
    try:
        with (folder/".owner").open("x+b") as owner:
            _lock_workspace(owner)
            owner.write(_ownership(folder))
            owner.flush()
            yield folder
    finally:
        _reclaim(folder)


def index_by_id(items):
    result = {i["id"]: i for i in items}
    require(len(result) == len(items) and all(isinstance(k, str) and k for k in result))
    return result


def interval(row, a, b):
    return row["start"] < b and row["end"] > a


def bounded(value, low, high):
    require(type(value) in (int, float) and low <= value <= high)
    return value


def metadata_title(value):
    return re.sub(r"([=;#\\])", r"\\\1", " ".join(value.splitlines()))


class Worker:
    def __init__(self, root, args):
        self.root = root.resolve()
        self.args = args
        self.ff = kit.find_bin("ffmpeg")
        self.probe_bin = kit.find_bin("ffprobe")
        self.cancel = self.scoped(args["cancelPath"]) if args.get("cancelPath") else None
        self.poll()

    def scoped(self, name):
        # Workers may pass absolute job paths. Records must use relative paths.
        path = (self.root / name).resolve()
        require(path.is_relative_to(self.root) and path != self.root,
                "Choose a file from this project.")
        parts = path.relative_to(self.root).parts
        require(all(not re.search(r'[<>:"|?*\x00-\x1f]', part)
                    and not part.endswith((" ", "."))
                    and part.lower() not in ("browser-profiles", "shared-browser", "site-data")
                    for part in parts))
        return path

    def rel(self, path):
        return path.relative_to(self.root).as_posix()

    def poll(self):
        require(not self.cancel or not self.cancel.exists(),
                "Rendering stopped. Completed chapters are kept.", "cancelled")

    def run(self, args, probe=False, log=False):
        binary = self.probe_bin if probe else self.ff
        require(binary, "Repair the bundled media tools.", "missing_input")
        base = [binary, "-v", "info" if log else "error"]
        if not probe:
            base += ["-nostdin", "-y", "-xerror", "-filter_complex_threads", "2"]
        self.poll()
        with subprocess.Popen(base + list(map(str, args)), stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as proc:
            work_seconds = float(self.length/self.rate) if hasattr(self, "rate") else 60
            deadline = time.monotonic() + 120 + 8*work_seconds
            try:
                while True:
                    try:
                        out, err = proc.communicate(timeout=.3)
                        break
                    except subprocess.TimeoutExpired:
                        self.poll()
                        require(time.monotonic() < deadline, "Media step timed out.", "timeout")
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.communicate()
        err = err.decode("utf8", "replace")
        if proc.returncode:
            if "No space left" in err:
                require(False, "Free more disk space and resume.", "disk_space")
            raise kit.MediaStageError("decode" if probe else "render",
                                      "Could not read the media." if probe else "Media processing failed.",
                                      "missing_input" if probe else "encode_failed",
                                      kit._safe_stderr(err))
        return err if log else out

    def probe(self, path):
        require(path.is_file(), "A required media file is missing.", "missing_input")
        return json.loads(self.run(["-protocol_whitelist", "file", "-show_streams",
                                    "-show_format", "-show_chapters", "-of", "json", path],
                                   probe=True))


def stream(info, kind):
    return next((s for s in info["streams"] if s["codec_type"] == kind), {})


class Timeline(Worker):
    def __init__(self, root, args, legacy_paths=None):
        super().__init__(root, args)
        self.legacy = legacy_paths is not None
        self.path = self.scoped(args["timelinePath"])
        self.doc = doc = json.loads(self.path.read_text(encoding="utf-8-sig"))
        require(doc["schema"] == "creator-timeline" and doc["schemaVersion"] == 1)
        self.item = self.path.parent
        project = re.sub(r"[^a-zA-Z0-9_-]", "_", doc["projectId"])
        require(project == self.root.name and self.item.parent == self.root/"production"
                and self.item.name == doc["itemId"]
                and self.path.name == f"timeline_v{doc['version']}.json",
                "Use the saved version from this project and item.")
        self.cache = self.scoped(self.item/"cache")
        self.renders = self.scoped(self.item/"renders")
        require(self.cache == self.item/"cache" and self.renders.parent == self.item)
        self.progress = self.job_file("progressPath")
        self.receipt = self.job_file("receiptPath")
        require(not self.receipt or self.receipt != self.progress)
        self.rate = Fraction(doc["rate"])
        self.sr = doc["sampleRate"]
        require(1 <= self.rate <= 120 and self.rate.numerator <= 1000000
                and self.sr in (44100, 48000))
        self.chapters = doc["chapters"]
        index_by_id(self.chapters)
        last = 0
        for ch in self.chapters:
            require(type(ch["end"]) is int and ch["start"] == last < ch["end"])
            last = ch["end"]
        self.a, self.b = args.get("range") or [0, last]
        require(type(self.a) is type(self.b) is int and 0 <= self.a < self.b <= last)
        self.length = self.b - self.a
        self.quality = args.get("quality") or "final"
        self.burn = args.get("captions", "burned") == "burned"
        require(self.quality in ("preview", "final") and
                args.get("captions", "burned") in ("clean", "burned"))
        self.variant = doc.get("variants", {}).get(args["variant"]) if args.get("variant") else {}
        require(self.variant is not None, "Choose a saved format.")
        canvas = self.variant.get("canvas", doc["canvas"])
        w, h = canvas["width"], canvas["height"]
        require(all(type(n) is int and 64 <= n <= 4096 and n % 2 == 0 for n in (w, h)))
        scale = min(1, 720/max(w, h)) if self.quality == "preview" else 1
        self.w, self.h = (max(2, round(n * scale / 2)*2) for n in (w, h))
        self.tracks = index_by_id(doc["tracks"])
        self.assets = index_by_id(doc["assets"])
        self.sources, self.probes = {}, {}
        for key, asset in self.assets.items():
            require(asset["rightsStatus"] in ("creatorOwned", "publicDomain", "ccLicensed"),
                    "Confirm permission to use this media.", "rights")
            require(not Path(asset["path"]).is_absolute() and "\\" not in asset["path"]
                    and ".." not in asset["path"].split("/"))
            path = legacy_paths[key] if self.legacy else self.scoped(asset["path"])
            require(path.is_file(), "A source file is missing.", "missing_input")
            require(path not in (self.progress, self.receipt) and not path.is_relative_to(self.cache))
            self.sources[key] = path
        self.verify()
        self.clips, self.cues = [], []
        self.audio = set()
        self.tails = {}
        previous = {}
        for kind in ("clips", "captions"):
            rows = doc.get(kind, [])
            index_by_id(rows)
            for c in sorted(rows, key=lambda r: r["start"]):
                track = self.tracks[c["trackId"]]
                require(type(c["start"]) is type(c["end"]) is int
                        and 0 <= c["start"] < c["end"] <= last)
                if track.get("muted"):
                    continue
                if kind == "captions":
                    require(track["kind"] == "captions" and c["text"].strip())
                    if interval(c, self.a, self.b):
                        self.cues.append(c)
                    continue
                require(track["kind"] in ("audio", "video"))
                if track["kind"] == "audio":
                    lo, hi = self.samples(c)
                    require(type(lo) is type(hi) is int and 0 <= lo < hi <= self.sample(last))
                    self.audio.add(track["id"])
                else:
                    old = previous.get(track["id"])
                    transition = c.get("transitionIn") or {}
                    effect = transition.get("type", "cut")
                    require(effect in ("cut", "dip", "dissolve"))
                    if effect != "cut":
                        frames = transition["frames"]
                        require(type(frames) is int and 0 < frames <= c["end"]-c["start"])
                        if effect == "dissolve" and old and old["end"] == c["start"]:
                            self.tails[old["id"]] = frames
                    previous[track["id"]] = c
                self.validate_source(c, track["kind"])
                self.clips.append(c)
        for track in self.tracks.values():
            if track["role"] in ("voice", "dialogue") and not track.get("muted"):
                require(track["id"] in self.audio, "Supply the missing voice track.", "missing_input")
        self.cache.mkdir(parents=True, exist_ok=True)
        self.renders.mkdir(exist_ok=True)
        self.bands = {}

    def verify(self):
        require(json.loads(self.path.read_text(encoding="utf-8-sig")) == self.doc,
                "The edit changed. Reopen the selected version.", "stale_source")
        seen = {}
        for key, path in self.sources.items():
            if path not in seen:
                seen[path] = file_hash(path, self.poll)
            require(seen[path] == self.assets[key]["sha256"],
                    "A source changed. Review the new recording.", "stale_source")

    def sample(self, frame):
        return round(frame * self.sr / self.rate)

    def samples(self, clip):
        return (clip.get("startSample", self.sample(clip["start"])),
                clip.get("endSample", self.sample(clip["end"])))

    def validate_source(self, clip, kind):
        if clip.get("generator"):
            require(kind == "video" and not clip.get("assetId"))
            return
        key = clip.get("assetId")
        require(key in self.sources, "Supply the missing recording.", "missing_input")
        path = self.sources[key]
        if path not in self.probes:
            self.probes[path] = self.probe(path)
        info = self.probes[path]
        s = stream(info, kind)
        require(s, f"A source has no {kind} stream.", "missing_input")
        start = Fraction(clip.get("sourceIn", "0/1"))
        require(start >= 0)
        if self.assets[key]["kind"] == "image":
            require(kind == "video" and not start)
            return
        duration = Fraction(s.get("duration") or info["format"]["duration"])
        span = (clip["end"] - clip["start"]) / self.rate
        if kind == "audio":
            lo, hi = self.samples(clip)
            span = Fraction(hi-lo, self.sr)
        elif clip.get("hold"):
            span = 0
        require(start < duration and (self.legacy or start + span <= duration + Fraction(1, self.sr)),
                "A trim extends beyond the recording.")

    def job_file(self, arg):
        if not self.args.get(arg):
            return None
        path = self.scoped(self.args[arg])
        require(path.parent.is_relative_to(self.item) and path.suffix == ".json"
                and not path.name.lower().startswith(("timeline_", "state."))
                and not path.is_relative_to(self.renders)
                and not path.is_relative_to(self.cache)
                and path != self.cancel and not path.is_dir())
        return path

    def update(self, phase, done, total, message):
        if phase not in ("preview_ready", "ready_for_review"):
            self.poll()
        if self.progress:
            self.progress.parent.mkdir(parents=True, exist_ok=True)
            atomic_text(self.progress, json.dumps(dict(phase=phase, done=done,
                                                       total=total, message=message)))

    def layout(self, clip):
        return self.variant.get("layouts", {}).get(clip["id"]) or clip.get("layout") or {}

    def caption_bands(self, cue):
        if cue["id"] not in self.bands:
            self.bands[cue["id"]] = caption_bands(self, cue)
        return self.bands[cue["id"]]

    def active(self, a, b):
        for clip in self.clips:
            if clip["trackId"] in self.audio:
                start, end = self.samples(clip)
                if start < self.sample(b) and end > self.sample(a):
                    yield clip
            elif clip["start"] < b and clip["end"] + self.tails.get(clip["id"], 0) > a:
                yield clip

    def name(self):
        return f"v{self.doc['version']}-{self.a}-{self.b}-{uuid4().hex[:10]}"


def graphic_family(props):
    typography = props.get("typography") or {}
    return typography.get("family", props.get("fontFamily", "sans")).lower()


def local_font(size, bold, family):
    from PIL import ImageFont

    if family == "sans":
        return kit._pick_font(size, bold)
    fonts = {
        "serif": ("georgiab" if bold else "georgia", "DejaVuSerif"),
        "mono": ("consolab" if bold else "consola", "DejaVuSansMono"),
    }
    require(family in fonts, "Choose sans, serif or mono type.", "unsupported_font")
    windows, linux = fonts[family]
    for path in (Path("C:/Windows/Fonts")/(windows+".ttf"),
                 Path("/usr/share/fonts/truetype/dejavu")/(linux+("-Bold" if bold else "")+".ttf")):
        if path.is_file():
            return ImageFont.truetype(str(path), size)
    require(False, "This typeface is unavailable. Choose sans.", "unsupported_font")


def check_glyphs(text, font):
    # Restrict to scripts whose shaping we can guarantee on both Pillow builds.
    # Compare non-ASCII glyphs with this face's .notdef bitmap as well.
    chars = {c for c in text if not c.isascii() and not c.isspace()}
    if not chars:
        return
    missing = bytes(font.getmask("\U0010ffff"))
    for ch in chars:
        supported = ord(ch) <= 0x052f or 0x1e00 <= ord(ch) <= 0x22ff
        require(supported and bytes(font.getmask(ch)) not in (b"", missing),
                "This typeface cannot reliably draw these characters. Use another font or an image.",
                "unsupported_text")


def contrast(fg, bg):
    from PIL import ImageColor

    def luminance(color):
        rgb = ImageColor.getrgb(color)
        require(len(rgb) == 3, "Use opaque colors for readable graphics.", "contrast")
        channels = [n/255 for n in rgb]
        linear = [c/12.92 if c <= .04045 else ((c+.055)/1.055)**2.4 for c in channels]
        return sum(c*weight for c, weight in zip(linear, (.2126, .7152, .0722)))

    dark, light = sorted((luminance(fg), luminance(bg)))
    return (light+.05)/(dark+.05)


def lines_for(draw, text, size, width, max_lines, bold=True, family="sans"):
    """Measure pixels, keeping words intact. Never clip or silently ellipsize."""
    for point in range(size, max(5, int(.5*size)), -1):
        font = local_font(point, bold, family)
        if point == size:
            check_glyphs(text, font)
        lines = []
        for paragraph in text.splitlines():
            line = ""
            for word in paragraph.split():
                candidate = (line+" "+word).strip()
                if line and draw.textlength(candidate, font) > width:
                    lines.append(line)
                    line = word
                else:
                    line = candidate
            lines.append(line)
        if len(lines) <= max_lines and all(draw.textlength(s, font) <= width for s in lines):
            return "\n".join(lines), font
    require(False, "Shorten the text to fit the safe area.", "text_overflow")


def graphic(generator, w, h):
    from PIL import Image, ImageDraw

    mode = generator["type"]
    p = generator.get("props") or {}
    require(mode in ("color", "card", "map", "diagram", "title", "lower_third", "label"))
    palette = {**p, **(p.get("palette") or {})}
    bg = palette.get("background", "#112334")
    fg = palette.get("foreground", palette.get("color", "#fff8e9"))
    if mode == "color":
        return Image.new("RGB", (w, h), palette.get("color", bg))
    overlay = mode in ("lower_third", "label")
    diagram = mode in ("map", "diagram")
    accent = palette.get("accent", fg if "background" in palette else "#ffab79")
    secondary = palette.get("secondary", fg if "background" in palette else "#c5d7df")
    panel = palette.get("panel", bg if "background" in palette else "#20384a")
    node_fill = palette.get("node", bg if "background" in palette else "#254558")
    surface = panel if mode == "card" else bg
    require(contrast(fg, surface) >= 4.5 and contrast(accent, surface) >= (4.5 if overlay else 3)
            and (overlay or contrast(secondary, surface) >= 4.5)
            and (not diagram or contrast(fg, node_fill) >= 4.5),
            "Choose higher contrast between text, accents and their backgrounds.", "contrast")
    image = Image.new("RGBA", (w, h), (0, 0, 0, 0) if overlay else bg)
    d = ImageDraw.Draw(image)
    unit = min(w, h)
    typography = p.get("typography") or {}
    family = graphic_family(p)
    bold = typography.get("bold", p.get("bold", True))
    scale = bounded(typography.get("scale", p.get("fontScale", 1)), .5, 2)
    type_unit = unit*scale
    pad, pen = max(2, int(unit*.04)), max(1, round(unit*.006))
    x = int(.09*w)
    title = str(p.get("title") or p.get("text") or p.get("name") or "")
    subtitle = str(p.get("subtitle") or p.get("body") or p.get("detail") or "")
    require(title or subtitle, "Add the words for this graphic.")
    if overlay:
        y = int(h*bounded(p.get("top", .54 if mode == "lower_third" else .11), .08, .86))
        size = max(8, round(type_unit*.054))
        label, f = lines_for(d, title, size, .74*w, 2, bold, family)
        sub, small = lines_for(d, subtitle, max(8, round(type_unit*.035)), .74*w, 1, False, family)
        width = max(d.multiline_textbbox((0, 0), t, font=font)[2]
                    for t, font in ((label, f), (sub, small)))
        height = d.multiline_textbbox((0, 0), label, font=f)[3]
        bottom = y+height+pad+(size if sub else 0)
        require(bottom <= .95*h, "Move the label inside the safe area.", "text_overflow")
        d.rounded_rectangle((x-pad/2, y-pad/2, x+width+pad, bottom),
                            radius=pen*2, fill=bg)
        d.rectangle((x-pad/2, y, x-pad/2+pen, y+height), fill=accent)
        d.multiline_text((x+pen, y), label, fill=fg, font=f)
        d.text((x+pen, y+height+pad*.45), sub, fill=accent, font=small)
        return image
    y = int(h*(.12 if diagram else .29))
    if mode == "title":
        decoration = palette.get("decoration", bg if "background" in palette else "#294558")
        for r in range(1, 8):
            radius = unit*(.16+.055*r)
            d.ellipse((w-radius, -radius, w+radius, radius), outline=decoration, width=pen)
    elif mode == "card":
        d.rounded_rectangle((x*.6, h*.16, w-x*.6, h*.73), radius=pad, fill=panel)
    d.rectangle((x, y, x+pad*2, y+pen*2), fill=accent)
    y += pad
    size = max(8, round(type_unit*(.066 if diagram else .094)))
    text, large = lines_for(d, title, size, w-2*x, 2 if diagram else 3, bold, family)
    d.multiline_text((x, y), text, font=large, fill=fg, spacing=pen)
    y = d.multiline_textbbox((x, y), text, font=large, spacing=pen)[3]+pad*.65
    sub, small = lines_for(d, subtitle, max(8, round(type_unit*.04)), w-2*x, 2 if diagram else 3, False, family)
    d.multiline_text((x, y), sub, font=small, fill=secondary)
    y = d.multiline_textbbox((x, y), sub, font=small)[3]+pad
    require(y < h*(.53 if diagram else .78), "Shorten the graphic for this format.", "text_overflow")
    if diagram:
        nodes = p.get("nodes") or p.get("points") or p.get("labels") or p.get("steps") or []
        require(1 <= len(nodes) <= 6, "Supply one to six labeled points for this graphic.")
        route = mode == "map"
        vertical = h > w or len(nodes) > 3
        coords = []
        for i, node in enumerate(nodes):
            t = (i+.5)/len(nodes)
            u, v = (.5, t) if vertical else (t, .5)
            if route:
                if vertical:
                    u = .32 + .36*(i % 2)
                else:
                    v = .28 + .4*(i % 2)
                if isinstance(node, dict):
                    u, v = bounded(node.get("x", u), 0, 1), bounded(node.get("y", v), 0, 1)
            coords.append((x+u*(w-2*x), y+v*(.71*h-y)))
        if route:
            grid = palette.get("grid", accent if "background" in palette else "#577581")
            for gx in range(x, w-x, pad):
                for gy in range(int(y), int(.72*h), pad):
                    d.ellipse((gx, gy, gx+pen*.6, gy+pen*.6), fill=grid)
        d.line(coords, fill=accent, width=pen)
        for node, (cx, cy) in zip(nodes, coords):
            name = str(node.get("label", node.get("text", "")) if isinstance(node, dict) else node)
            width = (.45 if vertical else .75/len(nodes))*w
            require(name.strip(), "Supply a label for each point.")
            label, f = lines_for(d, name, max(8, int(type_unit*.036)), width, 1, bold, family)
            l, t, r, b = d.textbbox((cx, cy), label, font=f, anchor="mm")
            margin = pen*2
            require(l > margin and r < w-margin and b < .78*h, "Move labels inside the safe area.")
            d.rounded_rectangle((l-margin, t-margin, r+margin, b+margin),
                                radius=margin, fill=node_fill, outline=accent, width=max(1, pen//2))
            d.text((cx, cy), label, font=f, anchor="mm", fill=fg)
    return image


def cue_text(cue):
    speaker = cue.get("speaker")
    return (f"{speaker}: " if speaker else "") + cue["text"].strip()


def vertical_padding(video, w, h):
    """Match picture()'s autorotation, square pixels and centered contain fit."""
    sw, sh = video["width"], video["height"]
    rotation = next((s["rotation"] for s in video.get("side_data_list", [])
                     if "rotation" in s), video.get("tags", {}).get("rotate", 0))
    try:
        rotation = float(rotation)
    except (ValueError, TypeError):
        return 0
    if not sw or not sh or rotation % 90:
        return 0
    sar = video.get("sample_aspect_ratio") or ""
    ratio = Fraction(sar.replace(":", "/")) if re.fullmatch(r"[1-9]\d*:[1-9]\d*", sar) else 1
    if rotation % 180:
        sw, sh, ratio = sh, sw, 1/ratio
    sw = max(2, math.floor(sw*ratio/2+.5)*2)
    return max(0, math.floor((h-w*sh/sw)/2))


def caption_bands(job, cue):
    """Intersect clear space over the entire cue, including transition tails."""
    top, bottom = job.h, 0
    for clip in job.active(max(job.a, cue["start"]), min(job.b, cue["end"])):
        if clip["trackId"] in job.audio:
            continue
        layout = job.layout(clip)
        _, y, w, h = rectangle(job, layout)
        pad = 0
        if not (clip.get("generator") or layout.get("zoom") or layout.get("fit") == "cover"):
            video = stream(job.probes[job.sources[clip["assetId"]]], "video")
            pad = vertical_padding(video, w, h)
        top, bottom = min(top, y+pad), max(bottom, y+h-pad)
    if not bottom:
        return ()
    gap = max(3, math.ceil(min(job.w, job.h)*.005))
    return [(bottom+gap, math.floor(job.h*.88)), (math.floor(job.h*.08)+2, top-gap)]


def caption_image(job, cue):
    from PIL import Image, ImageDraw

    style = {**(job.doc.get("captionStyle") or {}), **(job.variant.get("captionStyle") or {})}
    size = style.get("fontSize")
    scale = bounded(style.get("scale", 1), .5, 2)
    if size:
        scale *= size / 54
    w, h = job.w, job.h
    margin = int(min(w, h)*.019)
    draw = ImageDraw.Draw(Image.new("L", (1, 1)))
    point = max(10, round(min(w, h)*.053*scale))

    def measure(pt):
        text, font = lines_for(draw, cue_text(cue), pt, .77*w, 3)
        box = draw.multiline_textbbox((0, 0), text, font, align="center")
        return text, font, box, math.ceil(box[3]-box[1])

    text, font, box, height = measure(point)
    bottom = bounded(style.get("bottom", .2), .12, .65)
    inset = margin
    y = round(h*(1-bottom)) - height - 2*inset
    if "bottom" not in style:
        # Prefer the lower band. Tighten padding before reducing type; an
        # explicit font size or scale is never reduced for placement.
        floor = point if size or "scale" in style else max(10, math.ceil(.8*point))
        minimum = max(1, round(min(w, h)*.006))
        for lo, hi in job.caption_bands(cue):
            if hi-lo < 2*minimum+1:
                continue
            for pt in range(font.size, min(font.size, floor)-1, -1):
                candidate = measure(pt) if pt != font.size else (text, font, box, height)
                pad = min(margin, (hi-lo-candidate[3])//2)
                if pad >= minimum and candidate[1].size >= min(font.size, floor):
                    text, font, box, height = candidate
                    inset = pad
                    y = max(lo, min(round(h*(1-bottom))-height-2*inset, hi-height-2*inset))
                    break
            else:
                continue
            break
    img = Image.new("RGBA", (math.ceil(box[2]-box[0])+margin*2, height+inset*2))
    draw = ImageDraw.Draw(img)
    draw.rounded_rectangle((0, 0, img.width-1, img.height-1), radius=margin,
                           fill=style.get("background", "#091827ed"))
    draw.multiline_text((margin-box[0], inset-box[1]), text, font=font,
                        fill=style.get("color", "#fffdf4"), align="center")
    require(y > h*.08, "Move the caption inside the safe area.", "text_overflow")
    return img, (w-img.width)//2, y


def cue_warnings(job):
    warnings = []
    end = 0
    for cue in job.cues:
        if cue.get("uncertain"):
            warnings.append("uncertain")
        if cue["start"] < end:
            warnings.append("overlap")
        end = max(end, cue["end"])
        if len(cue_text(cue))*job.rate > 20*(cue["end"]-cue["start"]):
            warnings.append("reading_speed")
        try:
            caption_image(job, cue)
        except kit.MediaStageError as exc:
            warnings.append(exc.code)
    return sorted(set(warnings))


def timestamp(ms, vtt):
    h, rest = divmod(ms, 3600000)
    m, rest = divmod(rest, 60000)
    s, ms = divmod(rest, 1000)
    return f"{h:02}:{m:02}:{s:02}" + ("." if vtt else ",") + f"{ms:03}"


def cue_times(job, cue):
    return [round(1000*(frame-job.a)/job.rate) for frame in
            (max(job.a, cue["start"]), min(job.b, cue["end"]))]


def captions_export(job):
    outputs = {"warnings": cue_warnings(job), "ok": True}
    base = job.name()
    for ext in ("srt", "vtt"):
        vtt = ext == "vtt"
        file = job.renders/(base+"."+ext)
        lines = ["WEBVTT", ""] if vtt else []
        for i, cue in enumerate(job.cues, 1):
            times = " --> ".join(timestamp(ms, vtt) for ms in cue_times(job, cue))
            words = html.escape(cue_text(cue), quote=False)
            lines.extend([str(i), times, words, ""])
        atomic_text(file, "\n".join(lines)+"\n")
        outputs[ext+"Path"] = job.rel(file)
    return outputs


def rectangle(job, layout):
    x, y, w, h = [bounded(v, 0, 1) for v in layout.get("rect", [0, 0, 1, 1])]
    require(x+w <= 1.000001 and y+h <= 1.000001)
    rect = [round(n*side/2)*2 for n, side in zip((x, y, w, h), (job.w, job.h)*2)]
    require(min(rect[2:]) >= 2)
    return rect


def picture(job, clip, a, b, temp, args, filters):
    layout = job.layout(clip)
    x, y, w, h = rectangle(job, layout)
    focus_x, focus_y = [bounded(v, 0, 1) for v in layout.get("focus", [.5, .5])]
    fit = layout.get("fit", "pad")
    require(fit in ("cover", "contain", "pad"))
    first = max(a, clip["start"])
    stop = min(b, clip["end"] + job.tails.get(clip["id"], 0))
    offset = first - clip["start"]
    gen = clip.get("generator")
    still = gen or job.assets[clip["assetId"]]["kind"] == "image"
    freeze = still or clip.get("hold") or first >= clip["end"]
    if gen:
        path = temp/f"graphic{len(filters)}.png"
        graphic(gen, w, h).save(path)
    else:
        path = job.sources[clip["assetId"]]
    source = Fraction(clip.get("sourceIn", "0/1"))
    if not still and not clip.get("hold"):
        source += (min(clip["end"]-1, first) - clip["start"])/job.rate
    # Seek with a preroll so the last displayed VFR frame remains available.
    seek = max(0, math.floor(source)-2)
    args.extend(["-protocol_whitelist", "file", "-threads", "2"])
    if seek:
        args.extend(["-ss", str(seek)])
    args.extend(["-i", path])
    chain = []
    if not still:
        shift = float(source-seek)
        chain += [f"setpts=PTS-{shift:.10f}/TB",
                  f"fps=fps={job.rate}:start_time=0:round=up"]
    count = 1 if freeze else min(stop, clip["end"])-first
    chain += [f"trim=end_frame={count}", "setpts=PTS-STARTPTS"]
    if not gen:
        # Autorotation happens before the graph. Restore square display pixels.
        chain += ["scale='max(2,round(iw*sar/2)*2)':ih", "setsar=1"]
        if fit == "cover":
            chain += [f"scale={w}:{h}:force_original_aspect_ratio=increase",
                      f"crop={w}:{h}:(iw-ow)*{focus_x}:(ih-oh)*{focus_y}"]
        else:
            chain += [f"scale={w}:{h}:force_original_aspect_ratio=decrease",
                      f"pad={w}:{h}:(ow-iw)/2:(oh-ih)/2:color=0x112334"]
    chain += ["setsar=1", f"settb=1/({job.rate})", "setpts=N"]
    if count < stop-first:
        chain += [f"tpad=stop_mode=clone:stop={stop-first-count}"]
    zoom = layout.get("zoom")
    if zoom:
        z1, z2 = (bounded(zoom[k], 1, 8) for k in ("from", "to"))
        span = max(1, clip["end"]-clip["start"]-1)
        chain.append(f"zoompan=z='{z1}+({z2}-{z1})*min(1,(on+{offset})/{span})':"
                     f"x='(iw-iw/zoom)*{focus_x}':y='(ih-ih/zoom)*{focus_y}':"
                     f"d=1:s={w}x{h}:fps={job.rate}")
    transition = clip.get("transitionIn") or {}
    effect = transition.get("type", "cut")
    if effect != "cut" and offset < transition["frames"]:
        # The incoming frames dissolve over the held outgoing frame or lift
        # from black. Use the clip clock even across chapter and range edges.
        chain += [f"settb=1/({job.rate})", f"setpts=N+{offset}"]
        if effect == "dissolve":
            chain += ["format=yuva420p"]
        chain.append(f"fade=t=in:st=0:d={float(transition['frames']/job.rate):.9f}:"
                     f"alpha={int(effect=='dissolve')}")
    chain += [f"settb=1/({job.rate})", f"setpts=N+{first-a}"]
    return chain, x, y, first-a, stop-a


def encode_picture(job, clips, cues, a, b, temp, output):
    args, filters = [], []
    filters.append(f"color=c=black:s={job.w}x{job.h}:r={job.rate},trim=end_frame={b-a}[base0]")
    layers = [c for c in clips if c["trackId"] not in job.audio] + cues
    layers.sort(key=lambda c: job.tracks[c["trackId"]].get("order", 0))
    for i, c in enumerate(layers):
        if job.tracks[c["trackId"]]["kind"] == "captions":
            img, x, y = caption_image(job, c)
            path = temp/f"caption{i}.png"
            img.save(path)
            args.extend(["-i", path])
            chain = ["format=rgba"]
            start, end = c["start"]-a, c["end"]-a
        else:
            chain, x, y, start, end = picture(job, c, a, b, temp, args, filters)
        filters.append(f"[{i}:v:0]" + ",".join(chain) + f"[layer{i}]")
        filters.append(f"[base{i}][layer{i}]overlay=x={x}:y={y}:"
                       f"enable='between(n,{start},{end-1})'[base{i+1}]")
    require(len(subprocess.list2cmdline(list(map(str, args)))) + sum(map(len, filters)) < 30000,
            "Split this edit into shorter chapters.")
    job.run([*args, "-filter_complex", ";".join(filters), "-map", f"[base{len(layers)}]",
             "-an", "-frames:v", b-a, "-pix_fmt", "yuv420p", "-c:v", job.encoder,
             *dict(kit._VIDEO_ENCODERS)[job.encoder], "-threads", 4, "-bf", 0,
             "-video_track_timescale", job.rate.numerator, "-f", "mp4", output])
    video = stream(job.probe(output), "video")
    require(int(video.get("nb_frames", 0)) == b-a, "A chapter lost frames.", "encode_failed")


def recording_windows(job, clip, first, last):
    """Measure the used trim in native channels, before even resampling or downmixing."""
    path = job.sources[clip["assetId"]]
    sound = stream(job.probes[path], "audio")
    rate = int(sound["sample_rate"])
    lo, _ = job.samples(clip)
    source = round(Fraction(clip.get("sourceIn", "0")) * job.sr) + first-lo
    seek = max(0, source//job.sr-1)
    start = round(Fraction((source-seek*job.sr)*rate, job.sr))
    count = round(Fraction((last-first)*rate, job.sr))
    # Return only quarter-second statistics, not a whole long-form PCM buffer.
    filters = (f"atrim=start_sample={start}:end_sample={start+count},"
               f"aformat=sample_fmts=fltp,asetnsamples=n={max(1, rate//4)}:p=0,"
               "astats=metadata=1:reset=1:measure_overall=Number_of_samples:"
               "measure_perchannel=Min_level+Max_level+Peak_count+Flat_factor+DC_offset+RMS_level,"
               "ametadata=print:file=-")
    data = job.run(["-ss", seek, "-protocol_whitelist", "file", "-threads", 1, "-i", path,
                    "-map", "0:a:0", "-af", filters, "-f", "null", "-"])
    offset = 0
    for window in data.decode("utf8").split("frame:")[1:]:
        job.poll()
        stats = [{} for _ in range(sound["channels"])]
        for channel, name, value in re.findall(r"lavfi\.astats\.(\d+)\.(\w+)=(\S+)", window):
            stats[int(channel)-1][name] = float(value)
        samples = int(float(re.search(r"Overall\.Number_of_samples=(\S+)", window)[1]))
        a = first + round(Fraction(offset*job.sr, rate))
        offset += samples
        b = min(last, first + round(Fraction(offset*job.sr, rate)))
        yield a, b, samples, stats


def recording_issue(stats, samples, channel, other_rms):
    peak = max(abs(stats["Min_level"]), abs(stats["Max_level"]))
    rms = stats["RMS_level"]
    # Repeated flat extrema distinguish saturation from an isolated loud attack.
    # Peak_count includes both extrema (possibly digital silence in a one-sided pulse).
    flat = (stats["Peak_count"] >= max(8, samples*.001) and stats["Flat_factor"] >= 9
            and stats["Min_level"] < -.01 and stats["Max_level"] > .01)
    if peak >= .999 and (flat or rms > -2):
        return "clipping", "The original recording may be clipped. Lowering the volume cannot restore it."
    if peak > 1.05 and rms > -9:
        return "overload", "The original recording may be overloaded."
    if peak >= .1 and flat and stats["Peak_count"] >= samples*.01:
        return "distortion", "Repeated flat peaks suggest distortion in the original recording."
    if abs(stats["DC_offset"]) >= .1:
        return "dc_offset", "A large signal offset may distort the recording. Check the mic connection."
    if rms < -70 and other_rms > -35:
        side = "left" if channel == 1 else "right"
        return "missing_channel", f"The {side} channel is nearly silent. Check the mic routing."


def unexpected_silence(job, start, end):
    """Keep only gaps of at least half a second after removing explained pauses."""
    pauses = sorted((i["start"], i["end"]) for i in job.doc.get("intents", [])
                    if i["kind"] in ("pause", "silence") and i.get("why") and interval(i, start, end))
    for left, right in pauses:
        if 2*(left-start) >= job.rate:
            yield start, left
        start = max(start, right)
    if 2*(end-start) >= job.rate:
        yield start, end


def source_audio_findings(job):
    findings = []
    for clip in job.active(job.a, job.b):
        if clip["trackId"] not in job.audio:
            continue
        role = job.tracks[clip["trackId"]]["role"]
        if role not in ("voice", "dialogue", "room"):
            continue
        lo, hi = job.samples(clip)
        first, last = max(lo, job.sample(job.a)), min(hi, job.sample(job.b))
        spans, previous = [], {}
        loudest = -math.inf
        for a, b, samples, channels in recording_windows(job, clip, first, last):
            rms = max(c["RMS_level"] for c in channels)
            loudest = max(loudest, rms)
            for channel, stats in enumerate(channels, 1):
                issue = recording_issue(stats, samples, channel, rms if len(channels) == 2 else -math.inf)
                if not issue:
                    continue
                code, message = issue
                key = code, channel
                if key in previous and previous[key]["end"] == a:
                    previous[key]["end"] = b
                    continue
                measured = {k: v if math.isfinite(v) else None for k, v in stats.items()}
                if code == "missing_channel":
                    measured["otherRmsDb"] = rms
                previous[key] = dict(code=code, channel=channel, start=a, end=b,
                                     message=message, measured=measured)
                spans.append(previous[key])
        if role != "room" and loudest < -55 and first == lo and last == hi:
            spans.append(dict(code="quiet_source", start=first, end=last,
                              message="The voice recording is silent or extremely quiet.",
                              measured={"maxRmsDb": loudest if math.isfinite(loudest) else None}))
        for span in spans:
            if span["code"] in ("missing_channel", "quiet_source", "dc_offset"):
                if span["end"]-span["start"] < job.sr/2:
                    continue
            start = min(job.b-1, max(job.a, round(span["start"]*job.rate/job.sr)))
            end = min(job.b, max(start+1, round(span["end"]*job.rate/job.sr)))
            span.update(stage="source", severity="warning", start=start, end=end,
                        assetId=clip["assetId"], clipId=clip["id"], trackId=clip["trackId"],
                        expected="Clear source audio",
                        message=span["message"] + " If unintended, replace this section or record a retake.")
            if span["code"] == "quiet_source":
                findings.extend(dict(span, start=a, end=b) for a, b in unexpected_silence(job, start, end))
            else:
                findings.append(span)
    return findings


def mix(job, clips, a, b, path, role=None):
    """Produce exactly the difference of absolute sample boundaries, with no AAC priming."""
    start, stop = job.sample(a), job.sample(b)
    size = stop-start
    args, graph, tracks = [], [], {}
    sr = job.sr
    for clip in clips:
        track_id = clip["trackId"]
        if track_id not in job.audio:
            continue
        lo, hi = job.samples(clip)
        first, last = max(start, lo), min(stop, hi)
        if first >= last:
            continue
        track = job.tracks[track_id]
        i = len(graph)
        source = round(Fraction(clip.get("sourceIn", "0/1")) * sr) + first-lo
        seek = max(0, source//sr-1)
        args += ["-ss", seek, "-protocol_whitelist", "file", "-threads", 1, "-i",
                 job.sources[clip["assetId"]]]
        audio = clip.get("audio") or {}
        chain = [f"aresample={sr}", "aformat=sample_fmts=fltp:channel_layouts=stereo",
                 f"atrim=start_sample={source-seek*sr}:end_sample={source-seek*sr+last-first}",
                 f"asetpts=(N+{first-lo})/SR/TB"]
        if audio.get("cleanup"):
            chain += ["highpass=f=75", "afftdn=nr=8"]
        gain = bounded(audio.get("gainDb", 0), -120, 48) + bounded(track.get("gainDb", 0), -120, 48)
        chain += [f"volume={gain}dB"]
        for direction in ("In", "Out"):
            n = audio.get(f"fade{direction}Samples", 0)
            if n:
                require(type(n) is int and 0 < n <= hi-lo)
                pos = 0 if direction == "In" else hi-lo-n
                chain.append(f"afade=t={direction.lower()}:ss={pos}:ns={n}")
        chain += ["asetpts=N/SR/TB", f"adelay={first-start}S:all=1",
                  f"apad=whole_len={size}", f"atrim=end_sample={size}"]
        graph.append(f"[{i}:a:0]" + ",".join(chain) + f"[a{i}]")
        tracks.setdefault(track_id, []).append(f"[a{i}]")
    labels = {}
    for i, (key, pieces) in enumerate(tracks.items()):
        labels[key] = f"[t{i}]"
        # sidechaincompress pairs input blocks. Match block boundaries even
        # when adelay inserts a short first packet on only one track.
        graph.append("".join(pieces) + f"amix=inputs={len(pieces)}:normalize=0,"
                     f"asetnsamples=n=1024:p=0[t{i}]")
    # Split before applying ducking so a control signal cannot form a cycle.
    sidechains = {}
    for i, key in enumerate(tracks):
        duck = job.tracks[key].get("duck")
        if duck and duck["under"] in labels:
            under = duck["under"]
            graph.append(f"{labels[under]}asplit=2[keep{i}][sc{i}]")
            labels[under] = f"[keep{i}]"
            sidechains[key] = f"[sc{i}]"
    selected = []
    for i, key in enumerate(tracks):
        label = labels[key]
        track = job.tracks[key]
        if key in sidechains:
            depth = abs(bounded(track["duck"]["db"], -48, 48))
            wet = 1-10**(-depth/20)
            graph.append(f"{label}{sidechains[key]}sidechaincompress=threshold=.003:"
                         f"ratio=20:attack=12:release=280:mix={wet}[duck{i}]")
            label = f"[duck{i}]"
        if role is not None and track["role"] != role:
            # Keep sidechain and programme on the same pull clock. An
            # independent null sink can drain the control input prematurely.
            graph.append(f"{label}volume=0[mute{i}]")
            label = f"[mute{i}]"
        selected.append(label)
    if selected:
        graph.append("".join(selected) + f"amix=inputs={len(selected)}:normalize=0[out]")
    else:
        graph.append(f"anullsrc=r={sr}:cl=stereo,atrim=end_sample={size}[out]")
    job.run([*args, "-filter_complex", ";".join(graph), "-map", "[out]", "-f", "f32le", path])
    require(path.stat().st_size == size*8, "Unexpected sample count.", "encode_failed")


def inputs_pcm(job, file):
    return ["-f", "f32le", "-ar", job.sr, "-ac", "2", "-i", file]


def levels(job, inputs):
    log = job.run([*inputs, "-vn", "-af", "loudnorm=I=-16:TP=-2:print_format=json",
                   "-f", "null", "-"], log=True)
    values = json.loads(log[log.rindex("{"):log.rindex("}")+1])
    result = {}
    for prop, key in (("lufs", "input_i"), ("peakDb", "input_tp")):
        value = float(values[key])
        result[prop] = value if math.isfinite(value) else None
    return result


def space(job, copies=1):
    for folder in job.cache.glob("tmp-creator-*"):
        _reclaim(folder)
    seconds = float(job.length/job.rate)
    estimate = seconds*(max(job.w*job.h, 1000000)*2 + job.sr*8*(1+copies))
    require(shutil.disk_usage(job.cache).free >= estimate + 16*2**20,
            "Free more space on the project drive and resume.", "disk_space")


def sections(job):
    """Bound inputs and filter graphs even when the edit has thousands of cuts."""
    for ch in job.chapters:
        a, b = max(job.a, ch["start"]), min(job.b, ch["end"])
        if a >= b:
            continue
        while a < b:
            end = min(a + round(job.rate*90), b)
            cues = [cue for cue in job.cues if job.burn and interval(cue, a, end)]
            active = list(job.active(a, end))
            starts = sorted(c["start"] for c in active+cues)
            if len(starts) > 20:
                require(starts[20] > a, "Reduce simultaneous layers in this section.")
                end = starts[20]
                cues = [c for c in cues if c["start"] < end]
                active = list(job.active(a, end))
            yield ch, a, end, active, cues
            a = end


def stems(job):
    roles = sorted({job.tracks[k]["role"] for k in job.audio})
    # A mix license does not necessarily allow distributing isolated audio.
    restricted = {job.tracks[c["trackId"]]["role"] for c in job.clips
                  if c["trackId"] in job.audio and
                  (job.assets[c["assetId"]]["rightsStatus"] == "ccLicensed" or
                   job.assets[c["assetId"]].get("allowExport") is False or
                   job.assets[c["assetId"]].get("allowStems") is False)}
    roles = [role for role in roles if role not in restricted]
    space(job, len(roles))
    findings = source_audio_findings(job)
    result = []
    with _workspace(job.cache) as temp:
        for i, role in enumerate(roles):
            pcm = temp/"stem.pcm"
            with pcm.open("wb") as file:
                for _, a, b, clips, _ in sections(job):
                    mix(job, clips, a, b, temp/"slice.pcm", role)
                    with (temp/"slice.pcm").open("rb") as src:
                        shutil.copyfileobj(src, file)
            out = job.renders/f"{job.name()}-stem{i}.wav"
            job.run([*inputs_pcm(job, pcm), "-c:a", "pcm_f32le", "-rf64", "auto", temp/"stem.wav"])
            job.verify()
            (temp/"stem.wav").replace(out)
            result.append({"role": role, "path": job.rel(out)})
    return {"ok": True, "stems": result, "sourceFindings": findings,
            "withheldRoles": sorted(restricted)}


def cache_entry(job, a, b, clips, cues, temp):
    families = {graphic_family(c["generator"].get("props") or {}) for c in clips
                if c.get("generator") and c["generator"]["type"] != "color"}
    if cues:
        families.add("sans")
    for family in families:
        if family not in job.font_hashes:
            fonts = [local_font(32, bold, family) for bold in (True, False)]
            job.font_hashes[family] = [file_hash(Path(f.path)) if hasattr(f, "path") else "fallback"
                                       for f in fonts]
    signature = [job.doc["projectId"], job.doc["itemId"], job.w, job.h, job.sr,
                 str(job.rate), job.quality, job.encoder, job.engine, a, b, clips,
                 {family: job.font_hashes[family] for family in families},
                 [job.tracks[c["trackId"]] for c in clips+cues],
                 [job.assets[c["assetId"]] for c in clips if c.get("assetId")],
                 [(job.layout(c), job.tails.get(c["id"], 0)) for c in clips],
                 cues, (job.variant.get("captionStyle"), job.doc.get("captionStyle")) if cues else None,
                 [job.caption_bands(c) for c in cues],
                 bool(job.audio)]
    key = digest(signature)
    # Short leaf names allow space for the Windows user and item directories.
    base = job.cache/key[:32]
    video, pcm, receipt = (base.with_suffix(ext) for ext in (".mp4", ".pcm", ".json"))
    files = [video, pcm] if job.audio else [video]
    if all(p.is_file() and not p.is_symlink() for p in [receipt, *files]):
        hashes = [file_hash(p, job.poll) for p in files]
        if receipt.read_text() == json.dumps([key, hashes]):
            return key, True, video, pcm
    encode_picture(job, clips, cues, a, b, temp, temp/"video.part")
    if job.audio:
        mix(job, clips, a, b, temp/"sound.part")
    job.poll()
    (temp/"video.part").replace(video)
    if job.audio:
        (temp/"sound.part").replace(pcm)
    atomic_text(receipt, json.dumps([key, [file_hash(p, job.poll) for p in files]]))
    return key, False, video, pcm


def join(job, temp, parts, meta):
    # MP4 chunks are CFR with no B-frames. Absolute, rounded microsecond
    # boundaries avoid adding one rounding error per file at 30000/1001.
    concat = temp/"join.txt"
    lines = []
    for _, a, b, video, _ in parts:
        us = round((b-job.a)*1000000/job.rate)-round((a-job.a)*1000000/job.rate)
        lines.extend([f"file '../{video.name}'", f"duration {us/1e6:.6f}"])
    concat.write_text("\n".join(lines)+"\n", encoding="utf8")
    metadata = temp/"chapters.txt"
    metadata.write_text("\n".join(meta)+"\n", encoding="utf8")
    args = ["-f", "concat", "-safe", 0, "-i", concat, "-f", "ffmetadata", "-i", metadata]
    maps = ["-map", "0:v:0", "-map_chapters", 1, "-c:v", "copy",
            "-video_track_timescale", job.rate.numerator]
    stats = {}
    if job.audio:
        audio = temp/"audio.pcm"
        with audio.open("wb") as out:
            for _, _, _, _, piece in parts:
                job.poll()
                with piece.open("rb") as src:
                    shutil.copyfileobj(src, out)
        inputs = inputs_pcm(job, audio)
        stats = levels(job, inputs)
        # Static programme gain preserves timing and deliberate silence. Leave
        # true-peak headroom before the only lossy audio encode.
        gain = 0
        if stats["peakDb"] is not None:
            match = -16-stats["lufs"] if stats["lufs"] is not None else 0
            gain = min(12, match, -2-stats["peakDb"])
        args.extend(inputs)
        maps += ["-map", "2:a:0", "-af", f"volume={gain}dB", "-c:a", "aac", "-b:a", "192k"]
        stats["gainDb"] = round(gain, 3)
    out = temp/"final.part"
    job.run([*args, *maps, "-movflags", "+faststart", "-f", "mp4", out])
    info = job.probe(out)
    video = stream(info, "video")
    require(int(video.get("nb_frames", 0)) == job.length
            and int(video["width"]) == job.w and int(video["height"]) == job.h
            and abs(float(video["duration"])*job.rate-job.length) < 1
            and bool(stream(info, "audio")) == bool(job.audio),
            "The assembled streams differ from the edit.", "encode_failed")
    job.run(["-i", out, "-f", "null", "-"])
    job.verify()
    job.poll()
    dest = job.renders/(job.name()+".mp4")
    out.replace(dest)
    return {"ok": True, "path": job.rel(dest), "width": job.w, "height": job.h,
            "frames": job.length, "durationSec": float(video["duration"]),
            "videoEncoder": job.encoder, "hasAudio": bool(job.audio), "inputMix": stats}


def render(job):
    space(job)
    if job.receipt:
        job.receipt.parent.mkdir(parents=True, exist_ok=True)
    require(job.ff, "Repair the media tools.", "no_encoder")
    job.encoder = kit.video_encoder(job.ff)["name"]
    require(job.encoder, "Repair the video encoder and resume.", "no_encoder")
    job.font_hashes = {}
    job.engine = [file_hash(Path(__file__)), kit._ffmpeg_identity(job.ff),
                  dict(kit._VIDEO_ENCODERS)[job.encoder]]
    chunks = list(sections(job))
    total = len(chunks)
    meta = [";FFMETADATA1"]
    chapters, parts = {}, []
    warnings = cue_warnings(job)
    job.update("rendering", 0, total, "Checking the original recordings")
    source_findings = source_audio_findings(job)
    warnings.extend(sorted({f["code"] for f in source_findings}))
    with _workspace(job.cache) as temp:
        job.update("rendering", 0, total, "Rendering the edit")
        for i, (ch, a, b, clips, cues) in enumerate(chunks):
            key, reused, video, pcm = cache_entry(job, a, b, clips, cues, temp)
            parts.append((key, a, b, video, pcm))
            if ch["id"] not in chapters:
                meta.extend(["[CHAPTER]", f"TIMEBASE={1/job.rate}", f"START={a-job.a}",
                             f"END={min(ch['end'], job.b)-job.a}",
                             "title="+metadata_title(ch.get("title", ch["id"]))])
            rec = chapters.setdefault(ch["id"], dict(id=ch["id"], reused=True, keys=[]))
            rec["keys"].append(key)
            rec["reused"] &= reused
            job.update("rendering", i+1, total, f"Completed section {i+1} of {total}")
        job.update("checking", total, total, "Joining chapters and decoding the result")
        result = join(job, temp, parts, meta)
    for rec in chapters.values():
        rec["cacheKey"] = digest(rec.pop("keys"))
    result.update(chapters=list(chapters.values()), warnings=warnings, sourceFindings=source_findings)
    if job.receipt:
        atomic_text(job.receipt, json.dumps(result, ensure_ascii=False))
    job.update("preview_ready" if job.quality == "preview" else "ready_for_review",
               total, total, "Ready to review")
    return result


def envelope(job, key):
    path = job.scoped(job.args[key])
    info = job.probe(path)
    if not stream(info, "audio"):
        return []
    start = job.args.get(key+"In", 0)
    duration = job.args.get(key+"Duration", 60)
    require(math.isfinite(start) and start >= 0 and math.isfinite(duration) and duration > 0)
    pcm = job.run(["-protocol_whitelist", "file", "-ss", start, "-i", path,
                   "-t", min(duration, 60), "-vn",
                   "-ar", 2000, "-ac", 1, "-f", "s16le", "-"])
    samples = array.array("h", pcm)
    return [max(map(abs, samples[k:k+10])) for k in range(0, len(samples), 10)]


def sync_find(job):
    """Offsets are target time minus reference time. Resolution is five ms."""
    ref, target = (envelope(job, k) for k in ("reference", "target"))
    reply = dict(ok=True, method="audio_envelope", offsetSec=None, confidence=0,
                 message="Supply a common sync marker.")
    if min(len(ref), len(target)) < 80 or min(max(ref), max(target)) < 100:
        return reply
    # Candidate lags from the strongest distinct attacks. Score against all
    # samples including unmatched energy to reject chance short overlaps.
    def attacks(signal):
        points = []
        for i in sorted(range(1, len(signal)), key=lambda i: signal[i]-signal[i-1], reverse=True):
            if signal[i]-signal[i-1] < max(signal)*.08:
                break
            if all(abs(i-j) > 20 for j in points):
                points.append(i)
                if len(points) == 12:
                    break
        return points

    candidates = {b-a for a in attacks(ref) for b in attacks(target)}
    if not candidates:
        return reply
    def center(signal):
        mean = sum(signal)/len(signal)
        return [x-mean for x in signal]

    ref, target = center(ref), center(target)
    norm = math.sqrt(sum(x*x for x in ref)*sum(x*x for x in target))
    if not norm:
        return reply
    scores = []
    for lag in candidates:
        a, b = max(0, -lag), max(0, lag)
        score = sum(x*y for x, y in zip(ref[a:], target[b:]))/norm
        scores.append((score, lag))
    score, lag = max(scores)
    competitor = max([0]+[s for s, k in scores if abs(k-lag) > 10])
    confidence = round(min(score, max(0, 3*(score-competitor))), 3)
    reply["confidence"] = confidence
    if confidence >= .65:
        reply.pop("message")
        reply["offsetSec"] = lag/200
    return reply


def check_subtitles(job, path):
    blocks = re.split(r"\n\s*\n", path.read_text(encoding="utf-8-sig").strip())
    if path.suffix == ".vtt":
        if blocks.pop(0) != "WEBVTT":
            return None
        if not blocks and not job.cues:
            return 0
    if blocks == [""] and not job.cues:
        return 0
    if len(blocks) != len(job.cues):
        return None
    errors = [0]
    for block, cue in zip(blocks, job.cues):
        lines = block.splitlines()
        if len(lines) < 3 or html.unescape("\n".join(lines[2:])) != cue_text(cue):
            return None
        times = re.findall(r"(\d+):(\d\d):(\d\d)[.,](\d\d\d)", lines[1])
        if len(times) != 2 or " --> " not in lines[1]:
            return None
        for stamp, target in zip(times, cue_times(job, cue)):
            h, m, s, ms = map(int, stamp)
            actual = ((h*60+m)*60+s)*1000+ms
            errors.append(abs(target-actual))
    return max(errors)


def check(job):
    path = job.scoped(job.args["videoPath"])
    info = job.probe(path)
    video = stream(info, "video")
    audio = stream(info, "audio")
    # Reviews also run independently, including against receipts predating this check.
    findings = source_audio_findings(job)
    measured = {"width": video.get("width"), "height": video.get("height"),
                "hasAudio": bool(audio), "chapterCount": len(info.get("chapters", [])),
                "durationSec": float(video.get("duration", 0))}

    def finding(code, message, actual, expected, severity="error", **when):
        findings.append(dict(code=code, severity=severity, measured=actual, expected=expected,
                             message=message, **when))

    def allowed(kind, a, b):
        return any(intent["kind"] in (kind, "pause") and intent.get("why") and
                   intent["start"] <= a and intent["end"] >= b
                   for intent in job.doc.get("intents", []))

    if (measured["width"], measured["height"]) != (job.w, job.h):
        finding("dimensions", "Check the export size.", [measured["width"], measured["height"]],
                [job.w, job.h])
    chapters = [ch for ch in job.chapters if interval(ch, job.a, job.b)]
    actual = info.get("chapters", [])
    if len(actual) != len(chapters):
        finding("chapters", "Check the chapter list.", len(actual), len(chapters))
    elif actual:
        errors = []
        for ch, entry in zip(chapters, actual):
            for edge in ("start", "end"):
                frame = min(job.b, max(job.a, ch[edge])) - job.a
                errors.append(abs(float(entry[edge+"_time"])*job.rate-frame))
        measured["chapterErrorFrames"] = round(max(errors), 4)
        if max(errors) > 1:
            finding("chapters", "Check the chapter boundaries.", max(errors), "within one frame")
    frames = []
    if video:
        # Decode every frame; keep only tiny luma thumbnails and boundary
        # fingerprints. Never derive success from container metadata alone.
        for start in range(0, job.length, 3000):
            raw = job.run(["-ss", f"{float(start/job.rate):.9f}", "-protocol_whitelist", "file",
                           "-i", path, "-an", "-frames:v", 3000, "-vf", "scale=32:18,format=gray",
                           "-f", "rawvideo", "-"])
            frames.extend(raw[i:i+576] for i in range(0, len(raw), 576))
            if len(raw) < 3000*576:
                break
    measured["decodedFrames"] = len(frames)
    measured["frameError"] = len(frames)-job.length
    if (len(frames) != job.length or abs(measured["durationSec"]*job.rate-job.length) > 1
            or Fraction(video.get("avg_frame_rate", "0")) != job.rate):
        finding("duration", "The frame count or speed changed.", len(frames), job.length)
    cuts = {job.a, (job.a+job.b)//2, job.b-1}
    for c in job.clips + job.chapters:
        for k in (c["start"], c["end"]):
            cuts.update((k-1, k))
    measured["frames"] = {str(k): hashlib.sha256(frames[k-job.a]).hexdigest()[:16]
                          for k in sorted(cuts) if 0 <= k-job.a < len(frames)}
    black = same = None
    for i in range(len(frames)+1):
        t = job.a+i
        dark = i < len(frames) and max(frames[i]) < 12
        if dark and black is None:
            black = t
        if not dark and black is not None:
            if not allowed("black", black, t):
                finding("black", "Check this dark section.", t-black, 0, "warning", start=black, end=t)
            black = None
        static = 0 < i < len(frames) and frames[i] == frames[i-1]
        if static and same is None:
            same = t-1
        if not static and same is not None:
            if t-same > 2*job.rate and not allowed("pause", same, t) and any(
                    c["start"] <= same and c["end"] >= t and not c.get("hold") and
                    job.assets.get(c.get("assetId"), {}).get("kind") == "video" and
                    c["trackId"] not in job.audio for c in job.clips):
                finding("freeze", "Check the repeated frames.", t-same, 0, "warning", start=same, end=t)
            same = None
    if bool(audio) != bool(job.audio):
        finding("audio_stream", "The sound track differs from the edit.", bool(audio), bool(job.audio))
    if audio:
        inputs = ["-protocol_whitelist", "file", "-i", path]
        measured.update(levels(job, inputs))
        start = float(audio.get("start_time", 0))-float(video.get("start_time", 0))
        drift = start + float(audio.get("duration", 0))-measured["durationSec"]
        measured.update(streamStartOffsetMs=round(start*1000, 3), streamEndOffsetMs=round(drift*1000, 3))
        if max(abs(start), abs(drift))*job.rate > 1:
            finding("sync", "Check audio against the first and last frames.", [start, drift], 0)
        if measured["peakDb"] is not None and measured["peakDb"] >= 0:
            finding("clipping", "Reduce the audio peaks.", measured["peakDb"], "< 0 dBTP")
        log = job.run([*inputs, "-vn", "-af", "silencedetect=n=-55dB:d=0.5", "-f", "null", "-"], log=True)
        silence = re.findall(r"silence_(?:start|end): ([\d.]+)", log)
        for left, right in zip(silence[::2], silence[1::2]):
            start, end = [round(float(v)*job.rate)+job.a for v in (left, right)]
            for a, b in unexpected_silence(job, start, min(end, job.b)):
                if any(c["trackId"] in job.audio and interval(c, a, b) for c in job.clips):
                    finding("silence", "Check the gap in the soundtrack.", b-a, 0,
                            "warning", start=a, end=b)
    seen = set()
    for c in job.active(job.a, job.b):
        if c["trackId"] in job.audio:
            key = (job.assets[c["assetId"]]["sha256"], *job.samples(c), Fraction(c.get("sourceIn", "0")))
            if key in seen:
                finding("duplicate_audio", "The recording is playing twice.", 2, 1,
                        start=c["start"], end=c["end"])
            seen.add(key)
    for warning in cue_warnings(job):
        finding(warning, "Review caption timing and readability.", warning, "readable", "warning")
    for ext, key in (("srt", "captionErrorMs"), ("vtt", "vttErrorMs")):
        if not job.args.get(ext+"Path"):
            continue
        error = check_subtitles(job, job.scoped(job.args[ext+"Path"]))
        measured[key] = error
        if error is None or error*job.rate > 1000:
            finding("captions", f"Check {ext.upper()} words and timings.", error, "within one frame")
    job.verify()
    return {"ok": not any(f["severity"] == "error" for f in findings),
            "measured": measured, "findings": findings}


def execute(command, args, root):
    try:
        if command == "sync_find":
            return sync_find(Worker(root, args))
        job = Timeline(root, args)
        result = {"timeline_render": render, "timeline_stems": stems, "timeline_check": check,
                  "captions_export": captions_export}[command](job)
        if job.receipt and command in ("timeline_stems", "captions_export"):
            job.verify()
            atomic_text(job.receipt, json.dumps(result, ensure_ascii=False))
        return result
    except kit.MediaStageError as exc:
        return exc.result()
    except FileNotFoundError:
        return kit.MediaStageError("timeline", "A required file is missing.", "missing_input").result()
    except OSError as exc:
        if exc.errno == 28:
            return kit.MediaStageError("render", "Free more space and resume.", "disk_space").result()
        return kit.MediaStageError("timeline", "Check access to project files and retry.", "project_io").result()
    except (KeyError, ValueError, ArithmeticError, TypeError, AttributeError, IndexError):
        return kit.MediaStageError("timeline", "Check the timeline and its settings.", "bad_timeline").result()


def assemble_legacy(args, root):
    """Translate already-authorized bridge inputs. Explicit narration replaces
    camera sound by default (on-camera jobs already pass its extracted audio).
    """
    try:
        worker = Worker(root, {})
        require(worker.ff and worker.probe_bin, "Repair the bundled media tools.", "missing_input")
        encoder = kit.video_encoder(worker.ff)
        if encoder.get("cached") and encoder.get("name"):
            name = encoder["name"]
            if not kit._probe_encoder(worker.ff, name, dict(kit._VIDEO_ENCODERS)[name])[0]:
                encoder = kit.video_encoder(worker.ff, recheck=True)
        if not encoder.get("name"):
            raise kit.MediaStageError("scene 1", "Repair the video encoder.", "no_video_encoder")
        scenes = args.get("scenes")
        require(isinstance(scenes, list) and scenes, "Add a scene with an asset.")
        audio = args.get("audioPath")
        srt = args.get("srtPath")
        records, paths, probes = [], {}, {}

        def add(path):
            src = Path(path).resolve()
            if src not in probes:
                info = worker.probe(src)
                key = str(len(paths))
                image = src.suffix.lower() in (".jpg", ".jpeg", ".png", ".webp", ".gif")
                kind = "image" if image else ("video" if stream(info, "video") else "audio")
                paths[key] = src
                records.append(dict(id=key, path=f"input{key}", kind=kind,
                                    sha256=file_hash(src), rightsStatus="creatorOwned"))
                probes[src] = key, info
            return probes[src]

        clips, cues = [], []
        total = Fraction(0)
        end = 0
        for i, scene in enumerate(scenes):
            src = scene.get("path") or scene.get("assetPath")
            require(src, f"Scene {i+1} is missing its asset.", "missing_input")
            key, info = add(src)
            require(stream(info, "video"), "Supply a picture for each scene.", "missing_input")
            total += Fraction(str(scene.get("durationSec", 4)))
            start, end = end, round(total*30)
            require(end > start, "Each scene must last at least one frame.")
            clips.append(dict(id=f"shot{i}", trackId="picture", start=start, end=end,
                              assetId=key, layout={"fit": args.get("fit", "pad")}))
            if args.get("includeClipAudio", not audio) and stream(info, "audio"):
                clips.append(dict(id=f"sound{i}", trackId="room", start=start, end=end, assetId=key))
        if audio:
            key, info = add(audio)
            sound = stream(info, "audio")
            require(sound, "Supply a usable voice recording.", "missing_input")
            seconds = Fraction(sound.get("duration") or info["format"]["duration"])
            stop = math.ceil(seconds*30)
            if stop > end:
                # Preserve the last picture while the voice finishes.
                last = next(c for c in reversed(clips) if c["trackId"] == "picture")
                clips.append(dict(last, id="tail", start=end, end=stop, hold=True,
                                  sourceIn=f"{end-1-last['start']}/30"
                                  if records[int(last["assetId"])]["kind"] != "image" else "0"))
                end = stop
            clips.append(dict(id="narration", trackId="narrator", start=0, end=stop, assetId=key))
        if srt:
            for i, cue in enumerate(kit._srt_cues(srt)):
                first = round(cue["start"]*30)
                stop = min(end, round(cue["end"]*30))
                if stop > first:
                    cues.append(dict(cue, id=str(i), trackId="captions", start=first, end=stop))
            require(cues, "Supply timed captions for this cut.")
        # The timeline nests several levels below this directory. On Windows
        # a long project path could exhaust MAX_PATH before FFmpeg even ran.
        with tempfile.TemporaryDirectory(prefix="ca-cut-") as tmp:
            base = Path(tmp)
            path = base/"production"/"cut"/"timeline_v1.json"
            path.parent.mkdir(parents=True)
            doc = dict(schema="creator-timeline", schemaVersion=1, projectId=base.name,
                       itemId="cut", version=1, sampleRate=48000, rate="30/1",
                       canvas=dict(width=args.get("width", 1080), height=args.get("height", 1920)),
                       assets=records, clips=clips, captions=cues,
                       tracks=[dict(id="picture", kind="video", role="camera", order=0),
                               dict(id="room", kind="audio", role="room", order=0),
                               dict(id="narrator", kind="audio", role="voice", order=1, muted=not audio),
                               dict(id="captions", kind="captions", role="captions", order=2)],
                       chapters=[dict(id="cut", start=0, end=end)])
            path.write_text(json.dumps(doc), encoding="utf8")
            job = Timeline(base, {"timelinePath": str(path)}, legacy_paths=paths)
            result = render(job)
            dest = worker.root/f"short-{time.time_ns()}.mp4"
            # The OS temp directory and project may be on different drives.
            # Stage on the destination volume so a partial copy is never visible.
            with tempfile.TemporaryDirectory(dir=worker.root, prefix="out-") as output:
                pending = Path(output) / "cut.mp4"
                shutil.copyfile(base/result["path"], pending)
                pending.replace(dest)
            return dict(result, path=str(dest), hasCaptions=bool(cues), bytes=dest.stat().st_size,
                        ready=result["hasAudio"] and bool(cues))
    except kit.MediaStageError as exc:
        return exc.result()
    except (OSError, ValueError, KeyError, ArithmeticError, TypeError):
        return kit.MediaStageError("assembly", "Check the scene assets and timings.", "bad_timeline").result()
