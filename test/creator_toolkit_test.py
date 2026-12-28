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
