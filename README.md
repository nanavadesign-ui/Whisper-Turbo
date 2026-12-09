<div align="center">

![Whisper Turbo](Resources/Promo/readme-hero.png)

# Whisper Turbo

**Dictate by voice into any text field on Mac and Windows.**
Hold a key, speak, let go: the text appears where your cursor is.

Everything is transcribed on your computer. No cloud, no subscription, no sign-up.

[**Download**](#download) · [How to use](#how-to-use) · [FAQ](#faq) · [Build from source](#build-from-source)

</div>

## Download

| | macOS | Windows |
| --- | --- | --- |
| **Installer** | [WhisperTurbo-macOS.dmg](../../releases/latest/download/WhisperTurbo-macOS.dmg) | [WhisperTurbo-Windows-Setup.exe](../../releases/latest/download/WhisperTurbo-Windows-Setup.exe) |
| **No install** | [WhisperTurbo-macOS.zip](../../releases/latest/download/WhisperTurbo-macOS.zip) | [WhisperTurbo-Windows-portable.zip](../../releases/latest/download/WhisperTurbo-Windows-portable.zip) |
| **Requires** | macOS 14 or later, Apple silicon Mac | Windows 10 or 11, 64-bit |
| **Default key** | Right ⌘ | Right Ctrl |

All releases and checksums: [Releases](../../releases).

## Screenshots

Both apps share the same look and behaviour: a main window, a floating bar with a live draft while you speak, and a tray or menu bar icon. Light and dark themes follow the system. The interface is available in English and Russian.

**macOS**

![Whisper Turbo on macOS: the main window in the light theme, recording with a live draft in the dark theme, the menu bar popover and the floating bar](docs/images/macos.jpg)

**Windows**

![Whisper Turbo on Windows: the main window in the light theme, recording in the dark theme, the history and the floating bar](docs/images/windows.jpg)

## How to use

1. Put the cursor in any field: an email, a chat, a document, a browser.
2. **Hold** the dictation key and speak. A small bar at the bottom of the screen shows the sound level.
3. **Release** the key. A couple of seconds later the text is in the field, capitalised and punctuated.

| Action | Result |
| --- | --- |
| Hold | Records while the key is held |
| Short tap | Keeps recording; another tap finishes |
| `Esc` | Cancels: nothing is inserted |
| Another key together with the dictation key | Treated as a normal shortcut, dictation is cancelled |

You can change the dictation key in Settings. Closing the window does not quit the app: it stays in the tray (Windows) or the menu bar (Mac) and waits for your key.

## Features

- **Works offline.** Internet is needed once, to download the speech model.
- **Six languages:** Russian, English, German, Spanish, French, Ukrainian. Pick one, or let auto-detect choose among the ones you tick.
- **Smart punctuation:** capital letter and a full stop or question mark.
- **Your clipboard survives.** Text goes in via the clipboard and your previous contents are restored. A typing mode that never touches the clipboard is available too.
- **Safety net.** If insertion fails, the text stays on the clipboard and in the history.
- **History for 1–2 days** (or off). Stored only on your computer.
- **Launch at login**, quietly, without a window.

## Installation

### macOS

1. Open `WhisperTurbo-macOS.dmg` and drag Whisper Turbo to Applications.
2. The app is not signed with an Apple certificate, so macOS blocks it the first time. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
3. Grant **Microphone**, **Accessibility** and **Input Monitoring**. Without them the app cannot hear you or type for you.
4. Wait for the first model load: about 630 MB is downloaded and prepared for the Neural Engine. The first launch takes a few minutes; later launches take seconds.

### Windows

1. Run `WhisperTurbo-Windows-Setup.exe`. No administrator rights needed: it installs into your user profile.
2. The app is not signed, so Windows may show a blue SmartScreen warning. Click **More info → Run anyway**.
3. Click **Download** in the app window: the speech model (574 MB) is downloaded once and resumes if interrupted.
4. On slower computers Settings offers smaller models: Balanced (190 MB) and Fast (60 MB).

Portable (`.zip`): unpack anywhere and run `WhisperTurbo.exe`.

## FAQ

**Does it send my voice to a server?**
No. Recognition runs on your computer. The only network use is downloading the model from [Hugging Face](https://huggingface.co) on first run. The log never contains dictated text.

**Why do macOS or Windows warn me on first launch?**
The app is not signed with a paid developer certificate. The source is open and releases are built by GitHub Actions, so you can verify or build it yourself.

**It is slow.**
On Mac the Neural Engine does the work. On Windows the fastest setup is a graphics card (on by default, via Vulkan) or a strong CPU. On a weak machine pick the Balanced or Fast model in Settings → Recognition model.

**Windows: text is not inserted into one app.**
If that app runs as administrator, Windows does not let a normal program send it keystrokes. Run Whisper Turbo as administrator too, or switch Insertion to Type in Settings. Either way the text stays on the clipboard: press Ctrl+V.

**Where is my data?**
macOS: `~/Library/Application Support/WhisperTurbo`. Windows: `%LOCALAPPDATA%\WhisperTurbo`. It holds the model, settings, history and log. Delete the folder and nothing is left.

**Something is broken.**
Open [Issues](../../issues) and attach the log: Settings → Diagnostics → Open log. The Windows version is new, and your report helps polish it.

## Build from source

| | macOS | Windows |
| --- | --- | --- |
| Needs | Xcode 16+, Swift 6 | .NET SDK 10 |
| Build | `./scripts/build-app.sh` | `dotnet publish windows/src/WhisperTurbo.App -c Release -r win-x64 --self-contained -o windows/dist/WhisperTurbo` |
| Test | `swift test` | `dotnet test windows/WhisperTurbo.Windows.slnx` |
| Installer | `./scripts/build-dmg.sh` | `ISCC windows/installer/WhisperTurbo.iss` (Inno Setup 6) |
| Details | [docs/macos.md](docs/macos.md) | [windows/README.md](windows/README.md) |

Releases are built automatically: push a tag like `v1.0.0` and GitHub Actions builds both versions and attaches the installers to the release ([how it works](docs/releasing.md)).

## Credits

[WhisperKit](https://github.com/argmaxinc/WhisperKit) (Mac), [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and [Whisper.net](https://github.com/sandrohanea/whisper.net) (Windows), [OpenAI Whisper](https://github.com/openai/whisper) models, Windows UI built with [Avalonia](https://avaloniaui.net).

## License

[MIT](LICENSE)
