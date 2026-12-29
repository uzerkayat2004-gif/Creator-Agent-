"""Local illustrated artwork. Immutable page keys allow one-page revisions."""

from __future__ import annotations

import hashlib
import json
import math
import re
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path

from PIL import Image, ImageColor, ImageDraw, ImageFont, ImageOps

from creator_toolkit import COVER_PALETTES, MediaStageError, _pick_font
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


def _font(size, face, bold):
    if face == "sans":
        return _pick_font(size, bold)
    family, filename = {
        "serif": ("DejaVuSerif", "georgiab" if bold else "georgia"),
        "mono": ("DejaVuSansMono", "consolab" if bold else "consola"),
    }[face]
    for path in (
        Path(r"C:\Windows\Fonts") / (filename + ".ttf"),
        Path("/usr/share/fonts/truetype/dejavu")
        / (family + ("-Bold" if bold else "") + ".ttf"),
    ):
        if path.is_file():
            return ImageFont.truetype(str(path), size)
    _need(False, "Install the selected typeface or choose sans.")


def _type(draw, text, box, color, minimum, maximum, face, bold, align):
    """Fit complete words; the bundled Latin templates cannot shape every script."""
    safe_text(text)
    _need(len(text) <= 500, "Shorten the text layer.")
    if not all(
        c == "\n" or " " <= c <= "~" or "\u00a1" <= c <= "\u00ff" or c in "“”‘’–—…•€"
        for c in text
    ):
        raise MediaStageError(
            "design",
            "This writing system or symbol needs a matching font and shaping support. Supply a cleared image of the lettering.",
            "unsupported_script",
        )
    left, top, width, height = box
    for size in range(maximum, minimum - 1, -2):
        font = _font(size, face, bold)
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
        spacing = round(size * 0.13)
        x, y, right, bottom = draw.multiline_textbbox(
            (0, 0), wrapped, font, spacing=spacing, align=align
        )
        if right - x <= width and bottom - y <= height:
            start = top + (height - bottom + y) // 2
            margin = width - (right - x)
            left += {"center": margin // 2, "right": margin, "left": 0}[align]
            draw.multiline_text(
                (left - x, start - y),
                wrapped,
                color,
                font,
                spacing=spacing,
                align=align,
            )
            return size, (left, start, left + right - x, start + bottom - y)
    raise MediaStageError(
        "legibility", "Shorten the wording so it fits at phone size.", "legibility"
    )


def _luminance(rgb):
    def linear(c):
        v = c / 255
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4

    return sum(linear(c) * weight for c, weight in zip(rgb, (0.2126, 0.7152, 0.0722)))


def _contrast(a, b):
    lo, hi = sorted((_luminance(a), _luminance(b)))
    return (hi + 0.05) / (lo + 0.05)


def _color(value):
    _need(
        isinstance(value, str) and re.fullmatch("#[0-9A-Fa-f]{6}", value),
        "Use a six-digit hex color.",
    )
    return ImageColor.getrgb(value)


def _style(style):
    _need(
        isinstance(style, dict)
        and set(style) <= {"palette", "background", "ink", "accent", "type", "mark"},
        "Check the style settings.",
    )
    palette = style.get("palette", "paper")
    _need(palette in COVER_PALETTES, "Choose a saved palette or hex colors.")
    base, _, accent, _ = COVER_PALETTES[palette]
    colors = {
        "background": base,
        "ink": (20, 24, 36) if palette == "paper" else (246, 247, 251),
        "accent": accent,
    }
    for key in colors:
        if key in style:
            colors[key] = _color(style[key])
    _need(
        _contrast(colors["background"], colors["ink"]) >= 4.5,
        "Choose stronger text contrast.",
    )
    colors["onAccent"] = max(
        [(0, 0, 0), (255, 255, 255)], key=lambda ink: _contrast(ink, colors["accent"])
    )
    _need(
        style.get("type", "sans") in ("sans", "serif", "mono"),
        "Choose sans, serif or mono.",
    )
    if "mark" in style:
        safe_text(style["mark"])
    return colors


def _composition(page):
    """Templates and the authoring API use the same 1000 by 1000 relative grid."""
    family = page.get("family")
    title = page["title"]
    body = page.get("body")

    def text(value, box, **options):
        return dict(kind="text", text=value, box=box, **options)

    def rect(box, color="accent"):
        return dict(kind="rect", box=box, color=color)

    def photo(box, fit):
        return dict(kind="image", box=box, fit=fit)

    def headline(box, **options):
        return text(title, box, headline=True, **options)

    layers = []
    if family == "custom":
        layers = page.get("layers")
        _need(
            isinstance(layers, list)
            and 1 <= len(layers) <= 60
            and any(
                l.get("kind") in ("text", "number") and l.get("text") == title
                for l in layers
            ),
            "Supply a grid composition including the title.",
        )
        for layer in layers:
            _need(
                set(layer)
                <= {
                    "kind",
                    "box",
                    "color",
                    "text",
                    "face",
                    "bold",
                    "headline",
                    "maxSize",
                    "align",
                    "points",
                    "stroke",
                    "icon",
                    "fit",
                    "labels",
                    "values",
                },
                "Check the custom layer properties.",
            )
        return layers.copy()
    _need("layers" not in page, "Choose custom for editable layers.")
    if family == "type":
        layers = [
            rect([65, 135, 255, 22]),
            headline([60, 195, 880, 470 if body else 615]),
        ]
        if body:
            layers.append(text(body, [65, 700, 860, 175], bold=False, maxSize=62))
    elif family == "number":
        value = page.get("number")
        _need(
            isinstance(value, str) and re.search(r"[0-9]", value),
            "Supply a number and its meaning.",
        )
        layers = [
            rect([0, 0, 1000, 555]),
            dict(
                kind="number",
                text=value,
                box=[55, 95, 890, 405],
                color="onAccent",
                align="center",
            ),
            headline([65, 600, 870, 265], align="center"),
        ]
    elif family == "quote":
        _need(body, "Add the speaker or source.")
        layers = [
            rect([67, 130, 18, 695]),
            headline([135, 125, 800, 495], face="serif"),
            text(body, [140, 670, 775, 145], bold=False, maxSize=57),
        ]
    elif family == "comparison":
        values = page.get("items", [])
        _need(
            isinstance(values, list) and len(values) == 2,
            "Supply two sides to compare.",
        )
        layers = [
            headline([60, 110, 880, 210]),
            rect([0, 390, 495, 510]),
            rect([505, 390, 495, 510], "ink"),
            text(
                values[0],
                [40, 430, 410, 420],
                color="onAccent",
                align="center",
                maxSize=94,
            ),
            text(
                values[1],
                [550, 430, 410, 420],
                color="background",
                align="center",
                maxSize=94,
            ),
        ]
    elif family == "steps":
        items = page.get("items", [])
        _need(
            isinstance(items, list) and 2 <= len(items) <= 5,
            "Supply two to five short steps.",
        )
        layers = [headline([65, 90, 870, 200])]
        spacing = 550 // len(items)
        for i, value in enumerate(items):
            y = 335 + i * spacing
            layers.extend(
                [
                    rect([65, y, 124, spacing - 18]),
                    text(
                        str(i + 1),
                        [70, y, 114, spacing - 18],
                        color="onAccent",
                        align="center",
                        maxSize=82,
                    ),
                    text(value, [235, y, 705, spacing - 18], maxSize=72),
                ]
            )
    elif family == "chart":
        layers = [
            headline([60, 100, 880, 205]),
            dict(
                kind="chart",
                box=[60, 370, 880, 490],
                values=page.get("values"),
                labels=page.get("labels"),
            ),
        ]
    elif family == "annotated":
        _need(body, "Supply an annotation.")
        layers = [
            headline([60, 95, 880, 170]),
            photo([55, 295, 890, 355], "contain"),
            rect([55, 705, 890, 170]),
            text(body, [95, 720, 815, 140], color="onAccent", maxSize=60),
        ]
        points = page.get("points")
        _need(points and len(points) >= 2, "Point to the feature on the screenshot.")
        layers.append(dict(kind="path", points=points, stroke=10))
    elif family == "bleed":
        layers = [
            photo([0, 0, 1000, 1000], "cover"),
            rect([0, 565, 860, 300], "background"),
            headline([42, 592, 780, 250]),
        ]
    elif family == "split":
        layers = [
            rect([0, 0, 488, 1000]),
            headline([45, 115, 402, 735], color="onAccent"),
        ]
        if "image" in page:
            layers.append(photo([488, 0, 512, 1000], page.get("fit", "contain")))
        else:
            _need(body, "Add the other half of the split.")
            layers.append(text(body, [530, 130, 420, 715], bold=False, maxSize=76))
    else:
        _need(
            False,
            "Provide a layout family with content, custom layers or an approved image.",
        )
    return layers


def _box(box, size):
    _need(
        isinstance(box, list)
        and len(box) == 4
        and all(type(v) is int and 0 <= v <= 1000 for v in box),
        "Check the grid box.",
    )
    x, y, w, h = box
    _need(
        w > 0 and h > 0 and x + w <= 1000 and y + h <= 1000,
        "Keep layers inside the grid.",
    )
    return tuple(round(v * size[i % 2] / 1000) for i, v in enumerate(box))


def _chart(layer):
    values, labels = layer.get("values"), layer.get("labels")
    _need(
        isinstance(values, list)
        and isinstance(labels, list)
        and 2 <= len(values) == len(labels) <= 5
        and all(type(v) in (int, float) and 0 <= v <= 1e12 for v in values)
        and max(values) > 0,
        "Supply matching labels and nonnegative chart values.",
    )
    x, y, w, h = _box(layer.get("box"), (1000, 1000))
    gap = w // len(values)
    for i, (label, v) in enumerate(zip(labels, values)):
        height = round(0.62 * h * v / max(values))
        left = x + i * gap
        if height:
            yield dict(
                kind="rect",
                box=[
                    left + gap // 8,
                    y + round(0.8 * h) - height,
                    gap * 3 // 4,
                    height,
                ],
                color=layer.get("color", "accent"),
            )
        for value, top in [
            (str(v), y + round(0.8 * h) - height - round(0.18 * h)),
            (label, y + round(0.82 * h)),
        ]:
            yield dict(
                kind="text",
                box=[left, top, gap, round(0.18 * h)],
                text=value,
                align="center",
                maxSize=55,
            )


_ICONS = {
    "check": [[0, 520], [360, 900], [1000, 90]],
    "arrow": [[0, 500], [980, 500], [600, 90], [980, 500], [600, 910]],
    "plus": [[500, 0], [500, 1000], [500, 500], [0, 500], [1000, 500]],
    "cross": [[0, 0], [1000, 1000], [500, 500], [1000, 0], [0, 1000]],
}


def _paint(page, size, source, style):
    colors = _style(style)
    image = Image.new("RGB", size, colors["background"])
    draw = ImageDraw.Draw(image)
    layers = _composition(page)
    if style.get("mark"):
        layers.extend(
            [
                dict(kind="rect", box=[40, 908, 920, 76], color="background"),
                dict(
                    kind="text", box=[60, 912, 880, 65], text=style["mark"], maxSize=42
                ),
            ]
        )
    expanded = []
    for layer in layers:
        if layer["kind"] == "chart":
            expanded.extend(_chart(layer))
        else:
            expanded.append(layer)
    _need(
        bool(source) == any(l["kind"] == "image" for l in expanded),
        "Provide a cleared picture for the image slot.",
    )
    metrics = []
    text_regions = []
    for layer in expanded:
        kind = layer["kind"]
        _need(
            kind
            in (
                "text",
                "number",
                "image",
                "rect",
                "ellipse",
                "path",
                "polygon",
                "icon",
            ),
            "Choose a supported layer.",
        )
        color = layer.get("color", "ink" if kind in ("text", "number") else "accent")
        fill = colors[color] if color in colors else _color(color)
        if kind in ("path", "polygon", "icon"):
            points = layer.get("points")
            if kind == "icon":
                x, y, w, h = _box(layer.get("box"), (1000, 1000))
                _need(
                    layer.get("icon") in _ICONS, "Choose check, arrow, cross or plus."
                )
                points = [
                    [x + round(u * w / 1000), y + round(v * h / 1000)]
                    for u, v in _ICONS[layer["icon"]]
                ]
            _need(
                isinstance(points, list)
                and (3 if kind == "polygon" else 2) <= len(points) <= 200
                and all(
                    isinstance(p, list)
                    and len(p) == 2
                    and all(type(n) is int and 0 <= n <= 1000 for n in p)
                    for p in points
                ),
                "Use grid points inside the page.",
            )
            pixels = [
                (round(x * size[0] / 1000), round(y * size[1] / 1000))
                for x, y in points
            ]
            if kind == "polygon":
                draw.polygon(pixels, fill=fill)
            else:
                stroke = layer.get("stroke", 12)
                _need(
                    type(stroke) is int and 1 <= stroke <= 100,
                    "Check the line thickness.",
                )
                draw.line(
                    pixels,
                    fill=fill,
                    width=max(1, round(stroke * size[0] / 1000)),
                    joint="curve",
                )
            continue
        x, y, w, h = _box(layer.get("box"), size)
        bounds = (x, y, x + w - 1, y + h - 1)
        if kind in ("rect", "ellipse"):
            (draw.rectangle if kind == "rect" else draw.ellipse)(bounds, fill=fill)
        elif kind == "image":
            with Image.open(source, formats=["PNG", "JPEG", "WEBP"]) as photo:
                _need(
                    photo.width * photo.height <= 32000000, "Choose a smaller picture."
                )
                photo = ImageOps.exif_transpose(photo).convert("RGB")
                fit = layer.get("fit", "contain")
                _need(fit in ("contain", "cover"), "Choose an image fit.")
                _need(
                    fit != "cover" or source.parent.name != "visuals",
                    "Use contain for a finished page so its text stays inside the frame.",
                )
                art = (
                    ImageOps.fit(photo, (w, h), centering=page.get("focus", (0.5, 0.5)))
                    if fit == "cover"
                    else ImageOps.pad(photo, (w, h), color=colors["background"])
                )
                image.paste(art, (x, y))
        else:
            face = layer.get("face", style.get("type", "sans"))
            align = layer.get("align", "left")
            maximum = layer.get("maxSize", 600 if kind == "number" else 195)
            _need(
                face in ("sans", "mono", "serif")
                and align in ("left", "center", "right")
                and type(maximum) is int
                and 30 <= maximum <= 900,
                "Check the text settings.",
            )
            minimum = math.ceil(
                size[0]
                * (17 if layer.get("headline") or kind == "number" else 11)
                / 320
            )
            if kind == "number":
                _need(
                    re.search("[0-9]", safe_text(layer.get("text"))),
                    "Supply a numeral.",
                )
            metric = _type(
                draw,
                layer.get("text"),
                (x, y, w, h),
                fill,
                minimum,
                round(maximum * size[0] / 1000),
                face,
                layer.get("bold", True),
                align,
            )
            metrics.append(metric)
            text_regions.append(
                hashlib.sha256(image.crop(metric[1]).tobytes()).digest()
            )
    _need(metrics, "Add a readable headline.")
    for (_, box), text_region in zip(metrics, text_regions):
        _need(
            hashlib.sha256(image.crop(box).tobytes()).digest() == text_region,
            "Move the overlapping layer away from the text.",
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


def render_cover(args, out_dir):
    """Use the same measured text layers as the editable artwork renderer."""
    sizes = {
        "short": (1080, 1920), "landscape": (1280, 720),
        "square": (1080, 1080), "feed": (1080, 1350),
    }
    size = sizes.get(args.get("format", "short"))
    layout = args.get("layout", "editorial")
    _need(size and layout in ("editorial", "spotlight"), "Choose a cover layout and format.")
    _need(not args.get("badge") and not args.get("backgroundImage"),
          "Omit the badge and photo for this layout.")
    title = args["title"].strip()
    subtitle = args.get("subtitle", "").strip()
    def key(text):
        return " ".join(re.findall(r"[^\W_]+", text.casefold()))

    _need(key(title) and (not subtitle or key(subtitle) != key(title)),
          "Use distinct cover wording.")
    style = {"palette": args.get("palette", "twilight")}
    wide = size[0] > size[1]
    # All live text stays inside the upper/lower player chrome and right rail.
    x, width = (80, 840) if wide else (95, 750)
    top, bottom = (95, 850) if wide else (175, 760)
    deck = (190 if wide else 140) if subtitle else 0
    spotlight = layout == "spotlight"
    if spotlight:
        layers = [
            dict(kind="rect", box=[0, 0, 1000, 1000], color="accent"),
            dict(kind="rect", box=[0, 0, 1000, 48], color="background"),
        ]
        if not wide:
            for diameter, color in [(185, "background"), (112, "accent")]:
                w = round(diameter * size[1] / size[0])
                layers.append(dict(kind="ellipse", color=color,
                                   box=[825 - w // 2, 890 - diameter // 2, w, diameter]))
        top += deck
    else:
        layers = [
            dict(kind="rect", box=[x, top - 54, 195, 16]),
            dict(kind="rect", box=[0, 895, 1000, 105]),
            dict(kind="polygon", points=[[640, 895], [1000, 855 if wide else 790], [1000, 895]]),
        ]
        bottom -= deck
    layers.append(dict(
        kind="text", text=title, box=[x, top, width, bottom - top],
        color="onAccent" if spotlight else "ink", headline=True,
        align="center" if spotlight else "left", maxSize=145,
    ))
    if subtitle:
        layers.append(dict(
            kind="text", text=subtitle, maxSize=55,
            box=[x, top - deck if spotlight else bottom + 20, width, deck - 20],
            color="onAccent" if spotlight else "ink",
            align="center" if spotlight else "left", bold=False,
        ))
    page = dict(family="custom", title=title, layers=layers)
    for bold in ([True, False] if subtitle else [True]):
        _need(getattr(_pick_font(48, bold), "size", None) == 48,
              "Install a scalable font for cover lettering.")
    image, metrics = _paint(page, size, None, style)
    path = out_dir / f"cover-{layout}-{time.time_ns()}.png"
    with tempfile.TemporaryDirectory(dir=out_dir) as scratch:
        temp = Path(scratch) / path.name
        image.save(temp, "PNG")
        checks = _measure(temp, size, metrics)
        temp.rename(path)
    return dict(
        ok=True, path=str(path), width=size[0], height=size[1],
        title=title, subtitle=subtitle, palette=style["palette"], checks=checks,
        layout=page, altText=" — ".join(filter(None, [title, subtitle])),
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
    style = args.get("style", {})
    _style(style)
    layout["style"] = style
    if kind in ("cover", "thumbnail") and len(pages) > 1:

        def composition(page):
            if page.get("family") != "custom":
                return page.get("family")
            return _key(
                [
                    (layer["kind"], layer.get("box"))
                    for layer in page["layers"]
                    if layer["kind"] in ("text", "number", "image", "chart")
                ]
            )

        _need(
            len({composition(p) for p in pages}) == len(pages)
            and len({p["title"].strip().casefold() for p in pages}) == len(pages),
            "Give each option a different headline and composition.",
        )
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
                    "family",
                    "items",
                    "number",
                    "values",
                    "labels",
                    "points",
                    "layers",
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
            key = _key([3, size, fmt, style, page])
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
                image, metrics = _paint(page, size, source, style)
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
