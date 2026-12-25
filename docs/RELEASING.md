# Releasing Creator Agent

Tag a version to publish installers. The workflow `.github/workflows/release.yml` runs on `v*` tags.

## What a tag publishes

- `Creator-Agent-Setup.exe`
- `Creator-Agent.apk`
- `SHA256SUMS`

The app checks `https://github.com/uzerkayat2004-gif/Creator-Agent-/releases/latest`, shows release notes, downloads the setup file, and verifies SHA-256. It installs only after the owner clicks **Download and install**.

## Local Windows build

```powershell
. .\tool\environment.ps1
.\tool\fetch-bundled-runtime.ps1
.\tool\build-desktop.ps1
.\tool\release-windows.ps1
flutter build apk --release
```

Install path is `%LOCALAPPDATA%\Programs\Creator Agent\Creator Agent.exe`. Version files live in a hidden `app-<version>` folder. Shortcuts always point at the stable launcher. The same sparkles-on-sky icon is used for the Windows executables, the installer, and the Android launcher.

`tool\fetch-bundled-runtime.ps1` drops source maps, declaration files, tests, docs, and compiled-away `.ts` files from the bundled `node_modules`. It writes `openclaw/openclaw.mjs` as a shim to `node_modules/openclaw/openclaw.mjs` and fails unless `node openclaw.mjs --version` succeeds. `tool\release-windows.ps1` fails if any staged path would exceed 240 characters under the install directory, if `dist/entry.(m)js` is missing, or if the staged `openclaw.mjs --version` check fails. If `rc.exe` is missing, the build uses `tool\windows-version.res`. Install failures are written to `%TEMP%\CreatorAgentSetup.log`.

## Code signing

Signing is not set up. SmartScreen will warn. To sign later, set `CREATOR_AGENT_SIGN_CERT` to a PFX path and `CREATOR_AGENT_SIGN_PASSWORD` if needed. `tool\release-windows.ps1` calls `signtool` only when that variable is present. Do not buy a certificate from this repo.

## After publishing

1. Confirm the GitHub Release has the three files.
2. Install on a clean Windows account and run `.\tool\verify-windows.ps1`.
3. Install the APK on a phone and run `.\tool\verify-android.ps1`.
4. Record live-account results in **Settings → Studio workflows → Live test notes**.
