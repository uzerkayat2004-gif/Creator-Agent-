# Releasing Creator Agent

Tag a version to publish installers. The workflow `.github/workflows/release.yml` runs on `v*` tags.

## What a tag publishes

- `Creator-Agent-App-<version>.zip` — Flutter app, toolkit, and docs. Built on every release.
- `Creator-Agent-Runtime-<hash>.zip` — Python, Playwright, Piper, and media engines. Rebuilt only when the runtime content hash changes; otherwise the cached zip is reused and attached again so the latest release stays self-contained.
- `Creator-Agent-Setup.exe` — fresh-install setup. The fast path embeds the app component and fetches the runtime zip from the same release when that runtime is not already installed. Set `CREATOR_AGENT_EMBED_RUNTIME=1` to embed the runtime for an offline installer.
- `Creator-Agent-Update.json` — app and runtime file names, sizes, SHA-256 values, and the required runtime hash.
- `Creator-Agent.apk` — Android stays an APK. There is no Android component updater.
- `SHA256SUMS`

The Windows app checks `https://github.com/uzerkayat2004-gif/Creator-Agent-/releases/latest`, reads the update manifest, and downloads the app zip. It downloads the runtime zip only when the installed runtime hash differs. SHA-256 is verified before install. Nothing installs until the owner clicks **Download and install**, then confirms **Install and relaunch**.

0.14.1 clients still download `Creator-Agent-Setup.exe`. Keep that asset on every release so those installs can move to the component layout.

## Local Windows build

Install the [Microsoft Visual C++ x64 Redistributable](https://aka.ms/vs/17/release/vc_redist.x64.exe) on build and target machines. Whisper needs the OpenMP runtime (vcomp140.dll); the embedded Python runtime alone does not supply it. After refreshing the runtime, check both engines without relying on tools on PATH:

```powershell
.\build\bundled-runtime\engines\whisper-cli.exe -h
.\build\bundled-runtime\piper\piper\piper.exe --help
```

```powershell
. .\tool\environment.ps1
.\tool\fetch-bundled-runtime.ps1
.\tool\build-desktop.ps1
.\tool\release-windows.ps1
flutter build apk --release
```

Install path is `%LOCALAPPDATA%\Programs\Creator Agent\Creator Agent.exe`. The app payload lives in a hidden `app-<version>` folder. Engines live in a shared hidden `runtime-<hash>` folder named from the first 12 hex characters of the runtime content hash. `current.txt` records the app version. `runtime.txt` records the full runtime hash. Shortcuts always point at the stable launcher. An app update swaps only `app-<version>` when the runtime hash is unchanged.

The same sparkles-on-sky icon is used for the Windows executables, the installer, and the Android launcher.

`tool\release-windows.ps1` fails if any staged path would exceed 240 characters under the install directory. If `rc.exe` is missing, the build uses `tool\windows-version.res`. Install failures are written to `%TEMP%\CreatorAgentSetup.log`.

When the runtime hash matches `build\component-cache`, the release script skips rebuilding the runtime zip. That fast path is meant to finish in minutes. The first release after a Python, Playwright, Piper, or engine change rebuilds the runtime zip.

## Code signing

Signing is not set up. SmartScreen will warn. To sign later, set `CREATOR_AGENT_SIGN_CERT` to a PFX path and `CREATOR_AGENT_SIGN_PASSWORD` if needed. `tool\release-windows.ps1` calls `signtool` only when that variable is present. Do not buy a certificate from this repo.

## After publishing

1. Confirm the GitHub Release has the app zip, runtime zip, setup, update manifest, APK, and `SHA256SUMS`.
2. Install on a clean Windows account and run `.\tool\verify-windows.ps1`.
3. Install the APK on a phone and run `.\tool\verify-android.ps1`.
4. Record live-account results in **Settings → Studio workflows → Live test notes**.
