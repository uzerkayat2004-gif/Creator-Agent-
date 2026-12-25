# Creator Agent 0.14.2

Open the app, finish the short interview, and talk in Main Chat. A greeting opens today’s brief. Ideas appear from your goals, memory, and unfinished work. Attach notes or files from the composer. Production can stop at research, outline, shot list, or a full 1080×1920 cut. Publishing stays behind an exact approval.

Windows install: run `Creator-Agent-Setup.exe`. The app opens from `%LOCALAPPDATA%\Programs\Creator Agent\Creator Agent.exe`. The local engine starts on its own. If it stays down after retries, use **Fix it** on the home screen. Engine status and logs are under **Models → Advanced / Diagnostics**. Desktop and Start Menu shortcuts stay on that path after updates. Docs live in the `docs` folder and open from **Settings → Help**. **Settings → Updates** checks GitHub Releases and downloads the app zip; the runtime zip downloads only when its hash changed. Nothing installs until you click **Download and install**. Android updates stay an APK. Optional **Start with Windows** is off by default and opens minimized to the tray so the 9 AM brief can still run. Close hides to the tray; tray **Quit** exits. The phone keeps a local notebook, can use the owner gateway for chat, and can play a Short produced on Windows.

# Creator Agent 0.10.0

Version 0.10 brings a softer sky and translucent controls to Chat and Projects. Open a project for the white studio, colorful specialist icons and a dedicated chat. Your existing local workspace and connection settings carry over.

## Pick up a conversation

- Select **What I remember** under the composer to see the saved notes and excerpts selected for your current draft. Type **/recall Roman roads** to search prior shared messages locally. Exclude an exchange here if you want it left out of future app recall.
- Say “My series is called Road Notes” or “I prefer plain language” in a normal chat. Short, direct statements can become editable memories. Use **/remember Include the filming location in my production checklist** to save a specific instruction locally. Use **/memory** to inspect, correct, replace, mark private or forget saved notes. Use **/note** for a local-only note.
- Conversation recall and automatic learning have separate switches. Turning off recall stops the app adding chat excerpts. Saved notes have their own privacy control. A provider may keep its own conversation history. Excluding local context does not erase an existing provider session.

## Set up your manager

**Up next** opens check-ins. When enabled, a local daily brief arrives in Main Chat at your chosen time. It includes a weekly review on Sunday and the previous month’s review on the first. Missed briefs catch up on the same day. Deadline and post reminders run locally. No provider calls are needed for these checks.

On Windows, open the chat you want and type **/schedule** to authorize a task for an explicit model. Pick Once, Every day, Weekdays or Sundays. Each task sends the prompt and regular chat context. It can consume quota and use enabled tools. Check the task status and result in that chat. Model changes pause the task. Creator Agent needs to be running. Minimize or close to the tray to keep checks active. Tray **Quit** exits the app.

## Post reviews and production

Open **Channel review → Posts** to track a published post and log cumulative results. The daily brief highlights due reviews. Comparisons require three earlier results for the same platform, account, format and age. Social analytics still require manual input or daily totals from CSV.

For a vertical preview, open a project and review the references in **Production → Sources**. Mark an actual reference **I checked this**, then review your scenes and narration. Run **/goal** when ready. Voice generation may send the script to online speech synthesis. Check the resulting video and cover in Files. Accepting a private review does not publish anything. For project file tools, add input media and PDFs to that project’s output folder first.

See CREATOR-WORKFLOW-AUDIT.md for scope, limitations and recommended next steps.

# Creator Agent 0.7.0 · Windows (Live Working Studio & MCP Hub)

## What is new in 0.7.0

- **Live `Activity` Dashboard (`Chat | Projects | Activity`)** — Watch active OpenClaw runs across Main Chat and all specialist threads with ticking `00:XX` elapsed timers, current phase/tool round chips, live step timelines, Goal pipelines, specialist handoffs, pending human approvals (Approve/Deny inline), and the recent tool audit log.
- **Tabbed Grok Bot Project Studio Right Pane (`Preview | Steps | Files | Plan`)**:
  - **Preview** — Real latest Cover PNG, **headless browser snapshot**, diagram PNG, or playable MP4 card + live active run box and quick role action button.
  - **Steps** — Chronological tool-step trace across the project's specialists with durations and previews.
  - **Files** — Sandboxed `Outputs/<projectId>/` file browser with inline preview for `.md/.txt/.json/.csv/.srt/.html/.svg` and external open/reveal for media.
  - **Plan** — Progress bar, assigned role tools, Goal pipeline, milestones, tasks, artifacts, and routines.
- **10 New Built-in `ca_*` Tools (38 → 48 tools, 14 → 21 local engines)**:
  - `ca_browser_snapshot` (Playwright Chromium `1280×720` PNG + DOM text, SSRF-safe, stops on bot checks)
  - `ca_media_search` (Wikimedia Commons + Openverse key-free public-domain/CC images)
  - `ca_download_asset` (SSRF-safe download into `Outputs/<projectId>/`, 12 MB cap)
  - `ca_list_project_files`, `ca_read_project_file`, `ca_write_project_file` (strictly sandboxed relative paths, 200 KB cap)
  - `ca_read_pdf` (`pypdf` text extraction; note: `nano-pdf` CLI is an AI slide editor, not a text extractor)
  - `ca_video_edit` (FFmpeg `trim`, `reframe_vertical` 9:16, `burn_captions` `.srt`, `normalize_audio`)
  - `ca_render_diagram` (HTML/CSS/SVG chart & explainer card → PNG via Playwright Chromium)
  - `ca_github_activity` (read-only public commits via `gh api`)
- **3-Tab Tools & MCP Hub (`Local Engines` | `OpenClaw MCP` | `Role Permissions`)** — Manage OpenClaw's isolated `mcp.servers` registry safely (no raw API secrets allowed in JSON), add one-click recipes (Playwright Browser MCP, Sandboxed Project Filesystem MCP, Knowledge Graph Memory MCP, GitHub env-token template, Obsidian Local REST template), toggle/remove/probe via `openclaw mcp probe --json`, and inspect all 8 roles' exact permissions.
- **Live Elapsed Clocks & Round Badges** on `AgentStepTimeline` (`R1/3`, `00:07`), zero fake spinners, and `OpenClawRuntime.ensureConfig()` now preserves user-configured `mcp.servers` across restarts (`bundle-mcp`).

## Optional upgrades not auto-enabled

- **Neural `edge-tts` voices:** Python 3.14 currently lacks `typing_extensions` (Creator Agent falls back to built-in Windows offline SAPI → MP3). Run `pip install typing_extensions` in Python 3.14 to unlock neural `edge-tts` voices.
- **Optional API-backed upgrades:** Brave / Tavily / Exa search keys, official X / LinkedIn / YouTube publishing APIs, OpenClaw `workboard` / `memory-wiki`, cloud sandboxes (E2B/Modal), and cross-device sync.

## Upgrade and rollback

Close Creator Agent from the tray before running Creator-Agent-Setup.exe. Windows installs 0.10.0 alongside 0.9.0. To go back, quit 0.10.0 and launch %LOCALAPPDATA%\Programs\Creator Agent\0.9.0\Creator Agent.exe. Both versions share local data. Back up the database before switching.
