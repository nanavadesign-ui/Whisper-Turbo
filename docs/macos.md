# Whisper Turbo for macOS: details

[← Back to the main page](../README.md) · [Windows version](../windows/README.md)

Dictation for macOS: hold the right ⌘ key (you can change it), speak, and the text appears in the active field.
Recognition is local (Whisper large-v3-turbo on the Neural Engine). Nothing is sent over the network.

## Build and run

```bash
./scripts/build-app.sh
open "build/Whisper Turbo.app"
```

To distribute the app, build a disk image with `./scripts/build-dmg.sh` (`build/WhisperTurbo.dmg`, background taken from `Resources/Promo/`).
Set `WT_DMG_PLAIN=1` to skip the Finder-driven window layout (useful on machines without a screen).
The app draws its artwork from `Resources/Art/` (the Liquid Glass icon render and the About / empty-history scenes).

Requires macOS 14+ and Xcode (Swift 6). The first build downloads the WhisperKit package from GitHub.
It is a regular app: Dock icon and menu bar icon, a main window with status and settings, and an interactive menu bar popover
(left click: quick settings, one-click language choice, the last phrase and a start button; right click: context menu).
Branding lives in `WhisperTurbo-icon/` (waveform → caret; #2A1A5C → #0B0620, #8F6BFF → #FF4F96, #FFC93C).
`Resources/AppIcon.icns` is built from every size in `WhisperTurbo-icon/4-macos-classic/AppIcon.appiconset/`, and the palette and
geometry are implemented in `Brand.swift` for the menu bar, the HUD, the main window and the About window.

The build script signs with the first `Apple Development` certificate it finds (`security find-identity -v -p codesigning`).
This matters: with a stable signature macOS keeps the permissions you granted across rebuilds.
Without a certificate the script signs ad hoc, and you have to grant the permissions again after every build.

## How to use

| Action | Result |
| --- | --- |
| Hold the dictation key, speak, release | Recording runs while the key is held; the text is inserted right after release |
| Short tap of the dictation key | Recording continues until the next press (handy for long phrases) |
| Esc during recording | Cancel, insert nothing |
| Dictation key + any other key | Cancel (it was a keyboard shortcut, not dictation) |
| ⌘Q (or Ctrl+Q) | Go to the background: windows close, the Dock icon disappears, dictation keeps working |
| ⌥⌘Q | Quit completely (so does "Quit" in the popover and the icon menu) |
| ⌘W (or Ctrl+W) | Close the main window; the Dock and menu bar icons stay |

The default dictation key is the right ⌘. In Settings → "Dictation key" you can switch to the right ⌥, ⌃ or ⇧.
Left-hand keys are not offered so they never get in the way of ordinary shortcuts.

While you record, the bar at the bottom of the screen shows a live draft: the text appears word by word as you speak
(WhisperKit's `AudioStreamTranscriber`, same model instance). The final text still comes from a single pass over the whole
recording, which is more accurate than stitched stream chunks. The draft can be turned off with the "Live text while speaking"
switch; if the model has not finished loading, recording works without a draft.

**Language.** "Auto-detect" detects the language inside the same model pass (there is no separate detection pass; it used to cost
0.4–0.5 s per phrase). Utterances shorter than 1.5 s are too short to detect from sound, so the language of the previous dictation is used;
the same happens if the model names a language outside the allowed list. A phrase is decoded in a single language: Whisper cannot switch
language inside a phrase, although short foreign-language insertions are usually recognised correctly. Dictations longer than 30 s use VAD
chunking: each chunk is detected and decoded separately, so the language can change from phrase to phrase.

**Allowed languages.** With "Auto-detect" the Dictation tab shows a "Detect only these" row. The model picks only from the ticked
languages (all six by default); if it names another one, the phrase is recognised again in the language of the previous dictation.
With a single language ticked, detection is skipped entirely, which is both faster and more reliable. The choice is stored in
`autoLanguages` (UserDefaults).

Settings and status live in the main window (Dictation and Settings tabs) and in the menu bar popover: interface language
(English by default, switchable to Russian), speech language, insertion method (⌘V or typing character by character), trailing space,
sounds, smart punctuation, launch at login, the last recognised phrase, and diagnostic tools. Permissions are re-checked every second
while the main window is open (and whenever the popover opens).

## Running in the background

⌘Q and Ctrl+Q do not quit the app: all windows close, the Dock icon goes away, and the hotkey and the menu bar icon keep working.
The bar at the bottom of the screen briefly confirms it ("In the background — hold Right ⌘"; if the key is not connected,
the bar warns about that). To come back to the window, use the menu bar icon (the arrow in the popover header or "Settings…") or launch
the app again from Finder or Spotlight; while a window is open the Dock icon returns.

To quit completely: ⌥⌘Q, "Quit" in the popover or in the icon menu, or "Quit" in the Dock icon menu. Logging out and restarting quit the
app as usual. Before going to the background the app hands focus back to the previous application (otherwise the inserted text would go
nowhere); which application became active is written to the log.

"Launch at login" (a switch in Settings) starts quietly: no window and no Dock icon, and dictation works right away. The system tells the
app it was started as a login item (`keyAELaunchedAsLogInItem`). If not every permission is granted, the window still opens, otherwise
the user would never learn what is missing. The only way to test it in practice is to log out and in again; the log then contains a line
saying the app was started at login and stays in the background.

## History and insertion safety net

Every recognised phrase is saved to the history first and only then inserted into the field, so neither an insertion failure nor a restart
can lose it. The history lives in `~/Library/Application Support/WhisperTurbo/history.json` (permissions 0600, on this Mac only).
Settings → "Keep history" sets the retention: none, 1 day (default) or 2 days. Longer is deliberately not offered, because phrases can be
personal. Expired phrases are deleted at launch, when a new one is recorded, and when the window or popover opens; there is also a
"Clear" button. With "None" nothing is written to disk (the last three phrases live only until the app quits).

In the popover each phrase has "Insert again" (focus returns to the previous app) and "Copy". If insertion is impossible (a password
field, secure input), the text is put on the clipboard and the bar says "Can't type here — copied. Press ⌘V".

## Permissions (nothing works without them)

1. **Microphone**: the prompt appears on first launch.
2. **Accessibility**: to send ⌘V to the active app.
3. **Input Monitoring**: to see the right ⌘ in any app.

Grant them in System Settings → Privacy & Security. If the right ⌘ does not react right after granting, use the menu → "Reload hotkey"
(the app also reconnects by itself every 2 seconds).

**Punctuation.** The decoder receives a prompt with a punctuated sample in the dictation language (`promptTokens`), and
`Punctuation.improve` adds a capital letter, a full stop, and tries to guess "?" from question words. Smart punctuation can be turned off
with a switch.

**Model load.** Loading takes 6–7 s at startup. The first launch after a new build or an update takes much longer (150–725 s in the log):
CoreML prepares the model again for the new binary. During that time the window and the popover show a "Preparing the model… 1:43"
counter, and you can start dictating right away: the text is inserted once the model is ready.

## Speed

What you see in the app: while recognising, the bar, the window and the popover show a timer ("Transcribing… 1.2 s"), and every phrase in
the history is labelled with how long you waited. The time is measured from key release to finished text, which is exactly the pause the
user feels.

Measurements of the final pass (large-v3-turbo model, Neural Engine, M-series; median of several runs on one recording; recording and the
live draft are not included):

| Recording | Language set: before → after | Auto-detect: before → after |
| --- | --- | --- |
| 4 s, Russian | 0.83 → 0.68 s | 1.27 → 0.66 s |
| 9 s, Russian | 0.98 → 0.84 s | 1.43 → 0.83 s |
| 26 s, Russian | 1.80 → 1.61 s | 2.20 → 1.64 s |
| 4 s, English | 0.76 → 0.69 s | 1.23 → 0.68 s |

Where the seconds came from (each cause was measured separately):

- A long punctuation prompt: every prompt token costs ~8 ms, and the old sample cost ~0.25 s. The sample is now short
  ("Hello! How are you? Fine, thanks."): it sets the transcription style just as well.
- A separate language-detection pass: ~0.45 s per phrase. The language is now detected inside the main pass and reuses the encoder result.
- The live draft: if you released the key in the middle of a pass, the final pass waited its turn and slowed the draft down
  (+0.3 s on a short recording, +0.8 s on a 26 s one: 2.58 → 1.84 s). Now the draft pass is cancelled on release.
- The first launch after a new build: CoreML prepares the model again (150–725 s). That is not recognition latency; the window shows the
  "Preparing the model…" counter and you can speak right away.

What did not affect speed: the number of retries on low confidence and VAD chunking (the difference was within noise), so they stayed as is.

Not verified with a live microphone: the measurements ran on prerecorded audio through the same `Transcriber` the app uses, without the
record → release → insert chain.

## Reliability

- **Works with no network once the model is on disk.** The model is read straight from its folder (`LocalModel`), never through the
  download layer, which asks the server even when every file is present and fails offline. Only the very first start needs the
  internet. The first-run download shows a real progress bar (bytes and percent); without a connection the window says "No internet
  connection" and the app loads again by itself as soon as the network is back (`NWPathMonitor`, plus a timer with a growing pause), or
  immediately on "Try again" or on the next press of the dictation key. A half-downloaded or damaged model is fetched again; files
  that merely fail to load are never mistaken for a missing network (`LocalModel.isNetworkFailure`).
- **Recording limit: 10 minutes** (`Settings.maxRecordingSeconds`). A forgotten recording stops by itself, is recognised and goes to the
  history and the clipboard instead of being inserted into a random window; the bar says "10-minute limit — text copied. Press ⌘V".
- **Microphone changes on the fly.** Each recording creates a fresh `AVAudioEngine`, so it always sees the current input (headphones,
  Bluetooth). If the device changes or disappears mid-recording, recording continues on the new one; if the microphone cannot be
  recovered, what was already recorded is used (the bar shows "Microphone disconnected" if too little was captured).
- **Sleep and user switching.** After a Mac wakes, the system often disables the key tap; the app rebuilds it immediately and once more
  3 seconds later.
- **The clipboard is restored in full**: every item and every format (images, files, rich text), not just the string. The dictated text is
  marked `org.nspasteboard.TransientType`, so clipboard managers do not remember it. If the user managed to copy something of their own
  within the half second of insertion, the clipboard is left alone; if it holds more than 32 MB, the text is typed character by character.
- **Phantom phrases on silence** ("Thanks for watching", "To be continued", subtitle credits) are removed only when they are the entire
  result. In the middle of real text they stay. Looping ("yes yes yes …" twenty times) is collapsed: a word repeated 8 times in a row
  stays 3 times; a 2–4 word phrase repeated 5 times stays 2 times.

## How it works

```
right ⌘ ──▶ HotkeyMonitor (CGEventTap, flagsChanged, keyCode 54)
              │
              ▼
        AudioRecorder (fresh AVAudioEngine per recording → AVAudioConverter → 16 kHz mono Float32)
              │  + trim silence at both ends (Audio.trimSilence)
              ▼
        Transcriber (WhisperKit, CoreML/ANE, model openai_whisper-large-v3-…turbo_632MB)
              │
              ▼
        TextInserter (NSPasteboard + synthetic ⌘V, the clipboard is restored)
```

- `HotkeyMonitor` creates a tap with the `.listenOnly` option: the app does not intercept keyboard events, it only listens.
  The tap is recreated if the system disables it.
- `Transcriber` keeps the model in memory: ~6 s to load at startup, ~0.7 s to recognise a short phrase (see "Speed"). The first launch
  additionally spends time downloading (~630 MB into `~/Library/Application Support/WhisperTurbo/models`) and compiling the model.
- `TextInserter` inserts through the clipboard and puts the previous contents back if the user did not copy something of their own.
  Nothing is inserted into secure fields (passwords).
- The main menu is created in code (`MainMenu.swift`): without it a hand-assembled `NSApplication` has no working standard ⌘Q, ⌘W, ⌘V, ⌘C, ⌘A.

## Punctuation

Whisper large-v3-turbo often drops "?" and "!", especially on short phrases. Smart punctuation (on by default, switchable in the window
and the menu) does two things:

1. Passes the model a short example with correct punctuation in the dictation language (`promptTokens` in `Transcriber`). This sets the
   transcription style.
2. Insures the result in `Punctuation.swift`: if there is no final mark, it adds a full stop; if the last sentence starts with a question
   word, it puts "?" even in place of an already placed full stop.

Turn "Punctuation" off if you dictate the middle of a sentence and do not want marks. If you need the best possible punctuation, use
`openai_whisper-large-v3-v20240930_626MB` instead of the turbo model: it is slower but more careful with marks.

## Limitations and what can be tuned

- The interface and recognition language default to English (switchable in the window and the popover): auto-detection errs on short phrases.
- The ~0.7 s delay on a short phrase is mostly set by the Whisper encoder (~1.6 s on a 26 s recording). The model is changed with one
  line, `Settings.modelName`; a distilled variant may be faster but was not tried here. The non-turbo model
  `openai_whisper-large-v3-v20240930_626MB` is more precise with marks but slower.
- Text while you speak is only a draft in the bar; insertion into the field happens once, after the key is released, from the final pass.
- The app is not signed with a Developer ID (ad hoc / Apple Development), but launch at login can be turned on in the Settings tab.

## Interface design

The visual layer is built from shared pieces in `DesignSystem.swift` and the palette in `Brand.swift`: a 4/8 pt grid, three radii
(card 10, control 8, nested 6), one accent (violet), flat cards with thin lines instead of shadows, colour only for status. The window,
the popover and the bar (HUD) show the same state through a shared `StatusLine`. Text and button contrast was checked against WCAG: the
primary button fill is #6C3BFF (light theme) and #7650F5 (dark theme). The HUD is a SwiftUI bar with a live brand mark; its border is
drawn as a fill, not a stroke (a stroked capsule left straight "whiskers" at the edges).

Check without screen recording: the binary can render every screen and state to PNG (light and dark themes, EN and RU) without running
anything or touching your settings:

```bash
swift build && .build/debug/WhisperTurbo --render-ui /tmp/whisper-ui
```

The scenarios are described in `UIPreview.swift`; a new screen or state is one more line. The screenshots in the README are composed from these renders by `scripts/make-screenshots.py`. The main window is built like this: a transparent
title strip (an empty compact `NSToolbar` makes it taller and centres the traffic lights) holds the tabs and the status; there is no app
name or icon in the header. Strip sizes and traffic-light positions are read from a real `NSWindow` (`MainWindowController.makeWindow`)
rather than hard-coded. Pages in the preview are drawn borderless with those sizes; the `main-real-*` scenarios capture the whole real
window and are used to check the header. An app built for macOS 14 gets the older title layout (a 38 pt strip, traffic lights 20 pt apart),
so check with that very binary.

## Diagnostics

What happens at launch and during dictation is written to `~/Library/Application Support/WhisperTurbo/log.txt` (also duplicated to the
system log). It shows the model version, its load time and the state of the three permissions.

The log never contains dictated text: only durations, languages, character counts and errors. The text lives in the history and is erased
when its retention expires. The log has permissions 0600; above 512 KB it moves to `log.old.txt` and a fresh file starts. If lines with
text from older versions remain, the new version erases the text in them at launch ("[text hidden]").

## Tests

```bash
swift test
```

47 fast tests that need neither a microphone nor a model: punctuation, text cleaning and the hallucination filter, silence trimming, the
history (retention, permissions, a corrupted file), the log (text scrubbing, rotation, permissions), a clipboard snapshot on a separate
`NSPasteboard`, language selection, key masks.
