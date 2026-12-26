# Creator Agent 0.13.1 — gap analysis against the product documents

**Review type:** read-only product and engineering review. App code was not changed.  
**Source reviewed:** unzipped `creator-agent-ui-src.zip` (96 files). `windows/` and `android/` platform folders were omitted from the archive.  
**Version in this copy:** `pubspec.yaml` says `0.13.1+15`. `README.md`, `QUICKSTART.md`, and `CREATOR-WORKFLOW-AUDIT.md` still describe 0.10.0 / 0.7.0. Those documents were not treated as evidence of current behavior.  
**Runtime check:** this review inspected source, plugin code, installer scripts, and the product documents. The Windows app was not launched here, so live tool success on a fully tooled PC is inferred from the implementation, not observed.

The documents describe a professional manager that can draft founder posts, brief the owner every morning, research and produce a history Short, and later publish with receipts. The current app is a real local workspace with an OpenClaw chat loop, a 48-tool bridge, and several media engines. It is not yet a daily-usable Creator Agent. Chat depends on runtimes the installer does not ship. Research tools are key-free scrapers. The Short pipeline renders text cards, not a cut with footage, timed captions, and b-roll. Analytics are typed in by hand. Publishing is intentionally off. Android cannot run the agent engine at all.

---

## How to read status labels

| Label | Meaning |
| --- | --- |
| **Working** | The documented behavior is implemented and can succeed on a prepared Windows machine, within the limits stated. |
| **Limited** | A real path exists, but it is incomplete, fragile, manual, or far below the document’s acceptance check. |
| **Stubbed** | UI, a tool name, or a prompt claims the capability; the implementation does not deliver the documented result. |
| **Missing** | No implementation of the documented behavior. |

**Verified** means read in this copy’s source. **Inferred** means a likely runtime consequence that was not executed here.

---

## 1. Where the app stands today

### Cross-cutting facts that affect every workflow

These are verified in code and they dominate daily use.

1. **The Windows installer does not ship the agent runtime or the media engines.** `tool/release-windows.ps1` copies the Flutter app, `DeviceLogin.exe`, and `openclaw-plugin/`. It does not copy Node.js, OpenClaw, Python, FFmpeg, Playwright Chromium, yt-dlp, Pillow, faster-whisper, or edge-tts. `THIRD_PARTY_NOTICES.md` says the same: OpenClaw, Node, FFmpeg, and the Python media tools are external. `OpenClawRuntime.locate()` looks for `node.exe` and `openclaw.mjs` on disk. If they are missing, chat cannot start (`RuntimeStartResult.runtimeMissing`).

2. **Android has no agent engine.** `OpenClawRuntime.locate()` returns null unless `Platform.isWindows`. `AgentController.start()` sets the gateway offline with “Direct mobile AI requires a paired remote Gateway (not configured).” Browser tools, local video assembly, dictation, and DPAPI secrets are also Windows-only (`lib/tools/browser_service.dart`, `lib/tools/render.dart`, `lib/platform/voice_input.dart`, `lib/openclaw_secrets.dart`). The Android storage channel `studio.creator/storage` is referenced in `lib/main.dart`, but the `android/` folder is not in this archive, so the native side could not be inspected.

3. **Tools are registered, and many of them call real local programs.** The older claim that web search, video editing, and design are simply absent is out of date for 0.13.1. `lib/engine/role_capabilities.dart`, `lib/tools/creator_bridge.dart`, `openclaw-plugin/index.mjs`, and `openclaw-plugin/creator_toolkit.py` implement 48 `ca_*` tools. The gap is that those tools are not bundled, not best-in-class, and not enough for the documented jobs.

4. **Publishing is off.** `ca_record_draft` returns `publishing: off_private_draft_only`. Approving a release records a decision. No X, LinkedIn, or YouTube upload client exists in this source.

5. **Default chat mode is “Review before send.”** `Workspace._defaultState()` sets `chatMode` to `review_every`. Every ordinary send opens a confirmation of the scoped prompt (`_DeskState.send` in `lib/main.dart`). That is a daily-use blocker even when the model is connected.

### Workflow status

#### Main Chat and recall — **Limited**

**What the docs require.** One continuous manager conversation (HUB-01, HUB-03). Follow-ups must use earlier decisions after restart (MEM-02, continuity). “Hey, what’s up?” should open the existing brief (BRF-01).

**What the code does.**

- Main Chat is a real OpenClaw session: `openClawRouteForThread('home')` maps to `agent:creator-manager:main` (`lib/data/workspace.dart`). Sends go through `AgentController.sendMessage`.
- Local history is stored in SQLite (`Workspace.disk`). Unsent drafts and scroll offsets are saved per thread (`_DeskState` in `lib/main.dart`).
- Recall is local keyword matching, not embeddings. `Continuity.recall` and `recallContext` in `lib/data/continuity.dart` attach up to nine excerpts and eight notes. Main Chat can pull project-chat excerpts when the query names the project or shares at least two terms. `/recall`, `/remember`, `/memory`, and `/note` exist (`lib/ui/manager_panel.dart`, `lib/engine/intent.dart`).
- `test/v090_continuity_test.dart` is the regression suite the 0.10 audit describes. This review did not re-run it.
- A greeting is classified as `greetingOnly` (`lib/engine/intent.dart`). If the gateway is connected, the greeting is sent to the model. Role rules explicitly say not to hijack greetings with a canned brief (`roleRuleContracts` in `lib/engine/role_capabilities.dart`). That contradicts BRF-01.
- Chat cannot start unless Node, OpenClaw, a signed-in model, and a selected model are all present. `refreshStatus` never silently picks a model.

**Verdict.** The conversation shell and local recall exist. Reliable daily chat does not, because first launch does not include the runtime, model sign-in is a multi-step CLI flow, recall is shallow keyword matching, and the default send path asks the owner to approve the hidden context on every message.

#### Daily, weekly, and monthly briefs — **Limited**

**What the docs require.** A brief for the previous local day at a chosen time, with per-channel evidence, missing-data language, one next action, Sunday weekly review, and month-end review (BRF-01 through BRF-05). The brief should work when Windows is off (T2, JOB-03). That last part is later cloud work.

**What the code does.**

- `Workspace.brief`, `periodicBrief`, and `channelReview` in `lib/data/workspace.dart` build factual text from local tasks, projects, approvals, manual daily totals, and post checks.
- Missing channel data is labeled “No data”, and a stale last entry is named. Observed totals are not invented.
- `Continuity.checkIn` posts the daily brief into Main Chat when `offerDailyBrief` is on and the local clock has passed `dailyMinute` (default 540, 9:00). Sunday adds the weekly review. Day 1 adds the previous month. The default for `offerDailyBrief` is **false**.
- `CreatorSchedule.runChecks` polls every 30 seconds while the app is running (`lib/engine/creator_schedule.dart`). Closing the window exits the app; the tray can keep it alive only while the process lives. There is no cloud scheduler.
- Briefs use only numbers the owner typed or pasted as CSV (`ChannelReviewPanel`, `Workspace` CSV import). There is no YouTube, X, or LinkedIn analytics import.
- BRF-02 asks for post, publication time, observation time, and native metrics. The daily brief shows channel totals and a short manual post-check summary. It does not show a connected account’s native metrics, because no account is connected.
- Comparisons require a full recorded window (`comparable` is true only when every day in both windows has an entry). Post comparisons need three earlier matches at the same platform, account, format, and age window (`lib/data/post_reviews.dart`).

**Verdict.** A local 9 AM brief can appear if the owner enables it and leaves the Windows app running. It is a task-and-manual-metrics digest. It is not the evidence brief in the PRD, and it cannot run with the laptop off.

#### Founder X and LinkedIn drafts — **Limited**

**What the docs require.** Capture a real story, produce distinct X and LinkedIn drafts, detect repetition, edit each channel independently, keep private details out, and preserve versions (TXT-01 through TXT-04).

**What the code does.**

- “Draft a post” opens `studio()` in `lib/ui/studio.dart`. Local drafts are templates: X is `lesson + source` clipped to 280 characters; LinkedIn is `source + "What I learned" + lesson`. That is a starting template, not channel-specific writing.
- OpenClaw drafting sends the story to the active model with `isPairDraft: true`. Antigravity is asked to return JSON with `X` and `LinkedIn`. Other routes are told to call `ca_record_draft`.
- `ca_record_draft` saves both texts and reports a similar recent angle via `Workspace.repeated`, which is term overlap on the source story, not a check of idea, feature, evidence, and hook (TXT-03).
- The draft editor can revise X and LinkedIn independently and keep version lists (`editPost` in `lib/ui/studio.dart`).
- Privacy blocking is substring matching against comma-separated private words plus a few secret patterns (`Workspace.containsProtectedContent`). A private client name that was not listed can still reach a draft.
- There is no composer attachment path for notes, screenshots, or files. TXT-01 asks for typed notes, pasted text, and attachments.
- Social manager tools can search the public web and save drafts. They cannot publish, and they have no official read of the owner’s own recent posts.

**Verdict.** Private draft storage and independent edits work. The quality path depends on a connected model. The offline path is a template. Repetition detection and fact-checking are weaker than TXT-02 and TXT-03. Nothing can be posted.

#### History Short: research → production → edit → cover → review — **Limited**, and the finished cut is **stubbed** relative to VID-03

**What the docs require.** Research-only, outline, shot list, or full production (VID-01). Checked sources and a timed scene plan (VID-02). A 45-second vertical sample with audible narration, readable timed captions, and correct orientation (VID-03). Targeted revision that keeps the prior cut (VID-04). Phone-only completion is later (VID-05).

**What the code does.**

- A Short project opens with project manager, researcher, producer, editor, and designer (`teams` in `lib/data/workspace.dart`).
- Production UI (`lib/ui/shorts_panel.dart`) stores sources, scenes, covers, and a deliverable mode: research, outline, shot list, or full cut. **`deliverableMode` is written by the UI and never read by `runProjectGoal` or the bridge.** Choosing “Research only” does not stop a later `/goal` from generating voice and rendering. VID-01 is therefore stubbed at the workflow level.
- `/goal` on a Short runs a fixed pipeline in `AgentController.runProjectGoal`: YouTube search if no sources exist, stop until the owner marks a source “I checked this”, require scenes with narration and no `assetStatus: needed`, generate TTS, render HyperFrames, generate a Pillow cover, then queue a private review approval.
- Research tools exist: `ca_web_search`, `ca_web_fetch`, `ca_youtube_search`, `ca_youtube_channel`, `ca_youtube_transcript`, `ca_add_source`. YouTube search and transcripts call `yt-dlp` if that binary is on the machine. Web search scrapes Bing RSS, DuckDuckGo HTML, Wikipedia, and Hacker News. These need network access and, for YouTube, a separately installed `yt-dlp`. They are not official APIs.
- Producer can save shots (`ca_set_shots`) and request TTS (`ca_tts_generate`: edge-tts if installed, otherwise Windows SAPI plus FFmpeg).
- Editor render path used by `/goal` and the Production button is `ca_render_hyperframes`. It screenshots an HTML page of scene captions and narration text, then encodes those frames with FFmpeg. It does not place downloaded images or footage into the scenes. Default capture is 12 fps, later conformed to 30 fps. Captions are the scene’s caption string drawn as a headline, not a timed SRT burned from speech.
- `ca_video_edit` can trim, reframe to 9:16, burn an SRT, and loudnorm, if FFmpeg is installed and the file is already in the project folder. The goal pipeline never calls it.
- `LocalCut.render` in `lib/tools/render.dart` concatenates 1–8 owner-picked clips into a 720×1280 MP4. That is a separate manual assembler. It does not add narration, captions, or a cover, and it is not 1080×1920.
- Designer cover is a Pillow gradient, badge, and wrapped title (`generate_cover`). An optional background image can be composited. There is no image-generation model.
- `ca_scaffold_remotion` writes a React project and tells the user to run `npm install && npm run render`. That is a handoff, not a finished edit.
- Review approval checks that files and the production version did not change (`Workspace.resolveApproval`). Accepting the review does not publish.

**Verdict.** The owner can plan a Short, mark sources, and, on a PC that already has Python, Playwright, Chromium, and FFmpeg, produce a narrated text-card MP4 and a text cover. That is not the history Short in VID-03. B-roll, historical images in the timeline, timed captions, scene-level revision, and a real editor are missing from the path the app actually runs.

#### Post-live tracking — **Limited**

**What the docs require.** Register the published post, import or enter results, queue 24-hour and 7-day reviews, compare like with like, and keep missing data visible (BRF-02, BRF-04, PUB-02).

**What the code does.**

- `PostPanel` lets the owner type a published post and later type cumulative results (`lib/ui/post_panel.dart`, `lib/data/post_reviews.dart`).
- Duplicate tracking of the same channel, account, title, and timestamp returns the existing record.
- 24-hour checks accept 18–30 hours; 7-day checks accept 6–8 days. Comparisons need three earlier matches.
- Daily channel totals are a separate manual or CSV series. Post observations are not added into those totals.
- Due checks surface in the daily brief and in local attention messages (`Continuity.alertIfDue`).
- There is no API import, no screenshot import, and no automatic comment collection.

**Verdict.** Manual tracking and comparison math exist. The day-one job “post performance tracking” still means the owner copies numbers out of X, LinkedIn, and YouTube Studio.

#### Activity — **Limited**

**What the docs require.** Queued, running, waiting, and recent work, with one escalation per unresolved decision (HUB-05).

**What the code does.**

- `ActivityPanel` shows active OpenClaw runs, elapsed time, goal pipelines, delegations, pending approvals, and a recent audit log (`lib/ui/activity_panel.dart`).
- Approvals can be accepted or denied there and in dialogs. Denial does not dispatch anything, because dispatch does not exist.
- Audit records tool denials and some tool outcomes (`Workspace.recordAudit`, `CreatorBridgeServer._auditAndReturn`).
- Activity is local to this device. There is no cross-device job list.

**Verdict.** Activity is usable as a local operations view once chat and tools are running. It cannot show work that never started because the runtime or a binary is missing, except as a failed tool result after the fact.

#### Continuity across restarts — **Limited**

**What the docs require.** Projects, drafts, and conversation survive restart on each device. Cross-device sync is a later milestone (PRJ, QUA-03).

**What the code does.**

- SQLite workspace, drafts, scroll, interview progress, memories, posts, and artifacts persist locally.
- On gateway reconnect, interrupted runs try to recover the last assistant text from `chat.history` without resending (`AgentController._onReconnected`).
- Delegations left `running` are marked `interrupted` on the next Windows start.
- OpenClaw config is rewritten on start, while preserving a previously chosen OpenAI model id and any `mcp.servers` (`OpenClawRuntime.ensureConfig`).
- Windows and Android workspaces are separate. There is no sync. The 0.10 audit already said this; the code still matches that statement.
- Provider session history is separate from app recall. Excluding a local excerpt does not erase the provider session (`README` claim; consistent with recall only attaching excerpts).

**Verdict.** Restart on the same Windows install can keep local work. A follow-up still depends on the small recall window and on the model session. Phone and PC do not share state.

#### Permissions and authority — **Limited**

**What the docs require.** Default deny for publish, spend, and device access. Separate read, draft, edit, publish, contact, and delete. Role tools cannot be enlarged by the manager (SEC-01, ROL boundary). Approvals bind to the exact version (REL-01).

**What the code does.**

- `canRoleUseTool` plus `CreatorBridgeServer.dispatch` deny tools outside the role allowlist and deny cross-project access for specialists.
- Shell, raw file mutation, OpenClaw’s own browser, and cron admin tools are denied in the generated OpenClaw config (`OpenClawRuntime.ensureConfig`).
- Specialists’ media paths must resolve inside that project’s `Outputs/` folder.
- Browser profiles are keyed by project and role (`browser_service.py`). At most two browsers stay active (`CREATOR_BROWSER_MAX_ACTIVE=2`).
- `ca_request_approval` creates a pending record with a content hash and a 7-day expiry. Resolving it updates status only.
- There is no owner sign-in, device list, or second-identity rejection (ACC-01). The app opens the local workspace directly.
- Paid model fallback is avoided by stripping provider API keys from the OpenClaw environment (`OpenClawRuntime.buildEnv`). Cost display and quota blocking for hosted tools do not exist, because hosted tool keys are not part of the product yet.
- MCP management is exposed to the user (`ToolsHealthDialog`, `McpManager`). Recipes call `npx`. That is the opposite of zero setup, and it is also a permission surface the docs say users should never see.

**Verdict.** Local role isolation and “do not claim a publish” rules are real. Owner identity, social authority, and release binding are not. Approving a draft does not create a publishable, receipt-backed action.

### Status table

| Workflow | Status | Why |
| --- | --- | --- |
| Main Chat and recall | Limited | Chat loop and local recall exist. Runtime, model sign-in, review-every-send, and keyword-only recall block daily use. Greeting does not open the brief. |
| Daily / weekly / monthly briefs | Limited | Local scheduler and factual templates exist. Briefs are off by default, need the app running, and have no live channel data. |
| Founder X and LinkedIn drafts | Limited | Private pairs and independent edits exist. Local drafts are templates. No attachments, weak repetition check, no publish. |
| History Short pipeline | Limited / cut is stubbed vs VID-03 | Planning, source checks, TTS, text-card render, and Pillow cover exist if dependencies are installed. No footage timeline, timed captions, or b-roll in the goal path. Deliverable mode is ignored. |
| Post-live tracking | Limited | Manual posts, manual results, due windows, and comparisons exist. No analytics import. |
| Activity | Limited | Local runs, goals, approvals, and audit exist. No cross-device activity. |
| Continuity across restarts | Limited | Same-device SQLite continuity exists. Recall is partial. No Windows–Android sync. |
| Permissions and authority | Limited | Role allowlists and approval records exist. No owner identity, no social OAuth, no publish executor. |

---

## 2. Capability matrix per specialist role

Roles in code (`lib/data/workspace.dart`): Project manager, Researcher, Analyst, Social manager, Producer, Editor, Designer. The global Creator manager is the Main Chat agent. The docs’ “distribution” and “review” work is split across Social manager and Analyst. There is no separate distribution agent and no separate review agent.

“Has today” means the tool is on the role allowlist **and** implemented in the bridge or toolkit. A tool that returns “not installed” still counts as implemented, and is marked as dependency-bound.

### Creator manager (Main Chat)

| Docs need | Has today | Gap |
| --- | --- | --- |
| Answer across projects, route work, keep one conversation | Project list/find/create, thread read, tasks, milestones, memory, brief, metrics, drafts, approvals, delegation, web/YouTube/Reddit/X/RSS/GitHub search, browser, PDF, project files | No reliable first-launch model. No attachments. Greeting does not open the brief. Cannot publish or read live analytics. |
| Daily brief and “what needs me?” | `ca_get_brief`, local `checkIn` | Brief is manual-data only and off until enabled. |

Allowlist: `lib/engine/role_capabilities.dart` `creator-manager`.

### Project manager

| Docs need | Has today | Gap |
| --- | --- | --- |
| Plan, assign, challenge weak ideas, surface blockers (ROL-01) | Milestones, tasks, metrics, shots, memory, approvals, delegation, web search, browser, YouTube search, project files | Planning quality depends on the model. No cost or capability check before promising a render. `/goal` bypasses the manager and runs a fixed script. |

### Researcher

| Docs need | Has today | Gap |
| --- | --- | --- |
| Audience questions, comparable work, sources, uncertainty (ROL-02, RES-01, RES-02) | Web search/fetch, browser, YouTube search/channel/transcript, media search, download, X search, Reddit, RSS, GitHub, PDF, sources, memory | Search is scraper-grade and often blocked. YouTube depends on yt-dlp, which conflicts with YouTube’s terms if used as a product research backend. No official YouTube Data API. No comment import. No licensed news archive. Cannot mark a source verified; only the owner can. |

### Analyst (review)

| Docs need | Has today | Gap |
| --- | --- | --- |
| Channel-specific results, missing metrics, one experiment (ROL-02, BRF) | `ca_get_metrics`, experiments, YouTube channel/search, web search, browser, Reddit, diagram render, files, memory | Metrics are whatever the owner typed. No YouTube Analytics, X, or LinkedIn read APIs. Diagrams are simple HTML cards. No automatic 24h/7d data pull. |

### Social manager (distribution drafts)

| Docs need | Has today | Gap |
| --- | --- | --- |
| Distinct X and LinkedIn drafts, repetition check, previews, release routed to approval (ROL-03) | Record/list drafts, web search/fetch, browser, X search, Reddit, GitHub, write project files, memory, approval request | No official read of the owner’s posts. No platform preview of the live composer. No publish, schedule, or receipt. Cannot read project files (`ca_read_project_file` is absent from this allowlist). Repetition check is weak. |

### Producer (production)

| Docs need | Has today | Gap |
| --- | --- | --- |
| Scene plan, missing assets, narration, captions (ROL-04, VID-02) | Shots, sources, search, YouTube transcript, media search, download, diagrams, PDF, files, TTS, transcribe | TTS needs edge-tts or Windows SAPI+FFmpeg. Transcription needs faster-whisper and defaults to the `tiny` model. No shot-to-asset binding: a scene’s “visual” is text. No licensed b-roll picker in the production UI. |

### Editor

| Docs need | Has today | Gap |
| --- | --- | --- |
| Assemble, caption, check, revise versioned cuts (ROL-04, VID-03, VID-04) | Shots, `ca_video_edit`, probe, frames, transcribe, TTS, HyperFrames, Remotion scaffold, browser, files, approval | The default render is a text-card slideshow. `ca_video_edit` has four operations and no timeline, b-roll insert, music bed, or scene-level recut. Remotion is an npm handoff. No silence/quality gate beyond “file exists and has audio.” Prior HyperFrames files remain on disk, but the goal runner does not present a versioned revision workflow. |

### Designer

| Docs need | Has today | Gap |
| --- | --- | --- |
| Covers and reusable visuals, alternatives, selected version on the release preview (ROL-05) | `ca_generate_cover`, media search, download, diagram, browser, extract frames, list files, memory, approval | Cover is a template PNG. No image model, no brand kit, no thumbnail A/B set beyond whatever the model asks for. Designer cannot read or write project text files. Selecting a cover is a workspace action; release preview is not a publish preview. |

### Capability summary

Every specialist has a prompt contract and a tool allowlist. The allowlists are narrower than the jobs in the PRD. The tools that do exist often depend on programs the user must install. The Editor and Designer cannot yet produce the artifacts the Shorts workflow promises.

---

## 3. Missing tools and best-in-class options

Prices below were checked against public pages in December 2026. They change. Treat them as planning figures, not quotes. “Zero setup” means the user never pastes a key. Hosted keys must live on an owner-run gateway.

A personal creator day is small: tens of searches, a handful of page reads, one or two Shorts, a few images, and a daily analytics pull. The expensive part is video generation and speech-to-speech, both out of scope. The stack below can stay inexpensive if local engines do media and the gateway meters search, images, and premium voice.

### Web search and research

| Option | Kind | Rough cost | License / terms | Bundle locally? |
| --- | --- | --- | --- | --- |
| Current `ca_web_search` (Bing RSS, DuckDuckGo HTML, Wikipedia, HN) | Local scraper | $0 | Fragile; HTML scraping breaks and hits bot checks. Code already detects DuckDuckGo challenges. | Yes, but not best-in-class. |
| **Exa Search** (`lite` / `auto`) | Hosted API | $4 / 1,000 lite searches; $7 / 1,000 auto, with page text for up to 10 results. Contents $1 / 1,000 pages. | Commercial API. Key stays on the gateway. | Needs hosted key. |
| Brave Search API | Hosted API | $5 / 1,000 requests | Independent index. Card required for the monthly credit. | Needs hosted key. |
| Tavily | Hosted API | $8 / 1,000 basic; $16 / 1,000 advanced | Built for agents; returns content chunks. | Needs hosted key. |
| YouTube Data API `search.list` | Official API | No per-call fee. Default quota: 100 `search.list` calls/day, 10,000 units/day for other methods. | Official. App can use an owner gateway key for public search; user OAuth is required for the owner’s own channel analytics. | Needs a Google Cloud project on the gateway. |
| Current yt-dlp YouTube search/transcripts | Local CLI | $0 | YouTube’s terms prohibit automated access except in narrow cases. yt-dlp is the wrong long-term backend for a shipped product. | Can bundle the binary; should not be the product research path. |

**Recommendation.** Gateway: Exa for web research, YouTube Data API for public video search and metadata. Keep Wikipedia as a free fallback. Retire HTML search and yt-dlp search from the user-facing product path.

### Page reading and scraping

| Option | Kind | Rough cost | License / terms | Bundle locally? |
| --- | --- | --- | --- | --- |
| Current `ca_web_fetch` + Playwright browser | Local | $0 plus CPU | SSRF checks exist. JS render needs Playwright and Chromium on the PC. | Yes, if Chromium is bundled. |
| **Exa Contents** or **Firecrawl scrape** | Hosted | Exa contents about $1 / 1,000 pages. Firecrawl: 1 credit per basic page; Hobby about $16–19/month. | Hosted. Better extraction than the current HTML parser. | Needs hosted key. |
| Jina Reader | Hosted | Token billed; free tier is non-commercial. | Check commercial terms before using the free reader. | Needs hosted key. |
| Bundled Playwright Chromium | Local | $0 | Chromium BSD-style. Needed for JS pages, login walls the user completes, and visual checks. | Yes, Windows and, later, a remote browser. Android local Chromium is a poor fit. |

**Recommendation.** Bundle Playwright Chromium for the isolated agent browser. Use Exa Contents or Firecrawl through the gateway for article extraction. Keep the local browser for pages that need a click or a user login. Never give agents the owner’s personal Chrome profile. The current code already tries to keep a separate profile; that design should stay.

### Video editing and rendering

| Option | Kind | Rough cost | License / terms | Bundle locally? |
| --- | --- | --- | --- | --- |
| **FFmpeg** (LGPL build, no `--enable-gpl`) | Local binary | $0 | LGPL-2.1+. If redistributed: ship license text, offer corresponding source, allow replacement. A GPL build that includes x264 makes the combined distribution GPL. Prefer LGPL FFmpeg plus a licensed H.264 encoder path, or accept GPL obligations deliberately. Current code calls `libx264`. | Yes. Windows installer and, later, Android. This is the core editor. |
| Current HyperFrames screenshot renderer | Local | $0 | Produces a slideshow of text. Not an editor. | Already in the plugin; not sufficient. |
| Current `ca_video_edit` | Local FFmpeg | $0 | trim, reframe, burn SRT, loudnorm only. | Yes, once FFmpeg is bundled. |
| **Remotion** | Local Node render | Free for an individual or a company of up to 3 people. Company license otherwise: Automators $0.01/render with $100/month minimum. | Source-available Remotion license, not MIT. Fine for this personal app today; revisit before a multi-user product. | Yes, if Node and a pinned Remotion project ship inside the app. Do not ask the user to `npm install`. |
| MoviePy / auto-editor | Local Python | $0 | MIT-style. Useful helpers, weaker than a real timeline. | Yes, optional. |
| Shotstack, Creatomate, JSON2Video | Hosted render | Typically cents per minute; plans vary. | Hosted. Useful later for phone-only render. Out of scope until cloud execution. | Needs hosted key. |

**Recommendation.** Ship a real local timeline: FFmpeg for cut, concat, scale to 1080×1920, audio mix, loudness, and caption burn. Use a bundled Remotion (or an equivalent HTML timeline the app renders itself) for history-Short layouts: image, map, quote, lower-third, Ken Burns. HyperFrames text cards can remain a fallback, labeled as a text preview. Do not leave Remotion as a folder the user must install.

Best-in-class for this product is not a cloud video model. It is a deterministic local editor the agent can drive: scene list in, versioned MP4 out, prior cut kept.

### Text-to-speech / voiceover

The Shorts docs require audible narration (VID-03). Live speech-to-speech is out of scope.

| Option | Kind | Rough cost | License / terms | Bundle locally? |
| --- | --- | --- | --- | --- |
| Windows SAPI (current fallback) | Local OS | $0 | Built into Windows. Robotic. Android has no equivalent in this code. | Already on Windows. Not good enough for a published Short. |
| edge-tts (current primary) | Unofficial network call | $0 | Library is LGPL/MIT. Microsoft does not publish commercial rights for Edge Read Aloud output. Unreliable as a product dependency. | Do not ship as the production voice. |
| **Kokoro-82M** | Local model | $0 | Apache-2.0 weights. Watch GPL phonemizer dependencies; some Kokoro stacks pull GPL pieces. | Yes, if the runtime and voices are bundled or downloaded once by the installer. Good offline default. |
| Piper | Local | $0 | MIT. Lighter, less natural than Kokoro or hosted neural voices. | Yes. Useful Android fallback. |
| **Azure AI Speech neural TTS** | Hosted | $15 / 1M characters. 0.5M characters/month free on F0. | Official commercial rights. | Needs hosted key on the gateway. |
| OpenAI `tts-1` / `gpt-4o-mini-tts` | Hosted | About $15 / 1M characters for tts-1. | Commercial API. | Needs hosted key. |
| ElevenLabs v4 | Hosted | $0.08 / 1,000 characters; Turbo $0.04 / 1,000. | Best widely available narration quality. | Needs hosted key. Use only with a monthly character cap. |

**Recommendation.** Default voice: bundled Kokoro for zero-cost offline drafts. Gateway voice: Azure Neural for licensed, consistent narration, with ElevenLabs as an owner-enabled premium voice under a hard cap. Stop using edge-tts for anything the owner might publish.

A 45-second Short is roughly 700–900 characters. At Azure’s $15 / 1M, that is well under a cent. At ElevenLabs v4 it is about $0.06–$0.08. Voice cost is not the budget problem.

### Image and cover generation, thumbnails

| Option | Kind | Rough cost | License / terms | Bundle locally? |
| --- | --- | --- | --- | --- |
| Current Pillow cover | Local | $0 | Pillow HPND. Template only. | Yes. Keep as offline fallback. |
| **Ideogram** (current 4.x API) | Hosted | From about $0.008 / image at low quality; up to about $0.10 at high. Strong at readable thumbnail text. | Commercial API. | Needs hosted key. Best default for Shorts covers and YouTube thumbnails. |
| Recraft | Hosted | About $0.007–$0.035 / raster; SVG higher. | Commercial API. Good for clean graphic covers. | Needs hosted key. |
| FLUX via BFL or a host | Hosted or local weights | About $0.03–$0.04 / image hosted. Local FLUX.1 [dev] is non-commercial. | Do not bundle non-commercial weights into a product. | Hosted through the gateway, or skip local FLUX. |
| GPT Image / Gemini image | Hosted | Token or per-image; Gemini Flash image was listed around $0.067 / 1K image in a December 2026 comparison. | Commercial. | Needs hosted key. |

**Recommendation.** Gateway image tool: Ideogram for covers and thumbnails because the headline has to be readable. Keep Pillow for offline placeholders, clearly labeled as drafts. Store every alternative; selecting one invalidates a pending review, which the workspace already tries to do for production versions.

### Transcription

| Option | Kind | Rough cost | License / terms | Bundle locally? |
| --- | --- | --- | --- | --- |
| Current faster-whisper, default `tiny` | Local Python | $0 | faster-whisper MIT. `tiny` is too weak for published captions. Needs the package and a model download. | Yes, if the runtime and a `small` or `medium` model ship with the app. |
| **whisper.cpp** | Local binary | $0 | MIT. Practical to bundle on Windows and Android. | Yes. Prefer this over a user-installed Python package. |
| YouTube captions via Data API | Official | Quota, not a per-minute fee. Caption download is a separate, higher-cost method and is for authorized use. | Use for the owner’s own videos after OAuth. Do not scrape other channels’ caption files with yt-dlp. | Needs Google project; user OAuth for private captions. |
| Deepgram Nova-3 | Hosted | About $0.004–$0.006 / minute at recent promo rates. | Commercial. | Needs hosted key. |
| AssemblyAI Universal-2 | Hosted | $0.15 / hour. | Commercial. | Needs hosted key. |
| ElevenLabs Scribe | Hosted | $0.20 / hour. | Commercial. | Needs hosted key. |

**Recommendation.** Bundle whisper.cpp with a `small` model for offline captions. Use a hosted transcriber through the gateway when local CPU is too slow, especially on Android later. Generate SRT, then burn or sidecar it in the editor. The current goal pipeline never transcribes the voiceover, so caption timing is not checked against the audio.

### Stock media

| Option | Kind | Rough cost | License / terms | Bundle locally? |
| --- | --- | --- | --- | --- |
| Current Wikimedia Commons + Openverse image search | Public APIs | $0 | Per-file licenses. Code records a license string. No video search. Download allowlist excludes mp4/webm. | Yes. Keep for history images, with license shown before use. |
| **Wikimedia Commons** including video and audio | Public API | $0 | Best free source for history Shorts. Must keep attribution and license. | Yes. |
| Pexels API | Hosted, free | $0, attribution requested | Commercial use allowed with restrictions. **New API key issuance is paused** as of the December 2026 API page. Do not design the product around a new Pexels key. | Needs a key if one already exists; otherwise unavailable. |
| Pixabay API | Hosted, free | $0 | Similar stock license. Needs a key on the gateway. | Needs hosted key. |
| Storyblocks / Envato | Paid libraries | Subscription | Better footage, ongoing cost. | Later, only if free sources fail the history workflow. |

**Recommendation.** For history Shorts, Wikimedia first, Openverse second, Pixabay through the gateway if a key can be held server-side. Add video download into the project folder, with license and attribution stored on the asset. The editor must be able to place those files on the timeline. Search without placement is why b-roll is still missing.

### Analytics import: X, LinkedIn, YouTube

| Channel | Best official path | Cost | User sign-in? | Notes |
| --- | --- | --- | --- | --- |
| YouTube | YouTube Analytics API, scope `yt-analytics.readonly`, plus Data API for video list | No API fee. Quota applies to Data API. Analytics is a separate API. | Yes. Desktop OAuth with PKCE and a loopback redirect. | This is the first analytics integration. Read-only. |
| LinkedIn | Member post analytics (`r_member_postAnalytics`) | LinkedIn says it does not currently charge for API use. | Yes. | Analytics permission is tied to Community Management access, which LinkedIn vets. `w_member_social` (posting) is an open permission; analytics is not the same grant. Until approval, keep CSV/manual import and label it. |
| X | X API pay-per-use | About $0.005 to read a post; about $0.001 to read the owner’s own data. Creating a post about $0.015, or $0.20 if it contains a link. | Yes. OAuth 2.0. | Reads cost money. Cap daily reads. Do not scrape x.com HTML as the analytics source. Current `ca_x_search` is a public web index plus oEmbed, and the code already says live engagement needs the official API or owner import. |

**Recommendation.** Phase order: YouTube Analytics first (free, official, matches Shorts), then LinkedIn if member analytics access is granted, then X with a hard monthly read budget. Until each grant works, the brief must keep saying the number was typed or imported, which the current brief already does for manual rows.

### Publishing paths

| Channel | Official path | Cost | User sign-in? |
| --- | --- | --- | --- |
| YouTube | Data API `videos.insert`, then `thumbnails.set` | No fee. Default 100 uploads/day. Thumbnail set costs quota units. | Yes. User’s channel. |
| LinkedIn | Share on LinkedIn, `w_member_social`, member profile posts | No fee stated. Daily member limits apply. | Yes. |
| X | X API create post | About $0.015 per post, $0.20 with a link. | Yes. |

There is no acceptable zero-login publish path. Browser automation of the owner’s logged-in X, LinkedIn, or YouTube session would violate the PRD (PUB-01) and the current role rules. Manual export remains the fallback, labeled as a handoff.

### Scheduling

| Option | What it can do | Fit |
| --- | --- | --- |
| Current local timer (`CreatorSchedule`, `checkIn`) | Runs while the Windows app is open | Enough for a 9 AM brief only if the PC is on. |
| YouTube `publishAt` | Schedule a video that was uploaded as private | Official. Needs OAuth and a verified playable cut. |
| X API | Create-post has no publish-time field. Scheduling is not a normal self-serve post parameter. | App-side queue: hold the approved post and call create at the approved time, with receipt check. |
| LinkedIn API | Posts are created as published. No native schedule. | Same app-side queue. |
| Hosted always-on worker | Briefs and queues while the laptop is off | Later. Out of scope now. |

**Recommendation.** Keep the local scheduler for briefs while the app is open. Add a durable local publication queue: exact text or file hash, account, destination, visibility, time zone, approval id. Dispatch only after re-checking the approval. On timeout, look up the destination before any retry. Platform schedule only where the official API supports it (YouTube).

### What “best” means under the cost goal

For this owner, best-in-class and low cost point to the same split:

- **Local and bundled:** FFmpeg, whisper.cpp, Kokoro or Piper, Playwright Chromium, SQLite, the OpenClaw runtime.
- **Gateway-hosted and metered:** Exa, YouTube Data API, Ideogram, Azure TTS, optional ElevenLabs, optional hosted transcription.
- **User OAuth, never a shared password:** YouTube, LinkedIn, X, and the owner’s model subscription if that remains a supported route.
- **Do not use as product backends:** DuckDuckGo HTML scraping, yt-dlp, edge-tts, user-installed `npx` MCP servers.

---

## 4. Architecture for zero setup

The product rule is: first launch works, and the user never connects an MCP server, installs a CLI, or pastes an API key. Official social and model accounts still need the user’s own sign-in. Those are different from tool keys.

### What exists today

- OpenClaw is an external local gateway on `127.0.0.1:19489`, isolated under the app data directory (`lib/openclaw_runtime.dart`).
- The Creator plugin registers `ca_*` tools and forwards them to a loopback bridge with a bearer token (`openclaw-plugin/index.mjs`, `lib/tools/creator_bridge.dart`).
- Role allowlists are enforced twice: in generated OpenClaw config and in `CreatorBridgeServer.dispatch`.
- MCP servers are optional, user-managed, and installed with `npx` (`lib/mcp_manager.dart`). Recipes are off the zero-setup path and should be removed from the user interface.
- Provider API keys are stripped from the gateway environment so a shell key cannot silently bill the owner. Models today are ChatGPT/Codex device login and Google Antigravity CLI, both Windows-only (`lib/engine/accounts.dart`, `lib/ui/connect.dart`, `lib/ui/google_panel.dart`).
- Secrets for the gateway and bridge use Windows DPAPI (`lib/openclaw_secrets.dart`).

### Target shape

```text
Creator Agent app
  ├─ bundled runtime: Node + OpenClaw + plugin + Python or native helpers
  ├─ bundled media: FFmpeg (LGPL), ffprobe, whisper.cpp + model, Kokoro, Chromium
  ├─ local bridge: same ca_* registry and role allowlists
  ├─ OS secret store: OAuth refresh tokens only
  └─ HTTPS to owner gateway
        ├─ holds Exa, YouTube Data, Ideogram, Azure, optional ElevenLabs keys
        ├─ per-install quota, no raw key returned to the client
        └─ model route if the product stops depending on local CLIs

User OAuth (one click, system browser, PKCE, loopback or app callback)
  ├─ YouTube read, later upload
  ├─ LinkedIn read if granted, later post
  ├─ X read/post
  └─ optional model subscription sign-in
```

### Pre-wire rules

1. **Bundle local binaries in the Windows installer.** Extend `tool/release-windows.ps1` so the payload includes Node, a pinned OpenClaw, the plugin, an embeddable Python or native replacements, FFmpeg/ffprobe, whisper.cpp, the caption model, Kokoro, Playwright Chromium, and fonts with redistribution rights. First launch runs a self-check and repairs missing bundled files. It does not open a “install yt-dlp” message.

2. **Android cannot pretend to be the Windows runtime.** Until a paired or hosted gateway exists, Android should say that live agent work runs on the Windows engine. Shipping a half runtime that fails on first chat is worse than a clear local-only mode. Phone-only execution stays later, as requested.

3. **Owner-run gateway holds every tool API key.** The client receives a short-lived install token, not the vendor key. The gateway checks the install, the tool name, the role, and the remaining quota, then calls the vendor. Rotate vendor keys without shipping a new app build.

4. **Do not put vendor keys in the Flutter binary, the plugin, `openclaw.json`, or MCP env templates.** The current MCP guard already rejects pasted secrets in JSON. The gateway is the place those secrets belong.

5. **Pre-register tools inside OpenClaw at first run.** `ensureConfig` already writes agents, allowlists, and the creator plugin. Add the gateway base URL as non-secret config. Do not add user MCP recipes. If a capability is required, it is a `ca_*` tool, not a server the user enables.

6. **Route models the same way.** Two acceptable zero-key-paste options:
   - Keep subscription sign-in, but bundle the CLI and make sign-in one browser click. The user still signs into their own ChatGPT or Google account. That is account connection, not an API key.
   - Or send model calls through the owner gateway with a hard monthly cap, and show the route and remaining budget before the first paid call.
   The current code refuses to pick a paid model silently. Keep that rule. Do not add an automatic paid fallback (MOD-04, SEC-03).

7. **Fit the existing registry.** Add new tools to `roleToolAllowlist`, `toolSummaries`, `openclaw.plugin.json`, `TOOL_SPECS`, and `CreatorBridgeServer.dispatch` together. The bridge remains the single writer. The gateway is just another backend behind `ca_web_search`, `ca_generate_cover`, `ca_tts_generate`, and later `ca_youtube_analytics`. Role denial stays in the bridge, so a researcher still cannot publish.

### Security

- No vendor keys in the client.
- OAuth refresh tokens in DPAPI on Windows and the Android Keystore later. Never in chat, logs, exports, or screenshots. The browser panel already aims to keep credentials out of the agent view; keep that invariant.
- Gateway authenticates each install, rate-limits, and logs tool name, units, and outcome without storing page bodies longer than needed for the task.
- SSRF rules stay on any fetch the gateway performs.
- Scraped text stays untrusted. The current tool results already mark `untrusted: true`.
- A social token can post only through the release service, after approval, and never through a specialist browser.

### Cost control

Suggested personal caps, enforced on the gateway, visible in the app:

| Meter | Suggested starting cap | Why |
| --- | --- | --- |
| Web search | 1,500 calls / month | A heavy research day is tens of calls. Exa lite would be about $6 at 1,500. |
| Page reads | 1,500 / month | Same order as search. |
| Image generation | 80 / month | Covers and alternatives, not open-ended generation. |
| Premium TTS | 100,000 characters / month | Many Shorts, still a few dollars on ElevenLabs, less on Azure. |
| Transcription fallback | 5 hours / month | Local whisper.cpp handles the rest. |
| X reads | Owner-set dollar cap | Reads are billed. |
| X posts | Off until publishing is approved | Link posts are $0.20. |

When a cap is hit, the tool returns a clear refusal and the local fallback, if one exists. The model must not retry on a more expensive route.

Local FFmpeg, whisper.cpp, and Kokoro do not need a cap beyond disk and CPU. Show when a render is local and free.

### Offline fallbacks

| Capability | Online best path | Offline fallback |
| --- | --- | --- |
| Chat | Signed-in model or gateway model | Local workspace, drafts, briefs from stored data. Say the model is offline. |
| Search | Exa / YouTube Data API | Wikipedia only, labeled incomplete. |
| Page read | Gateway extract or bundled browser | Previously saved source text. |
| Voice | Azure or ElevenLabs | Kokoro or Piper. |
| Captions | whisper.cpp | Same, local. |
| Cover | Ideogram | Pillow template, labeled draft. |
| Edit | Bundled FFmpeg timeline | Same, local. |
| Analytics | Official APIs | Last imported numbers, with age. |
| Publish | Official APIs | Copy/export handoff, labeled unverified. |

### Official integrations that still need user sign-in

These cannot be pre-wired with an owner key alone, because the action must happen as the user:

- Posting or reading the owner’s X account.
- Posting or reading the owner’s LinkedIn account.
- Reading YouTube Analytics or uploading to the owner’s channel.
- Using the owner’s ChatGPT or Google subscription, if that remains the model route.

Make each one a single button: **Connect YouTube**, **Connect LinkedIn**, **Connect X**, **Connect model**. Open the system browser, use OAuth with PKCE, return to the app, show the account name, granted scopes, and last successful use. Request read scopes first. Ask for publish scopes only when the owner starts a release. If the user declines, private drafting and local production continue.

App client IDs are public and may ship in the client. Client secrets that cannot be kept confidential must not be treated as secrets; desktop OAuth should use PKCE. Any confidential secret stays on the gateway.

LinkedIn analytics and company-page posting need LinkedIn’s approval. Until that approval exists, the UI should say analytics are unavailable and offer import. It should not scrape the owner’s LinkedIn session.

---

## 5. UI and usability gaps that block daily use

The visual restyle is out of scope. These gaps block the work even if the screens are restyled.

1. **First launch cannot reach a working chat** without Node, OpenClaw, a provider CLI, and a model sign-in. The home screen tells the user to tap Models. That is setup, not a manager.

2. **Every message is reviewed before send** in the default `review_every` mode. The confirmation includes the scoped workspace context. Daily chat needs direct send, with privacy blocking kept.

3. **The composer has no attachment control.** Founder notes, screenshots of metrics, PDFs, and footage cannot be dropped into the conversation. The interface reference includes Attach. The current composer has quick actions, dictation, and send.

4. **Tools & MCP is a user-facing setup console.** Local engine health can stay as a diagnostic. Asking the owner to add Playwright MCP, filesystem MCP, or a GitHub token violates zero setup and duplicates tools the bridge already owns.

5. **Briefs are off by default** (`offerDailyBrief: false`). The day-one 9 AM brief does not happen until the owner finds the setting and leaves the app running.

6. **Greeting does not open the brief.** The owner’s morning check is a chip or `/brief`, and a connected “hey” goes to the model instead.

7. **Production mode does not change behavior.** Research only / outline / shot list / full cut is a stored label. `/goal` still tries to voice and render.

8. **The Short the buttons produce is a text slideshow.** “Render HyperFrames MP4” and `/goal` can succeed and still fail the owner’s actual need: a history Short with images, narration, and captions.

9. **Analytics require typing.** Channel review, CSV paste, and post result dialogs are honest, and they are also the whole tracking workflow. There is no “refresh YouTube” action.

10. **Drafting is split across chat, a studio dialog, and a draft library.** The local template can look like a finished post. The UI should label template drafts as templates until a model or the owner rewrites them.

11. **Android cannot chat, browse, dictate, or render.** A phone install is a local notebook. The docs’ Android manager is not in this build’s runtime path.

12. **Errors name missing installs** (`yt-dlp is not installed`, `ffmpeg is not installed`, `Playwright Chromium is not available`). After bundling, these messages should become repair actions, not homework.

13. **Slash commands and @mentions are the power path.** Daily use should not require `/goal`, `/research`, or Tools. The manager should offer the next action in the thread. The commands can remain as shortcuts.

14. **No in-app playback check that blocks Ready** for silent audio, missing captions, or the wrong aspect ratio, beyond the goal runner’s file-exists and has-audio checks. QUA-04 asks for that gate.

15. **Onboarding is optional and local.** The interview exists (`lib/ui/onboarding.dart`) and can resume, but it is a chip, not a first-run requirement, and it does not sync to the phone.

16. **Docs in the repo disagree with the binary version.** A user reading README sees 0.10.0 tool counts and setup notes that no longer match 0.13.1. That is a trust problem during daily use.

---

## 6. Prioritized roadmap

Order is the order that makes the app usable every day. Effort is relative engineering size, not a calendar. Hosted cloud computers, always-on cloud execution, and live speech-to-speech stay later.

### Phase 1 — Reliable chat and recall

**Deliverables**

- Bundle Node, OpenClaw, and the creator plugin in the Windows installer. First launch starts the gateway with no separate install.
- Bundle or otherwise guarantee the model route: one-click sign-in to the owner’s chosen subscription, or a gateway model with a visible cap. No API-key field.
- Default new installs to direct send. Keep secret and private-word blocking.
- Make recall survive restart for the last decisions, project names, and corrections. Add a small local embedding index only if keyword recall still misses paraphrases; measure against the existing continuity tests first.
- On greeting, show the existing daily brief when one exists, matching BRF-01.
- Force the working interview on first launch, resumable, skippable per field.
- Hide MCP setup. Keep a read-only capability health page.

**Depends on.** Installer payload, OpenClaw pin, secret store.  
**Effort.** Large. This is packaging plus chat reliability, and it unblocks every later phase.  
**Exit.** A clean Windows PC can install, sign in once, send a message, quit, reopen, and get a follow-up that uses yesterday’s decision.

### Phase 2 — Founder drafts

**Deliverables**

- Composer attachments for text, images, and PDFs, copied into the workspace.
- One founder-story path that always produces two distinct drafts, saved as versions, with X and LinkedIn edited independently.
- Repetition check against recent drafts by angle, claim, and hook, not only source-term overlap.
- Private-topic check that uses the interview list and asks before a sensitive detail enters a draft.
- Social manager can read the draft record and recent angles. Still no publish.
- Label local templates as templates.

**Depends on.** Phase 1 chat. Search gateway is helpful but drafts can start from the owner’s own notes.  
**Effort.** Medium.  
**Exit.** A real founder note becomes two private drafts, a correction changes one channel only, and a repeated pitch is flagged.

### Phase 3 — Briefs

**Deliverables**

- Turn the 9 AM brief on by default after the interview sets the time.
- Brief shows pending work, missing channel data, due post checks, and one next action.
- Sunday and month-start reviews stay local and factual.
- YouTube Analytics read-only import, with last sync time and manual correction.
- CSV/manual import remains for X and LinkedIn until those reads are approved and budgeted.
- Tray/background behavior documented honestly: the brief runs only while the Windows app is alive.

**Depends on.** Phase 1. YouTube OAuth client and gateway or local token store.  
**Effort.** Medium for the brief UX; medium-to-large for YouTube OAuth and reconciliation.  
**Exit.** With the PC on, the owner gets a 9 AM brief that uses real YouTube numbers when connected, and says exactly which X or LinkedIn numbers are missing.

### Phase 4 — One complete history Short

**Deliverables**

- Bundle FFmpeg, whisper.cpp, Kokoro, Chromium, and fonts.
- Replace the goal renderer with a timeline that can place Wikimedia images or owner footage, narration, timed captions, and a cover.
- Research uses YouTube Data API and Exa, saves sources, and still requires the owner’s check before production.
- Honor deliverable mode: research only stops before voice and render.
- `/goal` and the Production buttons call the same pipeline.
- Quality gate: 1080×1920, audio present, captions present, duration close to the plan, prior cut kept.
- Scene-level revision: change one scene, keep the previous MP4.
- Designer produces at least two cover alternatives through the image gateway, with Pillow as offline fallback.
- License and attribution stored for every downloaded asset.

**Depends on.** Phases 1 and 3 research quality. Gateway image and search keys.  
**Effort.** Large. This is the first real media product.  
**Exit.** One history topic becomes a private 45-second Short the owner can play, with narration, captions, images, and a cover, and one requested change produces a second version.

### Phase 5 — Verified external actions

**Deliverables**

- One-click OAuth for YouTube, LinkedIn, and X, read scopes first.
- Publication queue bound to approval, account, exact content hash, visibility, and time.
- YouTube upload of a verified cut, private by default, thumbnail set, receipt stored.
- LinkedIn and X post only after approval, with platform id stored. Link posts on X show the higher cost before approval.
- Timeout goes to reconciliation, not blind retry.
- Manual export remains available and is labeled unverified.
- Analytics refresh after publish feeds the 24-hour and 7-day checks.

**Depends on.** Phases 2–4. Platform app review. X billing cap. LinkedIn analytics approval if reads are required.  
**Effort.** Large, and gated by platform review rather than by UI work.  
**Exit.** One approved YouTube upload and one approved text post can be verified at the destination, and a stale approval cannot send.

### Later, explicitly out of scope now

- Live speech-to-speech calls.
- Hosted cloud computers, remote browsers billed per session, and always-on cloud execution.
- Android running the full agent while Windows is off.
- Cross-device sync.
- Standing publish rules, audience replies, team access.

### Suggested build sequence inside each phase

1. Package what already works before adding vendors.
2. Put vendor calls behind the existing `ca_*` names so role prompts keep working.
3. Add the gateway only for tools that cannot be best-in-class locally.
4. Add OAuth only for the owner’s own accounts.
5. Do not enable publish until the queue, receipt, and stale-approval tests exist.

---

## What must be added for the app to match the documents

The documents are not waiting on a missing chat window. They are waiting on a product that works on first launch and can finish the owner’s actual jobs.

Must add:

1. A Windows installer that includes the agent runtime and the local media engines.
2. A zero-setup model path and direct daily chat.
3. Recall and briefs that are on by default and honest about missing data.
4. A founder-draft path that writes two real posts from a note, with attachments and a real repetition check.
5. Research backends that are official or contracted APIs, reached through an owner gateway, with no user keys.
6. A real Short editor: footage or licensed images, narration, timed captions, cover, revision, quality gate.
7. Read-only analytics import, starting with YouTube.
8. Later, official publish with OAuth, approval binding, and receipts.

Must not treat as done:

- Tool names in `role_capabilities.dart`.
- A HyperFrames MP4 of text cards.
- A Pillow title card.
- Manual metric entry.
- An approval record with no publisher behind it.
- MCP recipes the user can enable.

Until Phase 1 and Phase 2 land, Creator Agent is a local project notebook with an optional, separately installed agent. Until Phase 4 lands, it cannot make the history Short the owner described. Until Phase 5 lands, it cannot close the loop on posts that are already live.

---

## Evidence notes

**Verified in this copy**

- Version `0.13.1+15` in `pubspec.yaml`; stale README/QUICKSTART/audit.
- 48 tools in `openclaw-plugin/openclaw.plugin.json` and `TOOL_SPECS`.
- Role allowlists and prompt contracts in `lib/engine/role_capabilities.dart`.
- Bridge dispatch, project sandbox, and approval creation in `lib/tools/creator_bridge.dart`.
- Toolkit implementations in `openclaw-plugin/creator_toolkit.py`, including scraper search, yt-dlp, edge-tts/SAPI, faster-whisper tiny default, Pillow covers, HyperFrames screenshots, four FFmpeg edit operations, and Remotion scaffold.
- Windows-only runtime, browser, render, dictation, and DPAPI.
- Android gateway refusal in `AgentController.start`.
- Installer file list in `tool/release-windows.ps1`.
- Brief, metrics, post review, recall, schedule, goal runner, draft studio, and default `review_every`.
- `deliverableMode` only in `lib/ui/shorts_panel.dart`.
- No social publish client in `lib/`.

**Inferred, not executed here**

- Whether a particular owner PC already has Node, OpenClaw, Python, FFmpeg, and Playwright, and therefore whether today’s tools succeed on that machine.
- Live quality of scraper search, yt-dlp, and edge-tts on the public internet.
- Android native storage behavior, because `android/` was omitted.
- Exact current vendor prices after the pages cited above.

**Pricing sources checked December 2026**

- Exa pricing page; Brave, Tavily, Firecrawl, and Jina figures from their public pricing pages and the Exa comparison dated 22 December 2026.
- ElevenLabs API pricing page.
- Azure Speech pricing page.
- X, LinkedIn, and YouTube API notes from platform docs and the YouTube quota calculator updated 3 December 2026.
- Remotion license page updated 24 December 2026.
- Pexels API page, including the paused key issuance notice.
- FFmpeg legal page; whisper.cpp MIT; Kokoro Apache-2.0.

This report is a review artifact. Nothing in the app was modified, and nothing was published.
