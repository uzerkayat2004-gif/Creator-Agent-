"""Explicit, hash-bound private handoffs. No directory crawling or extraction by name."""

from __future__ import annotations

from contextlib import contextmanager
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import tempfile
import zipfile
from pathlib import Path, PureWindowsPath

from creator_toolkit import MediaStageError, find_bin


def _require(
    condition, code="rights", message="Check permission and project for each file."
):
    if not condition:
        raise MediaStageError("private package", message, code)


def identifier(value):
    _require(
        isinstance(value, str)
        and re.fullmatch(r"[A-Za-z0-9_-]{1,128}", value)
        and not PureWindowsPath(value).is_reserved()
    )
    return value


def _check_part(part):
    _require(
        part
        and not part.endswith((" ", "."))
        and not re.search(r'[\\/:*?"<>|\x00-\x1f]', part)
        and not PureWindowsPath(part).is_reserved()
    )


def _windows_identity(path):
    # Compare only ordinary filesystem names. Verbatim paths with special
    # components and other device namespaces have no ordinary equivalent.
    path = PureWindowsPath(path)
    _require(path.is_absolute())
    drive = path.drive
    if drive.startswith("\\\\?\\UNC\\"):
        drive = "\\\\" + drive[8:]
    elif re.fullmatch(r"\\\\\?\\[a-zA-Z]:", drive):
        drive = drive[4:]
    if drive.startswith("\\\\"):
        share = drive[2:].split("\\")
        _require(len(share) == 2)
        for part in share:
            _check_part(part)
    else:
        _require(re.fullmatch("[a-zA-Z]:", drive))
    for part in path.parts[1:]:
        _check_part(part)
    return PureWindowsPath(drive + "\\", *path.parts[1:])


def _checked(path, *, directory=False):
    """Check an existing component without resolving a speculative suffix."""
    windows = isinstance(path, PureWindowsPath)
    expected = _windows_identity(path) if windows else path
    try:
        info = path.lstat()
    except FileNotFoundError:
        return False
    _require(
        not stat.S_ISLNK(info.st_mode)
        and not (getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT)
        and (not directory or stat.S_ISDIR(info.st_mode))
    )
    resolved = path.resolve(strict=True)
    _require((_windows_identity(resolved) if windows else resolved) == expected)
    return True


def _directory(path):
    _require(path.is_absolute())
    for component in (*reversed(path.parents), path):
        if component == component.parent or _checked(component, directory=True):
            continue
        try:
            component.mkdir()
        except FileExistsError:
            pass  # A concurrent creator must pass the same check.
        _require(_checked(component, directory=True))


def scoped(root, item, path):
    _require(isinstance(path, str) and 0 < len(path) < 1024 and "\\" not in path)
    parts = path.split("/")
    if parts[0].lower() in ("production", "footage_analysis", "items"):
        _require(len(parts) > 2 and parts[1] == item)
    current = root
    exists = _checked(root, directory=True)
    for part in parts:
        _check_part(part)
        current /= part
        if exists:
            exists = _checked(current)
    return current


def _recheck(root, item, file):
    return scoped(root, item, file.relative_to(root).as_posix())


def production_dir(args, root):
    project = identifier(args["projectId"])
    _require(project == root.name)
    item = identifier(args["itemId"])
    return scoped(root, item, f"production/{item}/state.json").parent


def _folder(args, root):
    production_dir(args, root)
    item = args["itemId"]
    folder = scoped(root, item, f"production/{item}/packages")
    _directory(folder)
    return folder


def digest(file):
    checksum = hashlib.sha256()
    with file.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(block)
    return checksum.hexdigest()


def _rights(asset):
    _require(
        asset.get("rightsStatus") in ("creatorOwned", "ccLicensed", "publicDomain")
    )
    if asset["rightsStatus"] == "ccLicensed":
        _require(asset.get("license") and asset.get("attribution"))


def checked_file(root, item, asset):
    _rights(asset)
    _require(
        asset.get("itemId", item) == item
        and asset.get("projectId", root.name) == root.name
    )
    file = scoped(root, item, asset["path"])
    _require(
        file.is_file() and file.stat().st_size,
        "missing_input",
        "A selected file is missing.",
    )
    _require(
        digest(file) == asset["sha256"],
        "stale_source",
        "A selected file changed. Review it again.",
    )
    return file


def dependencies(asset):
    for source in asset.get("dependencies", []):
        yield source
        yield from dependencies(source)


_PRIVATE = re.compile(
    r"(?i)(?:\b[a-z]:[\\/]|\\\\|file:/{1,3}|(?:^|[\s(=])(?:~/|\.\.[\\/]|/(?!/)[\w.-]+/)|"
    r"(?:api[_ -]?key|access[_ -]?token|password|secret|cookie|authorization|credential|"
    r"private[_ -]?key|refresh[_ -]?token)\s*[:=]|bearer\s+\S+|sk-[A-Za-z0-9_-]{12,}|"
    r"-----BEGIN [A-Z ]*PRIVATE KEY|https?://[^/\s]+@|[?&](?:token|sig|key)=)"
)


def safe_text(value):
    _require(
        isinstance(value, str)
        and value.strip()
        and len(value) <= 200000
        and not _PRIVATE.search(value)
        and "\x00" not in value,
        "privacy",
        "Remove private paths or sensitive details before sharing.",
    )
    return value


def _safe_tree(value):
    if isinstance(value, dict):
        for key, child in value.items():
            _require(
                not re.search(
                    r"(?i)chat|messages|memory|credential|password|secret|token|cookie|api.?key|transcript|prompt",
                    key,
                )
            )
            safe_text(key)
            _safe_tree(child)
    elif isinstance(value, list):
        for child in value:
            _safe_tree(child)
    elif isinstance(value, str) and value:
        safe_text(value)


def _pick(record, keys):
    return {key: record[key] for key in keys.split() if key in record}


def _portable_edit(record, role, args, names):
    """Preserve editable timing and layout while replacing *all* source paths."""
    _require(
        record["projectId"] == args["projectId"] and record["itemId"] == args["itemId"]
    )
    _require(record["schemaVersion"] == 1)
    common = "schema schemaVersion projectId itemId "
    if role == "timeline":
        _require(record["schema"] == "creator-timeline")
        result = _pick(
            record,
            common
            + "version basedOn planVersion rate sampleRate canvas variants captionStyle",
        )
        for key, fields in {
            "tracks": "id kind role order locked muted gainDb duck",
            "clips": "id trackId start end startSample endSample assetId generator sourceIn hold syncGroup layout audio transitionIn",
            "captions": "id trackId start end text speaker uncertain syncGroup",
            "chapters": "id title start end",
            "markers": "id frame label",
            "intents": "kind start end why",
        }.items():
            result[key] = [_pick(row, fields) for row in record.get(key, [])]
        sources = record["assets"]
        result["assets"] = []
    else:
        _require(record["schema"] == "creator-layout")
        result = _pick(record, common + "kind width height format series style")
        result["pages"] = [
            _pick(
                p,
                "id title body family layers points number items labels values caption altText fit focus image",
            )
            for p in record["pages"]
        ]
        sources = [p["image"] for p in result["pages"] if "image" in p]
    for index, source in enumerate(sources, 1):
        _rights(source)
        src = _pick(
            source,
            "id kind rightsStatus sha256 attribution license durationSec shotRole syncUnverified",
        )
        _require(re.fullmatch("[a-fA-F0-9]{64}", source["sha256"]))
        key = (source["path"], source["sha256"])
        src["path"] = names.get(key, f"relink/source-{index:03}")
        if role == "timeline":
            result["assets"].append(src)
        else:
            source.clear()
            source.update(src)
    _safe_tree(result)
    return result


_IMAGE = {".jpg", ".jpeg", ".png"}
_VIDEO = {".mp4", ".mov", ".webm", ".mkv"}
_AUDIO = {".wav", ".m4a", ".mp3", ".flac", ".aac", ".ogg"}
_ROLES = {
    **{
        role: _IMAGE
        for role in ("cover", "thumbnail", "slide", "feed", "story", "still", "image")
    },
    **{role: _VIDEO for role in ("video", "clean", "cut", "reel")},
    "audio": _AUDIO,
    "stem": _AUDIO,
    "source": _VIDEO | _AUDIO | _IMAGE,
    "captions": {".srt", ".vtt"},
    "layout": {".json"},
    "timeline": {".json"},
    "document": {".pdf"},
}


def _check_media(file, role, *, reopened=False):
    ext = file.suffix.lower()
    _require(ext in _ROLES.get(role, ()))
    if ext in _IMAGE:
        from PIL import Image

        with Image.open(file, formats=["JPEG", "PNG"]) as image:
            image.load()
            _require(
                not any(
                    k
                    not in (
                        "dpi",
                        "jfif",
                        "jfif_version",
                        "jfif_unit",
                        "jfif_density",
                        "gamma",
                        "srgb",
                        "chromaticity",
                        "transparency",
                        "progression",
                        "progressive",
                    )
                    for k in image.info
                ),
                "privacy",
                "Export a picture without personal metadata.",
            )
    elif ext in _AUDIO | _VIDEO:
        probe = find_bin("ffprobe")
        _require(probe, "missing_input", "The media checker is unavailable.")
        result = subprocess.run(
            [
                probe,
                "-v",
                "error",
                "-protocol_whitelist",
                "file",
                "-show_entries",
                "stream=codec_type:stream_tags:format_tags",
                "-of",
                "json",
                str(file),
            ],
            capture_output=True,
            timeout=60,
        )
        _require(
            result.returncode == 0,
            "missing_input",
            "A selected recording could not be read.",
        )
        data = json.loads(result.stdout)
        types = [stream.get("codec_type") for stream in data["streams"]]
        _require(("video" if ext in _VIDEO else "audio") in types)
        _safe_tree(data)
    elif ext in (".vtt", ".srt"):
        body = file.read_text("utf-8-sig")
        safe_text(body)
        _require(re.search(r"\d\d:\d\d[.,]\d{3} --> ", body))
    elif ext == ".pdf":
        # Only the image-only PDF generated by visual_render is eligible.
        _require(
            reopened
            or file.parent.name == "visuals"
            and file.with_suffix(".layout.json").is_file()
        )
        _require(file.stat().st_size < 128 * 1024 * 1024)
        pdf = file.read_bytes()
        _require(
            pdf.startswith(b"%PDF-")
            and b"%%EOF" in pdf[-64:]
            and not re.search(
                rb"/(?:EmbeddedFile|JavaScript|OpenAction|Launch|URI)", pdf
            )
        )


def _variant(row):
    required = {
        "story": ("story",),
        "feed": ("feed", "image"),
        "still": ("still", "image"),
        "carousel": ("slide",),
        "document": ("document",),
        "cover": ("cover",),
        "thumbnail": ("thumbnail",),
        "audio": ("audio",),
        **{
            key: ("video", "clean", "cut", "reel")
            for key in ("video", "reel", "short", "short_video", "long_video")
        },
    }
    if row["format"] in required:
        matches = {
            a["path"]
            for a in row.get("assets", [])
            if a["role"] in required[row["format"]]
        }
        _require(
            len(matches) >= (2 if row["format"] == "carousel" else 1),
            "missing_input",
            "Add the finished media for this version.",
        )
    result = _pick(
        row,
        "destination format profileVersion accountRef revision text title description "
        "altText audience language visibility caption",
    )
    for field in ("destination", "format", "accountRef", "text"):
        safe_text(result[field])
    _require(type(result["revision"]) is int and result["revision"] > 0)
    for value in result.values():
        _require(type(value) in (str, int))
    for key in (
        "tags",
        "titleAlternatives",
        "credits",
        "shotNotes",
        "thread",
        "sources",
    ):
        if key in row:
            result[key] = [safe_text(s) for s in row[key]]
    if "chapters" in row:
        result["chapters"] = [
            _pick(chapter, "title start end timestamp") for chapter in row["chapters"]
        ]
    if "crop" in row:
        crop = _pick(row["crop"], "fit rect focus zoom")
        _require(crop.get("fit") in ("contain", "pad", "cover"))
        for field, size in (("rect", 4), ("focus", 2)):
            if field in crop:
                values = crop[field]
                _require(isinstance(values, list) and len(values) == size)
                _require(all(type(v) in (int, float) and 0 <= v <= 1 for v in values))
        if "rect" in crop:
            x, y, w, h = crop["rect"]
            _require(w > 0 and h > 0 and x + w <= 1 and y + h <= 1)
        result["crop"] = crop
    _safe_tree(result)
    return result


def _written(row):
    sections = []
    if row.get("title"):
        sections.append("# " + row["title"])
    sections.append(row["text"])
    if row.get("description"):
        sections.append(row["description"])
    if row.get("chapters"):
        sections.append(
            "## Chapters\n\n"
            + "\n".join(
                f"- {c.get('timestamp',c.get('start',''))}  {c['title']}"
                for c in row["chapters"]
            )
        )
    for key, title in (
        ("thread", "Thread"),
        ("credits", "Credits"),
        ("shotNotes", "Shot notes"),
        ("sources", "Sources"),
        ("titleAlternatives", "Other titles"),
    ):
        if row.get(key):
            sections.append(
                "## " + title + "\n\n" + "\n".join("- " + s for s in row[key])
            )
    return "\n\n".join(sections) + "\n"


def _json(record):
    return json.dumps(record, indent=2, ensure_ascii=False, allow_nan=False).encode()


def _manifest_entry(name, checksum, size):
    return dict(path=name, sha256=checksum, bytes=size)


def _add(zip_file, manifest, name, data):
    blob = data.encode() if isinstance(data, str) else data
    manifest["files"].append(
        _manifest_entry(name, hashlib.sha256(blob).hexdigest(), len(blob))
    )
    zip_file.writestr(name, blob)


def _inputs(args, root):
    grants = {}
    for g in args.get("grants", []):
        _require(g["projectId"] == args["projectId"] and g["itemId"] == args["itemId"])
        _require(g["path"] not in grants)
        grants[g["path"]] = g
    selected = {}
    verified = {}
    names = {}

    def check(asset):
        grant = grants.get(asset["path"], {})
        _require(
            grant.get("allowExport") is True
            and all(asset.get(k) == grant.get(k) for k in ("sha256", "rightsStatus"))
        )
        file = checked_file(root, args["itemId"], asset)
        verified[(asset["path"], asset["sha256"])] = file
        return file

    for row in args["variants"]:
        _require(
            row.get("projectId", args["projectId"]) == args["projectId"]
            and row.get("itemId", args["itemId"]) == args["itemId"]
        )
        for asset in row.get("assets", []):
            path = asset["path"]
            file = check(asset)
            for dependency in dependencies(asset):
                check(dependency)
            role = asset["role"]
            _check_media(file, role)
            key = (path, asset["sha256"])
            if key not in names:
                names[key] = f"media/{len(names)+1:04}-{role}{file.suffix.lower()}"
                selected[key] = (file, role)
    return names, selected, verified


def _lock_receipt(receipt):
    # A worker can outlive the host. Closing the descriptor (including on a
    # crash) releases this lock; never remove a lock file another worker uses.
    if os.name == "nt":
        import msvcrt

        receipt.seek(0)
        msvcrt.locking(receipt.fileno(), msvcrt.LK_LOCK, 1)
    else:
        import fcntl

        fcntl.flock(receipt, fcntl.LOCK_EX)
    receipt.seek(0)


@contextmanager
def _export_guard(root, item, key):
    # The receipt cannot protect its own creation. Queue identical Windows
    # workers before touching the tree, retaining the file lock across sessions.
    if os.name != "nt":
        yield
        return

    import ctypes
    from ctypes import wintypes

    identity = str(_windows_identity(root) / "production" / item / key).lower()
    name = "Local\\CreatorAgent_Export_" + hashlib.sha256(identity.encode()).hexdigest()
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateMutexW.argtypes = (wintypes.LPVOID, wintypes.BOOL, wintypes.LPCWSTR)
    kernel.CreateMutexW.restype = wintypes.HANDLE
    kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
    kernel.WaitForSingleObject.restype = wintypes.DWORD
    kernel.ReleaseMutex.argtypes = kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
    handle = kernel.CreateMutexW(None, False, name)
    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        # WAIT_ABANDONED also grants ownership. Validate the receipt as usual.
        status = kernel.WaitForSingleObject(handle, 30 * 60 * 1000)
        if status == 0xFFFFFFFF:
            raise ctypes.WinError(ctypes.get_last_error())
        _require(status in (0, 0x80), "busy", "This export is still in progress.")
        try:
            yield
        finally:
            kernel.ReleaseMutex(handle)
    finally:
        kernel.CloseHandle(handle)


def package_build(args, out_dir):
    _require(args["variants"], "missing_input", "Select at least one version.")
    request = hashlib.sha256(
        json.dumps(args, sort_keys=True, allow_nan=False).encode()
    ).hexdigest()
    key = args.get("exportKey", request)
    _require(isinstance(key, str) and re.fullmatch("[a-f0-9]{64}", key))
    _require("exportKey" not in args or args.get("stage") is True)
    item = identifier(args["itemId"])
    with _export_guard(out_dir, item, key):
        return _build_package(args, out_dir, request, key, item)


def _build_package(args, out_dir, request, key, item):
    _folder(args, out_dir)
    state = scoped(out_dir, item, f"production/{item}/export-state/{key}.receipt")
    _directory(state.parent)

    def result(target, manifest, checksum):
        return dict(
            ok=True,
            path=target.relative_to(out_dir).as_posix(),
            manifest=manifest,
            sha256=checksum,
        )

    with _recheck(out_dir, item, state).open("a+b") as receipt:
        _lock_receipt(receipt)
        with _recheck(out_dir, item, state).open("rb") as current:
            _require(os.path.sameopenfile(current.fileno(), receipt.fileno()))
        base = f"production/{item}/packages/{key}"
        final = scoped(out_dir, item, base + ".zip")
        part = scoped(out_dir, item, base + ".part")
        temp = scoped(out_dir, item, base + ".writing")
        owner = f"{request}:".encode()
        saved = receipt.read(130)
        if saved.startswith(owner):
            temp.unlink(missing_ok=True)
        else:
            _require(
                owner.startswith(saved)
                and not any(p.exists() for p in (temp, part, final)),
                "stale_source",
                "The export belongs to a different request.",
            )
        inputs = _inputs(args, out_dir)
        # A completed write may have lost either the worker's reply or the
        # host's acknowledgement after promotion. Never trust a filename alone.
        for target in (final, part):
            if not _recheck(out_dir, item, target).exists():
                continue
            checksum = digest(target)
            if saved == owner + checksum.encode():
                with zipfile.ZipFile(target) as archive:
                    _require(
                        archive.getinfo("manifest.json").file_size <= 4 * 1024 * 1024
                    )
                    manifest = json.loads(archive.read("manifest.json"))
                    _require(
                        manifest["projectId"] == out_dir.name
                        and manifest["itemId"] == item
                    )
                    _safe_tree(manifest)
                if target == final:
                    _recheck(out_dir, item, part).unlink(missing_ok=True)
                return result(target, manifest, checksum)
            _require(
                target == part,
                "stale_source",
                "The private package changed. Check the existing file.",
            )
            _recheck(out_dir, item, part).unlink()

        target = part if args.get("stage") else final
        # Persist ownership before creating scratch bytes. A process exit at
        # any later point leaves enough information for a scoped retry.
        if len(saved) < len(owner):
            receipt.write(owner[len(saved) :])
            receipt.flush()
            os.fsync(receipt.fileno())
        try:
            manifest = _write_package(args, out_dir, temp, *inputs)
            checksum = digest(_recheck(out_dir, item, temp))
            receipt.truncate(len(owner))
            receipt.write(checksum.encode())
            receipt.flush()
            os.fsync(receipt.fileno())
            _recheck(out_dir, item, temp)
            _require(not _recheck(out_dir, item, target).exists(), "stale_source")
            temp.replace(target)
            return result(target, manifest, checksum)
        finally:
            _recheck(out_dir, item, temp).unlink(missing_ok=True)


def _write_package(args, out_dir, temp, names, selected, verified):
    total = sum(file.stat().st_size for file, _ in selected.values())
    _require(
        shutil.disk_usage(temp.parent).free > total + 1024 * 1024,
        "disk_space",
        "Free space for the package.",
    )
    manifest = dict(
        schema="creator-private",
        schemaVersion=1,
        projectId=args["projectId"],
        itemId=args["itemId"],
        variants=[],
        files=[],
    )
    with _recheck(out_dir, args["itemId"], temp).open("xb") as stream:
        with zipfile.ZipFile(stream, "w", allowZip64=True) as archive:
            for key, (file, role) in selected.items():
                _recheck(out_dir, args["itemId"], file)
                if role in ("layout", "timeline"):
                    raw = file.read_bytes()
                    _require(hashlib.sha256(raw).hexdigest() == key[1], "stale_source")
                    record = json.loads(raw)
                    data = _json(_portable_edit(record, role, args, names))
                    _add(archive, manifest, names[key], data)
                else:
                    # ZipInfo avoids carrying original names, timestamps or permissions.
                    with file.open("rb") as src, archive.open(
                        zipfile.ZipInfo(names[key]), "w", force_zip64=True
                    ) as dest:
                        checksum = hashlib.sha256()
                        for block in iter(lambda: src.read(1024 * 1024), b""):
                            checksum.update(block)
                            dest.write(block)
                    _require(
                        checksum.hexdigest() == key[1],
                        "stale_source",
                        "A selected file changed.",
                    )
                    manifest["files"].append(
                        _manifest_entry(
                            names[key], key[1], archive.getinfo(names[key]).file_size
                        )
                    )
            for i, row in enumerate(args["variants"], 1):
                variant = _variant(row)
                variant["assets"] = []
                for asset in row.get("assets", []):
                    record = _pick(
                        asset, "role id altText rightsStatus attribution license"
                    )
                    record["credits"] = [
                        _pick(dep, "rightsStatus attribution license")
                        for dep in dependencies(asset)
                    ]
                    record["path"] = names[(asset["path"], asset["sha256"])]
                    variant["assets"].append(record)
                for field in ("cover", "thumbnail", "captions"):
                    matching = [a for a in variant["assets"] if a["role"] == field]
                    if len(matching) == 1:
                        variant[field] = matching[0]["path"]
                    if len(matching) > 1 and field != "captions" and not row.get(field):
                        _require(
                            False, "missing_input", "Select one cover before export."
                        )
                    if row.get(field):
                        candidate = next(
                            (
                                a
                                for a in row["assets"]
                                if a["path"] == row[field] and a["role"] == field
                            ),
                            None,
                        )
                        _require(candidate is not None)
                        variant[field] = names[(candidate["path"], candidate["sha256"])]
                variant["copyPath"] = f"copy/{i:04}.md"
                _safe_tree(variant)
                _add(archive, manifest, variant["copyPath"], _written(variant))
                manifest["variants"].append(variant)
            _add(
                archive,
                manifest,
                "RELINK.txt",
                "Open manifest.json for ordered variants, selected media and SHA-256 checksums.\n"
                "Paths are relative to this folder. In a timeline or layout, relink/source-NNN "
                "marks an original omitted from the package. Match its SHA-256 before relinking. "
                "Confirm current permission before editing. Private review only.\n",
            )
            summary = _json(manifest)
            _require(
                len(summary) <= 4 * 1024 * 1024 and len(manifest["files"]) < 10000,
                "missing_input",
                "Split these versions into smaller packages.",
            )
            archive.writestr("manifest.json", summary)
        for (path, checksum), file in verified.items():
            _require(
                scoped(out_dir, args["itemId"], path) == file
                and digest(file) == checksum,
                "stale_source",
                "A selected file changed during export.",
            )
        stream.flush()
        os.fsync(stream.fileno())
        return manifest


def package_open(args, out_dir):
    folder = _folder(args, out_dir)
    file = scoped(out_dir, args["itemId"], args["path"])
    _require(file.is_file() and file.suffix.lower() == ".zip")
    with zipfile.ZipFile(file) as archive, tempfile.TemporaryDirectory(
        dir=folder
    ) as scratch:
        entries = archive.infolist()
        _require(
            len(entries) <= 10000
            and len({e.filename.lower() for e in entries}) == len(entries)
        )
        _require(archive.getinfo("manifest.json").file_size <= 4 * 1024 * 1024)
        manifest = json.loads(archive.read("manifest.json"))
        _require(
            manifest["schema"] == "creator-private"
            and manifest["schemaVersion"] == 1
            and manifest["projectId"] == args["projectId"]
            and manifest["itemId"] == args["itemId"]
        )
        _safe_tree(manifest)
        expected = {f["path"]: f for f in manifest["files"]}
        _require(len(expected) == len(manifest["files"]) == len(entries) - 1)
        _require(
            sum(e.file_size for e in entries) + 1024 * 1024
            < shutil.disk_usage(folder).free,
            "disk_space",
            "Free space to reopen this package.",
        )
        _require(manifest["variants"])
        referenced = {"RELINK.txt"}
        for index, variant in enumerate(manifest["variants"], 1):
            _variant(variant)
            _require(variant["copyPath"] == f"copy/{index:04}.md")
            referenced.add(variant["copyPath"])
            for asset in variant["assets"]:
                path = asset["path"]
                _require(
                    path.startswith("media/")
                    and Path(path).suffix in _ROLES.get(asset["role"], ())
                )
                referenced.add(path)
                _rights(asset)
                for credit in asset.get("credits", []):
                    _rights(credit)
            for field in ("cover", "thumbnail", "captions"):
                if field in variant:
                    _require(
                        any(
                            a["path"] == variant[field] and a["role"] == field
                            for a in variant["assets"]
                        )
                    )
        _require(referenced == set(expected))
        directory = Path(scratch) / "files"
        for entry in entries:
            name = entry.filename
            _require(
                re.fullmatch(
                    r"manifest\.json|RELINK\.txt|copy/\d{4}\.md|media/\d{4}-[a-z]+\.[a-z0-9]+",
                    name,
                )
                and entry.compress_type == zipfile.ZIP_STORED
                and not stat.S_ISLNK(entry.external_attr >> 16)
            )
            if name.startswith("media/"):
                role = name.split("-")[1].split(".")[0]
                _require(Path(name).suffix in _ROLES.get(role, ()))
            dest = directory / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(entry) as src, dest.open("xb") as output:
                shutil.copyfileobj(src, output, 1024 * 1024)
            if name != "manifest.json":
                _require(
                    name in expected
                    and expected[name]["bytes"] == entry.file_size
                    and expected[name]["sha256"] == digest(dest),
                    "stale_source",
                    "Package verification failed.",
                )
            if name.startswith("media/"):
                _check_media(dest, role, reopened=True)
            if dest.suffix == ".json" and name != "manifest.json":
                edit = json.loads(dest.read_text("utf-8"))
                _safe_tree(edit)
                _require(
                    edit["projectId"] == args["projectId"]
                    and edit["itemId"] == args["itemId"]
                )
                sources = edit.get("assets", []) + [
                    p["image"] for p in edit.get("pages", []) if "image" in p
                ]
                for asset in sources:
                    _rights(asset)
                    path = asset["path"]
                    _require(
                        re.fullmatch(r"relink/source-\d+", path)
                        or path in expected
                        and expected[path]["sha256"] == asset["sha256"]
                    )
        for variant in manifest["variants"]:
            _require(
                (directory / variant["copyPath"]).read_bytes()
                == _written(variant).encode()
            )
        target = folder / ("opened-" + os.urandom(8).hex())
        _recheck(out_dir, args["itemId"], directory)
        _recheck(out_dir, args["itemId"], target)
        directory.rename(target)
        return dict(
            ok=True, path=target.relative_to(out_dir).as_posix(), manifest=manifest
        )
