# Whisper Turbo for Windows

[← Back to the main page](../README.md) · [macOS version](../docs/macos.md)

The same dictation as on the Mac: hold a key, speak, and the text appears in the active field. Recognition is local
([whisper.cpp](https://github.com/ggml-org/whisper.cpp) through [Whisper.net](https://github.com/sandrohanea/whisper.net)),
the interface is built with [Avalonia](https://avaloniaui.net) on .NET 10.

## Layout

```
windows/
├── src/
│   ├── WhisperTurbo.Core/   platform-independent logic: recognition, dictation flow, history, settings, strings, punctuation
│   └── WhisperTurbo.App/    window, HUD bar, tray icon and everything Windows-specific (Platform/Windows)
├── tests/WhisperTurbo.Core.Tests/   87 tests for Core; they run on any OS
├── tools/UiPreview/         renders the windows to PNG without a screen, so the UI can be checked by eye on any OS
├── installer/WhisperTurbo.iss       installer (Inno Setup 6)
└── WhisperTurbo.Windows.slnx
```

The main idea: everything that can live in `Core` does, and it knows nothing about Windows. The dictation controller
(`DictationController`) talks to the interfaces `IAudioRecorder`, `ITextInserter`, `IHud`, `ISoundPlayer` and `ISpeechEngine`, so its flow
(hold, short tap, cancel, the 10-minute limit, a lost microphone, an insertion failure) is covered by tests with fake devices. The real
devices live in `src/WhisperTurbo.App/Platform/Windows`:

| File | What it does |
| --- | --- |
| `WindowsKeyboardHook.cs` | global key capture (`WH_KEYBOARD_LL`); ignores the app's own synthetic key presses |
| `WasapiRecorder.cs` | microphone capture through NAudio, straight to 16 kHz mono |
| `WindowsTextInserter.cs` | insertion: clipboard with restore and `Ctrl+V`, or typing character by character |
| `WindowsSounds.cs` | three short cues generated in memory |
| `WindowsAutostart.cs` | launch at sign-in (the current user's Run key) |

On other systems stubs (`NullPlatform`) are used instead, so the app also starts and draws on a Mac, which is handy for UI work.

## Build

Needs the [.NET SDK 10](https://dotnet.microsoft.com/download).

```bash
# test
dotnet test windows/WhisperTurbo.Windows.slnx

# build a self-contained folder (the .NET runtime is included, nothing to install)
dotnet publish windows/src/WhisperTurbo.App -c Release -r win-x64 --self-contained -o windows/dist/WhisperTurbo

# installer (needs Inno Setup 6, Windows only)
ISCC windows\installer\WhisperTurbo.iss
```

The publish output is a **folder, not a single file**: the native recognition libraries (`runtimes/win-x64`, `runtimes/vulkan/win-x64`)
must sit next to `WhisperTurbo.exe`. Libraries for other systems are removed automatically after publishing (see the end of
`WhisperTurbo.App.csproj`).

You can publish for `win-x64` from a Mac or Linux machine too, since `dotnet publish` is cross-platform.

### Self-test

```powershell
$env:WHISPERTURBO_HOME = "$env:TEMP\wt"
.\windows\dist\WhisperTurbo\WhisperTurbo.exe --selftest
Get-Content "$env:WHISPERTURBO_HOME\selftest.txt"
```

It checks that the native recognition library loads, the keyboard hook installs, writing to the clipboard works and the microphone opens.
It opens no windows and exits with code 0 when everything needed is in order. CI runs the same check.

### UI preview without a screen

```bash
dotnet run --project windows/tools/UiPreview -c Release -- /tmp/preview
```

Writes PNGs (at 2x) of the windows in every state (light and dark theme, recording, model download, history, settings) and of the
HUD bar into `<folder>/en` and `<folder>/ru`. The screenshots in the README are composed from these renders (and from the Mac app's
`--render-ui` output) by `scripts/make-screenshots.py`.

## Where the data lives

`%LOCALAPPDATA%\WhisperTurbo`: `models\` (the model), `settings.json`, `history.json`, `log.txt`.
The `WHISPERTURBO_HOME` environment variable overrides the folder (handy for tests and a portable install).

## Differences from the Mac version

| | Mac | Windows |
| --- | --- | --- |
| Recognition | WhisperKit, Neural Engine | whisper.cpp; GPU through Vulkan, otherwise CPU |
| Default key | right ⌘ | right Ctrl (right Alt or right Shift also work) |
| Models | one | "Accurate" (large-v3-turbo, 574 MB), "Balanced" (small, 190 MB), "Fast" (base, 60 MB) |
| Live draft while recording | yes | not yet |
| Menu bar / tray | menu bar | notification area |

## Downloads without a connection

The model download resumes from the part already received. If the connection drops, the window says "No internet connection" and the
download continues by itself when Windows reports that the network is back (`NetworkChange`), or on "Try again". A server error (for
example a 503) is told apart from a lost connection and shown as it is.

## What is not verified

The `Platform/Windows` layer (key capture, WASAPI, clipboard, `SendInput`) is written from the Win32 and NAudio documentation. It is exercised
automatically only by the self-test in CI (`--selftest`: library load, hook install, clipboard write, microphone open). The full end-to-end
scenario "press, speak, text appears in another app's window" is checked by hand. If you find a discrepancy, open an
[Issue](../../../issues) with the log (Settings → Diagnostics → "Open log").
