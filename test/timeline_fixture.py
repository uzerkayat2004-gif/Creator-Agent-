"""Reproducible synthetic media. Run python test/timeline_fixture.py [--long].

All generated pictures, tones and words are original and may be reused (CC0).
Optional eSpeak NG cues are synthetic test speech. No recordings are needed.
"""
import argparse
import array
import hashlib
import json
import math
import os
import subprocess
import sys
import wave
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "toolkit"))
import creator_toolkit as kit

LESSONS = [
    ("Follow the curve", 1, 2), ("Trace a knot", 2, 3),
    ("Round the corners", 3, 4), ("Make a ribbon", 2, 5),
    ("Find the crossings", 3, 5), ("Watch the edges", 4, 5),
    ("Connect the arcs", 5, 6), ("Draw a lattice", 4, 7),
    ("Mirror the folds", 3, 7), ("Follow the weave", 5, 7),
    ("Change direction", 5, 8), ("Count the peaks", 7, 8),
    ("Chase the loops", 4, 9), ("Fill the square", 7, 9),
    ("Finish the pattern", 9, 10),
]


@lru_cache(None)
def font(size):
    return kit._pick_font(size)


def frame(t, face=False, long=False):
    index = int(t // (60 if long else 10))
    elapsed = t % (60 if long else 10)
    title, a, b = LESSONS[index]
    accent = ["#ffb079", "#94ebcd", "#ada8ff"][index % 3]
    im = Image.new("RGB", (960, 540), "#112334")
    d = ImageDraw.Draw(im)
    if face:
        # A synthetic angle, with an obvious change of eyeline at the cut.
        x = 480 + int(30 * math.sin(t))
        d.ellipse((x-205, 65, x+205, 475), fill=accent)
        for eye in (x-75, x+75):
            eye += (index - 1) * 16
            d.ellipse((eye-14, 210, eye+14, 248), fill="#112334")
        d.arc((x-95, 250, x+95, 340+int(30*math.sin(5*t))), 15, 165,
              fill="#112334", width=12)
        return im
    d.rectangle((0, 0, 10, 540), fill=accent)
    d.text((57, 68), "PEN STUDY   /   %02d" % (index+1), font=font(20), fill=accent)
    d.text((54, 125), title, font=font(34), fill="#f4f2df")
    d.text((56, 190), f"X × {a}     Y × {b}", font=font(24), fill="#aac1ce")
    d.text((51, 268), "%02d:%02d" % (t//60, t%60), font=font(73), fill="#f4f2df")
    d.rounded_rectangle((452, 44, 904, 496), radius=28, fill="#20384a")
    for k in range(9):
        for j in range(9):
            d.point((478+k*50, 70+j*50), fill="#aac1ce")
    fraction = elapsed / (60 if long else 10)
    end = round(1800 * fraction)
    points = [(678 + 195*math.sin(i*math.tau*a/1800 + index*.12),
               270 + 195*math.cos(i*math.tau*b/1800 + .25)) for i in range(end+1)]
    d.line(points, fill=accent, width=4, joint="curve")
    x, y = points[-1]
    d.ellipse((x-9, y-9, x+9, y+9), fill="white")
    d.rectangle((56, 408, 56+348*fraction, 415), fill=accent)
    if any(abs(t-cue) < .01 for cue in (1, 3, 8, 29, 899)):
        d.rectangle((0, 0, 959, 539), fill="white")
    return im


def sound(path, seconds, offset, speech):
    rate = 44100
    with wave.open(str(path), "wb") as stream:
        stream.setparams((1, 2, rate, 0, "NONE", "NONE"))
        stream.writeframes(b"\0\0" * round(rate * offset))
        for minute in range(math.ceil(seconds/60)):
            count = min(60, seconds-60*minute) * rate
            pcm = array.array("h", [0]) * count
            if speech:
                raw = subprocess.check_output([speech, "--stdout", "-s", "146",
                                               LESSONS[minute][0] + ". Follow the white dot."])
                voice = subprocess.check_output([
                    kit.find_bin("ffmpeg"), "-v", "error", "-i", "-", "-ar", str(rate),
                    "-ac", "1", "-f", "s16le", "-"], input=raw)
                start = rate*4
                pcm[start:start+len(voice)//2] = array.array("h", voice)
            for cue in (1, 3, 8, 29, 899):
                start = (cue-60*minute)*rate
                if 0 <= start < count:
                    for i in range(rate//10):
                        pcm[start+i] = round(21000 * math.sin(i*math.tau*990/rate))
            stream.writeframes(pcm.tobytes())


def generate(root, long=False):
    root.mkdir(parents=True, exist_ok=True)
    os.environ.setdefault("CREATOR_AGENT_MEDIA_CACHE", str(root / "probe"))
    ff = kit.find_bin("ffmpeg")
    name = kit.video_encoder(ff)["name"]
    encoder = ["-c:v", name, *dict(kit._VIDEO_ENCODERS)[name], "-pix_fmt", "yuv420p"]
    duration = 900 if long else 30
    voice = kit.find_bin("espeak-ng")
    sound(root / "reference.wav", duration, 0, voice)
    files = ["reference.wav", "screen.mp4"]
    fps = 10 if long else 30
    for face in ([False] if long else [False, True]):
        args = [ff, "-y", "-v", "error", "-f", "rawvideo", "-s", "960x540",
                "-pix_fmt", "rgb24", "-r", str(fps), "-i", "-"]
        if not face:
            args.extend(["-i", str(root / "reference.wav"), "-c:a", "aac"])
        out = root / ("face.mp4" if face else "screen.mp4")
        with subprocess.Popen([*args, *encoder, str(out)], stdin=subprocess.PIPE) as child:
            for i in range(duration * fps):
                child.stdin.write(frame(i/fps, face, long).tobytes())
            child.stdin.close()
            if child.wait():
                raise RuntimeError("Fixture encode failed")
    if not long:
        sound(root / "mic.wav", duration, .375, voice)
        options = subprocess.check_output([ff, "-h", "full"], stderr=subprocess.DEVNULL)
        rotation = ["-display_rotation:v:0", "90"] if b"-display_rotation" in options else []
        metadata = [] if rotation else ["-metadata:s:v:0", "rotate=90"]
        subprocess.run([ff, "-v", "error", "-y", *rotation, "-i", str(root / "face.mp4"),
                        "-c", "copy", *metadata,
                        str(root / "rotated.mp4")], check=True)
        mode = "-fps_mode" if b"-fps_mode" in options else "-vsync"
        subprocess.run([ff, "-v", "error", "-y", "-i", str(root / "screen.mp4"),
                        "-vf", r"select=lt(t\,10)+not(mod(n\,3))", mode, "vfr",
                        *encoder, str(root / "vfr.mp4")], check=True)
        files.extend(["mic.wav", "face.mp4", "rotated.mp4", "vfr.mp4"])
    record = {
        "fps": fps, "seconds": duration, "rightsStatus": "creatorOwned",
        "syntheticSpeech": bool(voice), "speechStartsSec": list(range(4, duration, 60)) if voice else [],
        "micOffsetSec": None if long else .375,
        "shotBoundariesSec": list(range(60, 900, 60)) if long else [10, 20],
        "flashBeepSec": [1, 3, 8, 29] + ([899] if long else []),
        "sha256": {file: hashlib.sha256((root/file).read_bytes()).hexdigest() for file in files},
    }
    (root/"markers.json").write_text(json.dumps(record, indent=2), encoding="utf8")
    if long:
        write_study(root, record)
    return record


def write_study(root, record):
    """Create the exact 15-minute technical trial and the chapter-eight revision."""
    item = root/"production/study"
    item.mkdir(parents=True, exist_ok=True)
    tracks = [("main", "video", "screen"), ("art", "video", "graphics"),
              ("voice", "audio", "voice"), ("cc", "captions", "captions")]
    assets = [("screen", "video", "screen.mp4"), ("sound", "audio", "reference.wav")]
    doc = dict(
        schema="creator-timeline", schemaVersion=1, projectId=root.name, itemId="study",
        rate="30/1", sampleRate=48000, canvas=dict(width=1920, height=1080),
        tracks=[dict(id=k, kind=kind, role=role, order=i) for i, (k, kind, role) in enumerate(tracks)],
        assets=[dict(id=k, kind=kind, path=path, sha256=record["sha256"][path],
                     rightsStatus="creatorOwned") for k, kind, path in assets],
        clips=[], chapters=[], captions=[],
        variants={"vertical": dict(canvas=dict(width=1080, height=1920)),
                  "square": dict(canvas=dict(width=1080, height=1080))},
        intents=[dict(kind="silence", start=300, end=26970,
                      why="quiet drawing time between instructions")])
    for i, (title, _, _) in enumerate(LESSONS):
        start = i*1800
        doc["chapters"].append(dict(id=f"ch{i+1}", start=start, end=start+1800, title=title))
        doc["clips"].append(dict(id=f"s{i}", trackId="main", start=start, end=start+1800,
                                 assetId="screen", sourceIn=f"{i*60}/1"))
        if record["syntheticSpeech"]:
            doc["captions"].append(dict(id=f"c{i}", trackId="cc", start=start+120, end=start+216,
                                        text=title+". Follow the white dot."))
        if i in (2, 5, 7, 10, 13):
            doc["clips"].append(dict(id=f"title{i}", trackId="art", start=start+900, end=start+1000,
                                     generator=dict(type="label", props=dict(text="Halfway", top=.83))))
    doc["clips"].append(dict(trackId="voice", id="v", start=0, end=27000, assetId="sound"))
    doc["clips"].append(dict(trackId="art", id="insert", start=420, end=435,
                             generator=dict(type="color", props=dict(color="#ffab79"))))
    for version in (1, 2):
        doc["version"] = version
        if version == 2:
            label = next(c for c in doc["clips"] if c["id"] == "title7")
            label["generator"]["props"]["text"] = "Take a breath"
        (item/f"timeline_v{version}.json").write_text(json.dumps(doc, indent=2), encoding="utf8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--long", action="store_true")
    args = parser.parse_args()
    print(generate(ROOT/"build"/("long" if args.long else "fixture"), args.long))
