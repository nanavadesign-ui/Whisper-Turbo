# Whisper Turbo

![Whisper Turbo](Resources/Promo/readme-hero.png)

Offline dictation for macOS. Hold the right ⌘ key (configurable), speak, release, and the text appears in the active field.

Speech recognition runs locally with `whisper-large-v3-turbo` through [WhisperKit](https://github.com/argmaxinc/WhisperKit) (Core ML / Apple Neural Engine). Your audio never leaves the Mac. The only network access is the one-time model download on first launch (~630 MB).

## Download

Grab the latest `Whisper-Turbo-macOS.dmg` from the [Releases page](../../releases/latest). The app is ad-hoc signed, not notarized: on first launch right-click the app → Open.

## Requirements

- macOS 14 or newer, Apple Silicon recommended
- Xcode with Swift 6 to build from source
- Dictation languages in the picker: English, Russian, German, Spanish, French, Ukrainian (plus auto-detect). The app interface is English or Russian.

## Build and run

```bash
bash scripts/build-app.sh
open "build/Whisper Turbo.app"
```

To build a disk image: `bash scripts/build-dmg.sh` (produces `build/WhisperTurbo.dmg` with the background from `Resources/Promo/`).

The first build downloads the WhisperKit package from GitHub. The app is a regular macOS app: Dock icon, menu bar icon, a main window with status and settings, and an interactive menu bar popover (left click: quick settings, one-click language choice, last phrase, start dictation; right click: context menu).

**Code signing.** The build script uses the first `Apple Development` certificate it finds (`security find-identity -v -p codesigning`). With a stable signature macOS keeps the permissions you granted across rebuilds. Without a certificate the script signs ad-hoc, and you have to grant the permissions again after every build. Release builds are not signed with a Developer ID.

## Usage

| Action | Result |
| --- | --- |
| Hold the dictation key → speak → release | Recording runs while the key is held; the text is inserted right after release |
| Short tap on the dictation key | Recording continues until the next press (good for long phrases) |
| Esc while recording | Cancel, insert nothing |
| Dictation key + any other key | Cancel (it was a shortcut, not dictation) |
| ⌘Q (or Ctrl+Q) | Go to the background: windows close, the Dock icon disappears, dictation keeps working |
| ⌥⌘Q | Quit completely (same as "Quit" in the popover and the menu bar icon menu) |
| ⌘W (or Ctrl+W) | Close the main window; the Dock and menu bar icons stay |

The default dictation key is the right ⌘. In Settings → "Dictation key" you can switch to right ⌥, ⌃ or ⇧. Left keys are not offered so they don't interfere with ordinary shortcuts.

While you record, a bar at the bottom of the screen shows a live draft, word by word (`AudioStreamTranscriber` from WhisperKit, same model instance). The final text still comes from a single pass over the whole recording, which is more accurate than stitched stream chunks. The draft can be switched off with the "Live text while recording" toggle. If the model is not loaded yet, recording works without a draft.

### Language

"Auto-detect" detects the language inside the same model pass (there is no separate detection pass any more; it cost 0.4–0.5 s per phrase). Utterances shorter than 1.5 s are too short to detect by sound, so the language of the previous dictation is used. If the model names a language outside your allowed list, the previous language is used as well. A phrase is decoded in one language (Whisper cannot switch language inside a phrase), but short inserts in another language are usually recognized fine. For dictations longer than 30 s, VAD chunking is on: each chunk is detected and decoded separately, so the language can change from phrase to phrase.

**Allowed languages.** With auto-detect on, the Dictation tab shows a "Search only among" row. The model chooses only among the checked languages (by default all six). If it names another one, the phrase is recognized again in the previous dictation language. If only one language is checked, detection is skipped entirely, which is faster and more reliable. The choice is stored in `autoLanguages` (UserDefaults).

### Settings

Settings and status live in the main window (Dictation and Settings tabs) and in the menu bar popover: interface language (English by default, Russian optional), speech language, insertion method (⌘V or character-by-character typing), trailing space, sounds, smart punctuation, launch at login, the last recognized phrase, and diagnostics tools. Permissions are re-checked once per second while the main window is open (and when the popover opens).

## Running in the background

⌘Q and Ctrl+Q do not quit the app: all windows close, the Dock icon goes away, while the dictation key and the menu bar icon keep working. A bar at the bottom of the screen briefly confirms it ("Running in the background — hold right ⌘"; if the key is not connected, the bar warns you). To get the window back, use the menu bar icon (arrow in the popover header or "Settings…") or launch the app again from Finder or Spotlight. While the window is open the Dock icon returns.

To quit completely: ⌥⌘Q, "Quit" in the popover or the menu bar icon menu, or "Quit" in the Dock icon menu. Logging out and restarting quit the app as usual. Before going to the background the app hands focus back to the previous application (otherwise the inserted text would go nowhere); which app became active is written to the log.

**Launch at login** (toggle in Settings) starts silently: no window and no Dock icon, dictation works immediately. macOS tells the app it was launched as a login item (`keyAELaunchedAsLogInItem`). If not all permissions are granted, the window opens anyway, otherwise you would not learn what is missing. This can only be verified by logging out and back in; the log then contains a line saying the app stays in the background.

## History and insertion safety net

Every recognized phrase is saved to the history first and inserted into the field afterwards, so neither an insertion failure nor a restart loses it. The history lives in `~/Library/Application Support/WhisperTurbo/history.json` (permissions 0600, on this Mac only). In Settings → "History" you choose the retention: none, 1 day (default) or 2 days. Longer is deliberately not possible, because phrases can be personal. Expired phrases are deleted at launch, when a new phrase is recorded, and when the window or popover opens; there is also a "Clear" button. With "None" nothing is written to disk (the last three phrases live only until the app quits).

In the popover every phrase has "Insert again" (focus returns to the previous app) and "Copy". If insertion is impossible (password field, secure input), the text is put on the clipboard and the bar says to press ⌘V.

## Permissions (required)

1. **Microphone** — the prompt appears on first launch.
2. **Accessibility** — to send ⌘V to the active app.
3. **Input Monitoring** — to see the right ⌘ key in any app.

Grant them in System Settings → Privacy & Security. If the right ⌘ does not react right after granting, use the menu → "Reload hotkey" (the app also reconnects by itself every 2 seconds).

## Speed

During recognition, the bar, window and popover show a timer ("Recognizing… 1.2 s"), and each phrase in the history shows how long you waited. The time is measured from key release to finished text, which is exactly the pause the user feels.

Measurements of the final pass (model large-v3-turbo, Neural Engine, M-series; median of several runs on the same recording; recording and live draft are not included). These are the author's own measurements on one machine:

| Recording | Language fixed: before → after | Auto-detect: before → after |
| --- | --- | --- |
| 4 s, Russian | 0.83 → 0.68 s | 1.27 → 0.66 s |
| 9 s, Russian | 0.98 → 0.84 s | 1.43 → 0.83 s |
| 26 s, Russian | 1.80 → 1.61 s | 2.20 → 1.64 s |
| 4 s, English | 0.76 → 0.69 s | 1.23 → 0.68 s |

Where the seconds came from (each cause was measured separately):

- **Long punctuation prompt.** Every prompt token costs ~8 ms; the previous sample took ~0.25 s. The sample is now short ("Hello! How are you? Fine, thank you." in the dictation language) and sets the transcription style just as well.
- **Separate language detection pass.** ~0.45 s per phrase. The language is now detected inside the main pass and reuses the same encoder result.
- **Live draft.** If you released the key in the middle of a draft pass, the final pass waited in line and slowed down (+0.3 s on a short recording, +0.8 s on 26 s: 2.58 → 1.84 s). The draft pass is now cancelled on release.
- **First launch after a new build.** Core ML prepares the model again (150–725 s in the log). This is not recognition latency; the window shows a "Preparing model… 1:43" counter, and you can speak right away, the text is inserted when the model is ready.

What did not affect speed: the number of retries on low confidence and VAD chunking (the difference was within noise), so they stayed as they were.

Not verified with a live microphone: the measurements ran on prepared recordings through the same `Transcriber` as in the app, but without the chain "record → release → insert".

## Reliability

- **Recording limit: 10 minutes** (`Settings.maxRecordingSeconds`). A forgotten recording stops by itself, is recognized, and goes to the history and the clipboard instead of being inserted into a random window; the bar says the limit was reached and the text was copied.
- **Microphone change on the fly.** A new `AVAudioEngine` is created for each recording, so it always sees the current input (headphones, Bluetooth). If the device changes or disappears mid-recording, the recording continues on the new one; if the microphone cannot be restored, what was already recorded is used (a "Microphone disconnected" bar appears if too little was recorded).
- **Sleep and user switching.** After the Mac wakes up, the system often disables the key tap; the app rebuilds it immediately and once more after 3 seconds.
- **The clipboard is restored completely:** all items and all formats (images, files, rich text), not just the string. The dictated text is marked `org.nspasteboard.TransientType`, so clipboard managers don't remember it. If you copied something of your own within the half second of insertion, the clipboard is left alone; if it holds more than 32 MB, the text is typed character by character.
- **Phantom phrases on silence** (typical Whisper hallucinations such as "Thanks for watching" or subtitle credits) are removed only when they are the entire result; in the middle of real text they stay. Looping is collapsed: a word repeated 8 times in a row stays 3 times; a phrase of 2–4 words repeated 5 times stays 2 times.

## How it works

```
right ⌘ ──▶ HotkeyMonitor (CGEventTap, flagsChanged, keyCode 54)
              │
              ▼
        AudioRecorder (new AVAudioEngine per recording → AVAudioConverter → 16 kHz mono Float32)
              │  + trim silence at the edges (Audio.trimSilence)
              ▼
        Transcriber (WhisperKit, Core ML / ANE, model openai_whisper-large-v3-…turbo_632MB)
              │
              ▼
        TextInserter (NSPasteboard + synthetic ⌘V, clipboard restored)
```

- `HotkeyMonitor` creates the tap with the `.listenOnly` option: the app does not intercept keyboard events, it only listens. The tap is recreated if the system disables it.
- `Transcriber` keeps the model in memory: loading takes ~6 s at startup, recognizing a short phrase ~0.7 s (see "Speed"). The first launch additionally spends time on the download (~630 MB into `~/Library/Application Support/WhisperTurbo/models`) and on compiling the model.
- `TextInserter` inserts through the clipboard and restores the previous contents if you did not copy something of your own in the meantime. In secure fields (passwords) nothing is inserted.
- The main menu is created in code (`MainMenu.swift`): without it a hand-built `NSApplication` has no working standard ⌘Q, ⌘W, ⌘V, ⌘C, ⌘A.

## Punctuation

Whisper large-v3-turbo often drops "?" and "!", especially on short phrases. Smart punctuation (on by default, toggled in the window and in the menu) does two things:

1. It passes the model a short sample with correct punctuation in the dictation language (`promptTokens` in `Transcriber`), which sets the transcription style.
2. It backs the result up in `Punctuation.swift`: if there is no mark at the end, it adds a period; if the phrase starts with a question word (Russian also "ли"), it sets "?" even in place of an already placed period.

Turn punctuation off if you dictate the middle of a sentence and don't want marks. If you need maximum punctuation accuracy, use `openai_whisper-large-v3-v20240930_626MB` instead of the turbo model: slower, but more careful with punctuation.

## Limitations and ideas

- English is the default interface and recognition language (switchable in the window and popover): auto-detect makes mistakes on short phrases.
- The ~0.7 s latency on a short phrase is mostly set by the Whisper encoder (~1.6 s on a 26 s recording). The model is changed in one line, `Settings.modelName`; a distilled variant may be faster but was not tested here.
- Text while you speak is only a draft in the bar; insertion into the field happens once, after you release the key, from the final pass.
- The app is not signed with a Developer ID (ad-hoc or Apple Development).

## Interface design

The visual layer is built from shared pieces in `DesignSystem.swift` and the palette in `Brand.swift`: a 4/8 pt grid, three radii (card 10, control 8, nested 6), one accent (purple), flat cards with thin lines instead of shadows, color only for status. The window, popover and bar (HUD) show the same state through a shared `StatusLine`. Text and button contrast was checked against WCAG: the primary button fill is #6C3BFF (light theme) and #7650F5 (dark theme). The HUD is a SwiftUI bar with a live brand mark; its border is drawn as a fill, not a stroke (a stroke on a capsule produced straight "whiskers" at the ends).

You can check the UI without screen recording: the binary can render all screens and states to PNG (light and dark theme, EN and RU) without launching anything or touching your settings:

```bash
swift build && .build/debug/WhisperTurbo --render-ui /tmp/whisper-ui
```

The scenarios are described in `UIPreview.swift`; a new screen or state is one added line. The main window has a transparent title bar (an empty compact `NSToolbar` makes it taller and centers the traffic lights) holding the tabs and the status; there is no app name or icon in the header. Title bar sizes and traffic light positions are read from the real `NSWindow` (`MainWindowController.makeWindow`) instead of being hard-coded. Pages in the preview are drawn without a frame using those sizes; the `main-real-*` scenarios capture the entire real window to verify the header. An app built against macOS 14 gets the old title bar layout (38 pt bar, traffic lights 20 pt apart), so check with exactly that binary.

## Branding

The icon sources are in `WhisperTurbo-icon/` (wave → cursor; #2A1A5C → #0B0620, #8F6BFF → #FF4F96, #FFC93C). `Resources/AppIcon.icns` is built from all sizes in `WhisperTurbo-icon/4-macos-classic/AppIcon.appiconset/`, and the brand palette and geometry are implemented in `Brand.swift` for the menu bar, HUD, main window and About window. The app also uses images from `Resources/Art/` (Liquid Glass icon render, About scene, empty history scene). See `WhisperTurbo-icon/README.md`.

## Diagnostics

What happens at launch and during dictation is written to `~/Library/Application Support/WhisperTurbo/log.txt` (also mirrored to the system log). It shows the model version, its load time and the state of the three permissions.

The log does not contain dictated text: only durations, languages, character counts and errors. The text lives in the history and is erased when its retention ends. The log has permissions 0600; above 512 KB it moves to `log.old.txt` and a new one starts. If lines with text from older versions remain in the log, the text in them is erased when a new version starts.

> Note: log messages and code comments are currently in Russian.

## Tests

```bash
swift test
```

45 fast tests that need neither a microphone nor the model: punctuation, text cleanup and the hallucination filter, silence trimming, history (retention, permissions, corrupted file), log (text erasing, rotation, permissions), clipboard snapshot on a separate `NSPasteboard`, language choice, key masks.

## License

MIT
