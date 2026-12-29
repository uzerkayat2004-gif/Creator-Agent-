"""Run with python -m unittest discover -s test -p production_visuals_test.py."""

import copy
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zipfile

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
PROJECT = "studio"
ITEM = "field-notes"
SCOPE = dict(projectId=PROJECT, itemId=ITEM)
BRIDGE = dict(
    id="river",
    title="Roman bridges",
    family="type",
    altText="Large type reading Roman bridges.",
)
ARCH = dict(
    id="stone",
    title="Inside a Roman arch",
    family="split",
    body="How the stones meet",
    altText="Split headline about how stones meet.",
)
SLIDES = [
    dict(
        id="delay",
        title="Two days late",
        body="I held the release when the sound slipped out of sync.",
        family="type",
        altText="Two days late after a sync issue.",
    ),
    dict(
        id="drift",
        title="One clap was missing",
        body="The opening matched. At the end, I heard the clap after the hands met.",
        family="quote",
        altText="A late clap revealed the drift.",
    ),
    dict(
        id="check",
        title="Check both ends",
        body="Now I watch the first and last clap before I call a cut done.",
        family="split",
        altText="A reminder to check the first and last clap.",
    ),
]


def invoke(root, tool, **args):
    worker = ROOT / "toolkit/creator_toolkit.py"
    data = json.dumps(dict(outputDir=str(root), tool=tool, args={**SCOPE, **args}))
    result = subprocess.run(
        [sys.executable, "-X", "utf8", str(worker)],
        input=data,
        text=True,
        capture_output=True,
        check=True,
        timeout=90,
    )
    return json.loads(result.stdout)


def package(root, assets):
    variant = dict(
        destination="linkedin",
        accountRef="demo",
        format="document" if any(a["role"] == "document" for a in assets) else "post",
        revision=2,
        text="I lost two days to a sound check. Now I watch the last clap too.",
        title="Two days late",
        assets=assets,
        rawChat="excluded",
        memory="excluded",
    )
    return invoke(
        root,
        "package_build",
        variants=[variant],
        grants=[{**SCOPE, **asset, "allowExport": True} for asset in assets],
    )


class VisualTests(unittest.TestCase):
    def setUp(self):
        (ROOT / "build").mkdir(exist_ok=True)
        temp = tempfile.TemporaryDirectory(
            dir=ROOT / "build", prefix="production images "
        )
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name) / PROJECT

    def test_measured_cover_options_at_phone_width(self):
        for fmt, size in [
            ("short", (1080, 1920)), ("landscape", (1280, 720)),
            ("square", (1080, 1080)), ("feed", (1080, 1350)),
        ]:
            boxes = []
            for layout, title, subtitle in [
                ("editorial", "Night portraits", ""),
                ("spotlight", "Street lighting", "Night portraits"),
            ]:
                result = invoke(self.root, "generate_cover", layout=layout,
                                title=title, subtitle=subtitle, format=fmt)
                self.assertTrue(result["ok"], result)
                with Image.open(result["path"]) as image:
                    image.load()
                    self.assertEqual(image.size, size)
                checks = result["checks"]
                self.assertGreaterEqual(checks["minContrast"], 4.5)
                self.assertGreaterEqual(checks["phoneTypePx"][0], 17)
                self.assertGreaterEqual(min(checks["phoneTypePx"]), 11)
                text = [l for l in result["layout"]["layers"] if l["kind"] == "text"]
                self.assertEqual([l["text"] for l in text], list(filter(None, [title, subtitle])))
                boxes.append(text[0]["box"])
                for x, y, w, h in (l["box"] for l in text):
                    if fmt == "landscape":
                        self.assertTrue(80 <= x and x+w <= 920 and 95 <= y and y+h <= 850)
                    else:
                        self.assertTrue(95 <= x and x+w <= 845 and 175 <= y and y+h <= 760)
            self.assertNotEqual(*boxes)

    def test_reject_unrenderable_or_duplicate_covers_without_writing_png(self):
        for title, subtitle, code in [
            ("Sunrise", " SUNRISE!", "missing_input"),
            ("Sunrise", "日の出", "unsupported_script"),
            ("W" * 90, "", "legibility"),
            ("Sunrise", "W" * 90, "legibility"),
        ]:
            result = invoke(self.root, "generate_cover", layout="spotlight",
                            title=title, subtitle=subtitle)
            self.assertFalse(result["ok"], result)
            self.assertEqual(result["code"], code)
        self.assertFalse(list(self.root.glob("*.png")))

    def render(self, kind, pages, **kwargs):
        result = invoke(self.root, "visual_render", kind=kind, pages=pages, **kwargs)
        self.assertTrue(result["ok"], result)
        for file, check in zip(result["files"], result["checks"]):
            with Image.open(self.root / file) as image:
                image.load()
                self.assertEqual(image.size, (check["width"], check["height"]))
                self.assertGreater(check["minContrast"], 4.5)
                self.assertGreaterEqual(check["phoneTypePx"][0], 17)
                self.assertGreater(len(image.getcolors(image.width * image.height)), 80)
        return result

    def test_arbitrary_subjects_and_layouts(self):
        def page(key, family, title, description, **options):
            return dict(
                id=key, family=family, title=title, altText=description, **options
            )

        self.render(
            "cover",
            [
                page(
                    "bake",
                    "number",
                    "My pizza dough",
                    "A pizza dough formula using 70 percent water relative to flour.",
                    number="70%",
                ),
                page(
                    "stretch",
                    "type",
                    "Air in the crust",
                    "Keep air inside the rim when stretching dough.",
                    body="Press the centre. Leave the rim alone.",
                ),
            ],
            style=dict(
                background="#291E17",
                ink="#FFF2D6",
                accent="#FFBE60",
                type="serif",
                mark="OVEN NOTES",
            ),
        )
        self.render(
            "thumbnail",
            [
                page(
                    "pricing",
                    "comparison",
                    "Studio pricing",
                    "Two rates for half-day and full-day jobs.",
                    items=["Half day\n$320", "Full day\n$560"],
                )
            ],
            style=dict(ink="#0D2236", background="#E4F5FF", accent="#80EDCA"),
        )
        self.render(
            "still",
            [
                page(
                    "clay",
                    "quote",
                    "“A bowl starts with a steady hand.”",
                    "Advice from a ceramics journal.",
                    body="From my pottery journal",
                )
            ],
            style=dict(ink="#FAEDE4", background="#782F24", accent="#FFB29A"),
        )
        self.render(
            "feed",
            [
                page(
                    "rain",
                    "chart",
                    "Rainfall in mm",
                    "Rainfall rose from 18 to 42 millimetres in April and fell to 31 in May.",
                    labels=["Mar", "Apr", "May"],
                    values=[18, 42, 31],
                )
            ],
            style=dict(
                background="#131645",
                ink="#F5F2FF",
                accent="#A7B8FF",
                type="mono",
                mark="RAIN LOG",
            ),
        )
        self.render(
            "story",
            [
                page(
                    "tempo",
                    "split",
                    "Slow guitar",
                    "Start the guitar exercise at sixty beats per minute.",
                    body="Start at 60 BPM.",
                ),
                page(
                    "fret",
                    "steps",
                    "Clean chords",
                    "Practice the change from G to C.",
                    items=["Play G", "Release slowly", "Land on C"],
                ),
            ],
            format="jpeg",
            style=dict(palette="crimson"),
        )
        self.render(
            "carousel",
            [
                page(
                    "plant",
                    "type",
                    "Balcony basil",
                    "A guide to pinching young basil.",
                    body="Find a pair of leaves.",
                ),
                page(
                    "snip",
                    "steps",
                    "The first cut",
                    "Pinch above a pair of leaves.",
                    items=["Find two leaves", "Pinch above them", "Leave both buds"],
                ),
            ],
            style=dict(palette="emerald", mark="WINDOW GARDEN"),
        )
        self.render(
            "still",
            [
                page(
                    "chess",
                    "custom",
                    "Knight fork",
                    "A dark knight attacks two targets on a small board.",
                    layers=[
                        dict(
                            kind="text",
                            text="Knight fork",
                            headline=True,
                            box=[60, 50, 880, 190],
                            align="center",
                        ),
                        *[
                            dict(
                                kind="rect",
                                color="#AAC5AF" if (i + j) % 2 else "#F2F1D4",
                                box=[180 + i * 128, 267 + j * 128, 128, 128],
                            )
                            for i in range(5)
                            for j in range(5)
                        ],
                        dict(
                            kind="path",
                            points=[
                                [372, 331],
                                [372, 587],
                                [500, 587],
                                [628, 587],
                                [628, 331],
                            ],
                            stroke=14,
                            color="#183E31",
                        ),
                        *[
                            dict(
                                kind="ellipse",
                                box=[x - 42, 289, 84, 84],
                                color="accent",
                            )
                            for x in (372, 628)
                        ],
                        dict(
                            kind="polygon",
                            points=[
                                [450, 627],
                                [487, 563],
                                [462, 573],
                                [457, 552],
                                [514, 522],
                                [537, 567],
                                [535, 627],
                            ],
                            color="ink",
                        ),
                        dict(
                            kind="icon",
                            icon="check",
                            box=[864, 805, 90, 78],
                            color="ink",
                        ),
                    ],
                )
            ],
            style=dict(background="#EBE8D7", ink="#152B22", accent="#C04318"),
        )
        self.render(
            "feed",
            [
                page(
                    "mend",
                    "steps",
                    "A loose button",
                    "Thread a needle and sew a loose button back in place.",
                    items=["Thread the needle", "Stitch each hole", "Knot underneath"],
                )
            ],
            style=dict(
                background="#F8E5EB", ink="#331024", accent="#9D285D", type="serif"
            ),
        )

    def test_no_boxes_or_unplanned_art(self):
        for title in ("संगीत", "مرحبا", "朝ごはん"):
            reply = invoke(
                self.root,
                "visual_render",
                kind="cover",
                pages=[dict(BRIDGE, title=title)],
            )
            self.assertEqual(reply["code"], "unsupported_script")
        for pages in [
            [dict(id="plain", title="A subject", altText="A subject")],
            [BRIDGE, dict(BRIDGE, id="second", title="Same composition")],
            [dict(BRIDGE, family="chart", values=[2, 3], labels=["A"])],
            [
                dict(
                    BRIDGE,
                    family="custom",
                    layers=[
                        dict(kind="text", text=BRIDGE["title"], box=[500, 0, 700, 900])
                    ],
                )
            ],
        ]:
            self.assertFalse(
                invoke(self.root, "visual_render", kind="cover", pages=pages)["ok"]
            )
        self.assertFalse(
            invoke(
                self.root,
                "visual_render",
                kind="cover",
                pages=[BRIDGE],
                style={"background": "#FFFFFF", "ink": "#EEEEEE"},
            )["ok"]
        )

    def test_covers_and_revise_one(self):
        before = self.render("cover", [BRIDGE, ARCH])
        self.assertNotEqual(*[asset["sha256"] for asset in before["assets"]])
        layout = json.loads((self.root / before["layoutPath"]).read_text("utf-8"))
        layout["pages"][0]["title"] = "Three stone arches"
        after = invoke(self.root, "visual_render", **layout)
        self.assertEqual(after["assets"][1], before["assets"][1])
        self.assertNotEqual(after["assets"][0], before["assets"][0])
        self.assertTrue(after["checks"][1]["reused"])
        self.assertTrue((self.root / before["files"][0]).exists())

    def test_ordered_document_revise_slide_and_caption(self):
        first = self.render("document", SLIDES)
        originals = {
            p: p.read_bytes() for p in (self.root / first["pdfPath"]).parent.iterdir()
        }
        slides = copy.deepcopy(SLIDES)
        slides[1].update(title="A late clap", caption="The opening alone fooled me.")
        final = self.render("document", slides)
        self.assertEqual([c["reused"] for c in final["checks"]], [True, False, True])
        self.assertEqual(
            [a["id"] for a in final["assets"]], ["delay", "drift", "check"]
        )
        self.assertNotEqual(first["pdfPath"], final["pdfPath"])
        self.assertTrue(all(p.read_bytes() == b for p, b in originals.items()))
        doc = (self.root / final["pdfPath"]).read_bytes()
        self.assertEqual(doc.count(b"/Type /Page\n"), 3)
        result = package(
            self.root, [*final["assets"], final["pdfAsset"], final["layoutAsset"]]
        )
        self.assertTrue(result["ok"], result)
        self.assertNotIn("excluded", json.dumps(result))
        fresh = self.root.parent / "fresh" / PROJECT
        fresh.mkdir(parents=True)
        zip_bytes = (self.root / result["path"]).read_bytes()
        self.assertNotIn(self.root.as_posix().encode(), zip_bytes)
        (fresh / "import.zip").write_bytes(zip_bytes)
        opened = invoke(fresh, "package_open", path="import.zip")
        self.assertTrue(opened["ok"], opened)
        self.assertEqual(opened["manifest"], result["manifest"])
        for f in opened["manifest"]["files"]:
            actual = (fresh / opened["path"] / f["path"]).read_bytes()
            self.assertEqual(hashlib.sha256(actual).hexdigest(), f["sha256"])
        (self.root / final["pdfPath"]).write_bytes(b"modified")
        retry = invoke(self.root, "visual_render", kind="document", pages=slides)
        self.assertEqual(retry["code"], "stale_source")

    def test_story_feed_and_approved_photo(self):
        story = self.render("story", SLIDES[:2], format="jpeg")
        with Image.open(self.root / story["files"][0]) as im:
            self.assertEqual(im.size, (1080, 1920))
            self.assertEqual(im.format, "JPEG")
        still = self.render("still", [SLIDES[0]])
        page = dict(
            BRIDGE,
            family="bleed",
            image=still["assets"][0],
            title="A timing lesson",
            altText="A poster on delayed sound.",
        )
        cropped = invoke(self.root, "visual_render", kind="feed", pages=[page])
        self.assertFalse(cropped["ok"])
        self.assertIn("contain", cropped["error"])
        page.update(
            family="annotated",
            body="Check the last clap too.",
            points=[
                [710, 705],
                [710, 545],
                [655, 545],
                [674, 530],
                [655, 545],
                [674, 560],
            ],
        )
        feed = self.render("feed", [page])
        nested = dict(
            feed["assets"][0],
            dependencies=[dict(still["assets"][0], dependencies=[story["assets"][0]])],
        )
        self.assertFalse(package(self.root, [nested, still["assets"][0]])["ok"])
        permitted = package(self.root, [nested, still["assets"][0], story["assets"][0]])
        self.assertTrue(permitted["ok"], permitted)
        self.assertTrue(invoke(self.root, "package_open", path=permitted["path"])["ok"])
        page["image"]["rightsStatus"] = "permittedReference"
        result = invoke(self.root, "visual_render", kind="feed", pages=[page])
        self.assertEqual(result["code"], "rights")

    def test_missing_photo_and_overflow_are_not_finished_art(self):
        for page in [
            dict(BRIDGE, family="bleed"),
            dict(BRIDGE, title="longword" * 18),
        ]:
            result = invoke(self.root, "visual_render", kind="cover", pages=[page])
            self.assertFalse(result["ok"])

    def test_scope_rights_and_tampering(self):
        result = self.render("thumbnail", [BRIDGE, ARCH])
        asset = result["assets"][0]
        for change in [
            dict(path="../other/p.png"),
            dict(path="production/other/p.png"),
            dict(rightsStatus="unknownReviewRequired"),
            dict(sha256="0" * 64),
        ]:
            self.assertFalse(package(self.root, [dict(asset, **change)])["ok"])
        row = dict(
            destination="youtube",
            accountRef="demo",
            text="Test",
            revision=1,
            format="thumbnail",
            assets=[asset],
        )
        for change in [
            dict(allowExport=False),
            dict(projectId="other"),
            dict(itemId="other"),
        ]:
            grant = {**asset, **SCOPE, "allowExport": True, **change}
            self.assertFalse(
                invoke(self.root, "package_build", variants=[row], grants=[grant])["ok"]
            )
        for text in [r"C:\Users\sample\private", "/home/private/note", "api_key=fake"]:
            self.assertFalse(
                invoke(
                    self.root,
                    "package_build",
                    variants=[dict(row, format="post", text=text, assets=[])],
                )["ok"]
            )
        good = package(self.root, [asset])
        with zipfile.ZipFile(self.root / good["path"]) as src, zipfile.ZipFile(
            self.root / "bad.zip", "w"
        ) as dst:
            for name in src.namelist():
                data = src.read(name)
                if name == "manifest.json":
                    manifest = json.loads(data)
                    manifest["variants"][0]["thumbnail"] = "../outside.png"
                    data = json.dumps(manifest).encode()
                dst.writestr(name, data)
        self.assertFalse(invoke(self.root, "package_open", path="bad.zip")["ok"])
        with zipfile.ZipFile(self.root / good["path"], "a") as archive:
            archive.writestr("../foreign", "outside")
        self.assertFalse(invoke(self.root, "package_open", path=good["path"])["ok"])
        self.assertFalse((self.root / "foreign").exists())

    def test_timeline_relink_and_copy(self):
        file = self.root / f"production/{ITEM}/timeline_v1.json"
        file.parent.mkdir(parents=True)
        edit = dict(
            **SCOPE,
            schema="creator-timeline",
            schemaVersion=1,
            version=1,
            rate="30/1",
            sampleRate=48000,
            reason="excluded",
            chat="excluded",
            clips=[
                dict(id="c", trackId="t", start=0, end=30, sourceIn="1/2", assetId="a")
            ],
            assets=[
                dict(
                    id="a",
                    path="inputs/private-name.mp4",
                    sha256="a" * 64,
                    rightsStatus="creatorOwned",
                    kind="video",
                )
            ],
        )
        file.write_text(json.dumps(edit), "utf-8")
        asset = dict(
            path=file.relative_to(self.root).as_posix(),
            role="timeline",
            sha256=hashlib.sha256(file.read_bytes()).hexdigest(),
            rightsStatus="creatorOwned",
        )
        result = package(self.root, [asset])
        self.assertTrue(result["ok"], result)
        with zipfile.ZipFile(self.root / result["path"]) as archive:
            timeline = archive.read("media/0001-timeline.json")
            self.assertNotIn(b"private-name", timeline)
            self.assertNotIn(b"excluded", timeline)
            self.assertEqual(json.loads(timeline)["clips"][0]["sourceIn"], "1/2")
            self.assertIn(b"relink/source-001", timeline)


if __name__ == "__main__":
    unittest.main()
