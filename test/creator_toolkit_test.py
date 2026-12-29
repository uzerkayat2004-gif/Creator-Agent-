import json
import os
import re
import base64
import subprocess
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from unittest.mock import patch
from urllib.error import HTTPError
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "toolkit"))
import creator_toolkit as kit
from footage_analyzer import resolve_media_tools


def captions(shots):
    page, total = kit._build_hyperframes_html("Bridge", shots)
    found = re.search(r"\[\{\"index\".*?\}\]", page, re.S)
    return json.loads(found[0]), total


class FootageMediaTools(unittest.TestCase):
    def test_bundled_piper_resolves_without_path(self):
        with tempfile.TemporaryDirectory() as tmp:
            piper = Path(tmp) / "piper" / "piper" / "piper.exe"
            piper.parent.mkdir(parents=True)
            piper.touch()
            with patch.dict(os.environ, {
                "CREATOR_AGENT_ENGINES": str(Path(tmp) / "engines"),
                "PATH": "",
            }, clear=True):
                self.assertEqual(kit.find_bin("piper"), str(piper))

    def test_probe_resolves_beside_ffmpeg_without_path(self):
        for suffix in ((".exe",) if os.name == "nt" else ("", ".exe")):
            with self.subTest(suffix=suffix), tempfile.TemporaryDirectory() as tmp:
                ffmpeg = Path(tmp) / f"ffmpeg{suffix}"
                ffprobe = Path(tmp) / f"ffprobe{suffix}"
                ffmpeg.touch()
                with patch.dict(os.environ, {
                    "CREATOR_AGENT_FFMPEG": str(ffmpeg),
                    "PATH": str(Path(tmp) / "missing"),
                }, clear=True):
                    self.assertEqual(resolve_media_tools(), (str(ffmpeg), "ffprobe"))
                    ffprobe.touch()
                    self.assertEqual(resolve_media_tools(), (str(ffmpeg), str(ffprobe)))
                    self.assertEqual(
                        resolve_media_tools(str(ffmpeg), "custom-probe"),
                        (str(ffmpeg), "custom-probe"),
                    )


    def test_probe_resolves_from_chocolatey_package_for_path_shim(self):
        with tempfile.TemporaryDirectory() as tmp:
            chocolatey = Path(tmp) / "Chocolatey"
            shim = chocolatey / "bin" / "ffmpeg.exe"
            probe = chocolatey / "lib" / "ffmpeg" / "tools" / "ffmpeg" / "bin" / "ffprobe.exe"
            shim.parent.mkdir(parents=True)
            probe.parent.mkdir(parents=True)
            shim.touch()
            with patch.dict(os.environ, {"PATH": str(shim.parent)}, clear=True):
                with patch("footage_analyzer.shutil.which", side_effect={"ffmpeg": str(shim), "ffprobe": None}.get):
                    self.assertEqual(resolve_media_tools(), (str(shim), "ffprobe"))
                    probe.touch()
                    self.assertEqual(resolve_media_tools(), (str(shim), str(probe)))
                    nearby = shim.with_name("ffprobe.exe")
                    nearby.touch()
                    self.assertEqual(resolve_media_tools(), (str(shim), str(nearby)))


class Revision(unittest.TestCase):
    def test_fractional_cuts_and_canvas_survive_html_composition(self):
        shots = [{"durationSec": seconds, "caption": str(i)}
                 for i, seconds in enumerate([1/30, 60-1/30] + 14*[60])]
        scenes, total = captions(shots)
        self.assertEqual(total, 900)
        self.assertEqual([round(s["end"] * 30) for s in scenes],
                         [1] + list(range(1800, 27001, 1800)))
        for w, h in ((1080, 1920), (1920, 1080), (1080, 1080), (1080, 1350)):
            doc, _ = kit._build_hyperframes_html("Trial", shots, width=w, height=h)
            self.assertIn(f"width: {w}px; height: {h}px", doc)
        for bad in (0, -1, 1/31, float("nan"), 3601):
            with self.assertRaises(ValueError):
                captions([{"durationSec": bad}])
        with self.assertRaises(ValueError):
            captions([{"durationSec": 1801}, {"durationSec": 1800}])

    @unittest.skipUnless(kit._find_chromium_exe() and kit.has_py_mod("playwright")
                         and kit.find_bin("ffprobe") and kit.find_bin("ffmpeg"), "Needs local renderer")
    def test_long_composition_encodes_all_frames_without_capturing_static_holds(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = kit.render_hyperframes({
                "width": 1080, "height": 1080, "fps": 30,
                "shots": [
                    *({"caption": marker, "durationSec": 1/30}
                      for marker in ["North bank", "I"] * 3),
                    {"caption": "The crossing", "durationSec": 60 - 5/30},
                    {"caption": "Last marker", "durationSec": 0.5},
                ],
            }, Path(tmp))
            self.assertTrue(result["ok"], result)
            self.assertLess(result["framesRendered"], 100)
            stream = json.loads(subprocess.check_output([
                kit.find_bin("ffprobe"), "-v", "error", "-of", "json", "-show_entries",
                "stream=width,height,nb_frames", result["path"]
            ]))["streams"][0]
            self.assertEqual((stream["width"], stream["height"]), (1080, 1080))
            self.assertEqual(int(stream["nb_frames"]), 1816)
            # A 25 Hz concat clock can silently skip a one-frame insert even
            # when the padded output still has exactly 1816 frames.
            pixels = subprocess.check_output([
                kit.find_bin("ffmpeg"), "-v", "error", "-i", result["path"],
                "-frames:v", "6", "-vf", "scale=64:64", "-pix_fmt", "gray",
                "-f", "rawvideo", "-",
            ])
            self.assertEqual(len(pixels), 6 * 4096)
            bright = [sum(p > 150 for p in pixels[i:i+4096]) for i in range(0, len(pixels), 4096)]
            self.assertGreater(min(bright[::2]), max(bright[1::2]))

    def test_pause_holds_graphic_without_extending_speech_or_exposing_directions(self):
        hold = {"durationSec": 1.5, "visual": "Hold on the curve of the arch",
                "caption": "", "narration": ""}
        shots = [
            {"durationSec": 9, "caption": "Round arches", "narration": "Bridges carry weight"},
            hold,
            {**hold, "intentionalPause": True},
            {**hold, "intentionalPause": True, "caption": "Closer look"},
            {**hold, "intentionalPause": True, "diagram": {"type": "steps", "labels": ["Stone", "Pressure"]}},
            {**hold, "durationSec": 1, "visual": "River bank", "intentionalPause": False},
        ]
        doc, total = kit._build_hyperframes_html("Bridge", shots)
        self.assertEqual(total, 16)
        self.assertNotIn(hold["visual"], doc)
        self.assertIn("Pressure", doc)
        scenes = json.loads(re.search(r"const SCENES = (.*?), CUES =", doc)[1])
        cues = json.loads(re.search(r"CUES = (.*?), TOTAL =", doc)[1])
        self.assertEqual([(s["start"], s["end"]) for s in scenes],
                         [(0, 9), (9, 10.5), (10.5, 12), (12, 13.5), (13.5, 15), (15, 16)])
        self.assertEqual(scenes[0]["holdUntil"], 12)
        self.assertEqual(cues[0]["end"], 9)
        self.assertEqual(scenes[3]["caption"], "Closer look")
        self.assertEqual(scenes[5]["caption"], "River bank")
        opening, length = kit._build_hyperframes_html("Bridge", [hold, shots[0]])
        self.assertNotIn(hold["visual"], opening)
        self.assertEqual(length, 10.5)

    def test_shortening_the_opening_moves_every_later_caption(self):
        """VID-04"""
        shots = [
            {"durationSec": 6, "caption": "The map"},
            {"durationSec": 4, "caption": "The bridge"},
            {"durationSec": 5, "caption": "The wind"},
        ]
        before, long = captions(shots)
        after, short = captions([{**shots[0], "durationSec": 4}, *shots[1:]])
        self.assertEqual(long - short, 2)
        self.assertEqual([c["start"] for c in before], [0, 6, 10])
        self.assertEqual([c["start"] for c in after], [0, 4, 8])
        self.assertEqual([c["caption"] for c in after], [c["caption"] for c in before])

    def test_a_finished_video_has_no_working_aids(self):
        shots = [
            {"durationSec": 5, "caption": "Three arches", "narration": "Three arches", "diagram": {"type": "steps", "labels": ["Cut", "Place", "Lock"]}},
            {"durationSec": 5, "caption": "Dry feet", "narration": "They kept the river out."},
            {"durationSec": 5, "caption": "Still open", "narration": "People cross it today."},
        ]
        page, _ = kit._build_hyperframes_html("Bridge", shots)
        self.assertNotRegex(page, r"(?i)scene\s*\d|progress|timer|\d+(\.\d+)?s\s*/\s*\d")
        self.assertIn("Lock", page)
        layouts = set(re.findall(r'<section[^>]*class="([^"]*)"', page))
        self.assertGreater(len(layouts), 1, "Scenes do not all look the same.")

    def test_exact_public_source_does_not_follow_redirects(self):
        source = "https://source.example/approved"
        with patch.object(kit, "is_safe_public_url", return_value=(True, source)) as validate:
            with patch.object(kit.urllib.request, "build_opener") as opener:
                opener.return_value.open.side_effect = HTTPError(
                    source, 302, "Moved", {"Location": "https://other.example/"}, None
                )
                result = kit.web_fetch({"url": source, "exactPublicSource": True}, Path("."))
        self.assertFalse(result["ok"])
        self.assertIn("outside the approved source scope", result["error"])
        validate.assert_called_once_with(source)
        opener.return_value.open.assert_called_once()


class MediaExecutables(unittest.TestCase):
    def test_ffprobe_resolves_beside_configured_ffmpeg_without_path(self):
        with tempfile.TemporaryDirectory() as tmp:
            suffix = ".exe" if os.name == "nt" else ""
            ffmpeg = Path(tmp) / f"ffmpeg{suffix}"
            ffprobe = Path(tmp) / f"ffprobe{suffix}"
            ffmpeg.touch()
            with patch.dict(os.environ, {"CREATOR_AGENT_FFMPEG": str(ffmpeg)}, clear=True):
                with patch.object(kit.shutil, "which", return_value=None):
                    self.assertIsNone(kit.find_bin("ffprobe"))
                    ffprobe.touch()
                    self.assertEqual(kit.find_bin("ffprobe"), str(ffprobe))
                    configured = Path(tmp) / f"other-probe{suffix}"
                    configured.touch()
                    with patch.dict(os.environ, {"CREATOR_AGENT_FFPROBE": str(configured)}):
                        self.assertEqual(kit.find_bin("ffprobe"), str(configured))

    def test_media_probe_requires_a_successful_local_decode(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "cut.mp4"
            path.write_bytes(b"synthetic media")
            info = {
                "format": {"duration": "30"},
                "streams": [
                    {"codec_type": "video", "width": 1080, "height": 1920},
                    {"codec_type": "audio"},
                ],
            }
            with patch.object(kit, "_ffmpeg_probe", return_value=info):
                with patch.object(kit, "find_bin", return_value="/bundled/ffmpeg"):
                    with patch.object(
                        kit.subprocess,
                        "run",
                        return_value=subprocess.CompletedProcess([], 0, "", ""),
                    ):
                        result = kit.media_probe({"path": str(path)}, Path(temp))
            self.assertTrue(result["ok"])
            self.assertTrue(result["decodeOk"])
            self.assertEqual(result["info"], info)

            with patch.object(kit, "_ffmpeg_probe", return_value=info):
                with patch.object(kit, "find_bin", return_value="/bundled/ffmpeg"):
                    with patch.object(
                        kit.subprocess,
                        "run",
                        return_value=subprocess.CompletedProcess(
                            [], 1, "", "truncated packet"
                        ),
                    ):
                        result = kit.media_probe({"path": str(path)}, Path(temp))
            self.assertFalse(result["ok"])
            self.assertFalse(result["decodeOk"])
            self.assertIn("truncated packet", result["decodeError"])


def _real_ffmpeg():
    """An FFmpeg without libx264 when one is given, else the usual one."""
    return os.environ.get("CREATOR_AGENT_TEST_FFMPEG") or kit.find_bin("ffmpeg")


class PublishedAges(unittest.TestCase):
    def test_a_rough_age_stays_rough(self):
        with patch.object(kit.time, "time", return_value=1_800_000_000.0):
            ages = {days: kit._published_ago(1_800_000_000 - days * 86400) for days in (0, 1, 13, 14, 45, 800)}
        self.assertEqual(list(ages.values()), ["0 hours ago", "1 day ago", "13 days ago", "2 weeks ago", "1 month ago", "2 years ago"])
        self.assertIsNone(kit._published_ago(None))


class EncoderSelection(unittest.TestCase):
    """Selection against encoder lists, with the encode itself faked."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.ffmpeg = self.root / "ffmpeg"
        self.ffmpeg.write_bytes(b"one")
        env = patch.dict(os.environ, {"CREATOR_AGENT_MEDIA_CACHE": str(self.root / "cache")})
        env.start()
        self.addCleanup(env.stop)
        self.probed = []

    def choose(self, listed, working, **kwargs):
        def probe(_ffmpeg, name, _settings):
            self.probed.append(name)
            return name in working, "" if name in working else "Error opening encoder"

        with patch.object(kit, "_listed_encoders", return_value=set(listed)):
            with patch.object(kit, "_probe_encoder", side_effect=probe):
                return kit.video_encoder(str(self.ffmpeg), **kwargs)

    WINDOWS = [
        "libopenh264", "h264_amf", "h264_d3d12va", "h264_mf", "h264_nvenc",
        "h264_qsv", "h264_vaapi", "h264_vulkan", "mpeg4",
    ]

    def test_the_bundled_windows_list_selects_openh264(self):
        found = self.choose(self.WINDOWS, {"libopenh264", "mpeg4"})
        self.assertEqual(found["name"], "libopenh264")
        self.assertEqual(self.probed, ["libopenh264"])

    def test_a_listed_encoder_that_cannot_encode_is_passed_over(self):
        found = self.choose(self.WINDOWS, {"mpeg4"})
        self.assertEqual(found["name"], "mpeg4")
        self.assertEqual(self.probed, ["libopenh264", "h264_mf", "mpeg4"])

    def test_cached_per_build_and_checked_again_when_it_changes(self):
        self.choose(["libx264"], {"libx264"})
        self.assertTrue(self.choose(["libx264"], {"libx264"})["cached"])
        self.assertEqual(self.probed, ["libx264"])
        self.ffmpeg.write_bytes(b"replaced build")
        self.assertEqual(self.choose(self.WINDOWS, {"libopenh264"})["name"], "libopenh264")

    def test_replacing_a_shared_library_also_rechecks(self):
        self.choose(["libx264"], {"libx264"})
        (self.root / "avcodec-62.dll").write_bytes(b"new")
        self.assertFalse(self.choose(["libx264"], {"libx264"})["cached"])

    def test_no_usable_encoder_keeps_inputs_and_names_the_stage(self):
        source = self.root / "scene.png"
        source.write_bytes(b"creator material")
        with patch.object(kit, "find_bin", return_value=str(self.ffmpeg)):
            with patch.object(kit, "_listed_encoders", return_value={"libopenh264"}):
                with patch.object(kit, "_probe_encoder", return_value=(False, "cannot open")):
                    result = kit.assemble_timeline(
                        {"scenes": [{"path": str(source), "durationSec": 1}]}, self.root
                    )
        self.assertFalse(result["ok"])
        self.assertEqual((result["stage"], result["code"]), ("scene 1", "no_video_encoder"))
        self.assertNotIn(str(self.root), json.dumps(result))
        self.assertEqual(source.read_bytes(), b"creator material")

    def test_messages_never_carry_local_folders(self):
        text = r"[vost @ 00000207ce97a500] Error opening output file E:\Creator Agent\build\Outputs\cut.mp4"
        self.assertEqual(
            kit._safe_stderr(text), "[vost ] Error opening output file cut.mp4"
        )


@unittest.skipUnless(_real_ffmpeg(), "FFmpeg is not available")
class RealEncodeWithoutX264(unittest.TestCase):
    """Real encodes with libx264 hidden, as on the bundled Windows build."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "creator's cut"
        self.root.mkdir()
        self.ffmpeg = _real_ffmpeg()
        listed = kit._listed_encoders(self.ffmpeg) - {"libx264"}
        for patcher in (
            patch.dict(os.environ, {
                "CREATOR_AGENT_FFMPEG": self.ffmpeg,
                "CREATOR_AGENT_MEDIA_CACHE": str(Path(self.temp.name) / "cache"),
            }),
            patch.object(kit, "_listed_encoders", return_value=listed),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)
        self.srt = self.root / "captions.srt"
        self.srt.write_text("1\n00:00:00,000 --> 00:00:01,500\nRoman bridges\n", encoding="utf-8")
        self.audio = self.root / "voice.wav"
        self.make("-f", "lavfi", "-i", "sine=frequency=430:duration=2", self.audio)
        self.image = self.root / "scene.png"
        self.make("-f", "lavfi", "-i", "color=c=teal:s=540x960", "-frames:v", "1", self.image)

    def make(self, *args):
        subprocess.run([self.ffmpeg, "-v", "error", "-y", *map(str, args)], check=True)

    def check(self, result, seconds):
        self.assertTrue(result["ok"], result)
        self.assertNotEqual(result.get("videoEncoder"), "libx264")
        probe = kit.media_probe({"path": result["path"]}, self.root)
        self.assertTrue(probe["ok"], probe)
        streams = probe["info"]["streams"]
        video = next(s for s in streams if s["codec_type"] == "video")
        self.assertEqual((video["width"], video["height"]), (1080, 1920))
        self.assertTrue(any(s["codec_type"] == "audio" for s in streams))
        self.assertAlmostEqual(float(probe["info"]["format"]["duration"]), seconds, delta=0.15)

    def test_timeline_and_every_edit_export_and_decode(self):
        cut = kit.assemble_timeline({
            "scenes": [{"path": str(self.image), "durationSec": 1}] * 2,
            "audioPath": str(self.audio), "srtPath": str(self.srt),
        }, self.root)
        self.check(cut, 2)
        for args, seconds in (
            ({"operation": "trim", "startSec": 0.5, "durationSec": 1}, 1),
            ({"operation": "reframe_vertical"}, 2),
            ({"operation": "burn_captions", "srtPath": str(self.srt)}, 2),
            ({"operation": "normalize_audio"}, 2),
        ):
            with self.subTest(args["operation"]):
                self.check(kit.video_edit({**args, "path": cut["path"]}, self.root), seconds)

    def test_two_exports_in_the_same_second_stay_separate(self):
        args = {"scenes": [{"path": str(self.image), "durationSec": 1}]}
        with patch.object(kit.time, "time", return_value=1_800_000_000.0):
            first = kit.assemble_timeline(args, self.root)
            second = kit.assemble_timeline(args, self.root)
        self.assertNotEqual(first["path"], second["path"])
        self.assertTrue(Path(first["path"]).is_file() and Path(second["path"]).is_file())

    def test_a_remembered_encoder_that_stops_working_is_replaced(self):
        identity = kit._ffmpeg_identity(self.ffmpeg)
        cache = kit._encoder_cache_file(identity)
        cache.parent.mkdir(parents=True)
        gone = next(
            name for name, options in kit._VIDEO_ENCODERS
            if not kit._probe_encoder(self.ffmpeg, name, options)[0]
        )
        cache.write_text(json.dumps({"identity": identity, "name": gone, "tried": []}))
        cut = kit.assemble_timeline(
            {"scenes": [{"path": str(self.image), "durationSec": 1}]}, self.root
        )
        self.assertTrue(cut["ok"], cut)
        self.assertNotEqual(cut["videoEncoder"], gone)

    def test_an_unreadable_source_fails_plainly_and_leaves_no_file(self):
        broken = self.root / "broken.mp4"
        broken.write_bytes(b"not a video")
        result = kit.video_edit({"operation": "trim", "path": str(broken)}, self.root)
        self.assertFalse(result["ok"])
        self.assertEqual(result["stage"], "trim")
        self.assertEqual(broken.read_bytes(), b"not a video")
        self.assertEqual([f.name for f in self.root.glob("*.mp4")], ["broken.mp4"])


class NarrationTiming(RealEncodeWithoutX264):
    test_timeline_and_every_edit_export_and_decode = None

    def test_voice_is_fitted_padded_and_captions_move_with_it(self):
        self.make("-f", "lavfi", "-i", "sine=frequency=430:duration=11", self.audio)
        self.srt.write_text("1\n00:00:00,000 --> 00:00:11,000\nRoman bridges\n", encoding="utf-8")
        out = kit.fit_narration({"path": str(self.audio), "srtPath": str(self.srt), "targetSec": 10}, self.root)
        self.assertTrue(out["ok"], out)
        info = kit._ffmpeg_probe(Path(out["path"]))
        self.assertAlmostEqual(float(info["format"]["duration"]), 10, delta=0.05)
        self.assertIn("--> 00:00:09,800", Path(out["captionsPath"]).read_text(encoding="utf-8"))
        short = kit.fit_narration({"path": str(self.audio), "targetSec": 20}, self.root)
        self.assertEqual(short["speed"], 1.0)

    def test_too_long_or_silent_voice_is_refused(self):
        self.make("-f", "lavfi", "-i", "sine=frequency=430:duration=11", self.audio)
        self.assertTrue(kit.fit_narration({"path": str(self.audio), "targetSec": 5}, self.root)["tooLong"])
        self.make("-f", "lavfi", "-i", "anullsrc=r=44100", "-t", "3", self.audio)
        self.assertTrue(kit.fit_narration({"path": str(self.audio), "targetSec": 5}, self.root)["silent"])

    def test_the_creators_own_sound_is_joined_in_scene_order(self):
        clip, mute = self.root / "take.mp4", self.root / "mute.mp4"
        codec = kit.video_encoder(self.ffmpeg)["name"]
        video = ["-f", "lavfi", "-i", "color=c=teal:s=540x960:r=30"]
        self.make(*video, "-i", self.audio, "-t", "2", "-c:v", codec, "-c:a", "aac", clip)
        self.make(*video, "-t", "2", "-c:v", codec, "-an", mute)
        out = kit.clip_audio({"scenes": [{"path": str(clip), "durationSec": 2}, {"path": str(clip), "durationSec": 3}]}, self.root)
        self.assertTrue(out["ok"], out)
        self.assertAlmostEqual(float(kit._ffmpeg_probe(Path(out["path"]))["format"]["duration"]), 5, delta=0.05)
        self.assertIn("no sound", kit.clip_audio({"scenes": [{"path": str(mute), "durationSec": 2}]}, self.root)["error"])


class ElevenLabsTts(unittest.TestCase):
    def setUp(self):
        self.status = 200
        self.received = {}
        owner = self

        class Handler(BaseHTTPRequestHandler):
            def do_POST(self):
                owner.received["path"] = self.path
                owner.received["key"] = self.headers.get("xi-api-key")
                owner.received["body"] = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                self.send_response(owner.status)
                self.send_header("Content-Type", "application/json")
                self.end_headers()
                if owner.status == 200:
                    self.wfile.write(json.dumps({
                        "audio_base64": owner.audio,
                        "alignment": {
                            "characters": list("Hello world."),
                            "character_start_times_seconds": [i * 0.08 for i in range(12)],
                            "character_end_times_seconds": [(i + 1) * 0.08 for i in range(12)],
                        },
                    }).encode())
                elif owner.status == 403:
                    self.wfile.write(json.dumps({
                        "detail": {
                            "status": "missing_permissions",
                            "message": "missing permission voices_read",
                        },
                    }).encode())
                else:
                    code = "invalid_api_key" if owner.status == 401 else "quota_exceeded"
                    self.wfile.write(json.dumps({"detail": {"status": code}}).encode())

            def log_message(self, *_):
                return

        ffmpeg = kit.find_bin("ffmpeg")
        if not ffmpeg:
            self.skipTest("ffmpeg is required for the ElevenLabs MP3 fixture")
        with tempfile.TemporaryDirectory() as temp:
            mp3 = Path(temp) / "silence.mp3"
            subprocess.run(
                [ffmpeg, "-v", "error", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono",
                 "-t", "0.2", "-codec:a", "libmp3lame", str(mp3)],
                check=True, capture_output=True,
            )
            self.audio = base64.b64encode(mp3.read_bytes()).decode()
        self.server = HTTPServer(("127.0.0.1", 0), Handler)
        self.worker = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.worker.start()
        self.url = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        if hasattr(self, "server"):
            self.server.shutdown()
            self.server.server_close()

    def _generate(self, directory):
        with patch.dict(os.environ, {
            "CREATOR_AGENT_ELEVENLABS_KEY": "sk_" + "A" * 24,
            "CREATOR_AGENT_ELEVENLABS_URL": self.url,
        }, clear=True):
            return kit.tts_generate(
                {"text": "Hello world.", "elVoiceId": "voice-test"},
                Path(directory),
            )

    def test_aligned_mp3_and_srt_use_only_the_elevenlabs_backend(self):
        with tempfile.TemporaryDirectory() as temp:
            result = self._generate(temp)
            self.assertTrue(result["ok"])
            self.assertEqual(result["engine"], "elevenlabs")
            self.assertEqual(result["characters"], 12)
            self.assertEqual(result["bytes"], Path(result["path"]).stat().st_size)
            self.assertEqual(result["path"].rsplit(".", 1)[0] + ".srt", result["captionsPath"])
            srt = Path(result["captionsPath"]).read_text(encoding="utf-8")
            self.assertIn("00:00:00,000 --> 00:00:00,960", srt)
            self.assertIn("Hello world.", srt)
            self.assertIn("/with-timestamps?output_format=mp3_44100_128", self.received["path"])
            self.assertEqual(self.received["key"], "sk_" + "A" * 24)
            self.assertEqual(self.received["body"]["model_id"], "eleven_multilingual_v2")
            self.assertNotIn("sk_", json.dumps(result))

    def test_key_errors_are_mapped_without_fallback_or_partial_files(self):
        for status, expected in [
            (401, "ElevenLabs rejected the key."),
            (
                403,
                "This ElevenLabs key is missing the voices_read permission. "
                "In ElevenLabs → API keys, edit the key and allow Text to Speech, "
                "Voices, User (read) and ElevenLabs Agents, or turn off key restrictions.",
            ),
            (402, "ElevenLabs credits are used up."),
            (429, "ElevenLabs is busy; try again shortly."),
        ]:
            with self.subTest(status=status), tempfile.TemporaryDirectory() as temp:
                self.status = status
                with patch.object(kit, "_gateway_call", side_effect=AssertionError("fallback used")):
                    result = self._generate(temp)
                self.assertEqual(result, {"ok": False, "error": expected})
                self.assertEqual(list(Path(temp).iterdir()), [])

    def test_without_a_key_the_existing_gateway_tts_path_is_kept(self):
        with tempfile.TemporaryDirectory() as temp:
            with patch.dict(os.environ, {}, clear=True):
                with patch.object(
                    kit,
                    "_gateway_call",
                    return_value={"ok": True, "audioBase64": "AA==", "source": "gateway"},
                ) as gateway:
                    with patch.object(kit, "_ffmpeg_probe", return_value={"format": {"duration": 1.0}}):
                        result = kit.tts_generate({"text": "Hello."}, Path(temp))
            self.assertTrue(result["ok"])
            self.assertEqual(result["engine"], "gateway")
            gateway.assert_called_once()


if __name__ == "__main__":
    unittest.main()
