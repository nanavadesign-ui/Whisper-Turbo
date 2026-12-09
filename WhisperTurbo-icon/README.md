# Whisper Turbo — app icon

Idea: voice → cursor. Three strokes of a sound wave (purple → pink) turn into a text cursor "I" (yellow).
Everything is tilted forward by 10.2°, the same "turbo" slant as in Translate Turbo, so the icons look like one family.
Colors: background #2A1A5C → #0B0620, wave #8F6BFF → #FF4F96, cursor #FFC93C.

## What is where
- `1-icon-composer-layers/` — for macOS 26 / iOS 26 (Icon Composer): `bg.svg` + `layer-1-wave.svg` + `layer-2-caret.svg`.
  The `light/` and `tinted/` folders hold the colors for those modes. The wave inside the layer is a gradient.
- `2-flat-master-svg/` — flat 1024×1024 master files without rounded corners: dark (main), light, tinted-dark, tinted-light.
- `3-png/` — opaque 1024 PNG without masks and shadows (App Store / Icon Composer), a light version, and a ready macOS icon at 1024 with the shape.
- `4-macos-classic/` — for macOS before 26 (rounded-square shape, margins and shadow already inside, Big Sur grid 824/1024):
  `AppIcon.appiconset` (drag into Xcode Assets) and `WhisperTurbo.icns`. 16 and 32 px have a separate simplified version with thicker strokes.
- `whisper-turbo-preview.png` — preview.
- `build-scripts/` — the script that generated everything.

## Caveats
- The final look in macOS 26 (glass, Clear modes) is rendered by Icon Composer itself. It was not emulated here, so check it there.
- The shape in the classic version is a superellipse close to Apple's shape, but not an exact copy of Apple's template.
- Sizes 16–64 px were checked on images, not on a real screen. No search for similar icons or trademarks was done.
