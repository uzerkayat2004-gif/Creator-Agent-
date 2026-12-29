"""Microphone quality checks against synthetic recordings and a real leveled export."""
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT/"toolkit"))
import timeline_render as tr


class SourceAudio(unittest.TestCase):
    def setUp(self):
        (ROOT/"build").mkdir(exist_ok=True)
        tmp = tempfile.TemporaryDirectory(dir=ROOT/"build")
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)/"project"
        self.path = self.root/"production/cut/timeline_v1.json"
        self.path.parent.mkdir(parents=True)
        env = patch.dict(os.environ, CREATOR_AGENT_MEDIA_CACHE=str(self.root/"probe"))
        env.start()
        self.addCleanup(env.stop)
        self.track = dict(id="sound", role="dialogue", kind="audio", order=1, gainDb=-12)
        # The sample edit shifts the nominal frame placement by 100 ms.
        self.clip = dict(id="take", assetId="mic", trackId="sound", start=30, end=120,
                         startSample=52800, endSample=196800, sourceIn="1",
                         audio=dict(gainDb=-10, cleanup=True))
        self.doc = dict(schema="creator-timeline", schemaVersion=1, version=1,
                        projectId="project", itemId="cut", rate="30/1", sampleRate=48000,
                        canvas=dict(width=160, height=90), chapters=[dict(id="one", start=0, end=150)],
                        tracks=[self.track, dict(id="image", kind="video", role="camera", order=0)],
                        clips=[self.clip, dict(id="bg", trackId="image", start=0, end=150,
                                               generator=dict(type="color"))])

    def record(self, expr, codec="pcm_s16le"):
        wav = self.root/"mic.wav"
        tr.Worker(self.root, {}).run(["-f", "lavfi", "-i", f"aevalsrc={expr}:s=44100:d=4",
                                      "-c:a", codec, wav])
        self.doc["assets"] = [dict(id="mic", path=wav.name, sha256=tr.file_hash(wav),
                                   kind="audio", rightsStatus="creatorOwned")]

    def job(self, **args):
        self.path.write_text(json.dumps(self.doc), encoding="utf8")
        return tr.Timeline(self.root, dict(timelinePath=str(self.path), **args))

    def test_timed_clipping_before_gain_and_cleanup(self):
        # Overload in seconds 0 (trimmed away) and 2 (heard at 2.1s in the edit).
        self.record(r"if(mod(floor(t)\,2)\,0.4\,2)*sin(2*PI*440*t)")
        self.assertEqual(tr.source_audio_findings(self.job(range=[33, 63])), [])
        self.assertEqual(tr.source_audio_findings(self.job(range=[93, 123])), [])
        selected = dict(range=[48, 108])
        render = tr.render(self.job(**selected))
        self.assertIn("clipping", render["warnings"])
        warning, = render["sourceFindings"]
        self.assertEqual((warning["start"], warning["end"]), (63, 93))
        self.assertEqual((warning["severity"], warning["stage"]), ("warning", "source"))
        self.assertEqual((warning["assetId"], warning["clipId"]), ("mic", "take"))
        self.assertIn("retake", warning["message"])
        self.assertGreater(warning["measured"]["Peak_count"], 100)
        review = tr.check(self.job(videoPath=render["path"], **selected))
        self.assertTrue(review["ok"], review)
        self.assertLess(review["measured"]["peakDb"], 0)
        self.assertIn(warning, review["findings"])
        cached = tr.render(self.job(**selected))
        self.assertTrue(cached["chapters"][0]["reused"])
        self.assertEqual(cached["sourceFindings"], [warning])

        self.doc["assets"][0]["allowStems"] = False
        stems = tr.stems(self.job(**selected))
        self.assertEqual(stems["stems"], [])
        self.assertEqual(stems["withheldRoles"], ["dialogue"])
        self.assertEqual(stems["sourceFindings"], [warning])

    def test_native_channel_loss_not_mono_or_pause(self):
        self.record("0.5*sin(2*PI*440*t)|0")
        warning, = tr.source_audio_findings(self.job())
        self.assertEqual((warning["code"], warning["channel"]), ("missing_channel", 2))
        self.assertEqual((warning["start"], warning["end"]), (33, 123))
        json.dumps(warning, allow_nan=False)
        self.record("0.5*sin(2*PI*440*t)")
        self.assertEqual(tr.source_audio_findings(self.job()), [])
        self.record("0")
        warning, = tr.source_audio_findings(self.job())
        self.assertEqual(warning["code"], "quiet_source")
        self.doc["intents"] = [dict(kind="pause", start=33, end=123, why="Wait for the reveal")]
        self.assertEqual(tr.source_audio_findings(self.job()), [])

    def test_partial_pause_leaves_only_material_gaps(self):
        self.record("0")
        selected = dict(range=[33, 123])
        render = tr.render(self.job(**selected))

        def check_gaps(intents, expected):
            self.doc["intents"] = intents
            review = tr.check(self.job(videoPath=render["path"], **selected))
            self.assertTrue(review["ok"], review)
            for code in ("silence", "quiet_source"):
                gaps = [f for f in review["findings"] if f["code"] == code]
                self.assertEqual([(f["start"], f["end"]) for f in gaps], expected, code)
                if code == "silence":
                    self.assertEqual([f["measured"] for f in gaps], [b-a for a, b in expected])

        check_gaps([dict(kind="pause", start=36, end=123, why="Wait for reveal")], [])
        check_gaps([dict(kind="silence", start=65, end=99, why="Title"),
                    dict(kind="pause", start=48, end=70, why="Beat"),
                    dict(kind="black", start=99, end=123, why="Fade"),
                    dict(kind="pause", start=33, end=48)], [(33, 48), (99, 123)])
        check_gaps([], [(33, 123)])

    def test_pause_does_not_hide_clipping(self):
        self.record("2*sin(2*PI*440*t)")
        self.doc["intents"] = [dict(kind="pause", start=33, end=123, why="Dramatic pause")]
        warning, = tr.source_audio_findings(self.job())
        self.assertEqual(warning["code"], "clipping")

    def test_distortion_overload_and_offset(self):
        for expr, codec, code in [
            (r"clip(sin(2*PI*440*t)\,-0.5\,0.5)", "pcm_s16le", "distortion"),
            ("1.1*sin(2*PI*440*t)", "pcm_f32le", "overload"),
            ("0.25+0.3*sin(2*PI*440*t)", "pcm_s16le", "dc_offset"),
        ]:
            with self.subTest(code=code):
                self.record(expr, codec)
                warning, = tr.source_audio_findings(self.job())
                self.assertEqual(warning["code"], code)

    def test_transient_clean_full_level_and_creative_tracks(self):
        for expr in (r"eq(n\,50000)", "sin(2*PI*440*t)"):
            self.record(expr)
            self.assertEqual(tr.source_audio_findings(self.job()), [])
        self.record("2*sin(2*PI*440*t)")
        for role in ("sfx", "music"):
            self.track["role"] = role
            self.assertEqual(tr.source_audio_findings(self.job()), [])
        self.track.update(role="voice", muted=True)
        self.assertEqual(tr.source_audio_findings(self.job()), [])


if __name__ == "__main__":
    unittest.main()
