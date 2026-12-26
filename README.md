# Creator Agent 0.14.2

Creator Agent is a proactive content-creator manager. One Main Chat plans the whole operation, suggests ideas and next moves, tracks goals, runs briefs, and delegates to pre-built specialists. Users never create agents. Chat and Projects keep the Hark style. An opened project keeps the 0.13.5 studio.

Zero setup: bundled Windows engines, no MCP recipes, no pasted API keys. The local engine starts with the app. Paid search, YouTube data, covers, and optional model chat go through the owner-run `/gateway`. Live voice and cloud computers stay later.

## Windows build and install

This Linux environment cannot produce the Windows installer. On the Windows machine:

```powershell
. .\tool\environment.ps1
.\tool\fetch-bundled-runtime.ps1
.\tool\build-desktop.ps1
.\tool\release-windows.ps1
```

Install with `Creator-Agent-Setup.exe`. The app lives at `%LOCALAPPDATA%\Programs\Creator Agent\Creator Agent.exe`. Shortcuts stay on that launcher. Docs open from **Settings → Help**. Updates appear in **Settings → Updates**, download the small app zip, and install only after you click **Download and install**. Engines stay in a shared runtime folder unless that runtime hash changed. Android updates stay an APK. First launch opens the working interview. Direct send and the 9 AM brief are on by default.

The product contract is `docs/PRODUCT-SPEC.md`. `docs/FEATURE-CHECKLIST.md` records R1–R91 status. Owner OAuth setup is `docs/OWNER-SETUP.md`. Release tags are `docs/RELEASING.md`. Gateway environment variables are in `gateway/README.md`. A greeting is a check-in. The daily brief arrives on its schedule or when you ask for it.

# Creator Agent 0.10.0

Version 0.10 brings a softer sky and translucent controls to Chat and Projects. Open a project for the white studio, colorful specialist icons and a dedicated chat. Your existing local workspace and connection settings carry over.

## Pick up a conversation

- Select **What I remember** under the composer to see the saved notes and excerpts selected for your current draft. Type **/recall Roman roads** to search prior shared messages locally. Exclude an exchange here if you want it left out of future app recall.
- Say “My series is called Road Notes” or “I prefer plain language” in a normal chat. Short, direct statements can become editable memories. Use **/remember Include the filming location in my production checklist** to save a specific instruction locally. Use **/memory** to inspect, correct, replace, mark private or forget saved notes. Use **/note** for a local-only note.
- Conversation recall and automatic learning have separate switches. Turning off recall stops the app adding chat excerpts. Saved notes have their own privacy control. A provider may keep its own conversation history. Excluding local context does not erase an existing provider session.

## Set up your manager

**Up next** opens check-ins. When enabled, a local daily brief arrives in Main Chat at your chosen time. It includes a weekly review on Sunday and the previous month’s review on the first. Missed briefs catch up on the same day. Deadline and post reminders run locally. No provider calls are needed for these checks.

On Windows, open the chat you want and type **/schedule** to authorize a task for an explicit model. Pick Once, Every day, Weekdays or Sundays. Each task sends the prompt and regular chat context. It can consume quota and use enabled tools. Check the task status and result in that chat. Model changes pause the task. Creator Agent needs to be running. Minimize to the tray to keep checks active. Closing the window exits the app.

## Post reviews and production

Open **Channel review → Posts** to track a published post and log cumulative results. The daily brief highlights due reviews. Comparisons require three earlier results for the same platform, account, format and age. Social analytics still require manual input or daily totals from CSV.

For a vertical preview, open a project and review the references in **Production → Sources**. Mark an actual reference **I checked this**, then review your scenes and narration. Run **/goal** when ready. Voice generation may send the script to online speech synthesis. Check the resulting video and cover in Files. Accepting a private review does not publish anything. Old goal instructions below describe prior releases and are superseded by this workflow.

See CREATOR-WORKFLOW-AUDIT.md for scope, limitations and recommended next steps.

# Creator Agent · Personal Windows & Android Workspace (0.7.0)

[Quick start](QUICKSTART.md) · [Third-party notices](THIRD_PARTY_NOTICES.md) · [PRD](../output/creator-agent-personal-prd.md) · [Interface spec](../output/creator-agent-interface-spec.md)

**OpenClaw 2026.6.6 is the single agent engine.** Creator Agent `0.7.0` pairs an isolated **48-tool** OpenClaw Gateway (`127.0.0.1:19489`) and **21 local engines** with a **live `Activity` dashboard**, **tabbed Grok Bot Studio right pane (`Preview | Steps | Files | Plan`)**, **Hermes-style parallel `@mention` delegation**, **autonomous `/goal` production pipeline**, **offline Windows mic dictation**, and a **Windows System Tray host**.

## Rebuild & verify on Windows

```powershell
. .\tool\environment.ps1
flutter pub get
dart analyze lib test
flutter test --no-pub -r expanded
node --test openclaw-plugin/test/*.test.mjs
.\tool\build-desktop.ps1
python tool\desktop_smoke.py --projects --activity --wait-connected --models
.\tool\release-windows.ps1
```

## Key modules

| Path | Responsibility |
| --- | --- |
| `lib/shell.dart` | Sidebar, bottom navigation, Projects page |
| `lib/phone_link.dart` | Gateway address, phone pairing, PC-off brief snapshot |
| `lib/activity_panel.dart` | Live `Activity` dashboard (active runs with ticking elapsed clocks, phase/round badges, goals, delegations, approvals, audit log) |
| `lib/mcp_manager.dart` | Isolated OpenClaw `mcp.servers` registry manager, safe recipes, secret-literal guard, and `openclaw mcp probe --json` |
| `lib/tools_panel.dart` | Built-in tools (engine health and what each role may use) |
| `lib/agent_timeline.dart` | Live collapsible `AgentStepTimeline` (ticking elapsed timer + round pill), `richSourceStrip`, `inlineMediaCard`, `goalProgressCard` |
| `lib/creator_bridge.dart` | Authenticated loopback bridge enforcing per-role scopes across 48 `ca_*` tools |
| `lib/role_capabilities.dart` | Canonical 8-role tool allowlist (`0.7.0`), PRD rules (`ROL-01..05`), and `SKILL.md` playbooks |
| `lib/creator_toolkit.dart` | Dart wrapper for `openclaw-plugin/creator_toolkit.py` (21 local engines) |
| `lib/openclaw_runtime.dart` | Isolated OpenClaw Gateway launcher preserving `mcp.servers` & `bundle-mcp` |
| `tool/WindowsHost.cs` | x64 WinForms host with System Tray menu (`Open` / `Quit (stops Gateway)`) |
