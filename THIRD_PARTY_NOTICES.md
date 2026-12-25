# Third-Party Notices

Creator Agent 0.7.0 integrates with or packages the following third-party software components:

## Flutter Engine (Windows)
See `license.windows_flutter.md` bundled alongside the Windows application executable for Flutter and third-party engine license notices.

## OpenClaw (external local runtime, not redistributed in installer)
Creator Agent connects to a locally installed OpenClaw Gateway (tested against OpenClaw 2026.6.6) over the documented Gateway WebSocket protocol v4 and ships a local tool plugin manifest targeting `openclaw` >= 2026.5.17.
- License: MIT License, Copyright (c) 2026 OpenClaw Foundation (`https://github.com/openclaw/openclaw/blob/main/LICENSE`)

## Dart / Flutter Packages
Exact locked versions are recorded in `pubspec.lock`:
- `material_ui` (BSD-style / Flutter ecosystem license)
- `sqlite3` (MIT License)
- `ffi` (BSD-3-Clause License)
- `cupertino_icons` (MIT License)

## FFmpeg / FFprobe (optional external local runtime)
Used only when the creator invokes **Local video -> Assemble a Short**. FFmpeg binaries are not bundled in the Creator Agent installer.

## Node.js (external local runtime)
Used to run the locally installed OpenClaw Gateway entrypoint (`openclaw.mjs`). Node.js binaries are not bundled in the Creator Agent installer.

## Optional Local Media & Research Tools (external runtimes, not redistributed)
Used by `openclaw-plugin/creator_toolkit.py` only when installed locally on the user's PC:
- `yt-dlp` (Unlicense), `httpx` / `BeautifulSoup` / `Pillow` / `edge-tts` / `faster-whisper` / `Playwright Chromium` (MIT/Apache/BSD ecosystems).
- Remotion React project scaffolding (`remotion` / `@remotion/cli`, optional npm install by the user inside their output folder).

## Google Antigravity CLI & OpenAI Codex CLI
Not bundled in the Creator Agent installer and never modified or redistributed.

## Inter

Inter by the Inter Project Authors is bundled under the SIL Open Font License 1.1. See assets/fonts/OFL.txt and https://github.com/google/fonts/tree/main/ofl/inter.
