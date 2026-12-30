"""Local contract tests. All temporary project state stays under build/."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from types import SimpleNamespace
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).parent))
import timeline_fixture as fixture
import timeline_render as tr

kit = fixture.kit
BUILD = fixture.ROOT/"build"


def reaction(markers):
    def track(key, kind, role, order):
        return dict(id=key, kind=kind, role=role, order=order, gainDb=0,
                    muted=False, locked=False)

    inputs = [("screen.mp4", "video"), ("face.mp4", "video"), ("mic.wav", "audio"),
              ("vfr.mp4", "video"), ("rotated.mp4", "video"), ("reference.wav", "audio")]
    tracks = [track("main", "video", "screen", 1), track("pip", "video", "camera", 2),
              track("speech", "audio", "dialogue", 1), track("cc", "captions", "captions", 5)]
    return dict(
        schema="creator-timeline", schemaVersion=1, projectId="demo", itemId="demo", version=1,
        rate="30/1", sampleRate=48000, canvas={"width": 960, "height": 540},
        assets=[dict(id=name, path=name, sha256=markers["sha256"][name],
                     rightsStatus="creatorOwned", kind=kind) for name, kind in inputs],
        tracks=tracks, variants={}, intents=[dict(kind="pause", start=220, end=840,
                                                 why="Silent drawing interval")],
        chapters=[dict(id="first", title="Opening", start=0, end=300),
                  dict(id="second", title="Angle", start=300, end=600),
                  dict(id="last", title="Return", start=600, end=900)],
        clips=[
            dict(id="screen", trackId="main", assetId="screen.mp4", start=0, end=900,
                 sourceIn="0/1", syncGroup="clap"),
            dict(id="face", trackId="pip", assetId="face.mp4", start=75, end=270,
                 sourceIn="5/2", layout=dict(fit="cover", rect=[.28, .015, .17, .20],
                                              focus=[.5, .5], zoom=dict(**{"from": 1, "to": 1.15}))),
            dict(id="mic", trackId="speech", assetId="mic.wav", start=0, end=900,
                 startSample=0, endSample=1440000, sourceIn="3/8", syncGroup="clap",
                 audio=dict(fadeInSamples=2400, fadeOutSamples=1200, gainDb=-1)),
            dict(id="alt", trackId="pip", assetId="rotated.mp4", start=301, end=330,
                 sourceIn="2/1", hold=True, layout=dict(rect=[0, 0, .5, 1], fit="contain")),
            dict(id="cutaway", trackId="pip", assetId="vfr.mp4", start=330, end=403,
                 sourceIn="12/1", transitionIn=dict(type="dissolve", frames=12)),
            dict(id="return", trackId="pip", assetId="screen.mp4", start=403, end=540,
                 sourceIn="14/1", transitionIn=dict(type="dip", frames=5)),
        ],
        captions=[dict(id="s1", trackId="cc", text="Follow the curve.", speaker="Alex",
                       start=120, end=162),
                  dict(id="s2", trackId="cc", text="Follow the white dot.", start=162, end=220)],
    )


class CaptionPlacement(unittest.TestCase):
    def test_upper_band_and_readable_floor(self):
        job = SimpleNamespace(w=800, h=800, variant={}, doc={},
                              caption_bands=lambda _: [(680, 700), (72, 240)])
        cue = dict(text="Stay legible")
        with patch.object(tr, "local_font", wraps=tr.local_font) as fonts:
            img, _, y = tr.caption_image(job, cue)
            self.assertGreater(y, .08*job.h)
            self.assertLessEqual(y+img.height, 240)
            self.assertGreaterEqual(min(call.args[0] for call in fonts.call_args_list),
                                    .8*round(.053*job.w))
            fonts.reset_mock()
            job.variant["captionStyle"] = dict(scale=1.2)
            tr.caption_image(job, cue)
            self.assertEqual({call.args[0] for call in fonts.call_args_list},
                             {round(.053*job.w*1.2)})

    def test_padding_uses_rotated_display_aspect(self):
        video = dict(width=360, height=640, side_data_list=[dict(rotation=-90)])
        self.assertEqual(tr.vertical_padding(video, 640, 640), 140)
        video.update(sample_aspect_ratio="2:1")
        self.assertEqual(tr.vertical_padding(video, 640, 640), 0)


class WorkspaceRecovery(unittest.TestCase):
    def setUp(self):
        BUILD.mkdir(exist_ok=True)
        tmp = tempfile.TemporaryDirectory(dir=BUILD)
        self.addCleanup(tmp.cleanup)
        self.cache = Path(tmp.name)/"cache"
        self.cache.mkdir()
        self.job = SimpleNamespace(cache=self.cache, length=1, rate=30, w=320, h=180, sr=48000)

    def test_progress_update_survives_brief_windows_lock(self):
        target = self.cache/"progress.json"
        target.write_text("original")
        denied = PermissionError("in use")
        denied.winerror = 5
        replace = Path.replace
        attempts = []
        def locked(src, dest):
            attempts.append(src)
            if len(attempts) <= 2:
                self.assertEqual(dest.read_text(), "original")
                raise denied
            return replace(src, dest)
        with patch.object(Path, "replace", locked):
            tr.atomic_text(target, "new")
        self.assertEqual(target.read_text(), "new")
        self.assertEqual(len(attempts), 3)
        self.assertEqual(len(set(attempts)), 1)

    def test_persistent_lock_keeps_last_good_progress(self):
        target = self.cache/"progress.json"
        target.write_text("original")
        denied = PermissionError("in use")
        denied.winerror = 32
        with patch.object(Path, "replace", side_effect=denied) as op:
            with self.assertRaises(PermissionError):
                tr.atomic_text(target, "new")
        self.assertEqual(op.call_count, 7)
        self.assertEqual(list(self.cache.iterdir()), [target])
        self.assertEqual(target.read_text(), "original")
        with patch.object(tr, "Timeline", side_effect=denied):
            self.assertEqual(tr.execute("timeline_render", {}, self.cache)["code"], "project_io")

    def test_retry_skips_live_worker_then_reclaims_before_disk_check(self):
        worker = """
import sys
from pathlib import Path
sys.path.insert(0, str(Path.cwd()))
import timeline_render as tr
with tr._workspace(Path(sys.argv[1])) as folder:
    for name in ('audio.pcm', 'final.part', 'stem.wav', 'slice.pcm'):
        (folder/name).write_bytes(b'work')
    print(folder.name, flush=True)
    sys.stdin.read()
"""
        with subprocess.Popen([sys.executable, "-c", worker, str(self.cache)],
                              cwd=Path(tr.__file__).parent, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, text=True) as child:
            try:
                name = child.stdout.readline().strip()
                self.assertTrue(name)
                folder = self.cache/name
                tr.space(self.job)
                self.assertEqual((folder/"final.part").read_bytes(), b"work")
            finally:
                child.kill()
                child.wait(timeout=10)

        def disk_usage(cache):
            self.assertFalse(folder.exists())
            return SimpleNamespace(free=2**30)

        with patch.object(tr.shutil, "disk_usage", side_effect=disk_usage):
            tr.space(self.job, copies=2)

    def test_preserve_foreign_and_unmarked_folders(self):
        for i, name in enumerate(("tmp123", "tmp-creator-"+"a"*32, "tmp-creator-"+"b"*32,
                                  "tmp-creator-"+"c"*32)):
            folder = self.cache/name
            folder.mkdir()
            (folder/"audio.pcm").write_bytes(b"keep")
            if i == 2:
                (folder/".owner").write_bytes(b"not an owner")
            if i == 3:
                (folder/".owner").write_bytes(tr._ownership(folder))
                (folder/"unrelated.txt").touch()
        tr.space(self.job)
        self.assertEqual(len(list(self.cache.glob("*/audio.pcm"))), 4)

    def test_do_not_follow_workspace_owner_or_media_links(self):
        outside = self.cache.parent/"outside"
        outside.mkdir()
        (outside/"audio.pcm").write_bytes(b"keep")
        linked = self.cache/("tmp-creator-"+"d"*32)
        (outside/".owner").write_bytes(tr._ownership(linked))
        try:
            linked.symlink_to(outside, target_is_directory=True)
        except OSError as exc:
            self.skipTest(f"Symlinks unavailable: {exc}")
        for char, link in (("e", ".owner"), ("f", "audio.pcm")):
            folder = self.cache/("tmp-creator-"+char*32)
            folder.mkdir()
            if link == ".owner":
                marker = outside/"linked-marker"
                marker.write_bytes(tr._ownership(folder))
                (folder/".owner").symlink_to(marker)
                (folder/"audio.pcm").touch()
            else:
                (folder/".owner").write_bytes(tr._ownership(folder))
                (folder/"audio.pcm").symlink_to(outside/"audio.pcm")
            tr.space(self.job)
            self.assertTrue((folder/link).is_symlink())
        self.assertTrue(linked.is_symlink())
        self.assertEqual((outside/"audio.pcm").read_bytes(), b"keep")


class Render(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        BUILD.mkdir(exist_ok=True)
        cls.tmp = tempfile.TemporaryDirectory(dir=BUILD, prefix="editor's cut ")
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.root = Path(cls.tmp.name)/"demo"
        cls.item = cls.root/"production/demo"
        cls.item.mkdir(parents=True)
        env = patch.dict(os.environ, {"CREATOR_AGENT_MEDIA_CACHE": str(cls.root/"probe")})
        env.start()
        cls.addClassCleanup(env.stop)
        local_tmp = patch.object(tempfile, "tempdir", str(cls.root))
        local_tmp.start()
        cls.addClassCleanup(local_tmp.stop)
        cls.markers = fixture.generate(cls.root)

    def setUp(self):
        self.doc = reaction(self.markers)

    def save(self):
        path = self.item/f"timeline_v{self.doc['version']}.json"
        path.write_text(json.dumps(self.doc), encoding="utf8")
        return path.relative_to(self.root).as_posix()

    def run_tool(self, command="timeline_render", **args):
        return kit.DISPATCH[command]({"timelinePath": self.save(), **args}, self.root)

    def success(self, command="timeline_render", **args):
        out = self.run_tool(command, **args)
        self.assertTrue(out["ok"], out)
        return out

    def test_legacy_cut(self):
        result = kit.assemble_timeline({
            "width": 320, "height": 180,
            "scenes": [dict(path=str(self.root/"screen.mp4"), durationSec=d)
                       for d in [21] + [.2]*11 + [1]],
        }, self.root)
        self.assertTrue(result["ok"], result)
        self.assertEqual(result["frames"], 726)
        self.assertTrue(result["hasAudio"])
        self.assertEqual([result["width"], result["height"]], [320, 180])

    def test_sync_both_directions_and_no_sound(self):
        for a, b, expected in (("screen.mp4", "mic.wav", .375), ("mic.wav", "reference.wav", -.375),
                               ("face.mp4", "mic.wav", None)):
            out = self.success("sync_find", reference=a, target=b)
            self.assertEqual(out["offsetSec"], expected, out)
        trimmed = self.success("sync_find", reference="reference.wav", target="mic.wav",
                               targetIn=.375, referenceDuration=10, targetDuration=10)
        self.assertEqual(trimmed["offsetSec"], 0, trimmed)

    def test_reaction_and_local_retake(self):
        worker = tr.Worker(self.root, {})
        rotated = tr.stream(worker.probe(self.root/"rotated.mp4"), "video")
        self.assertTrue(any(abs(side.get("rotation", 0)) == 90 for side in rotated.get("side_data_list", [])))
        vfr = tr.stream(worker.probe(self.root/"vfr.mp4"), "video")
        self.assertNotEqual(vfr["avg_frame_rate"], vfr["r_frame_rate"])
        self.doc["canvas"] = dict(width=480, height=270)
        receipt = self.item/"jobs/receipt.json"
        first = self.success(progressPath="production/demo/progress.json", receiptPath=str(receipt))
        self.assertEqual(json.loads(receipt.read_text(encoding="utf8")), first)
        subs = self.success("captions_export")
        checked = self.success("timeline_check", videoPath=first["path"], srtPath=subs["srtPath"])
        self.assertEqual(checked["measured"]["decodedFrames"], 900)
        self.assertEqual(checked["measured"]["captionErrorMs"], 0)
        self.assertLess(checked["measured"]["peakDb"], 0)
        self.doc["version"] = 2
        self.doc["clips"][3]["assetId"] = "face.mp4"
        second = self.success()
        self.assertEqual([c["reused"] for c in second["chapters"]], [True, False, True])
        self.assertTrue((self.root/first["path"]).exists())
        self.doc["version"] = 1
        self.doc["clips"][3]["assetId"] = "rotated.mp4"
        self.assertTrue(all(ch["reused"] for ch in self.success()["chapters"]))

    def test_stems_and_sample_edits(self):
        self.doc["tracks"].append(dict(id="bed", kind="audio", role="music",
                                       gainDb=-12, duck=dict(under="speech", db=12)))
        self.doc["clips"].append(dict(id="under", trackId="bed", assetId="reference.wav",
                                      start=0, end=75, startSample=31, endSample=119997))
        args = {"range": [0, 75]}
        stems = self.success("timeline_stems", **args)["stems"]
        self.assertEqual({s["role"] for s in stems}, {"dialogue", "music"})
        for stem in stems:
            wav = tr.Worker(self.root, {}).probe(self.root/stem["path"])
            self.assertEqual(tr.stream(wav, "audio")["duration_ts"], 120000)
        self.success(**args)

    def test_preview_failure_and_concurrent_items(self):
        preview = dict(quality="preview", range=[14, 66])
        self.doc["clips"][0]["layout"] = {"rect": [.6, 0, .9, 1]}
        self.assertEqual(self.run_tool(**preview)["code"], "bad_timeline")
        del self.doc["clips"][0]["layout"]
        first = self.save()
        other = self.root/"production/other/timeline_v1.json"
        other.parent.mkdir(exist_ok=True)
        other.write_text(json.dumps(dict(self.doc, itemId="other")), encoding="utf8")

        def render(path):
            return tr.execute("timeline_render", dict(preview, timelinePath=path), self.root)

        with ThreadPoolExecutor(max_workers=2) as pool:
            a, b = pool.map(render, (first, str(other)))
        for item, result in (("demo", a), ("other", b)):
            self.assertTrue(result["ok"], result)
            self.assertTrue(result["path"].startswith(f"production/{item}/renders/"))
            self.assertEqual(result["width"], 720)
            self.assertEqual(result["frames"], 52)
        self.assertNotEqual(a["chapters"][0]["cacheKey"], b["chapters"][0]["cacheKey"])

    def test_missing_narration_and_doubled_hot_mix(self):
        mic = self.doc["clips"].pop(2)
        self.assertEqual(self.run_tool()["code"], "missing_input")
        mic["audio"]["gainDb"] = 20
        self.doc["clips"].extend((mic, dict(mic, id="double")))
        args = dict(quality="preview", range=[0, 66])
        out = self.success(**args)
        self.assertGreater(out["inputMix"]["peakDb"], 0)
        report = self.run_tool("timeline_check", videoPath=out["path"], **args)
        self.assertLess(report["measured"]["peakDb"], 0)
        self.assertFalse(report["ok"])
        self.assertIn("duplicate_audio", {finding["code"] for finding in report["findings"]})

    def test_square_caption_clears_footage_and_respects_styles(self):
        self.doc["clips"] = [self.doc["clips"][0], self.doc["clips"][2]]
        square = self.doc["variants"]["square"] = dict(canvas=dict(width=1080, height=1080))
        cue = self.doc["captions"][0]
        cue.pop("speaker")
        cue["text"] = fixture.LESSONS[7][0]+". Follow the white dot."

        def position():
            job = tr.Timeline(self.root, dict(timelinePath=self.save(), variant="square"))
            img, x, y = tr.caption_image(job, cue)
            self.assertGreater(y, .08*job.h)
            self.assertGreater(x, 0)
            self.assertLessEqual(y+img.height, round(.88*job.h))
            return y, y+img.height, img.width

        top, bottom, width = position()
        self.assertGreater(top, (1080+1080*540/960)/2)
        self.doc["captionStyle"] = dict(bottom=.2)
        square["captionStyle"] = dict(color="#ffffff")
        _, explicit, default_width = position()
        self.assertEqual(explicit, round(.8*1080))
        self.assertGreaterEqual(width, default_width*.75)
        square["captionStyle"] = dict(bottom=.25, scale=.8)
        self.assertEqual(position()[1], round(.75*1080))
        del self.doc["captionStyle"]
        del square["captionStyle"]
        square["layouts"] = {"screen": dict(fit="cover")}
        self.assertEqual(position()[1], explicit)
        square["layouts"] = {"screen": dict(zoom={"from": 1, "to": 2})}
        self.assertEqual(position()[1], explicit)

    def test_caption_spanning_cut_invalidates_both_chapters(self):
        self.doc["canvas"] = dict(width=640, height=640)
        self.doc["captions"] = self.doc["captions"][:1]
        self.doc["captions"][0].update(start=285, end=315)
        screen, _, mic = self.doc["clips"][:3]
        self.doc["clips"] = [dict(screen, end=300), dict(screen, id="next", start=300), mic]
        first = self.success(range=[285, 315])
        self.doc["clips"][1]["layout"] = dict(fit="cover")
        changed = self.success(range=[285, 315])
        self.assertNotEqual(first["chapters"][0]["cacheKey"], changed["chapters"][0]["cacheKey"])
        self.assertEqual([c["reused"] for c in changed["chapters"]], [False, False])
        retry = self.success(range=[285, 315])
        self.assertEqual([c["reused"] for c in retry["chapters"]], [True, True])

    def test_clean_subtitle_error_and_rights(self):
        clean = self.success(captions="clean", range=[90, 240])
        subs = self.success("captions_export", range=[90, 240])
        vtt = self.root/subs["vttPath"]
        vtt.write_text(vtt.read_text().replace("01.000", "01.500"))
        wrong = self.run_tool("timeline_check", range=[90, 240], videoPath=clean["path"],
                              vttPath=subs["vttPath"])
        self.assertFalse(wrong["ok"], wrong)
        self.assertEqual(wrong["measured"]["vttErrorMs"], 500)
        srt = subs["srtPath"]
        path = self.root/srt
        path.write_text(path.read_text().replace("white", "red"))
        result = self.run_tool("timeline_check", range=[90, 240], videoPath=clean["path"], srtPath=srt)
        self.assertFalse(result["ok"], result)
        self.assertIn("captions", {f["code"] for f in result["findings"]})
        self.doc["assets"][0]["rightsStatus"] = "restrictedDoNotCopy"
        self.assertEqual(self.run_tool()["code"], "rights")

    def test_stems_withhold_restricted_roles(self):
        self.doc["assets"][2]["allowStems"] = False
        self.doc["tracks"].append(dict(id="bed", kind="audio", role="room", order=2))
        self.doc["clips"].append(dict(id="under", trackId="bed", assetId="reference.wav",
                                      start=0, end=75))
        receipt = self.item/"stems.json"
        result = self.success("timeline_stems", range=[0, 75], receiptPath=str(receipt))
        self.assertEqual(json.loads(receipt.read_text()), result)
        self.assertEqual(result["withheldRoles"], ["dialogue"])
        self.assertEqual([s["role"] for s in result["stems"]], ["room"])

    def test_recovery_and_scope(self):
        for target in ("state.json", "timeline_v1.json", "../other/receipt.json"):
            self.assertEqual(self.run_tool(receiptPath=f"production/demo/{target}")["code"], "bad_timeline")
        with patch.object(tr.shutil, "disk_usage") as disk:
            disk.return_value.free = 1
            self.assertEqual(self.run_tool()["code"], "disk_space")
        with patch.object(kit, "video_encoder", return_value={"name": None}):
            self.assertEqual(self.run_tool()["code"], "no_encoder")
        (self.item/"cancel").touch()
        self.assertEqual(self.run_tool(cancelPath="production/demo/cancel")["code"], "cancelled")
        self.assertEqual(self.run_tool(range=[-2, 8])["code"], "bad_timeline")
        self.doc["projectId"] = "wrong"
        self.assertEqual(self.run_tool()["code"], "bad_timeline")
        self.doc["projectId"] = "demo"
        self.doc["assets"][0]["sha256"] = "0"*64
        self.assertEqual(self.run_tool()["code"], "stale_source")
        self.doc["assets"][0]["path"] = "../another.mp4"
        self.assertEqual(self.run_tool()["code"], "bad_timeline")
        self.doc["assets"][0]["path"] = "missing.mp4"
        self.assertEqual(self.run_tool()["code"], "missing_input")

    def test_interrupt_after_chapter_and_resume(self):
        self.doc["canvas"] = dict(width=364, height=208)
        original = tr.Timeline.update
        stop = self.item/"stop"
        receipt = self.item/"restart.json"

        def interrupt(job, phase, done, total, message):
            if phase == "rendering" and done == 1:
                stop.touch()
            original(job, phase, done, total, message)

        args = dict(receiptPath=str(receipt), cancelPath=str(stop))
        with patch.object(tr.Timeline, "update", interrupt):
            self.assertEqual(self.run_tool(**args)["code"], "cancelled")
        self.assertFalse(receipt.exists())
        stop.unlink()
        result = self.success(**args)
        self.assertEqual([ch["reused"] for ch in result["chapters"]], [True, False, False])
        self.assertTrue((self.root/result["path"]).is_file())
        self.assertEqual(json.loads(receipt.read_text(encoding="utf8")), result)

    def test_fractional_clock(self):
        self.doc["rate"] = "30000/1001"
        self.doc["clips"] = [dict(id="still", start=0, end=120, trackId="main",
                                  generator=dict(type="color", props=dict(color="#259793"))),
                             dict(id="bed", start=0, end=120, trackId="speech", assetId="mic.wav")]
        self.doc["chapters"] = [dict(id=str(i), start=a, end=b)
                                for i, (a, b) in enumerate([(0, 23), (23, 67), (67, 81), (81, 120)])]
        self.doc["captions"] = []
        self.doc["canvas"] = dict(width=320, height=180)
        out = self.success()
        result = self.success("timeline_check", videoPath=out["path"])
        self.assertEqual(result["measured"]["frameError"], 0)
        self.assertAlmostEqual(out["durationSec"], 4.004, places=4)

    def test_graphics_and_layout(self):
        self.doc["captions"] = []
        self.doc["tracks"] = self.doc["tracks"][:2]
        self.doc["clips"] = []
        self.doc["chapters"] = [dict(id="one", start=0, end=150)]
        for i, kind in enumerate(("title", "card", "map", "diagram", "color", "lower_third", "label")):
            p = dict(title="Путь семени", subtitle="Рост растения",
                     labels=["Семя", "Корень", "Лист"], typography=dict(family="serif"))
            self.doc["clips"].append(dict(id=str(i), trackId="main" if i < 5 else "pip",
                                          start=i*30 if i < 5 else (i-1)*30-30,
                                          end=(i+1)*30 if i < 5 else (i-1)*30,
                                          generator=dict(type=kind, props=p)))
        for w, h in [(360, 640), (640, 360), (360, 360), (360, 450)]:
            self.doc["canvas"] = dict(width=w, height=h)
            self.success()

    def test_prop_driven_graphics_and_scripts(self):
        topics = [
            ("Kiln firing", "Turn clay into stone", ["Shape", "Dry", "Fire"], "serif"),
            ("Путь семени", "Рост растения", ["Семя", "Корень", "Лист"], "sans"),
            ("Aurora watch", "Read the night sky", ["East", "North", "West"], "mono"),
        ]
        palette = dict(background="#fef7e9", foreground="#251d37", accent="#8b2157",
                       panel="#efe5d0", node="#f4dcc8", decoration="#f4dcc8", grid="#cab5a3")
        for mode in ("title", "card", "lower_third", "label", "diagram", "map"):
            for shape in ((360, 640), (640, 360), (360, 360), (360, 450)):
                pixels = set()
                for title, sub, points, family in topics:
                    props = dict(title=title, subtitle=sub, points=points, palette=palette,
                                 typography=dict(family=family, scale=.95))
                    image = tr.graphic(dict(type=mode, props=props), *shape)
                    self.assertEqual(image.size, shape)
                    colors = image.getcolors(maxcolors=shape[0]*shape[1])
                    self.assertIn((37, 29, 55, 255), {color for _, color in colors})
                    pixels.add(image.tobytes())
                self.assertEqual(len(pixels), 3)
        for props, code in ((dict(title="天文学"), "unsupported_text"),
                            (dict(title="Stars", background="white", color="#eeeeee"), "contrast"),
                            (dict(title="Stars", fontFamily="../other"), "unsupported_font")):
            with self.assertRaises(kit.MediaStageError) as caught:
                tr.graphic(dict(type="title", props=props), 360, 450)
            self.assertEqual(caught.exception.code, code)


if __name__ == "__main__":
    unittest.main()
