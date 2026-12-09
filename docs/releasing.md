# How to publish a release

Releasing is fully automatic: GitHub Actions builds both versions and attaches the finished installers to the release.

## Publish a version

```bash
git tag v1.0.0
git push origin v1.0.0
```

Within 10–20 minutes the **Releases** page shows a release with these files:

| File | What it is |
| --- | --- |
| `WhisperTurbo-macOS.dmg` | Mac installer (a disk image: drag the app to Applications) |
| `WhisperTurbo-macOS.zip` | the Mac app in an archive |
| `WhisperTurbo-Windows-Setup.exe` | Windows installer (no administrator rights needed) |
| `WhisperTurbo-Windows-portable.zip` | Windows without installing |
| `SHA256SUMS.txt` | checksums of all files |

The file names deliberately contain no version number: links such as `releases/latest/download/WhisperTurbo-macOS.dmg` in the README
always point at the latest release.

The version number is taken from the tag (`v1.2.3` → `1.2.3`) and ends up in the app and the installer. GitHub generates the release notes
from the change history; you can edit them on the release page.

## What is checked on every commit

The `CI` workflow (`.github/workflows/ci.yml`) runs on every push and pull request:

- **macOS:** `swift test`, then the app is built with `scripts/build-app.sh`.
- **Windows:** `dotnet test`, a self-contained publish, `WhisperTurbo.exe --selftest` (native recognition libraries, keyboard hook,
  clipboard, microphone) and a check that the installer builds.

A release is built from scratch and does not reuse CI artifacts.

## Code signing

Right now both versions are **unsigned**, so the system warns on first launch (the README explains how to get past it). To make the warnings
go away:

- **macOS:** join the Apple Developer Program, get a Developer ID certificate and notarise the app (`notarytool`). Put the secrets
  (the `.p12` certificate, its password, the Apple ID) into **Settings → Secrets and variables → Actions** and add a certificate import
  step to `release.yml` before `build-app.sh`.
- **Windows:** a code-signing certificate (or Azure Trusted Signing) and a `signtool` step over `WhisperTurbo.exe` and the installer.

Everything works without signing: the user confirms the launch once.
