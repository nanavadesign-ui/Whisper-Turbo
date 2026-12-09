#!/usr/bin/env python3
"""Composes the README screenshots (docs/images/*.jpg) from renders of the real interface.

The renders come from the apps themselves, no screen recording involved:

  macOS    swift build && .build/debug/WhisperTurbo --render-ui /tmp/wt-mac
  Windows  dotnet run --project windows/tools/UiPreview -c Release -- /tmp/wt-win

then:

  python3 scripts/make-screenshots.py --mac /tmp/wt-mac --windows /tmp/wt-win --out docs/images

Needs Pillow (pip install pillow). The Windows renders have no operating system title bar, so a simple
one is drawn around them; everything inside the windows is the real interface with sample data.
"""
import argparse
import pathlib

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = pathlib.Path(__file__).resolve().parent.parent

# Brand palette (see Brand.swift): deep violet background, violet and pink glows, a warm gold accent.
VIOLET_TOP = (36, 21, 88)
VIOLET_BOTTOM = (9, 5, 26)
GLOWS = [((143, 107, 255), 0.42, (0.12, 0.05), 0.50),
         ((255, 79, 150), 0.26, (0.95, 0.95), 0.42),
         ((255, 201, 60), 0.10, (0.55, 1.05), 0.35)]


def background(width, height):
    gradient = Image.linear_gradient("L").resize((width, height))
    base = Image.composite(Image.new("RGB", (width, height), VIOLET_BOTTOM),
                           Image.new("RGB", (width, height), VIOLET_TOP), gradient)
    small = (max(width // 4, 1), max(height // 4, 1))
    for colour, strength, (cx, cy), radius in GLOWS:
        mask = Image.new("L", small, 0)
        r = radius * small[0]
        ImageDraw.Draw(mask).ellipse([cx * small[0] - r, cy * small[1] - r, cx * small[0] + r, cy * small[1] + r],
                                     fill=int(255 * strength))
        mask = mask.filter(ImageFilter.GaussianBlur(r * 0.45)).resize((width, height), Image.BICUBIC)
        base = Image.composite(Image.new("RGB", (width, height), colour), base, mask)
    return base


def rounded_mask(size, radius):
    scale = 4
    mask = Image.new("L", (size[0] * scale, size[1] * scale), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size[0] * scale - 1, size[1] * scale - 1], radius * scale, fill=255)
    return mask.resize(size, Image.LANCZOS)


def place(canvas, image, xy, radius, shadow=True):
    """Pastes an image with rounded corners, a soft shadow and a hairline highlight."""
    image = image.convert("RGBA")
    mask = rounded_mask(image.size, radius)
    x, y = xy
    if shadow:
        layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        blob = Image.new("L", canvas.size, 0)
        blob.paste(mask.point(lambda v: int(v * 0.62)), (x, y + 38))
        blob = blob.filter(ImageFilter.GaussianBlur(44))
        layer.putalpha(blob)
        canvas.alpha_composite(layer)
    rounded = image.copy()
    rounded.putalpha(ImageChops.multiply(rounded.getchannel("A"), mask))
    canvas.alpha_composite(rounded, (x, y))
    edge = Image.new("RGBA", image.size, (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle([0, 0, image.size[0] - 1, image.size[1] - 1], radius,
                                           outline=(255, 255, 255, 46), width=2)
    canvas.alpha_composite(edge, (x, y))


def font(size):
    for path in ("/System/Library/Fonts/SFNS.ttf", "/System/Library/Fonts/Helvetica.ttc",
                 "/Library/Fonts/Arial.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            continue
    return ImageFont.load_default()


def content_height(image, margin=56):
    """Height up to the last row that differs from the empty background at the bottom of the window."""
    rgb = image.convert("RGB")
    bg = rgb.getpixel((6, rgb.height - 6))
    diff = ImageChops.difference(rgb, Image.new("RGB", rgb.size, bg)).convert("L").point(lambda v: 255 if v > 8 else 0)
    box = diff.getbbox()
    return min(rgb.height, (box[3] if box else rgb.height) + margin)


def windows_frame(client, dark, icon):
    """Draws a Windows 11 style title bar above a rendered client area."""
    bar_h = 64
    bg = client.convert("RGB").getpixel((2, 2))
    fg = (236, 236, 242) if dark else (32, 32, 40)
    framed = Image.new("RGB", (client.width, client.height + bar_h), bg)
    framed.paste(client.convert("RGB"), (0, bar_h))
    draw = ImageDraw.Draw(framed)
    framed.paste(icon.resize((32, 32), Image.LANCZOS), (24, 16), icon.resize((32, 32), Image.LANCZOS))
    draw.text((72, 32), "Whisper Turbo", font=font(25), fill=fg, anchor="lm")
    x = client.width - 3 * 92
    cy = bar_h // 2
    draw.line([x + 36, cy, x + 56, cy], fill=fg, width=2)                                   # minimise
    draw.rectangle([x + 92 + 36, cy - 10, x + 92 + 56, cy + 10], outline=fg, width=2)         # maximise
    draw.line([x + 184 + 36, cy - 10, x + 184 + 56, cy + 10], fill=fg, width=2)               # close
    draw.line([x + 184 + 36, cy + 10, x + 184 + 56, cy - 10], fill=fg, width=2)
    return framed


def trim_to_capsule(image):
    """Cuts a floating bar out of the flat backdrop of the macOS render and gives it transparent corners."""
    rgb = image.convert("RGB")
    bg = rgb.getpixel((4, 4))
    diff = ImageChops.difference(rgb, Image.new("RGB", rgb.size, bg)).convert("L").point(lambda v: 255 if v > 10 else 0)
    box = diff.getbbox()
    cropped = rgb.crop((box[0] + 2, box[1] + 2, box[2] - 2, box[3] - 2)).convert("RGBA")
    cropped.putalpha(rounded_mask(cropped.size, cropped.height // 2))
    return cropped


def scaled(image, factor):
    return image.resize((round(image.width * factor), round(image.height * factor)), Image.LANCZOS)


def save(canvas, path, width):
    final = canvas.convert("RGB")
    final = final.resize((width, round(final.height * width / final.width)), Image.LANCZOS)
    path.parent.mkdir(parents=True, exist_ok=True)
    final.save(path, "JPEG", quality=90, optimize=True, progressive=True)
    print(f"{path.relative_to(ROOT) if path.is_relative_to(ROOT) else path}: {final.width}x{final.height}, {path.stat().st_size // 1024} KB")


def macos(src, out):
    load = lambda name: Image.open(src / f"{name}.png").convert("RGBA")
    idle, recording = load("main-idle-light"), load("main-recording-dark")
    popover, hud = load("popover-idle-dark"), trim_to_capsule(load("hud-live-dark"))
    pad, gap = 150, 100
    width = pad * 2 + idle.width + recording.width + popover.width + gap * 2
    top_b = 110
    height = pad + top_b + recording.height + 120 + hud.height + pad
    canvas = background(width, height).convert("RGBA")
    place(canvas, idle, (pad, pad), 28)
    place(canvas, recording, (pad + idle.width + gap, pad + top_b), 28)
    place(canvas, popover, (pad + idle.width + gap + recording.width + gap, pad + top_b + recording.height - popover.height), 24)
    place(canvas, hud, ((width - hud.width) // 2, pad + top_b + recording.height + 100), hud.height // 2)
    save(canvas, out / "macos.jpg", 2000)


def windows(src, out):
    icon = Image.open(ROOT / "windows/src/WhisperTurbo.App/Assets/icon-256.png").convert("RGBA")
    load = lambda name: Image.open(src / "en" / f"{name}.png").convert("RGBA")
    shots = [(load("02-idle-ready-light"), False), (load("06-recording-dark"), True), (load("07-history-light"), False)]
    keep = max(content_height(s) for s, _ in shots)
    frames = [windows_frame(s.crop((0, 0, s.width, keep)), dark, icon) for s, dark in shots]
    factor = 0.78
    frames = [scaled(f, factor) for f in frames]
    huds = [scaled(trim_to_capsule(load("hud-recording")), factor), scaled(trim_to_capsule(load("hud-inserted")), factor)]
    pad, gap = 130, 80
    width = pad * 2 + sum(f.width for f in frames) + gap * (len(frames) - 1)
    height = pad + max(f.height for f in frames) + 70 + max(h.height for h in huds) + pad - 20
    canvas = background(width, height).convert("RGBA")
    x = pad
    for frame in frames:
        place(canvas, frame, (x, pad), 16)
        x += frame.width + gap
    total = sum(h.width for h in huds) + gap
    x = (width - total) // 2
    y = pad + max(f.height for f in frames) + 60
    for h in huds:
        place(canvas, h, (x, y), h.height // 2)
        x += h.width + gap
    save(canvas, out / "windows.jpg", 2000)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mac", type=pathlib.Path, help="folder with the macOS --render-ui output")
    parser.add_argument("--windows", type=pathlib.Path, help="folder with the Windows UiPreview output")
    parser.add_argument("--out", type=pathlib.Path, default=ROOT / "docs/images")
    args = parser.parse_args()
    if args.mac:
        macos(args.mac, args.out)
    if args.windows:
        windows(args.windows, args.out)


if __name__ == "__main__":
    main()
