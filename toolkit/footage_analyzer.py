"""Read-only technical observations from local, self-contained media."""

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import threading
import time


INPUT_OPTIONS = [
    "-protocol_whitelist", "file",
    "-format_whitelist",
    "mov,matroska,webm,avi,mp3,wav,flac,ogg,aac,mpegts,aiff",
]
NUMBER = r"[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?"
SRT_TIME = r"(\d{2,}):(\d{2}):(\d{2})[,.](\d{3})"
SRT_RANGE = re.compile(rf"^{SRT_TIME}\s*-->\s*{SRT_TIME}(?:\s+.*)?$")


class AnalysisError(Exception):
    pass


def local_file(path):
    file = Path(path).resolve(strict=True)
    if not file.is_file():
        raise AnalysisError("Input must be a regular local file.")
    return file


def content_hash(file, stop):
    digest = hashlib.sha256()
    with file.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            if stop.is_set():
                raise AnalysisError("Analysis stopped.")
            digest.update(block)
    return digest.hexdigest()


def measure(command, label, stop):
    if stop.is_set():
        raise AnalysisError("Analysis stopped.")
    with subprocess.Popen(
        command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE, encoding="utf-8", errors="replace",
    ) as process:
        deadline = time.monotonic() + 300
        while True:
            try:
                stdout, stderr = process.communicate(timeout=0.2)
                break
            except subprocess.TimeoutExpired:
                if stop.is_set() or time.monotonic() >= deadline:
                    process.kill()
                    process.communicate()
                    raise AnalysisError(
                        "Analysis stopped." if stop.is_set() else f"{label} timed out."
                    )
        if process.returncode:
            raise AnalysisError(f"{label} could not read or measure this media.")
        return stdout, stderr


def number(value):
    try:
        result = float(value)
        return result if math.isfinite(result) else None
    except (ValueError, TypeError):
        return None


def issue(kind, start, end, detail):
    return {
        "kind": kind, "startSec": round(start, 6), "endSec": round(end, 6),
        "detail": detail,
    }


def bounded_issue(kind, start, end, duration, detail):
    start, end = max(0.0, start), min(duration, end)
    return issue(kind, start, end, detail) if start < end else None


def parse_audio(log, duration, sample_rate):
    issues = []
    silence = None
    for event in re.finditer(rf"silence_(start|end):\s*({NUMBER})", log):
        timestamp = float(event[2])
        if event[1] == "start":
            silence = timestamp
        elif silence is not None:
            issues.append(bounded_issue("silence", silence, timestamp, duration, "Below −35 dB for at least 0.5 s."))
            silence = None
    if silence is not None:
        issues.append(bounded_issue("silence", silence, duration, duration, "Below −35 dB for at least 0.5 s."))

    loud_start, loud_end = None, None
    window = max(1, sample_rate // 10) / sample_rate
    frames = re.split(rf"frame:\s*\d+\s+pts:\s*-?\d+\s+pts_time:({NUMBER})", log)
    for index in range(1, len(frames), 2):
        timestamp = float(frames[index])
        peak_or_rms = re.findall(
            r"lavfi\.astats\.(?:\d+|Overall)\.(Peak|RMS)_level=([^\s]+)",
            frames[index + 1],
        )
        loud = any(
            level >= -1.0 if kind == "Peak" else level > -6.0
            for kind, value in peak_or_rms if (level := number(value)) is not None
        )
        if loud:
            if loud_start is not None and timestamp > loud_end + 1e-5:
                issues.append(bounded_issue("overLoud", loud_start, loud_end, duration, "Peak ≥ −1 dBFS or RMS > −6 dBFS (100 ms windows)."))
                loud_start = None
            if loud_start is None:
                loud_start = timestamp
            loud_end = timestamp + window
        elif loud_start is not None:
            issues.append(bounded_issue("overLoud", loud_start, loud_end, duration, "Peak ≥ −1 dBFS or RMS > −6 dBFS (100 ms windows)."))
            loud_start = None
    if loud_start is not None:
        issues.append(bounded_issue("overLoud", loud_start, loud_end, duration, "Peak ≥ −1 dBFS or RMS > −6 dBFS (100 ms windows)."))
    volumes = {}
    for name in ("max", "mean"):
        match = re.search(rf"{name}_volume:\s*({NUMBER}) dB", log)
        volumes[f"{name}VolumeDb"] = float(match[1]) if match else None
    return [entry for entry in issues if entry is not None], volumes


def parse_video(log, duration):
    issues, scenes, samples = [], [], []
    for match in re.finditer(rf"black_start:({NUMBER})\s+black_end:({NUMBER})", log):
        entry = bounded_issue("blackFrames", float(match[1]), float(match[2]), duration, "Near-black frames for at least 0.3 s.")
        if entry:
            issues.append(entry)
    timestamps = re.finditer(
        rf"\bframe:\s*\d+\s+pts:\s*-?\d+\s+pts_time:({NUMBER})[^\n]*\n"
        rf"\[Parsed_metadata_[^\n]+\] lavfi\.scene_score=({NUMBER})",
        log,
    )
    for match in timestamps:
        timestamp, score = float(match[1]), float(match[2])
        if not 0 <= timestamp < duration:
            continue
        if score > 0.3:
            scenes.append({"timestampSec": timestamp, "score": score})
        samples.append({"timestampSec": timestamp, "sceneScore": score})
    return issues, scenes, samples


def caption_time(parts):
    hours, minutes, seconds, millis = map(int, parts)
    if minutes >= 60 or seconds >= 60:
        raise ValueError("Invalid minute or second.")
    return hours * 3600 + minutes * 60 + seconds + millis / 1000


def read_captions(file, duration):
    if file.suffix.lower() != ".srt":
        raise AnalysisError("The supplied transcript must be an SRT file.")
    with file.open(encoding="utf-8-sig") as stream:
        text = stream.read(2 * 1024 * 1024 + 1)
    if len(text) > 2 * 1024 * 1024:
        raise AnalysisError("The supplied SRT exceeds the 2 MiB text limit.")
    cues, issues = [], []
    for index, block in enumerate(re.split(r"\n[\t ]*\n+", text.strip()), start=1):
        if not block:
            continue
        lines = block.splitlines()
        if lines[0].strip().isdigit():
            lines = lines[1:]
        match = SRT_RANGE.fullmatch(lines[0].strip()) if lines else None
        try:
            if match is None:
                raise ValueError("Missing cue timing.")
            start, end = caption_time(match.groups()[:4]), caption_time(match.groups()[4:])
        except ValueError:
            issues.append(issue("captionConflict", 0, 0, f"Cue {index} has invalid timing."))
            continue
        cue_text = "\n".join(lines[1:]).strip()
        if not cue_text:
            issues.append(issue("captionConflict", start, end, f"Cue {index} is empty."))
        if start >= end or end > duration:
            issues.append(issue("captionConflict", start, end, f"Cue {index} has reversed or out-of-bounds timing."))
        cues.append({"cue": index, "startSec": start, "endSec": end, "text": cue_text})
    prior = None
    for cue in sorted(cues, key=lambda cue: cue["startSec"]):
        if cue["endSec"] <= cue["startSec"]:
            continue
        if prior and cue["startSec"] < prior["endSec"]:
            issues.append(issue(
                "captionConflict", cue["startSec"], min(cue["endSec"], prior["endSec"]),
                f"Cues {prior['cue']} and {cue['cue']} overlap.",
            ))
        if not prior or cue["endSec"] > prior["endSec"]:
            prior = cue
    return cues, issues


def resolve_media_tools(ffmpeg=None, ffprobe=None):
    ffmpeg = ffmpeg or os.environ.get("CREATOR_AGENT_FFMPEG") or "ffmpeg"
    ffmpeg = shutil.which(ffmpeg) or ffmpeg
    ffprobe = ffprobe or os.environ.get("CREATOR_AGENT_FFPROBE")
    if not ffprobe:
        ffprobe = shutil.which("ffprobe")
        if not ffprobe and Path(ffmpeg).is_file():
            binary = Path(ffmpeg).absolute()
            suffix = ".exe" if os.name == "nt" or binary.suffix.lower() == ".exe" else ""
            sibling = binary.with_name(f"ffprobe{suffix}")
            if sibling.is_file():
                ffprobe = str(sibling)
            elif suffix == ".exe" and tuple(part.lower() for part in binary.parent.parts[-2:]) == ("chocolatey", "bin"):
                packaged = binary.parent.parent / "lib" / "ffmpeg" / "tools" / "ffmpeg" / "bin" / "ffprobe.exe"
                if packaged.is_file():
                    ffprobe = str(packaged)
    return ffmpeg, ffprobe or "ffprobe"


def analyze_asset(path, transcript_path=None, *, ffmpeg=None, ffprobe=None, stop=None):
    stop = stop if stop is not None else threading.Event()
    ffmpeg, ffprobe = resolve_media_tools(ffmpeg, ffprobe)
    file = local_file(path)
    digest = content_hash(file, stop)
    stdout, _ = measure(
        [ffprobe, "-v", "error", *INPUT_OPTIONS, "-show_format", "-show_streams", "-of", "json", str(file)],
        "FFprobe", stop,
    )
    probe = json.loads(stdout)
    streams = probe.get("streams", [])
    video = next((s for s in streams if s["codec_type"] == "video" and not s.get("disposition", {}).get("attached_pic")), {})
    audio = next((s for s in streams if s["codec_type"] == "audio"), {})
    if not video and not audio:
        raise AnalysisError("No analyzable video or audio stream was found.")
    duration = number(probe.get("format", {}).get("duration"))
    if duration is None or duration <= 0:
        raise AnalysisError("The input has no finite positive duration.")
    start_time = number(probe.get("format", {}).get("start_time")) or 0.0
    # FFmpeg normalizes decoded timestamps relative to the container's start.
    video_start = number(video.get("start_time"))
    audio_start = number(audio.get("start_time"))
    width, height = video.get("width"), video.get("height")
    rotation = next((int(s["rotation"]) for s in video.get("side_data_list", []) if "rotation" in s), 0)
    orientation = None
    if width and height:
        w, h = (height, width) if rotation % 180 == 90 else (width, height)
        orientation = "landscape" if w > h else "portrait" if h > w else "square"
    prefix = [ffmpeg, "-hide_banner", "-nostdin", "-nostats", "-filter_threads", "1", *INPUT_OPTIONS, "-threads", "2", "-i", str(file)]
    issues, scenes, samples = [], [], []
    volumes = {"maxVolumeDb": None, "meanVolumeDb": None}
    sample_rate = int(audio.get("sample_rate") or 0)
    if audio:
        if sample_rate <= 0:
            raise AnalysisError("The audio stream has no valid sample rate.")
        audio_filter = (
            "silencedetect=noise=-35dB:d=0.5,volumedetect,"
            f"asetnsamples=n={max(1, sample_rate // 10)}:pad=0,"
            "astats=metadata=1:reset=1:"
            "measure_perchannel=Peak_level+RMS_level:measure_overall=none,"
            "ametadata=mode=print"
        )
        _, log = measure(
            [*prefix, "-map", f"0:{audio['index']}", "-vn", "-af", audio_filter, "-f", "null", "-"],
            "FFmpeg audio analysis", stop,
        )
        audio_issues, volumes = parse_audio(log, duration, sample_rate)
        issues.extend(audio_issues)
    if video:
        _, log = measure(
            [*prefix, "-map", f"0:{video['index']}", "-an", "-vf",
             "blackdetect=d=0.3:pix_th=0.10,scale=w='min(320,iw)':h=-2,"
             "select='gt(scene,0.3)+isnan(prev_selected_t)+gte(t-prev_selected_t,1)',"
             "metadata=mode=print:key=lavfi.scene_score",
             "-f", "null", "-"],
            "FFmpeg video analysis", stop,
        )
        video_issues, scenes, samples = parse_video(log, duration)
        issues.extend(video_issues)
    transcript_hash, cues = None, []
    if transcript_path is not None:
        transcript = local_file(transcript_path)
        transcript_hash = content_hash(transcript, stop)
        cues, caption_issues = read_captions(transcript, duration)
        issues.extend(caption_issues)

    uncertain = [{"kind": "vision", "detail": "Frame and scene metrics do not establish subjects, actions or expressions."}]
    if not any(cue["text"] for cue in cues):
        uncertain.append({"kind": "transcription", "detail": "No readable transcript was supplied; words and speakers are unknown."})
    else:
        uncertain.append({"kind": "captionAccuracy", "detail": "Supplied caption text was not verified against speech."})
    if audio and video:
        detail = "Technical timestamps do not verify that picture and sound are synchronized."
        if video_start is not None and audio_start is not None and abs(video_start - audio_start) > 0.05:
            detail = f"Audio and video stream starts differ by {abs(video_start - audio_start):.3f}s; verify alignment."
        uncertain.append({"kind": "sync", "detail": detail})

    return {
        "contentHash": digest, "transcriptHash": transcript_hash, "durationSec": duration,
        "width": width, "height": height, "orientation": orientation, "rotationDegrees": rotation,
        "fps": video.get("r_frame_rate"), "averageFps": video.get("avg_frame_rate"),
        "streamTimebase": video.get("time_base"), "videoCodec": video.get("codec_name"),
        "audioCodec": audio.get("codec_name"), "sampleRate": sample_rate or None,
        "channels": audio.get("channels"), "hasAudio": bool(audio),
        "videoStreamCount": sum(s["codec_type"] == "video" and not s.get("disposition", {}).get("attached_pic") for s in streams),
        "audioStreamCount": sum(s["codec_type"] == "audio" for s in streams),
        "videoStartSec": video_start - start_time if video_start is not None else None,
        "audioStartSec": audio_start - start_time if audio_start is not None else None,
        **volumes, "technicalIssues": sorted(issues, key=lambda entry: entry["startSec"]),
        "sceneChanges": scenes, "frameSamples": samples, "captionCues": cues,
        "transcriptionAvailable": any(cue["text"] for cue in cues), "visionAvailable": False,
        "uncertainObservations": uncertain,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json-file", type=Path)
    parser.add_argument("--ffmpeg")
    parser.add_argument("--ffprobe")
    parser.add_argument("--stop-on-eof", action="store_true")
    args = parser.parse_args()
    stop = threading.Event()
    try:
        if args.json_file:
            with args.json_file.open(encoding="utf-8-sig") as source:
                request = json.load(source)
        elif args.stop_on_eof:
            request = json.loads(sys.stdin.readline())

            def watch_input():
                # An unbuffered descriptor read avoids holding Python's stdin lock at exit.
                try:
                    os.read(sys.stdin.fileno(), 1)
                finally:
                    stop.set()

            threading.Thread(target=watch_input, daemon=True).start()
        else:
            request = json.load(sys.stdin)
        if not isinstance(request, dict) or not isinstance(request.get("path"), str):
            raise AnalysisError("Expected a JSON object with a local path.")
        if request.get("transcriptPath") is not None and not isinstance(request["transcriptPath"], str):
            raise AnalysisError("transcriptPath must be a local SRT path.")
        result = analyze_asset(
            request["path"], request.get("transcriptPath"), ffmpeg=args.ffmpeg,
            ffprobe=args.ffprobe, stop=stop,
        )
        print(json.dumps({"ok": True, **result}, allow_nan=False))
        return 0
    except AnalysisError as error:
        message = str(error)
    except FileNotFoundError:
        message = "A local input, FFmpeg or FFprobe was not found."
    except (OSError, RuntimeError, ValueError, TypeError):
        message = "The local media or transcript could not be read."
    print(json.dumps({"ok": False, "error": message}))
    return 1


if __name__ == "__main__":
    sys.exit(main())
