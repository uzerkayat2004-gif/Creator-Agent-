# Creator Agent

A creator manager that runs on your own computer. You talk to one manager, it keeps track of your projects and hands work to seven specialists: project manager, researcher, analyst, social manager, producer, editor and designer.

Windows is the main app. Android is a companion for tasks, approvals and requests.

New here? Read the [quick start](QUICKSTART.md).

## How it works

```mermaid
flowchart LR
  You --> Chat[Main chat and project chats]
  Chat --> Engine[Engine: runs, retries, approvals]
  Engine --> Google[Google's Antigravity program]
  Engine --> ChatGPT[OpenAI's Codex program]
  Google & ChatGPT --> Tools[App tools, checked for role and project]
  Tools --> Data[(Your data, on this PC)]
```

- **The engine is part of the app.** There is no server to start. It opens the Google or OpenAI program you signed in to, and that program does its own thinking.
- **Every tool request passes one check.** An unknown caller, tool or argument is refused. Each specialist only gets the tools for its role and its own project.
- **Nothing is published by the app.** Drafts are private. Agents cannot press post, send, delete or pay controls in the browser.
- **Your data stays here** unless you link a phone or use a feature that names an outside service.

## Folders

| Folder | What is in it |
|---|---|
| `lib/engine` | Runs, provider programs, roles, schedules |
| `lib/tools` | The tool server, tool handlers and the generated tool list |
| `lib/data` | Projects, tasks, memory, drafts, approvals, sign-in storage |
| `lib/platform` | Windows and Android parts: phone link, voice, updates |
| `lib/ui` | Screens and visual style |
| `contracts/tools` | The tool list everything else is generated from |
| `assets/skills` | Short playbooks the specialists follow |
| `toolkit` | Python helpers for research, media and the browser |
| `gateway` | Optional server for linking a phone |
| `tool` | Build, release and check scripts |
| `test` | Tests |
| `docs` | [Product spec](docs/PRODUCT-SPEC.md), [owner setup](docs/OWNER-SETUP.md), [releasing](docs/RELEASING.md), [browser](docs/shared-browser.md), [tools and Windows control](docs/tool-routing-and-windows.md) |

[docs/engine/LEDGER.md](docs/engine/LEDGER.md) lists what is tested, partly tested and not built. Read it before relying on a feature.

## Build and test

Run the tests on any system with Flutter:

```bash
flutter pub get
flutter analyze
flutter test
node --test gateway/test/*.test.mjs
python -X utf8 test/creator_toolkit_test.py
python -X utf8 test/browser_service_test.py
```

The browser tests need Playwright with Chromium.

Build the app on Windows:

```powershell
. .\tool\environment.ps1
.\tool\fetch-bundled-runtime.ps1
.\tool\build-desktop.ps1
.\tool\release-windows.ps1
```

After changing `contracts/tools/tools.json` or `assets/skills`, run `dart run tool/generate_tools.dart`.

[Changes](CHANGELOG.md) · [Third-party notices](THIRD_PARTY_NOTICES.md)
