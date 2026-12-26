# Creator Agent 0.13.5 — gap review against the product documents

**Review type:** read-only product and engineering review. App code was not changed. No pull request was opened.  
**Source reviewed:** `main` at `18933d4` (`0.13.5: Project studio UI refresh (#1)`). `pubspec.yaml` says `0.13.5+19`.  
**Previous review:** Creator Agent 0.13.1 gap analysis.  
**Product documents:** personal PRD, interface spec, development roadmap, interface reference HTML.  
**Git history in this repo:** two commits only. `ff7d87b` imported 0.13.4 source. `18933d4` applied the 0.13.5 studio restyle. The 0.13.2–0.13.4 upgrades are present only as that imported tree; they cannot be diffed commit-by-commit against 0.13.1.  
**Runtime check:** source, plugin, installer scripts, Android project, and tests were inspected. The Windows app was not launched. Live tool success on a fully tooled PC is inferred from the implementation.

The 0.13.5 release refreshed the opened-project studio. Chat, Projects overview, the OpenClaw plugin, the 51-tool bridge, media engines, briefs, drafts, analytics, and publishing are the same capability set as the imported 0.13.4 tree. The product is still a local workspace with an optional, separately installed agent. It is not yet a daily-usable Creator Agent that matches the documents.

---

## How to read this report

| Label | Meaning |
| --- | --- |
| **Fixed** | The previous finding is no longer true in 0.13.5. |
| **Partly fixed** | Something moved, and the documented job still fails. |
| **Still missing** | The previous finding still holds. |
| **Working / Limited / Stubbed / Missing** | Same meaning as the 0.13.1 report. |

**Verified** means read in this copy’s source or observed in `flutter analyze` / `flutter test`. **Inferred** means a likely runtime consequence that was not executed here.

Prices below were checked against public pages on 25 December 2026. Treat them as planning figures.

Out of scope, as requested: live speech-to-speech voice, hosted cloud computers, always-on cloud execution.

---

## 1. Short summary

### What is ready

- Local project workspace: create, find, archive, reopen, milestones, tasks, SQLite persistence, per-thread drafts and scroll.
- Opened-project studio in 0.13.5: specialist roster with role lines, conversation in the middle, wrapping Preview / Browser / Steps / Files / Plan tabs. Chat and the Projects list keep the earlier Hark-style layout.
- Role allowlists and a loopback bridge for **51** `ca_*` tools, enforced in OpenClaw config and `CreatorBridgeServer.dispatch`.
- Private X/LinkedIn draft storage, independent channel edits, version lists.
- Local 9:00 brief templates, Sunday weekly review, month-start monthly review, once the owner turns briefs on and leaves the Windows app running.
- Manual channel totals, CSV import, manual post tracking, 24-hour and 7-day review windows, like-for-like comparison math.
- Isolated per-project, per-role Chromium profiles on Windows.
- Role isolation, approval records bound to a content hash, and “publishing stays off” rules.

### Biggest blockers to the documented app

1. **A clean Windows install still cannot start chat.** The installer copies the Flutter app, `DeviceLogin.exe`, and `openclaw-plugin/`. It does not copy Node.js, OpenClaw, Python, FFmpeg, Playwright Chromium, or the speech engines. `OpenClawRuntime.locate()` looks first for `$exeDir\data\runtime\node.exe` and `$exeDir\data\openclaw\openclaw.mjs`. Those paths are empty after install.
2. **Android still has no agent engine.** `AgentController.start()` returns “Direct mobile AI requires a paired remote Gateway (not configured).” The release manifest has no `INTERNET` permission.
3. **Research, voice, captions, covers, and the Short renderer still depend on programs the user must install**, and the backends are scrapers, yt-dlp, edge-tts, faster-whisper `tiny`, Pillow templates, and a text-card slideshow.
4. **The history Short the buttons produce is still a narrated text card**, not footage or licensed images, timed captions, and a real edit. `deliverableMode` is stored and never read by `/goal`.
5. **Daily chat still defaults to “Review before send.”** Briefs are still off by default. A greeting still does not open the brief.
6. **Analytics are still typed or pasted.** Publishing still has no client. Approving a review records a decision and sends nothing.
7. **Users are still shown MCP recipes that call `npx`.** That is the opposite of zero setup.

Until the Windows installer ships the runtime and local media engines, and chat works on first launch, every later specialist upgrade stays unreachable for a new user.

---

## 2. Status of every finding from the 0.13.1 report

### Cross-cutting facts

| # | 0.13.1 finding | 0.13.5 status | Evidence |
| --- | --- | --- | --- |
| C1 | Windows installer does not ship the agent runtime or media engines. | **Still missing.** Locator now knows bundled paths; the payload still omits them. | `tool/release-windows.ps1` copies `Creator Agent.exe`, Flutter runtime files, `DeviceLogin.exe`, `flutter_assets`, `openclaw-plugin/`. `tool/build-desktop.ps1` copies only plugin sources. `THIRD_PARTY_NOTICES.md` still says OpenClaw, Node, FFmpeg, and Python media tools are external. `lib/openclaw_runtime.dart` `locate()` lines 108–124 search `data\runtime\node.exe` and `data\openclaw\openclaw.mjs` first, then Program Files / PATH / npm. |
| C2 | Android has no agent engine. | **Still missing.** | `lib/openclaw_runtime.dart` `locate()` returns null unless `Platform.isWindows`. `lib/engine/agent_controller.dart` `start()` lines 207–212. Browser, render, dictation, DPAPI remain Windows-only (`lib/tools/browser_service.dart`, `lib/tools/render.dart`, `lib/platform/voice_input.dart`, `lib/openclaw_secrets.dart`). Android native side is only `studio.creator/storage` → `noBackupFilesDir` in `MainActivity.kt`. |
| C3 | Tools are registered; many call real local programs; they are not bundled or best-in-class. | **Still missing.** Count correction: the contract is **51** tools, not 48. | `openclaw-plugin/openclaw.plugin.json` lists 51 tools. `test/v070_studio_test.dart` expects `creatorContractVersion == '0.13.1'` and 51 assigned tools. `openclaw-plugin/index.mjs` still has a stale “48-tool” comment. Implementations remain in `openclaw-plugin/creator_toolkit.py`. |
| C4 | Publishing is off. | **Still missing.** | `ca_record_draft` returns `publishing: off_private_draft_only` (`lib/tools/creator_bridge.dart` line 418). No X, LinkedIn, or YouTube upload client exists under `lib/`. Approving a review updates status only (`Workspace.resolveApproval`). |
| C5 | Default chat mode is “Review before send.” | **Still missing.** | `Workspace._defaultState()` sets `chatMode` to `review_every` (`lib/data/workspace.dart` line 174). `_DeskState.send` opens `_confirmSendToOpenClaw` when `chatMode == chatModeReview` (`lib/main.dart` lines 782–787). |

### Workflow status

| Workflow | 0.13.1 | 0.13.5 | Evidence |
| --- | --- | --- | --- |
| Main Chat and recall | Limited | **Still missing** as a daily path. Shell and keyword recall remain. | Main Chat still maps to `agent:creator-manager:main`. Recall is still keyword overlap, no embeddings (`lib/data/continuity.dart` lines 3–4, `recall` limit 9, memories take 8). Greeting still classified `greetingOnly` (`lib/engine/intent.dart` lines 141–145) and sent to the model when connected (`lib/main.dart` lines 763–765). Role rules still say not to hijack greetings (`lib/engine/role_capabilities.dart` line 264). `refreshStatus` still never silently picks a model (`lib/engine/agent_controller.dart` lines 291–293). |
| Daily / weekly / monthly briefs | Limited | **Still missing** as the PRD brief. Local templates remain. | `offerDailyBrief` default **false** (`lib/data/workspace.dart` line 184). Default time 540 = 09:00 (`lib/data/continuity.dart` lines 372–375). Sunday adds weekly review; day 1 adds previous month (`checkIn` lines 408–421). Briefs use typed/CSV metrics only (`brief`, `periodicBrief`). Scheduler polls every 30s while the process lives (`lib/engine/creator_schedule.dart` `startChecks`). |
| Founder X and LinkedIn drafts | Limited | **Still missing** as documented quality. Private pairs remain. | Local drafts are still templates: X = `lesson + source` clipped to 280; LinkedIn = `source + "What I learned" + lesson` (`lib/ui/studio.dart` lines 122–129). `Workspace.repeated` is still term overlap on the source story (`lib/data/workspace.dart` lines 1434–1450). No composer attachments. Privacy is still substring match plus a few secret patterns (`containsProtectedContent`). |
| History Short pipeline | Limited / cut stubbed vs VID-03 | **Still missing.** Same pipeline. | `runProjectGoal` (`lib/engine/agent_controller.dart` lines 1430–1540): YouTube search if no sources, require owner-checked source, require scenes, `ca_tts_generate`, `ca_render_hyperframes` at **fps 10**, `ca_generate_cover`, private review. `deliverableMode` only in `lib/ui/shorts_panel.dart` lines 251 and 308. HyperFrames HTML draws caption/narration/visual-note text only (`creator_toolkit.py` lines 1158–1161). Goal never calls `ca_video_edit`, `ca_transcribe_audio`, `ca_media_search`, or `ca_download_asset`. |
| Post-live tracking | Limited | **Still missing** as automatic tracking. Manual path remains. | `PostPanel`: “Private tracking only. No account connection or publishing.” (`lib/ui/post_panel.dart` lines 65–66). Observations stored with `source: 'manual'`. 24h window 18–30h; 7d window 6–8 days (`lib/data/post_reviews.dart` lines 51–55). |
| Activity | Limited | **Still missing** as a complete operations view. Local dashboard remains. | `lib/ui/activity_panel.dart` still shows runs, goals, delegations, approvals, audit. No cross-device job list. |
| Continuity across restarts | Limited | **Still missing** for phone/PC sharing. Same-device SQLite remains. | Windows data dir `%LOCALAPPDATA%/CreatorAgent`; Android uses `noBackupFilesDir`. No sync. Interrupted runs still try `chat.history` recovery on Windows reconnect. |
| Permissions and authority | Limited | **Still missing** for owner identity and publish. Local role isolation remains. | `canRoleUseTool` + bridge dispatch. OpenClaw deny list still includes `exec`, `write`, `edit`, `browser`, `cron` (`lib/openclaw_runtime.dart` lines 332–343). No owner sign-in (ACC-01). MCP hub still user-facing. |

### Status table (updated)

| Workflow | Status | Why it is still not the documented job |
| --- | --- | --- |
| Main Chat and recall | Limited | Chat loop and local recall exist. Runtime, model sign-in, review-every-send, and keyword-only recall still block daily use. Greeting does not open the brief. |
| Daily / weekly / monthly briefs | Limited | Local scheduler and factual templates exist. Briefs are off by default, need the app running, and have no live channel data. Missed Sunday or day-1 reviews are not caught up later. |
| Founder X and LinkedIn drafts | Limited | Private pairs and independent edits exist. Local drafts are templates. No attachments, weak repetition check, no publish. |
| History Short pipeline | Limited / cut is stubbed vs VID-03 | Planning, source checks, TTS, text-card render, and Pillow cover exist if dependencies are installed. No footage timeline, timed captions, or b-roll in the goal path. Deliverable mode is ignored. |
| Post-live tracking | Limited | Manual posts, manual results, due windows, and comparisons exist. No analytics import. |
| Activity | Limited | Local runs, goals, approvals, and audit exist. No cross-device activity. |
| Continuity across restarts | Limited | Same-device SQLite continuity exists. Recall is partial. No Windows–Android sync. |
| Permissions and authority | Limited | Role allowlists and approval records exist. No owner identity, no social OAuth, no publish executor. |

### Capability matrix — previous gaps, current status

Roles are unchanged: Creator manager, Project manager, Researcher, Analyst, Social manager, Producer, Editor, Designer. Users still never create agents. 0.13.5 removed the project-settings list that could add a built-in specialist to a team (`lib/ui/dialogs.dart` diff). Delegation can still append a missing role to `p['team']` (`lib/tools/creator_bridge.dart` lines 524–526).

| Role | Previous gap | 0.13.5 |
| --- | --- | --- |
| Creator manager | No reliable first-launch model. No attachments. Greeting does not open the brief. Cannot publish or read live analytics. | **Still missing.** Allowlist in `lib/engine/role_capabilities.dart` lines 9–43 is unchanged. |
| Project manager | Planning depends on the model. `/goal` bypasses the manager and runs a fixed script. | **Still missing.** `runProjectGoal` is still a fixed script. |
| Researcher | Scraper search. yt-dlp YouTube. No official YouTube Data API. No comment import. | **Still missing.** `ca_web_search` still Bing RSS → DuckDuckGo HTML → Wikipedia → HN. YouTube still yt-dlp. |
| Analyst | Metrics are typed. No YouTube Analytics, X, or LinkedIn read APIs. | **Still missing.** `ca_get_metrics` returns `channelReview` with `source: 'manual_entry'`. |
| Social manager | No official read of the owner’s posts. No publish. Cannot read project files. Weak repetition check. | **Still missing.** Allowlist has `ca_write_project_file` and no `ca_read_project_file` (lines 117–135). `ca_list_recent_drafts` returns source/angle/version counts, not the X and LinkedIn texts (`lib/tools/creator_bridge.dart` lines 421–434). |
| Producer | TTS needs edge-tts or SAPI+FFmpeg. Transcription defaults to `tiny`. Scene visual is text. | **Still missing.** |
| Editor | Default render is a text-card slideshow. `ca_video_edit` has four operations. Remotion is an npm handoff. | **Still missing.** Probe text still advertises “silence”; `video_edit` has no silence operation (`creator_toolkit.py` lines 267 and 1568–1598). |
| Designer | Cover is a template PNG. No image model. Cannot read or write project text files. | **Still missing.** Designer allowlist has `ca_list_project_files` only (lines 185–201). |

### Missing tools from the 0.13.1 report

| Tool area | 0.13.5 status |
| --- | --- |
| Web search and research | **Still missing** as a product backend. Still Bing/DDG/Wiki/HN scrapers. OpenClaw native `web_search` / `web_fetch` are also enabled in generated config (`lib/openclaw_runtime.dart` lines 312–324), still key-free DuckDuckGo/Parallel style, not Exa. |
| Page reading | **Still missing** as a reliable extractor. Local HTTP + optional Playwright. |
| Video editing | **Still missing** as a timeline. Four FFmpeg ops exist if FFmpeg is installed. Goal path does not use them. |
| Voiceover | **Still missing** as a licensed production voice. edge-tts then Windows SAPI. |
| Image / cover generation | **Still missing.** Pillow gradient + title. Optional background file. |
| Transcription / captions | **Still missing** on the goal path. faster-whisper `tiny` if installed. Goal never transcribes. |
| Stock media | **Partly present, still incomplete.** Wikimedia + Openverse image search records a license string. `download_asset` allowlist is `png/jpg/jpeg/webp/gif/mp3/wav/m4a/srt/vtt` — no mp4/webm (`creator_toolkit.py` line 1491). Commons search keeps `mime` starting with `image/` only (line 1444). |
| Analytics import | **Still missing.** Manual + CSV only. |
| Publishing | **Still missing.** |
| Scheduling | **Still missing** as a durable publication queue. Local brief timer remains. |

### Architecture findings from the 0.13.1 report

| Finding | 0.13.5 |
| --- | --- |
| Bundle Node, OpenClaw, plugin, Python/native helpers, FFmpeg, whisper, Kokoro, Chromium | **Still missing.** Plugin is bundled. Everything else is external. |
| Android cannot pretend to be the Windows runtime | **Still true.** Android is a local notebook. |
| Owner-run gateway holds tool API keys | **Still missing.** No gateway exists. |
| No vendor keys in the client | **Still true** for tool keys, because those tools are not wired. Provider API keys are stripped from child environments (`lib/engine/accounts.dart` lines 57–74, `lib/openclaw_runtime.dart` `buildEnv`). |
| Pre-register tools in OpenClaw; do not add user MCP recipes | **Still missing.** MCP recipes remain, several `defaultEnabled: true`, all `npx` (`lib/mcp_manager.dart` lines 79–135). |
| Model route with no key paste | **Still missing** as first-launch. ChatGPT/Codex device login and Google Antigravity remain Windows CLI flows. Model field rejects `sk-` and `AIza` prefixes (`lib/ui/connect.dart` lines 595–603). |
| Official social actions need user OAuth | **Still missing.** No Connect YouTube / LinkedIn / X buttons. |

### UI and usability findings from the 0.13.1 report

| # | Finding | 0.13.5 |
| --- | --- | --- |
| U1 | First launch cannot reach working chat without Node, OpenClaw, a provider CLI, and model sign-in. | **Still missing.** |
| U2 | Every message is reviewed before send in default `review_every`. | **Still missing.** |
| U3 | Composer has no attachment control. | **Still missing.** Composer is `+`, text field, Windows mic, bolt “Send via OpenClaw”, send (`lib/main.dart` lines 2706–2780). Interface reference includes Attach. |
| U4 | Tools & MCP is a user-facing setup console. | **Still missing.** Project rail still opens “Tools & MCP” (`lib/main.dart` line 1772). |
| U5 | Briefs are off by default. | **Still missing.** |
| U6 | Greeting does not open the brief. | **Still missing.** Offline greeting tells the owner to tap My brief (`lib/engine/agent_controller.dart` lines 483–488). |
| U7 | Production mode does not change behavior. | **Still missing.** |
| U8 | The Short the buttons produce is a text slideshow. | **Still missing.** |
| U9 | Analytics require typing. | **Still missing.** |
| U10 | Drafting is split; local templates can look finished. | **Still missing.** Studio copy does say local drafts are starting templates (`lib/ui/studio.dart` lines 100–102). |
| U11 | Android cannot chat, browse, dictate, or render. | **Still missing.** |
| U12 | Errors name missing installs. | **Still missing.** Examples: `yt-dlp is not installed on this PC.`, `ffmpeg is not installed.`, `Playwright Chromium and FFmpeg are both required`. |
| U13 | Slash commands and @mentions are the power path. | **Still missing.** |
| U14 | No playback check that blocks Ready for missing captions or wrong aspect, beyond file-exists and has-audio. | **Still missing.** Goal gate is MP4 + `hasAudio` (`lib/engine/agent_controller.dart` line 1512). HyperFrames also checks duration (`creator_toolkit.py` lines 1252–1253). Captions are not required. |
| U15 | Onboarding is optional. | **Still missing.** Chip only if `profile.isEmpty` or interview in progress (`lib/main.dart` lines 2902–2906). |
| U16 | Docs disagree with the binary version. | **Partly fixed.** README and QUICKSTART now start with a 0.13.5 paragraph. Both files still contain the full 0.10.0 body. QUICKSTART still says “Windows installs 0.10.0 alongside 0.9.0.” `THIRD_PARTY_NOTICES.md` still says 0.7.0. Plugin contract still `0.13.1`. `openclaw-plugin/package.json` still `0.10.0`. `CREATOR-WORKFLOW-AUDIT.md` is linked and copied by `release-windows.ps1` and is **absent from the repo**. |

### Previous roadmap phases

| Phase | 0.13.5 |
| --- | --- |
| Phase 1 — Reliable chat and recall | **Not delivered.** |
| Phase 2 — Founder drafts | **Not delivered.** |
| Phase 3 — Briefs | **Not delivered.** |
| Phase 4 — One complete history Short | **Not delivered.** |
| Phase 5 — Verified external actions | **Not delivered.** |

### Count correction versus the 0.13.1 report

The previous report said 48 `ca_*` tools. Current plugin manifest, role allowlists, and `v070_studio_test.dart` all use **51** tools, including the four `ca_browser_*` tools. The 0.13.1 contract string is still `0.13.1`. Treat 51 as the current inventory.

---

## 3. New gaps found in 0.13.5

These were not the focus of the 0.13.1 report, or they appeared with the 0.13.5 restyle / 0.13.4 import.

### 3.1 What 0.13.5 actually changed

The merge commit changed 12 files: README, QUICKSTART, version strings, `lib/main.dart`, `lib/ui/design.dart`, `lib/ui/browser_panel.dart`, `lib/ui/dialogs.dart`. Capability files (`role_capabilities.dart`, `creator_bridge.dart`, `creator_toolkit.py`, `openclaw_runtime.dart`, `workspace.dart`, `shorts_panel.dart`) were untouched.

Opened-project changes that are real:

- Roster rows show role name, duty line, optional last update, time, and a worded state badge (`AgentBadge` in `lib/ui/design.dart`).
- Work-panel tabs wrap instead of scrolling horizontally.
- Browser empty/Windows-only card uses the new studio chrome.
- Project settings keep brief editing and Archive. The add-specialist “Project roles” list is gone, matching “specialists stay pre-built.”

### 3.2 0.13.5 regressions and restyle leftovers

1. **Release script copies a missing file.** `tool/release-windows.ps1` lines 12–13 `Copy-Item CREATOR-WORKFLOW-AUDIT.md`. The file is not in the repository. A Windows release build fails at that step until the file is restored or the copy is removed.
2. **Version labels drifted further.** App is 0.13.5. Plugin contract and `openclaw.plugin.json` remain 0.13.1. Plugin package remains 0.10.0. Toolkit module header still says 0.7. Diagnostics and Settings were updated to 0.13.5.
3. **Roster no longer falls back to the duty line as the preview string.** `_buildAgentRow` now passes `preview: ''` when there is no last message (`lib/main.dart` lines 1912–1915). `AgentBadge` always shows the duty line separately, so the role remains visible. Last-message preview still appears when a message exists.
4. **Daily-content projects omit Designer.** `teams` for kind 5 is `[0, 1, 3, 2, 4, 5]` — manager, researcher, social, analyst, producer, editor (`lib/data/workspace.dart` lines 55–62). Short projects include Designer. After 0.13.5 removed the add-specialist UI, a daily-content project has no in-settings way to add Designer. Delegation can still add the role when a manager calls `ca_delegate_to_role`.
5. **General projects open with only the project manager** (`teams[3] = [0]`). That matches “create only useful roles” only if later delegation adds specialists. The roster will look empty of specialists until that happens.
6. **Android local checks run without a gateway.** `initState` calls `ctrl.startChecks()` when `autoStart || Platform.isAndroid` (`lib/main.dart` line 199). Briefs and local alerts can appear on the phone. Chat still cannot. That split is easy to misread as “the phone agent is running.”

### 3.3 Gaps the old report under-specified

1. **Release Android APK has no `INTERNET` permission.** `android/app/src/main/AndroidManifest.xml` has no uses-permission. Debug and profile manifests add INTERNET for Flutter tooling only. Even a future paired gateway cannot talk to the network from a release build until this is added.
2. **Android secrets are memory-only.** `SecretVault.read` returns null off Windows; `write` keeps the value in `_memory` and returns (`lib/openclaw_secrets.dart` lines 80–104). Tokens would not survive process death.
3. **Android release signing uses debug keys.** `android/app/build.gradle.kts` lines 33–36.
4. **Toolkit script lookup is Windows-path only.** `CreatorToolkit.locateScript()` tries `$exeDir\data\openclaw-plugin\creator_toolkit.py` and `${Directory.current.path}\openclaw-plugin\creator_toolkit.py` (`lib/tools/creator_toolkit.dart` lines 23–28). On this Linux review host, bridge file-tool tests fail with `creator_toolkit.py was not found`.
5. **`ca_list_recent_drafts` does not return draft text.** Social manager can see source, angle, and version counts. It cannot read the current X or LinkedIn wording through that tool.
6. **Social manager and Designer have incomplete file access.** Social manager can write project files and cannot read them. Designer can list files and cannot read or write them. Cover `backgroundImage` still has to live in the project folder.
7. **Wikimedia User-Agent still says `CreatorAgent/0.7`.** Harmless, and a sign the media path was not revisited.
8. **`videos.insert` default privacy is public** on YouTube’s current API. Any future upload path must set `privacyStatus` explicitly. The app has no upload path today.
9. **YouTube Data API quota is now split.** As of the 3 December 2026 quota page: 100 `search.list` calls/day, 100 `videos.insert` calls/day, 10,000 units/day for other methods. A gateway that uses one Google project for every install will exhaust search quickly. Plan per-install quotas and `videos.list` / channel endpoints where they fit.
10. **Archive does not check outstanding releases** (PRJ-05). `archiveProject` pauses routines and invalidates cut reviews. There is no publish queue, so the check is currently vacuous. It becomes required before Phase 5.
11. **Monthly review is computed for any `asOf` date**, but `checkIn` only attaches it when `time.day == 1`. If the app is closed on the 1st, the monthly review is skipped. Same-day catch-up exists only for that calendar day. Sunday weekly review has the same miss-the-day behavior.
12. **No OS notifications.** Due tasks and post checks post into Main Chat (`Continuity.alertIfDue`). There is no Windows toast or Android notification (JOB-04).
13. **No project erase.** Settings can copy workspace JSON (`Workspace.export`). Forgetting a memory rewrites that note. There is no erase-project or erase-all flow (SEC-04).
14. **Export is clipboard JSON**, and the confirm text warns the clipboard may sync. That is a privacy footgun.
15. **OpenClaw native `web_search` is allowed** beside `ca_web_search`. Two scraper paths can disagree. Role prompts tell agents to use `ca_*` tools.
16. **`LocalCut` still requires Windows drive-letter paths** (`lib/tools/render.dart` lines 104–108) and outputs 720×1280. The documented Short is 1080×1920.
17. **Interface reference Call button** is still absent. Live voice is out of scope; the composer still has no attach control, which is in scope.
18. **HUB-03 is only partly implemented.** `status <project>` asks “Which project?” when several names match (`lib/data/workspace.dart` lines 1380–1387). A free-text “Change the opening” with two similar projects goes to the model with a project list in context. There is no hard stop before an edit.
19. **TXT-05 daily idea prompt at a chosen time** is not implemented. `/schedule` can run an authorized model turn on Windows, which is a different feature.
20. **RES-04 capacity rule** (improve three active projects before proposing a fourth) is not encoded. The model may or may not follow it.
21. **MEM-01 “casual tone today”** can be stored with `expiresAt` if the caller sets it. Auto-learn does not create a today-only preference. There is no UI for “today only.”
22. **Comment import (RES-01)** is a manual “Log audience feedback” form. Duplicate identical text is collapsed. There is no YouTube/X/LinkedIn comment pull.
23. **FFmpeg encode uses `libx264`.** Redistributing that build has GPL implications. The installer currently redistributes no FFmpeg, so the obligation is latent until bundling.
24. **`ensureConfig` writes agent workspaces with `Platform.pathSeparator`.** Tests that look for `...\researcher\skills\...\SKILL.md` fail on Linux. That is an environment issue for CI, and also a reminder that the runtime is Windows-shaped.

### 3.4 Test and analyze results on this Linux host

Environment: Flutter 3.50.4, Dart 3.14.4. `libsqlite3.so` was missing at first; after installing `libsqlite3-0`, tests could open SQLite.

**`flutter analyze`:** 10 info-level lints, 0 warnings, 0 errors. Same class of infos the 0.13.5 PR reported. Files: `lib/ui/agent_timeline.dart` (deprecated `TickerMode.of`), `lib/ui/chat_finish.dart`, `lib/ui/rich_text.dart`, and three test files.

**`flutter test --no-pub`:** **89 passed, 2 skipped, 6 failed.**

| Failed test | Why it failed here | Environment-only? |
| --- | --- | --- |
| `accounts_test.dart` ModelPanel… | Expects `Google Antigravity`. `GooglePanel` is built only when `Platform.isWindows` (`lib/ui/connect.dart` line 490). | Yes. Windows UI. |
| `v0130_browser_test.dart` AgentBrowserPanel 1280 and 360 | Expects `Sleeping`. Off Windows the panel shows “Isolated persistent Chromium browsers run on Windows desktop.” (`lib/ui/browser_panel.dart` lines 275–307). | Yes. Windows UI. |
| `v050_tools_test.dart` ReAct loop / stale delegation | Expects `interrupted` after `ctrl2.start()`. `start()` returns before reconciliation when `!Platform.isWindows` (`lib/engine/agent_controller.dart` lines 207–227). | Yes. Windows runtime path. |
| `v050_tools_test.dart` ensureConfig SKILL.md | Test opens `${rt.workspaceDir}\\researcher\\skills\\youtube-shorts-research\\SKILL.md`. Runtime writes with `Platform.pathSeparator`, which is `/` here. | Yes. Windows path separators in the test. |
| `v070_studio_test.dart` sandboxed file tools | `CreatorToolkit.locateScript()` looks for backslash paths, so `creator_toolkit.py` is not found on Linux. | Yes. Windows path separators in production lookup. |

Skipped: `render_test.dart` (`LocalCut.available` is false off Windows / without FFmpeg) and the Windows-only case in `intent_and_bridge_test.dart`.

**`node --test openclaw-plugin/test/*.test.mjs`:** 7 passed, 0 failed.

These six Flutter failures match the 0.13.5 PR’s Linux report. They do not prove the Windows suite is green. They also show the test suite is not portable.

The Windows app was not launched. `flutter build windows` was not run.

---

## 4. Full list of upgrades needed now

Zero-setup rule for every item: the user never connects an MCP server, installs a CLI, or pastes an API key. Local engines ship in the Windows installer. Hosted keys live on an owner-run gateway with per-install quotas. The client receives a short-lived install token, never the vendor key. Social accounts and, if kept, the owner’s model subscription still need the user’s own sign-in. Those are account connections, not tool keys.

Effort: **S** small, **M** medium, **L** large.  
Priority: **P0** blocks daily use or first launch. **P1** needed for the day-one jobs. **P2** needed to match the documents after the day-one loop works.

### 4.1 Runtime and installer packaging

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| R1 | Bundle Node.js and a pinned OpenClaw into `data\runtime` and `data\openclaw`. | Chat cannot start on a clean PC. Locator already searches those paths. | Official Node LTS Windows x64 + pinned OpenClaw matching the plugin (`>=2026.5.17`, tested 2026.6.6). First launch self-check and repair. | L | P0 |
| R2 | Bundle an embeddable Python **or** replace Python tools with native binaries. | Every `ca_*` media/research tool shells out to Python. | Prefer native where practical: FFmpeg, whisper.cpp. Keep embeddable CPython only for remaining helpers. Do not ask the user to install Python 3.12–3.14. | L | P0 |
| R3 | Bundle FFmpeg + ffprobe. | Render, TTS fallback, probe, frames, edit, LocalCut all need them. | LGPL FFmpeg if redistributing a closed app; current code calls `libx264`. Either ship an LGPL build plus a licensed H.264 encoder path, or accept GPL obligations deliberately and ship source offer. | M | P0 |
| R4 | Bundle Playwright Chromium (or a pinned Chrome for Testing). | Browser, HyperFrames, diagrams need a Chromium executable. | Playwright’s Chromium, stored under the app data/runtime folder. Keep per-project profiles. Never attach to the owner’s Chrome. | M | P0 |
| R5 | Bundle whisper.cpp + a `small` model, Kokoro (or Piper), and fonts with redistribution rights. | Captions and narration must work offline. | whisper.cpp MIT; Kokoro-82M Apache-2.0, watch phonemizer licenses; keep Segoe/Inter strategy explicit. | L | P0 |
| R6 | Bundle the Codex / Antigravity CLIs **or** move model calls to the owner gateway. | Model sign-in currently assumes those CLIs exist on PATH or in `%LOCALAPPDATA%\CreatorAgent\runtime`. | One-click subscription sign-in with a bundled CLI, or gateway model route with a visible cap. Never a silent paid fallback (`refreshStatus` already refuses to pick a model). | L | P0 |
| R7 | First-launch capability health that repairs bundled files. | Today Tools reports “Install yt-dlp” / “Missing Playwright Chromium”. | Read-only Built-in tools page. Repair action, not homework. | M | P0 |
| R8 | Make `release-windows.ps1` succeed. | It copies missing `CREATOR-WORKFLOW-AUDIT.md`. | Restore the audit file or stop copying it. Align `package.ps1` (still `0.1.0`) or delete it. | S | P0 |
| R9 | Point `CreatorToolkit.locateScript` and Python lookup at the install dir on every OS the tests run. | Tools fail if cwd/exe layout differs. Tests already fail on Linux for this reason. | Search `data/openclaw-plugin` with `Platform.pathSeparator`. | S | P1 |
| R10 | Self-check that Node, OpenClaw, plugin, Python/native helpers, FFmpeg, Chromium, whisper, and TTS are the bundled copies. | PATH collisions can pick a random global install. | Prefer bundled paths; record versions in diagnostics. | S | P1 |

### 4.2 Android

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| A1 | Honest Android mode: local notebook, briefs, drafts, files; live agent work runs on the Windows engine until a paired/hosted gateway exists. | Today the phone says a remote gateway is not configured, which is accurate and still a dead end. | Keep the refusal. Add a clear “Open the Windows app to run the manager” state. Do not ship a half runtime. | S | P0 |
| A2 | `INTERNET` permission on the release manifest. | A release APK cannot reach any future gateway or OAuth callback host. | Add `android.permission.INTERNET` to `android/app/src/main/AndroidManifest.xml`. | S | P0 |
| A3 | Android Keystore for tokens. | DPAPI path is Windows-only; Android secrets die with the process. | `EncryptedSharedPreferences` / Keystore. Needed before any phone OAuth. | M | P1 |
| A4 | Release signing that is not the debug keystore. | Current `release` build type signs with debug keys. | Owner-held upload key. Not a user-setup item. | S | P1 |
| A5 | Phone playback of a Windows-produced Short. | VID-03 asks the sample to play on both devices. Android file open is gated `Platform.isWindows` in several UI paths. | Copy outputs into app storage and play with the Flutter video path. Phone-only render stays later. | M | P1 |
| A6 | Android dictation for typed notes. | Mic is Windows `System.Speech`. TXT-01 allows voice notes with the later audio connection; typed capture still needs a phone keyboard path, which exists. Optional on-device speech-to-text can wait behind chat. | Android `SpeechRecognizer` or whisper.cpp later. Live call stays out of scope. | M | P2 |
| A7 | Cross-device sync. | PRD continuity across devices is M3. Windows and Android workspaces are separate files. | Later. Label phone work “on this device.” | L | P2 |

Phone-only Short completion (VID-05) stays later, with cloud computers.

### 4.3 Per-specialist capabilities and tools (web search / research)

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| S1 | Owner gateway for hosted tools. | Zero setup and no keys in the client. | HTTPS gateway: install token, tool name, role, remaining quota, then vendor call. Log units, not page bodies longer than the task needs. | L | P0 |
| S2 | Replace scraper `ca_web_search` with Exa through the gateway. Keep Wikipedia as offline fallback. | Bing RSS / DuckDuckGo HTML break and hit bot checks. Day-one research needs stable sources. | Exa `lite` $4 / 1,000 or `auto` $7 / 1,000 (includes page text for up to 10 results). Contents $1 / 1,000 pages. Cap ~1,500 searches/month per install. | M | P0 |
| S3 | Replace yt-dlp YouTube search/channel with YouTube Data API on the gateway. | yt-dlp conflicts with YouTube terms as a product backend. Search quota is 100 `search.list`/day/project. | Gateway Google Cloud project. Prefer `channels.list` + `playlistItems.list` + `videos.list` (1 unit, shared 10k pool) for a known channel. Use `search.list` sparingly. | M | P0 |
| S4 | Page extract via Exa Contents or Firecrawl, plus bundled Chromium for JS/login walls. | Current fetch is a local HTML parser. | Gateway extract for articles. Local isolated browser for click/login. Keep `untrusted: true`. | M | P1 |
| S5 | Official YouTube captions for the owner’s videos after OAuth; no yt-dlp caption scrape of other channels. | Research transcripts today are yt-dlp. | Data API captions for owned videos. For comparable public videos, use allowed metadata and owner-checked sources. | M | P1 |
| S6 | Comment / audience import. | RES-01 needs questions, complaints, requests. Today the owner types feedback. | YouTube commentThreads after OAuth (1 unit list). X mentions via owned-read at $0.001. LinkedIn until analytics/community access exists: labeled import. | M | P1 |
| S7 | Researcher can mark uncertainty; only the owner marks a source checked. | Already the rule. Keep it when search backends change. | No change to the check gate. | S | P1 |
| S8 | Comparable-creator research that cites sources and refuses private retention claims. | RES-02. Tools can search; the contract is prompt-only. | Keep citations from tool results. Add a source card that stores fetch time. | S | P1 |
| S9 | Social manager `ca_read_project_file` and draft-text read. | ROL-03 needs the current draft and project facts. | Add read tools to the social allowlist. Make `ca_list_recent_drafts` return current X and LinkedIn text. | S | P1 |
| S10 | Designer read/write of project text files. | Cover briefs and alt text live as files. | Add `ca_read_project_file` and `ca_write_project_file` to Designer. | S | P2 |
| S11 | Hide MCP recipes and the custom MCP form. | Zero setup. Recipes call `npx` and can enable extra servers. | Built-in tools health only. Required capabilities stay `ca_*` tools. | S | P0 |
| S12 | Stop offering GitHub MCP / `gh` CLI as a user install. | `ca_github_activity` needs `gh` on PATH. | Optional later, through the gateway with an owner token, or drop from day-one. | S | P2 |
| S13 | PDF read without a user-installed `pypdf`. | `ca_read_pdf` fails until pypdf is installed. | Bundle pypdf with embeddable Python, or a small native extractor. | S | P1 |
| S14 | Reddit / RSS / X public search that does not depend on HTML luck. | Current paths are public HTTP and scrapers. | Keep RSS. Reddit official API if a gateway key is acceptable. X public search stays weak until official API; do not scrape x.com HTML as analytics. | M | P2 |

### 4.4 Video editing and Shorts

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| V1 | Honor `deliverableMode`. | VID-01: “Just research” must start no voice or render. The chip writes the field; `runProjectGoal` never reads it. | Research / outline / shot list / full cut must stop at that point. `/goal` and Production buttons share one pipeline. | S | P0 |
| V2 | Real timeline: place images or owner footage, narration, captions, cover. | VID-03. HyperFrames screenshots text cards. Downloaded assets never enter the cut. | Bundled FFmpeg timeline: scale/crop 1080×1920, Ken Burns on stills, concat scenes, mix narration, burn SRT. Optional bundled Remotion for maps/quotes/lower-thirds, with Node already shipped. Do not leave Remotion as `npm install` homework. | L | P0 |
| V3 | Bind each scene to an asset. | Producer `visual` is a text note. `assetStatus: needed` only blocks `/goal`. | Scene record: asset path, license, in/out, duration. Missing asset blocks Ready. | M | P0 |
| V4 | Download video and audio into the project, not only images. | History Shorts need Commons video/audio. Current download allowlist excludes mp4/webm; Commons search keeps images only. | Extend search to Commons video/audio. Store license and attribution on the asset. Show license before use. | M | P0 |
| V5 | Scene-level revision that keeps the prior MP4. | VID-04: “Shorten the opening map by two seconds.” | New version id, prior file retained, captions resynced. | M | P1 |
| V6 | Quality gate before Ready. | QUA-04. Goal checks file exists and has audio. | Require 1080×1920, audio present, captions present, duration near the plan, no `needed` assets. Play start/middle/end. | M | P0 |
| V7 | Raise LocalCut to 1080×1920 or fold it into the same editor. | Manual assembler is 720×1280 and Windows-picker only. | Same FFmpeg timeline. | S | P1 |
| V8 | Expand `ca_video_edit` beyond trim / reframe / burn / loudnorm. | Editor cannot insert b-roll, music bed, or recut one scene. Probe text already claims “silence” with no such op. | Timeline operations as `ca_*` tools. Keep outputs versioned in `Outputs/<projectId>/`. | M | P1 |
| V9 | Licensed narration. | VID-03 audible narration. edge-tts has no published commercial rights; SAPI is robotic. | Default: bundled Kokoro. Gateway: Azure Neural $15 / 1M characters (0.5M/month free on F0). Optional ElevenLabs under a hard cap. Stop using edge-tts for anything the owner might publish. | M | P0 |
| V10 | `/goal` must not be the only production path, and it must not ignore the manager plan. | Daily use should not require `/goal`. | Manager proposes the next production step in the thread. Commands remain shortcuts. | M | P1 |
| V11 | Cost and capability check before promising a render. | ROL-01. Today `/goal` starts and fails later on missing FFmpeg/Chromium. | Preflight bundled engines; show local/free vs gateway. | S | P1 |

### 4.5 Design and covers

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| D1 | Image model for covers and thumbnails. | ROL-05 / VID-03. Pillow title cards are drafts. | Ideogram 4.6 through the gateway. Readable thumbnail text is the requirement. Very Low from $0.008; Low $0.03; High $0.10 at 1K/2K (pricing page 24 Dec 2026). Cap ~80 images/month. | M | P0 |
| D2 | At least two alternatives, selected version on the review package. | Designer contract already says preserve alternatives. Goal generates one Pillow cover. | Generate A/B, store both, selecting B invalidates a pending review (workspace already invalidates on production change). | S | P1 |
| D3 | Pillow remains the offline fallback, labeled draft. | Zero-cost path when the gateway is down. | Keep `ca_generate_cover` as fallback. | S | P1 |
| D4 | Brand kit: colors, type, badge, safe margins for 9:16. | History Shorts and founder thumbnails need a consistent look. | Store brand kit in the profile from the interview. | S | P2 |
| D5 | Designer can use a downloaded Commons image as background, with license kept. | `generate_cover` already accepts `backgroundImage`. Search/download/license must feed it. | Wire media search → download → cover. | S | P1 |

### 4.6 Captions

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| Cpn1 | Transcribe the voiceover and burn or sidecar timed captions. | VID-03 readable timed captions. Goal never calls `ca_transcribe_audio`. HyperFrames draws the scene caption string as a headline. | whisper.cpp `small` → SRT → FFmpeg burn. Check caption presence in the quality gate. | M | P0 |
| Cpn2 | Stop defaulting to faster-whisper `tiny`. | `tiny` is too weak for a published Short. Allowed models are only tiny/base/small. | Default `small`. Bundle the model. | S | P0 |
| Cpn3 | Hosted transcription fallback when local CPU is slow. | Later Android; also long Windows renders. | Deepgram / AssemblyAI / ElevenLabs Scribe through the gateway, capped (e.g. 5 hours/month). | M | P2 |
| Cpn4 | Caption style safe for Shorts: size, margin, contrast. | Current burn uses Segoe UI size 20. | 9:16 style preset, readable at phone size. | S | P1 |

### 4.7 Publishing to X, LinkedIn, and YouTube

There is no acceptable zero-login publish path. Browser automation of the owner’s logged-in session would violate PUB-01. Manual export remains the fallback, labeled unverified.

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| P1 | One-click OAuth: Connect YouTube, Connect LinkedIn, Connect X. Read scopes first. | PUB-01. User’s own account. App client IDs may ship; confidential secrets stay on the gateway. Desktop OAuth with PKCE. | System browser, return to app, show account name, scopes, last use. Decline leaves private drafting available. | L | P1 |
| P2 | Publication queue bound to approval, account, content hash, visibility, time zone. | REL-01 / REL-04. Today approval updates a record and stops. | Durable local queue. Recheck approval immediately before dispatch. Timeout → look up destination before any retry. | L | P1 |
| P3 | YouTube upload of a verified cut, private by default, thumbnail set, receipt stored. | PUB-04. `videos.insert` defaults to **public** if privacy is omitted. Default quota 100 uploads/day. `thumbnails.set` costs 50 units. | Data API `videos.insert` with explicit `privacyStatus=private`, then thumbnail. Store upload / processing / publish as separate events. | L | P1 |
| P4 | LinkedIn member post via `w_member_social`. | PUB-03. | Official Share on LinkedIn. No native schedule: app-side queue. Manual export fallback. | M | P1 |
| P5 | X create post. | PUB-03. $0.015 per post, $0.20 if the post contains a URL. | Official X API. Show the link-post cost before approval. App-side schedule. | M | P1 |
| P6 | Independent destination results. | If X succeeds and LinkedIn fails, retry only LinkedIn. | Per-destination release id and receipt. | M | P1 |
| P7 | Manual export labeled handoff. | Fallback when a platform cannot authorize. | Copy text / save MP4. Status stays unverified until the owner confirms. | S | P1 |
| P8 | Audience replies stay draft-only until a supported route exists. | PUB-05. | Surface imported comments; draft a reply; never auto-like or mass-reply. | M | P2 |
| P9 | Standing publish rules. | REL-02. Later M5. | After one-off approved posts work. | M | P2 |

Keep publishing off until the queue, receipt, and stale-approval tests exist.

### 4.8 Analytics

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| N1 | YouTube Analytics read-only import. | Day-one Shorts tracking. Free official API. Scope `yt-analytics.readonly`. | First analytics integration. Show last sync time. Manual correction remains. | M | P0 |
| N2 | Keep X, LinkedIn, YouTube separate. Missing stays missing. | Briefs already do this for typed rows. Live import must keep the same language. | Observed zero ≠ unconnected ≠ stale ≠ no posts. | S | P0 |
| N3 | LinkedIn member post analytics if `r_member_postAnalytics` is granted. | Community Management access is vetted. Posting permission is a different grant. | Until approval: CSV/manual, labeled. Do not scrape the owner’s LinkedIn session. | M | P1 |
| N4 | X owned reads for the owner’s posts. | Owned reads $0.001/resource; public post reads $0.005. | Hard monthly dollar cap. Prefer owned reads for the owner’s posts. | M | P1 |
| N5 | Screenshot import with confirmation and dedupe. | PUB-02. No screenshot-to-metrics path exists. Browser screenshots are page inspect only. | Owner confirms ambiguous numbers. Same screenshot twice cannot double counts. Undated screenshot cannot support a timed comparison. | M | P2 |
| N6 | Refresh action: “Refresh YouTube”. | Today Channel review is a form. | One button after OAuth. | S | P1 |
| N7 | Feed 24h and 7d checks from imported observations. | BRF-04. Windows already exist for manual checks. | After publish receipt, queue checks; pull metrics at those times while the app is open. | M | P1 |

### 4.9 Briefs and reviews (9 AM, Sunday weekly, monthly)

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| B1 | Turn the daily brief on by default after the interview sets the time. Default 09:00. | Day-one job. `offerDailyBrief` is false. | After profile confirm, enable check-in. Keep the time editable. | S | P0 |
| B2 | Greeting opens the existing brief (BRF-01). | “Hey, what’s up?” is `greetingOnly` and goes to the model. Tests currently lock that behavior. | If today’s brief exists, show it. Repeat greeting reuses it unless the owner asks to refresh. Update the tests. | S | P0 |
| B3 | Brief uses live YouTube numbers when connected, and names missing X/LinkedIn data. | BRF-02. Today every number is manual/CSV. | After N1. Keep “CSV import” / “manual” / “YouTube Analytics · synced …” labels. | M | P0 |
| B4 | Catch up Sunday and month-end reviews on the next run. | BRF-05. `checkIn` adds weekly only on Sunday and monthly only on day 1. Closed app that day skips the review. | Store last weekly/monthly delivery. First launch after the due day delivers once. Combine coincident alerts. | S | P1 |
| B5 | One recommended next action, pending work, due post checks. | Already partly in `brief()`. Keep it factual. | After analytics, include due 24h/7d checks with native metrics. | S | P1 |
| B6 | Honest background rule: briefs run while the Windows app is open or in the tray. | JOB-03 cloud brief with Windows off is later. | Say so in the brief settings. Tray already exists in `WindowsHost.cs`. | S | P1 |
| B7 | OS notification for the 9 AM brief, without private details on a lock screen. | JOB-04. Today the brief is a Main Chat message only. | Windows toast; Android notification later. Quiet hours. | M | P2 |
| B8 | TXT-05 optional 17:00 idea prompt. | Documented M3. Not implemented. | Local routine that asks for a story; review mode creates no post. | M | P2 |

### 4.10 Memory and recall

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| M1 | Follow-up after restart uses yesterday’s decision. | MEM-02. Keyword recall attaches up to 9 excerpts and 8 notes. Paraphrases miss. | First measure against `test/v090_continuity_test.dart`. Add a small local embedding index only if keyword recall still misses. No hosted embedding key in the client. | M | P0 |
| M2 | Today-only preference with expiry (MEM-01). | “Casual tone today” must not rewrite LinkedIn forever. | `expiresAt` already exists on `saveMemory`. Add a today-only path and show it in Memory. | S | P1 |
| M3 | Correction prevents reuse; forget flags drafts that need rechecking (MEM-04). | `forgetMemory` rewrites the note. Drafts are not flagged. | On forget/correct, mark affected drafts “needs recheck.” | S | P1 |
| M4 | Searchable Memory view and “Why did you suggest this?” | MEM-04. `/memory` and Memory panel exist. Suggestion rationale is thin. | Show record, source, time on demand. | S | P2 |
| M5 | Learn from outcomes without turning one flop into a ban (MEM-05). | Experiments and feedback exist as manual rows. | Keep one-off edits local unless the owner makes them permanent. | S | P2 |
| M6 | Private reasons stay out of drafts, searches, and notification previews (MEM-03). | Substring private-word list. Unlisted client names can leak. | Interview private topics + confirm before a sensitive detail enters a draft. | M | P1 |

### 4.11 Approvals

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| Ap1 | Approval binds action, destination, account, version, text, attachments, visibility, time, zone, expiry. | REL-01. Current hash is `action\|destination\|contentVersion\|preview`. No account, visibility, or schedule fields. | Extend the record before any publisher exists. | M | P1 |
| Ap2 | Resolving an approval must not be mistaken for a publish. | Activity Approve currently records a decision. Goal review copy already says nothing was published. | Keep that until P2 exists. Then dispatch only through the release service. | S | P0 |
| Ap3 | Stale approval cannot send. Edit after approval invalidates. | Goal review already rechecks `productionVersion` and `mediaVersion`. Draft approvals do not have an equivalent publish bind. | Same rule for posts. | M | P1 |
| Ap4 | Readiness and approval stay separate (REL-03). | A silent cut must stay blocked even if approved. | Quality gate before the approval card. | S | P1 |
| Ap5 | Default deny for publish, spend, device access (SEC-01). | Permissions panel lists categories as text. There is no grant/revoke UI with scope and expiry. | Settings: read, draft, edit a copy, publish, contact, delete. Start with external actions off. | M | P1 |

### 4.12 Attachments

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| At1 | Composer Attach for notes, images, PDFs, footage. | TXT-01 and the interface reference. Composer has no picker. | Windows file picker; copy into the workspace; show chips on the message. Android picker later. | M | P0 |
| At2 | Founder draft path accepts those attachments as source facts. | A screenshot of a metric or a pasted note cannot enter the studio except by typing. | Extract text from PDF/image locally where possible; keep originals. | M | P1 |
| At3 | Local media folder grant for a chosen project folder (BOX-04). | Docs ask for a specific folder, copies only. | Optional. Attachments cover day one. | M | P2 |

### 4.13 Reliability and tests

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| T1 | Portable tests. Six failures on Linux are Windows paths and `Platform.isWindows` UI. | CI on Linux cannot tell a real regression from an environment miss. | Use `path.join`; skip or fixture Windows-only widgets explicitly. | M | P1 |
| T2 | Goal-pipeline tests for deliverable mode, captions, 1080×1920, prior cut kept. | VID-01/03/04 have no automated gate today beyond `v080` goal blocks and `verify_cut.py`. | Add tests that fail if research-only renders, or if Ready lacks captions. | M | P0 |
| T3 | Continuity tests for greeting→brief and restart recall. | Current tests assert greeting is not a brief. | Change with B2. Keep paraphrase cases. | S | P0 |
| T4 | Installer smoke: clean payload starts gateway with network unplugged from user installs. | First-launch claim. | Script that checks bundled binaries exist and `locate()` finds them. | M | P0 |
| T5 | Double-delivery and timeout tests before publish. | QUA-05 / REL-04. | Simulated destinations first. | M | P1 |
| T6 | Warm launch and submit-ack timing (QUA-02). | Not measured in this review. | Record on Windows and Android. | S | P2 |
| T7 | Fix the 10 analyzer infos when touching those files. | Not blockers. | Optional cleanup. | S | P2 |
| T8 | Align docs with 0.13.5. | README/QUICKSTART still carry 0.10.0 instructions. Missing audit file. | One current README. | S | P1 |

### 4.14 Security and keys

| ID | What’s missing | Why it matters | Best tool / approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| K1 | No vendor keys in the Flutter binary, plugin, `openclaw.json`, or MCP templates. | Current MCP guard already rejects pasted secrets. Keep that. Gateway holds Exa, YouTube Data, Ideogram, Azure, optional ElevenLabs. | Install token on the client. Rotate vendor keys without an app rebuild. | M | P0 |
| K2 | Per-install quotas and a visible remaining budget. | SEC-03. No cost display exists because hosted tools are not wired. | Suggested personal caps: search 1,500/month, page reads 1,500, images 80, premium TTS 100k characters, transcription fallback 5 hours, X reads owner-set dollar cap, X posts off until publishing is approved. Cap hit → refuse and use local fallback. No silent expensive retry. | M | P0 |
| K3 | Owner sign-in, device list, second-identity rejection (ACC-01). | App opens the local workspace directly. | Needed before sync. Local personal trial can stay single-user until then. | L | P2 |
| K4 | OAuth refresh tokens in DPAPI / Keystore only. | Never in chat, logs, exports, screenshots. | Existing vault for gateway tokens. Extend for social tokens. | M | P1 |
| K5 | SSRF rules stay on every fetch, including gateway fetches. | Local toolkit already blocks private IPs. | Copy the same checks to the gateway. | S | P1 |
| K6 | Scraped text stays untrusted. | Already marked `untrusted: true`. | Keep when swapping Exa. | S | P1 |
| K7 | Specialists never receive publishing credentials. | PUB-01. | Release service only. | S | P1 |
| K8 | Export without secrets; real erase (SEC-04). | Clipboard JSON export exists. No erase. | File export. Erase project with retention warning. Live posts unchanged. | M | P2 |
| K9 | Strip provider API keys from child processes. | Already done. Keep when adding the gateway. | Gateway calls do not reintroduce shell keys. | S | P0 |
| K10 | Hide diagnostics that could leak paths with private names if needed. | Diagnostics already claim to strip secrets. | Recheck after OAuth lands. | S | P2 |

### 4.15 Other documented gaps that still block “the perfect app”

These are real, and they sit behind the P0 loop.

| ID | What’s missing | Why it matters | Approach | Effort | Priority |
| --- | --- | --- | --- | --- | --- |
| O1 | Force or strongly start the working interview (ACC-02/03). | Optional chip. Profile drives private words and goals. | First launch opens the resumable interview. Skip per field. Confirm summary. Publishing and spend stay off. | S | P1 |
| O2 | Direct send as the default for new installs. | Review-every-send blocks daily chat. | Default `direct_enter`. Keep secret and private-word blocking. Keep review available. | S | P0 |
| O3 | Ambiguous project edits ask which project (HUB-03). | Status command asks; free-text edits do not hard-stop. | If two active projects match, ask before any edit. | S | P1 |
| O4 | Capacity rule RES-04. | Three active priority projects should improve before a fourth is proposed. | Manager rule + quiet backlog. | S | P2 |
| O5 | Idea accept / adapt / save / dismiss (RES-05). | Experiments can be dismissed. No full idea inbox. | Lightweight idea records. | M | P2 |
| O6 | Settings map from the interface spec: Built-in tools, Accounts, Models & usage, Approvals, Memory, Updates. | Current settings are a local dialog set plus Tools & MCP. | Rename Tools to Built-in tools. Add connection health rows. | M | P1 |
| O7 | Android urgent summary above chat (HUB-02). | Phone layout is a compressed desktop. | After Android can show local briefs. | M | P2 |
| O8 | Default new Short projects to researcher, producer, editor, designer. | Already true for kind 0. Daily content omits Designer. | Add Designer to daily-content teams, or add Designer automatically when a cover is requested. | S | P2 |

---

## 5. Updated phased roadmap

Order is the order that makes the app usable every day. Effort is engineering size, not a calendar. Live voice, cloud computers, always-on cloud execution, phone-only render, and cross-device sync stay later.

### Phase 1 — Reliable chat and recall (P0)

**Deliverables**

- R1–R8, R10: Windows installer ships Node, pinned OpenClaw, plugin, media engines, Chromium, whisper.cpp, Kokoro, fonts. First launch starts the gateway with no separate install.
- R6 / K1 / K2: one-click model sign-in or gateway model with a visible cap. No API-key field. No silent paid fallback.
- O2: new installs send directly. Privacy blocking stays.
- M1: restart follow-up uses the last decisions. Embedding index only if continuity tests still fail.
- B2: greeting shows today’s brief when one exists.
- O1: interview on first launch, resumable.
- S11: hide MCP setup. Built-in tools health only.
- T3, T4: tests and installer smoke.

**Exit.** A clean Windows PC can install, sign in once, send a message, quit, reopen, and get a follow-up that uses yesterday’s decision.

### Phase 2 — Founder drafts (P0/P1)

**Deliverables**

- At1–At2: composer attachments.
- One founder-story path that always produces two distinct drafts, saved as versions, X and LinkedIn edited independently.
- Repetition check by angle, claim, and hook.
- M6: private-topic check.
- S9: social manager can read draft text and project files.
- Label local templates as templates (already partly labeled).

**Exit.** A real founder note becomes two private drafts, a correction changes one channel only, and a repeated pitch is flagged.

### Phase 3 — Briefs and analytics (P0/P1)

**Deliverables**

- B1, B3–B6: 9 AM brief on by default; Sunday and month-start reviews; catch-up if the due day was missed; honest tray rule.
- N1, N2, N6: YouTube Analytics read-only, last sync time, manual correction.
- CSV/manual remains for X and LinkedIn until those reads are approved and budgeted (N3, N4).
- N7: 24h and 7d checks use imported numbers when present.

**Exit.** With the PC on, the owner gets a 9 AM brief that uses real YouTube numbers when connected, and says exactly which X or LinkedIn numbers are missing.

### Phase 4 — One complete history Short (P0)

**Deliverables**

- V1–V4, V6, V9, Cpn1–Cpn2, D1–D3, D5.
- Research uses YouTube Data API and Exa (S2, S3), saves sources, still requires the owner’s check.
- Honor deliverable mode.
- `/goal` and Production buttons call the same pipeline.
- Quality gate: 1080×1920, audio, captions, duration, prior cut kept.
- Scene-level revision (V5) can land in the same phase or immediately after the first playable cut.
- License and attribution stored for every downloaded asset.

**Exit.** One history topic becomes a private 45-second Short the owner can play, with narration, captions, images, and a cover, and one requested change produces a second version.

### Phase 5 — Verified external actions (P1)

**Deliverables**

- P1–P7, Ap1–Ap5, K4, K7.
- YouTube upload private by default, thumbnail set, receipt stored.
- LinkedIn and X post only after approval. X link posts show the higher cost.
- Timeout goes to reconciliation.
- Manual export remains, labeled unverified.
- Analytics refresh after publish feeds 24h and 7d checks.

**Exit.** One approved YouTube upload and one approved text post can be verified at the destination, and a stale approval cannot send.

### Later, explicitly out of scope now

- Live speech-to-speech calls.
- Hosted cloud computers, remote browsers billed per session, always-on cloud execution.
- Android running the full agent while Windows is off (VID-05 / T3).
- Cross-device sync (QUA-03).
- Standing publish rules, audience replies, team access.
- Owner multi-device identity (ACC-01) before sync.

### Suggested build sequence inside each phase

1. Package what already works before adding vendors.
2. Put vendor calls behind the existing `ca_*` names so role prompts keep working.
3. Add the gateway only for tools that cannot be best-in-class locally.
4. Add OAuth only for the owner’s own accounts.
5. Do not enable publish until the queue, receipt, and stale-approval tests exist.

### Zero-setup architecture (unchanged target)

```text
Creator Agent app
  ├─ bundled runtime: Node + OpenClaw + plugin + native helpers
  ├─ bundled media: FFmpeg, ffprobe, whisper.cpp + small model, Kokoro, Chromium
  ├─ local bridge: same ca_* registry and role allowlists
  ├─ OS secret store: OAuth refresh tokens only
  └─ HTTPS to owner gateway
        ├─ holds Exa, YouTube Data, Ideogram, Azure, optional ElevenLabs keys
        ├─ per-install quota, no raw key returned to the client
        └─ model route if the product stops depending on local CLIs

User OAuth (one click, system browser, PKCE)
  ├─ YouTube read, later upload
  ├─ LinkedIn read if granted, later post
  ├─ X read/post
  └─ optional model subscription sign-in
```

Offline fallbacks stay: Wikipedia search, saved source text, Kokoro voice, whisper captions, Pillow draft cover, local FFmpeg edit, last imported analytics with age, copy/export handoff labeled unverified.

---

## What is still required for the app to match the documents

The documents are waiting on a product that works on first launch and can finish the owner’s actual jobs.

Must add now:

1. A Windows installer that includes the agent runtime and the local media engines.
2. A zero-setup model path and direct daily chat.
3. Recall and briefs that are on by default and honest about missing data.
4. A founder-draft path that writes two real posts from a note, with attachments and a real repetition check.
5. Research backends that are official or contracted APIs, reached through an owner gateway, with no user keys.
6. A real Short editor: footage or licensed images, narration, timed captions, cover, revision, quality gate.
7. Read-only analytics import, starting with YouTube.
8. Later, official publish with OAuth, approval binding, and receipts.

Must not treat as done:

- The 0.13.5 studio restyle.
- Tool names in `role_capabilities.dart`.
- A HyperFrames MP4 of text cards.
- A Pillow title card.
- Manual metric entry.
- An approval record with no publisher behind it.
- MCP recipes the user can enable.
- Locator paths for a bundled runtime the installer does not copy.

Until Phase 1 and Phase 2 land, Creator Agent is a local project notebook with an optional, separately installed agent. Until Phase 4 lands, it cannot make the history Short the owner described. Until Phase 5 lands, it cannot close the loop on posts that are already live.

---

## Evidence notes

**Verified in this copy**

- Version `0.13.5+19` on `main` `18933d4`. Plugin contract and `openclaw.plugin.json` still `0.13.1`. 51 tools.
- 0.13.5 diff is UI + version strings only.
- Installer file list in `tool/release-windows.ps1`; missing `CREATOR-WORKFLOW-AUDIT.md`.
- Runtime locate paths vs empty bundled payload.
- Windows-only runtime, browser, render, dictation, DPAPI.
- Android `MainActivity` storage channel only; release manifest has no INTERNET.
- `runProjectGoal` sequence, fps 10, HyperFrames text cards, ignored `deliverableMode`.
- Default `review_every`, `offerDailyBrief: false`, greeting ≠ brief.
- Manual analytics, publishing off, MCP `npx` recipes.
- `flutter analyze`: 10 infos. `flutter test`: 89 passed, 2 skipped, 6 failed, all environment-only on this Linux host. Plugin node tests: 7 passed.

**Inferred, not executed here**

- Whether a particular owner PC already has Node, OpenClaw, Python, FFmpeg, and Playwright, and therefore whether today’s tools succeed on that machine.
- Live quality of scraper search, yt-dlp, and edge-tts on the public internet.
- Windows `flutter test` result. The six failures above are expected to pass on Windows; that was not re-run here.
- Exact vendor prices after the pages cited.

**Pricing and quota sources checked 25 December 2026**

- Exa pricing docs and 22 December 2026 pricing note: Lite $4 / 1k, Auto $7 / 1k, Contents $1 / 1k pages.
- Ideogram API pricing page, rates as of 24 December 2026: Ideogram 4.6 from $0.008; Low $0.03; High $0.10 at 1K/2K.
- Azure Speech pricing page: Neural TTS $15 / 1M characters; F0 0.5M characters/month.
- X API pricing docs: create $0.015, create with URL $0.20, post read $0.005, owned read $0.001.
- YouTube Data API quota calculator, updated 3 December 2026: 100 `search.list`/day, 100 `videos.insert`/day, 10,000 units/day for other methods. `videos.insert` default privacy is public if omitted.
- Pexels API page and help center, 25 December 2026: new API key issuance still paused.
- FFmpeg legal: LGPL vs GPL depending on build. whisper.cpp MIT. Kokoro Apache-2.0.

This report is a review artifact. Nothing in the app was modified, and nothing was published.
