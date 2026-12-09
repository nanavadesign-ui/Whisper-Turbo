# Whisper Turbo: app icon

The idea: voice → cursor. Three sound-wave strokes (violet → pink) turn straight into a text cursor "I" (yellow).
Everything is tilted forward by 10.2°, a "turbo" slant.
Colours: background #2A1A5C → #0B0620, wave #8F6BFF → #FF4F96, cursor #FFC93C.

## What is where
- 1-icon-composer-layers/: for macOS 26 / iOS 26 (Icon Composer): bg.svg + layer-1-wave.svg + layer-2-caret.svg.
  The light/ and tinted/ folders hold the colours for those modes. The wave inside the layer is a gradient.
- 2-flat-master-svg/: flat 1024×1024 master files without rounded corners: dark (main), light, tinted-dark, tinted-light.
- 3-png/: 1024 opaque PNG without masks and shadows (App Store / Icon Composer), a light version, and a ready macOS 1024 icon with its shape.
- 4-macos-classic/: for macOS before 26 (rounded-square shape, margins and shadow already inside, Big Sur 824/1024 grid):
  AppIcon.appiconset (drag into Xcode Assets) and WhisperTurbo.icns. 16 and 32 px use a separate simplified version with thicker strokes.
- whisper-turbo-preview.png: preview.
- build-scripts/: the scripts the whole set was built with.

## Caveats
- The final look in macOS 26 (glass, Clear modes) is drawn by Icon Composer itself and was not emulated here: check it there.
- The classic shape is a superellipse close to Apple's shape, not an exact copy of Apple's template.
- 16–64 px were checked on images, not on a real screen. No search for similar icons or trademarks was done.
