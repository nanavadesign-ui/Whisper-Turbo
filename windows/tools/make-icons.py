#!/usr/bin/env python3
"""Builds the Windows icons from the project's macOS icon (Resources/AppIcon.icns).

Needs Pillow and macOS (iconutil). The result is committed to the repository, so the script
only has to run when the icon changes:  python3 windows/tools/make-icons.py
"""
import subprocess, tempfile, pathlib
from PIL import Image, ImageDraw

root = pathlib.Path(__file__).resolve().parents[2]
out = root / "windows/src/WhisperTurbo.App/Assets"
out.mkdir(parents=True, exist_ok=True)

with tempfile.TemporaryDirectory() as tmp:
    iconset = pathlib.Path(tmp) / "AppIcon.iconset"
    subprocess.run(["iconutil", "-c", "iconset", str(root / "Resources/AppIcon.icns"), "-o", str(iconset)], check=True)
    master = Image.open(iconset / "icon_512x512@2x.png").convert("RGBA")

# Trim the empty margin around the macOS icon so the tray icon is not tiny.
box = master.getbbox()
master = master.crop(box)
side = max(master.size)
square = Image.new("RGBA", (side, side), (0, 0, 0, 0))
square.paste(master, ((side - master.width) // 2, (side - master.height) // 2))

sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
frames = [square.resize((s, s), Image.LANCZOS) for s in sizes]
frames[-1].save(out / "AppIcon.ico", format="ICO", sizes=[(s, s) for s in sizes], append_images=frames[:-1])
square.resize((256, 256), Image.LANCZOS).save(out / "icon-256.png")

def with_dot(color, name):
    img = square.resize((64, 64), Image.LANCZOS)
    draw = ImageDraw.Draw(img)
    draw.ellipse((38, 38, 62, 62), fill=(15, 12, 30, 255))
    draw.ellipse((41, 41, 59, 59), fill=color)
    img.save(out / name)

square.resize((64, 64), Image.LANCZOS).save(out / "tray-idle.png")
with_dot((255, 59, 92, 255), "tray-recording.png")
with_dot((255, 201, 60, 255), "tray-processing.png")
print("done:", ", ".join(sorted(p.name for p in out.iterdir())))
