"""Local illustrated artwork. Immutable page keys allow one-page revisions."""

from __future__ import annotations

import hashlib
import json
import math
import tempfile
from contextlib import ExitStack
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageOps

from creator_toolkit import MediaStageError, _pick_font
from packages import (
    checked_file,
    dependencies,
    digest,
    identifier,
    production_dir,
    safe_text,
    scoped,
    _safe_tree,
)


def _need(condition, message):
    if not condition:
        raise MediaStageError("design", message, "missing_input")


def _key(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()[:24]


def _asset(file, root, role, **extra):
    return dict(
        projectId=root.name,
        itemId=file.parent.parent.name,
        path=file.relative_to(root).as_posix(),
        sha256=digest(file),
        role=role,
        rightsStatus="creatorOwned",
        **extra,
    )


def _font(size, serif=False, bold=True):
    if serif:
        for path in (
            r"C:\Windows\Fonts\georgiab.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSerif-Bold.ttf",
        ):
            if Path(path).is_file():
                return ImageFont.truetype(path, size)
    return _pick_font(size, bold)


def _type(draw, text, box, color, minimum, maximum, serif=False, bold=True):
    """Fit complete words with measured glyph bounds. Never truncate copy."""
    left, top, width, height = box
    for size in range(maximum, minimum - 1, -2):
        font = _font(size, serif, bold)
        lines = []
        for paragraph in text.splitlines():
            line = ""
            for word in paragraph.split():
                proposed = (line + " " + word).strip()
                if line and draw.textlength(proposed, font=font) > width:
                    lines.append(line)
                    line = word
                else:
                    line = proposed
            lines.append(line)
        wrapped = "\n".join(lines)
        if (
            len(lines) > 2
            and any(len(line) <= 2 for line in lines)
            and size > minimum + 2
        ):
            continue
        spacing = round(size * 0.16)
        x, y, right, bottom = draw.multiline_textbbox(
            (0, 0), wrapped, font, spacing=spacing
        )
        if right - x <= width and bottom - y <= height:
            start = top + (height - bottom + y) // 2
            draw.multiline_text(
                (left - x, start - y), wrapped, color, font, spacing=spacing
            )
            return size, (left, start, left + right - x, start + bottom - y)
    raise MediaStageError(
        "legibility", "Shorten the wording so it fits at phone size.", "legibility"
    )


def _bridge(detail):
    # Draw at poster resolution, then resample once for smooth masonry edges.
    sky, ink, paper, sun = "#F4AB60", "#192D39", "#FCEBC8", "#FFF2C3"
    scene = Image.new("RGB", (1800, 1200), ink if detail else sky)
    draw = ImageDraw.Draw(scene)
    if detail:
        for x in range(0, 1800, 60):
            draw.line((x, 0, x, 1200), "#284754", 2)
        for y in range(0, 1200, 60):
            draw.line((0, y, 1800, y), "#284754", 2)
        # Section through a voussoir arch, with force arrows and a lifted key.
        for i in range(15):
            dy = -130 if i == 7 else 0

            def point(radius, edge):
                angle = math.pi * (1 + (i + edge) / 15)
                return 900 + radius * math.cos(angle), 897 + dy + radius * math.sin(
                    angle
                )

            draw.polygon(
                [
                    point(r, a)
                    for r, a in [(480, 0.02), (694, 0.02), (694, 0.98), (480, 0.98)]
                ],
                sky if i == 7 else paper,
            )
        for x in [205, 1380]:
            draw.rectangle((x, 905, x + 215, 1080), paper)
            draw.rectangle((x - 38, 1088, x + 253, 1132), paper)
        for direction in [-1, 1]:
            x = 900 + direction * 183
            draw.line((900, 534, x, 660), sky, 19)
            draw.polygon(
                [(x + direction * 45, 691), (x, 602), (x - direction * 53, 677)], sky
            )
        return scene
    draw.ellipse((932, 90, 1600, 758), sun)
    for dx, dy, scale in [(450, 210, 1), (633, 121, 0.75), (697, 283, 0.45)]:
        draw.line(
            [
                (dx - 75 * scale, dy),
                (dx - 23 * scale, dy + 10),
                (dx, dy + 32),
                (dx + 28 * scale, dy + 10),
                (dx + 75 * scale, dy),
            ],
            ink,
            10,
        )
    draw.polygon(
        [
            (0, 408),
            (225, 258),
            (520, 535),
            (811, 450),
            (1440, 750),
            (1800, 305),
            (1800, 950),
            (0, 950),
        ],
        "#BF5D43",
    )
    draw.polygon(
        [(0, 380), (449, 678), (1072, 821), (1800, 505), (1800, 962), (0, 962)],
        "#713C39",
    )
    draw.rectangle((0, 910, 1800, 1200), "#25767B")
    for i in range(35):
        x = (i * 331) % 1800
        y = 923 + (i * 53) % 269
        draw.line((x, y, x + 54 + i * 4, y), sky if 980 < x < 1520 else "#66AC9B", 7)
    draw.rectangle((0, 463, 1800, 503), ink)
    draw.rectangle((0, 513, 1800, 551), ink)
    for center in [0, 600, 1200, 1800]:
        draw.rectangle((center - 76, 545, center + 76, 988), ink)
        draw.rectangle((center - 92, 795, center + 92, 826), ink)
        draw.rectangle((center - 96, 953, center + 96, 990), ink)
    for x in [300, 900, 1500]:
        draw.arc((x - 309, 508, x + 309, 1126), 180, 360, ink, 85)
        for i in range(13):
            draw.arc(
                (x - 291, 526, x + 291, 1108),
                181 + i * 180 / 13,
                192 + i * 180 / 13,
                "#DB8C59",
                40,
            )
    return scene


def _journal(concept):
    ink, paper, accent, light = "#122B29", "#FFF7E4", "#FF683F", "#C3DBB7"
    scene = Image.new("RGB", (1800, 1200), light)
    draw = ImageDraw.Draw(scene)
    if concept == "calendar":
        for i, (x, y) in enumerate([(225, 150), (887, 300)]):
            draw.rounded_rectangle((x + 38, y + 47, x + 718, y + 817), 53, ink)
            draw.rounded_rectangle((x, y, x + 680, y + 770), 53, paper, ink, 10)
            draw.rounded_rectangle((x, y, x + 680, y + 201), 53, accent, ink, 10)
            draw.rectangle((x + 10, y + 100, x + 670, y + 189), accent)
            for tab in (147, 533):
                draw.rounded_rectangle(
                    (x + tab - 27, y - 62, x + tab + 27, y + 90), 27, ink
                )
            draw.text((x + 340, y + 443), str(i + 1), ink, _font(495), anchor="mm")
    elif concept == "route":
        route = [
            (181, 265),
            (1390, 265),
            (1390, 600),
            (400, 600),
            (400, 935),
            (1519, 935),
        ]
        draw.line(route, ink, 38, joint="curve")
        for x, y in route[:-1]:
            draw.ellipse((x - 62, y - 62, x + 62, y + 62), paper, ink, 22)
        draw.polygon([(1450, 785), (1670, 935), (1450, 1085)], accent, ink, 16)
    else:
        # Two signals drifting apart. The vertical marker is the reference.
        for row, offset in [(375, 0), (825, 200)]:
            draw.line((90, row, 1710, row), ink, 8)
            for x in range(116, 1701, 34):
                amplitude = 30 + 195 * math.exp(-(((x - 743 - offset) / 170) ** 2))
                height = int(amplitude * (0.42 + 0.58 * abs(math.sin(x * 0.38))))
                draw.rounded_rectangle(
                    (x - 10, row - height, x + 10, row + height), 10, ink
                )
        draw.line((743, 60, 743, 1140), accent, 16)
        draw.polygon([(706, 53), (780, 53), (743, 119)], accent)
    return scene


def _paint(page, size, source):
    w, h = size
    concept = page["concept"]
    dark = concept == "arch"
    background, ink = ("#192D39", "#FCEBC8") if dark else ("#FFF7E4", "#122B29")
    image = Image.new("RGB", size, background)
    draw = ImageDraw.Draw(image)
    margin = round(w * 0.06)
    landscape = w > h * 1.28
    story = h > w * 1.55
    safe = round(h * (0.13 if story else 0.065))
    if landscape:
        art_box = (round(w * 0.51), 0, w, h)
        text_box = (margin, safe, round(w * 0.41), h - 2 * safe)
    else:
        art_height = min(round(w * 0.65), round(h * 0.52))
        top = h - art_height - (safe if story else 0)
        art_box = (0, top, w, top + art_height)
        text_box = (margin, safe, w - 2 * margin, top - safe - round(h * 0.045))
    x, y, right, bottom = art_box
    art_size = (right - x, bottom - y)
    if source:
        with Image.open(source, formats=["PNG", "JPEG", "WEBP"]) as photo:
            _need(photo.width * photo.height <= 32000000, "Choose a smaller picture.")
            photo = ImageOps.exif_transpose(photo).convert("RGB")
            if page.get("fit") == "cover":
                art = ImageOps.fit(
                    photo, art_size, centering=page.get("focus", (0.5, 0.5))
                )
            else:
                art = ImageOps.pad(photo, art_size, color=background)
    else:
        scene = _bridge(dark) if concept in ("bridge", "arch") else _journal(concept)
        fill = "#192D39" if dark else scene.getpixel((0, 0))
        art = ImageOps.pad(scene, art_size, Image.Resampling.LANCZOS, color=fill)
        if concept == "bridge" and art_size[1] > art_size[0] * 2 / 3:
            horizon = (art_size[1] + round(art_size[0] * 2 / 3)) // 2
            ImageDraw.Draw(art).rectangle(
                (0, horizon, art.width, art.height), "#25767B"
            )
    image.paste(art, (x, y))
    tx, ty, tw, th = text_box
    body = page.get("body")
    header = round(th * 0.54) if body else th
    scale = w / 320
    title = _type(
        draw,
        page["title"],
        (tx, ty, tw, header),
        ink,
        math.ceil(scale * 17),
        round(w * (0.093 if landscape else 0.147)),
        concept == "bridge",
    )
    metrics = [title]
    if body:
        gap = round(th * 0.06)
        metrics.append(
            _type(
                draw,
                body,
                (tx, ty + header + gap, tw, th - header - gap),
                ink,
                math.ceil(scale * 11),
                round(w * 0.057),
                bold=False,
            )
        )
    return image, metrics


def _measure(file, size, metrics):
    with Image.open(file) as decoded:
        decoded.load()
        _need(decoded.size == size, "The picture dimensions changed.")
        scale = 320 / decoded.width
        thumb = decoded.resize(
            (320, round(decoded.height * scale)), Image.Resampling.LANCZOS
        )
        # Compare actual bright/dark pixels in each text region after downsampling.
        ratios = []
        for _, box in metrics:
            region = thumb.crop(tuple(round(n * scale) for n in box)).convert("L")
            lo, hi = region.getextrema()
            ratios.append(
                round(
                    (((hi / 255 + 0.055) / 1.055) ** 2.4 + 0.05)
                    / (((lo / 255 + 0.055) / 1.055) ** 2.4 + 0.05),
                    2,
                )
            )
        if min(ratios) < 4.5:
            raise MediaStageError(
                "legibility", "Increase phone text contrast.", "legibility"
            )
        return dict(
            width=size[0],
            height=size[1],
            phoneWidth=320,
            phoneTypePx=[round(pt * scale, 1) for pt, _ in metrics],
            minContrast=min(ratios),
            decoded=True,
        )


def visual_render(args, out_dir):
    item = production_dir(args, out_dir)
    folder = scoped(out_dir, args["itemId"], f"production/{item.name}/visuals")
    kind = args["kind"]
    _need(
        kind
        in ("cover", "thumbnail", "still", "feed", "carousel", "story", "document"),
        "Choose a supported picture format.",
    )
    defaults = {
        "thumbnail": (1280, 720),
        "still": (1080, 1080),
        "story": (1080, 1920),
        "cover": (1080, 1920),
    }
    w, h = defaults.get(kind, (1080, 1350))
    size = args.get("width", w), args.get("height", h)
    _need(
        all(type(n) is int and 320 <= n <= 4096 for n in size)
        and 0.5 <= size[0] / size[1] <= 2,
        "Check the picture dimensions.",
    )
    _need(
        kind != "story" or size[0] * 16 == size[1] * 9, "Use a vertical 9 by 16 Story."
    )
    fmt = args.get("format", "png").lower()
    _need(fmt in ("png", "jpeg", "jpg"), "Choose PNG or JPEG.")
    pages = args["pages"]
    _need(
        isinstance(pages, list) and 1 <= len(pages) <= 100, "Choose one to 100 pages."
    )
    _need(kind not in ("carousel", "document") or len(pages) > 1, "Add another slide.")
    _need(
        kind != "document" or len(pages) * math.prod(size) <= 48000000,
        "Use smaller pages for this document.",
    )
    _need(
        len({identifier(p["id"]) for p in pages}) == len(pages),
        "Each page needs its own ID.",
    )
    layout = {k: args[k] for k in ("projectId", "itemId", "kind", "pages")}
    layout.update(
        schema="creator-layout",
        schemaVersion=1,
        width=size[0],
        height=size[1],
        format=fmt,
    )
    for key in ("brief", "evidenceRefs", "series"):
        if key in args:
            layout[key] = args[key]
    assets, checks = [], []
    _safe_tree(layout)
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=folder) as scratch:
        for page in pages:
            _need(
                set(page)
                <= {
                    "id",
                    "title",
                    "body",
                    "altText",
                    "concept",
                    "caption",
                    "rationale",
                    "image",
                    "fit",
                    "focus",
                },
                "Check the page details.",
            )
            for field in ("title", "altText", "body", "caption", "rationale"):
                if field in page or field in ("title", "altText"):
                    safe_text(page[field])
            _need(
                len(page["title"]) <= 180 and len(page.get("body", "")) <= 500,
                "Shorten the page text for a phone screen.",
            )
            concept = page["concept"]
            _need(
                concept in ("arch", "bridge", "route", "signal", "calendar", "photo"),
                "Choose artwork or supply a cleared photo.",
            )
            _need(
                (concept == "photo") == ("image" in page),
                "Confirm which picture to use.",
            )
            focus = page.get("focus", [0.5, 0.5])
            _need(
                len(focus) == 2
                and all(0 <= v <= 1 for v in focus)
                and page.get("fit", "contain") in ("contain", "cover"),
                "Check the crop.",
            )
            source = (
                checked_file(out_dir, args["itemId"], page["image"])
                if "image" in page
                else None
            )
            if source:
                for dep in dependencies(page["image"]):
                    checked_file(out_dir, args["itemId"], dep)
            key = _key([2, size, fmt, page])
            file = scoped(folder, item.name, f"{key}.{fmt}")
            receipt = scoped(folder, item.name, f"{key}.json")
            reused = file.is_file() and receipt.is_file()
            if reused:
                info = json.loads(receipt.read_text("utf-8"))
                if digest(file) != info["sha256"]:
                    raise MediaStageError(
                        "design",
                        "A saved page changed. Restore the original.",
                        "stale_source",
                    )
                metrics = info["metrics"]
            else:
                image, metrics = _paint(page, size, source)
                temp = Path(scratch) / file.name
                image.save(temp, quality=95, subsampling=0)
                _measure(temp, size, metrics)
                temp.replace(file)
                info = dict(metrics=metrics, sha256=digest(file))
                temp.write_text(json.dumps(info), "utf-8")
                temp.replace(receipt)
            checks.append(
                dict(id=page["id"], reused=reused, **_measure(file, size, metrics))
            )
            assets.append(
                _asset(
                    file,
                    out_dir,
                    kind if kind not in ("carousel", "document") else "slide",
                    id=page["id"],
                    altText=page["altText"],
                )
            )
            if source:
                checked_file(out_dir, args["itemId"], page["image"])
                assets[-1]["dependencies"] = [page["image"]]
        base = folder / _key([layout, assets])
        layout_file = base.with_suffix(".layout.json")
        temp = Path(scratch) / "layout"
        temp.write_text(json.dumps(layout, ensure_ascii=False, indent=2), "utf-8")
        temp.replace(layout_file)
        result = dict(
            ok=True,
            files=[a["path"] for a in assets],
            assets=assets,
            checks=checks,
            layoutPath=layout_file.relative_to(out_dir).as_posix(),
            layoutAsset=_asset(layout_file, out_dir, "layout"),
        )
        if kind == "document":
            pdf = scoped(folder, item.name, base.name + ".pdf")
            checksum = scoped(folder, item.name, base.name + ".pdf.sha256")
            if pdf.exists() and checksum.exists():
                if digest(pdf) != checksum.read_text("ascii"):
                    raise MediaStageError(
                        "design", "The saved document changed.", "stale_source"
                    )
            else:
                with ExitStack() as stack:
                    images = [
                        stack.enter_context(Image.open(out_dir / file))
                        for file in result["files"]
                    ]
                    images[0].save(
                        temp,
                        "PDF",
                        save_all=True,
                        append_images=images[1:],
                        title=pages[0]["title"],
                        resolution=144,
                        quality=95,
                    )
                temp.replace(pdf)
                temp.write_text(digest(pdf), "ascii")
                temp.replace(checksum)
            result.update(
                pdfPath=pdf.relative_to(out_dir).as_posix(),
                pdfAsset=_asset(pdf, out_dir, "document"),
            )
        sources = [p["image"] for p in pages if "image" in p]
        if sources:
            result["layoutAsset"]["dependencies"] = sources
            if "pdfAsset" in result:
                result["pdfAsset"]["dependencies"] = sources
        return result
