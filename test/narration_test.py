"""Offline regression checks for the narrated short path."""
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "toolkit"))
import creator_toolkit as kit


class SceneCaptions(unittest.TestCase):
    def test_rebalances_a_tail_that_would_miss_every_frame(self):
        words = ("The launch ate my weekend, because the signup emails never arrived, "
                 "and I was the one waiting for them.").split()
        line = [{"text": word, "start": i * .375, "end": (i+1) * .375}
                for i, word in enumerate(words)]
        # The source's last timed word starts only 9 ms before the measured break.
        cards = list(kit._scene_cards(line, 0, 6.759, 1.374, .8, 1))
        self.assertEqual(" ".join(text for _, _, text in cards).split(), words)
        self.assertTrue(cards[-1][2].endswith("for them."))
        previous = 1374
        for a, b, text in cards:
            self.assertLessEqual(previous, a)
            self.assertLessEqual(b, 9824)
            self.assertGreaterEqual(b - a, max(500, 50 * len(text)))
            self.assertLessEqual(len(text.split()), 6)
            self.assertGreaterEqual(sum(a <= i*1000/30 < b for i in range(335)), 15)
            previous = b

    def test_rejects_unreadable_speed_after_retiming(self):
        line = [{"text": "extraordinary", "start": 0, "end": .75}]
        with self.assertRaisesRegex(ValueError, "Scene 2 captions are too fast"):
            list(kit._scene_cards(line, 0, .75, 1, 1.25, 2))


@unittest.skipUnless(kit.find_bin("ffmpeg"), "FFmpeg required")
class Narration(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.scenes = [
            {"durationSec": 3.25, "narration": "One small step."},
            {"durationSec": 1.5, "pause": True, "narration": ""},
            {"durationSec": 3.25, "narration": "Two more steps."},
        ]
        self.srt = self.root / "source.srt"
        self.srt.write_text("1\n00:00:00,000 --> 00:00:02,000\nOne small step.\n\n"
                            "2\n00:00:02,000 --> 00:00:04,000\nTwo more steps.\n")

    def source(self, expr):
        path = self.root / "source.wav"
        subprocess.run([kit.find_bin("ffmpeg"), "-v", "error", "-y", "-f", "lavfi",
                        "-i", expr, "-ar", "24000", str(path)], check=True)
        return path

    def say(self, text):
        """A spoken line from whichever local synthesiser this machine has."""
        path = self.root / f"say-{len(list(self.root.glob('say-*')))}.wav"
        filters = subprocess.check_output([kit.find_bin("ffmpeg"), "-filters"], stderr=subprocess.PIPE)
        engines = os.environ.get("CREATOR_AGENT_ENGINES")
        piper = kit.find_bin("piper")
        voice = os.environ.get("CREATOR_AGENT_PIPER_VOICE") or (
            str(Path(engines) / "en_US-lessac-medium.onnx") if engines else "")
        if b" flite " in filters:
            subprocess.run([kit.find_bin("ffmpeg"), "-v", "error", "-y", "-f", "lavfi",
                            "-i", f"flite=text={text}", str(path)], check=True)
        elif piper and Path(voice).is_file():
            subprocess.run([piper, "--model", voice, "--output_file", str(path)],
                           input=text, text=True, capture_output=True, check=True)
        else:
            self.skipTest("Local Piper or flite speech synthesis required")
        return path

    def fit(self, path):
        return kit.fit_narration({"path": str(path), "srtPath": str(self.srt),
                                  "targetSec": 8, "scenes": self.scenes}, self.root)

    def probe(self, path):
        return kit.media_probe({"path": str(path), "narrationScenes": self.scenes},
                               self.root)["narration"]

    def test_silent_file_and_steady_tone_are_not_speech(self):
        for expr in ("anullsrc=d=8", "sine=frequency=440:duration=8"):
            path = self.source(expr)
            self.assertFalse(self.probe(path)["ok"])
            self.assertFalse(self.fit(path)["ok"])

    def test_silent_last_scene_fails_even_with_valid_audio_stream(self):
        # Varying level and then silence to simulate an interrupted stream.
        path = self.source("anoisesrc=d=3:seed=2,tremolo=f=6:d=1,apad=whole_dur=8")
        report = self.probe(path)
        self.assertFalse(report["ok"])
        self.assertFalse(report["scenes"][2]["ok"])
        self.assertIn("3", report["error"])

    def test_fit_makes_timed_break_and_keeps_every_word(self):
        first, second = self.say("One small step"), self.say("Two more steps")
        path = self.source(f"amovie={kit._filter_path(first)},apad=whole_dur=2[a];"
                           f"amovie={kit._filter_path(second)},apad=whole_dur=2[b];[a][b]concat=n=2:v=0:a=1")
        result = self.fit(path)
        self.assertTrue(result["ok"], result)
        self.assertEqual(result["durationSec"], 8)
        report = self.probe(result["path"])
        self.assertTrue(report["ok"], report)
        self.assertEqual(report["scenes"][1]["activeSec"], 0)
        self.assertGreater(report["scenes"][2]["activeSec"], .2)
        lines = kit._srt_cues(result["captionsPath"])
        self.assertEqual([c["text"] for c in lines], ["One small step.", "Two more steps."])
        self.assertLessEqual(lines[0]["end"], 3.25)
        self.assertGreaterEqual(lines[1]["start"], 4.75)
        self.scenes[-1]["narration"] = "This was not recorded."
        self.assertFalse(self.fit(path)["ok"])

    def test_recognised_captions_stay_inside_the_clip_and_raw_times_are_kept(self):
        media = self.source("sine=frequency=440:duration=5.29")
        raw = self.root / "heard.srt"
        raw.write_text("1\n00:00:00,000 --> 00:00:03,000\nFirst words\n\n"
                       "2\n00:00:02,500 --> 00:00:10,000\nlast words\n\n"
                       "3\n00:00:10,000 --> 00:00:12,000\ninvented\n")
        before = raw.read_bytes()
        cues = kit._srt_cues(str(kit._fit_srt(raw, media)))
        self.assertEqual([(c["start"], c["end"], c["text"]) for c in cues],
                         [(0, 2.5, "First words"), (2.5, 5.29, "last words")])
        self.assertEqual(raw.read_bytes(), before)

    def test_rendered_captions_stop_with_the_picture_without_overlapping(self):
        doc, total = kit._build_hyperframes_html(
            "Title", [{"durationSec": 4, "headline": "Arches", "narration": "one two"}],
            cues=[{"start": 0, "end": 3, "text": "one"}, {"start": 2, "end": 10, "text": "two"},
                  {"start": 10, "end": 11, "text": "late"}])
        cues = json.loads(re.search(r"CUES = (\[.*?\]), TOTAL", doc).group(1))
        self.assertEqual([(c["start"], c["end"]) for c in cues], [(0, 2), (2, total)])

    def test_missing_speech_model_or_engine_is_named(self):
        self.assertIn("whisper-cli", kit._speech_problem(None))
        with mock.patch.dict(os.environ, {"CREATOR_AGENT_WHISPER_MODEL": str(self.root / "ggml-small.bin")}):
            self.assertIn("ggml-small.bin", kit._speech_problem(sys.executable))

    @unittest.skipUnless(os.name == "nt", "Windows libraries")
    def test_missing_windows_library_names_the_redistributable(self):
        model = self.root / "model.bin"
        model.write_bytes(b"m")
        with mock.patch.dict(os.environ, {"CREATOR_AGENT_WHISPER_MODEL": str(model),
                                          "SystemRoot": str(self.root)}):
            problem = kit._speech_problem(str(self.root / "whisper-cli.exe"))
        self.assertIn("vcomp140.dll", problem)
        self.assertIn("vc_redist.x64.exe", problem)

    def test_speech_cannot_be_cut_to_meet_duration(self):
        path = self.source("anoisesrc=d=4:seed=4,tremolo=f=5:d=1")
        self.scenes[0]["durationSec"] = .5
        self.scenes[1]["durationSec"] += 2.75
        self.assertFalse(self.fit(path)["ok"])

    def test_long_scene_bounds_match_renderer(self):
        self.assertEqual(kit._narration_duration([{"durationSec": 60}] * 60), 3600)
        with self.assertRaises(ValueError):
            kit._narration_duration([{"durationSec": 60}] * 61)

    def test_two_reads_cover_fifteen_minutes_with_rebased_captions(self):
        parts, scenes = [], []
        for index, material in enumerate(("stone", "concrete")):
            line = (f"Roman builders used {material} to build arches over the river "
                    "and each piece helped the next one stay in place for centuries")
            path = self.source(f"amovie={kit._filter_path(self.say(line))},aresample=24000,apad=whole_dur=15,"
                               "aloop=loop=29:size=360000,atrim=duration=450")
            wav = path.rename(self.root / f"read-{index}.wav")
            srt = wav.with_suffix(".srt")
            cards = []
            for i in range(30):
                t = i * 15
                cards.append(f"{i+1}\n00:{t//60:02}:{t%60:02},000 --> "
                             f"00:{t//60:02}:{t%60+12:02},000\n{line}\n")
                scenes.append({"durationSec": 15, "narration": line})
            srt.write_text("\n".join(cards))
            parts.append({"path": str(wav), "srtPath": str(srt)})
        self.assertGreater(sum(len(s["narration"]) for s in scenes), 5000)
        result = kit.fit_narration({**parts[0], "parts": parts, "scenes": scenes,
                                    "targetSec": 900}, self.root)
        self.assertTrue(result["ok"], result.get("error"))
        self.assertEqual(result["durationSec"], 900)
        self.assertEqual(len(result["coverage"]["scenes"]), 60)
        self.assertTrue(result["coverage"]["ok"])
        cues = kit._srt_cues(result["captionsPath"])
        self.assertEqual(" ".join(c["text"] for c in cues), " ".join(s["narration"] for s in scenes))
        self.assertGreaterEqual(next(c["start"] for c in cues if "concrete" in c["text"]), 450)
        self.assertGreater(cues[-1]["end"], 885)


if __name__ == "__main__":
    unittest.main()
