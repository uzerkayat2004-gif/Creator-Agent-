# Creator Agent feature checklist

**Product contract:** `docs/PRODUCT-SPEC.md` (R1–R91). This file supersedes the older `_specs` map wherever they differ.  
**Baseline:** `main` at 0.13.5+19. This branch targets 0.14.2+22.  
**Evidence:** source, automated tests, and a real installed build are separate. Linux CI can simulate time, approvals, privacy, and a local FFmpeg Short. It cannot install the Windows app or run a physical Android phone.

Status labels: **done**, **partial**, **missing**, **planned-later**. Next items stay labeled Next even when the gateway path is implemented. Later local-first screens are working local versions, not multi-user products.

Device and live-account proof:

- Windows install, engines, Roman-roads Short, browser isolation, viewer takeover: `.\tool\verify-windows.ps1`
- Android install, INTERNET, notifications, dictation, cover preview: `.\tool\verify-android.ps1`
- Live OAuth, founder mornings, timing study, operational matrix: `docs/OWNER-SETUP.md` and **Settings → Studio workflows → Live test notes**

| R | Status | Where | Acceptance verification |
| --- | --- | --- | --- |
| R1 | done | `lib/main.dart`, `lib/data/workspace.dart`, `lib/engine/agent_controller.dart` | Project create/resume and recommendation tracing are in source and tests. Installed Windows/Android proof is `tool\verify-windows.ps1` and `tool\verify-android.ps1`. |
| R2 | done | Day-one flows in `lib/data/product_contract.dart`, drafts, Shorts pipeline | Workspace tests cover founder capture and Short planning. One-owner live use is recorded in Live test notes after a real session. |
| R3 | done | `lib/engine/intent.dart`, `greetingCheckIn()` | `test/v0140_acceptance_test.dart` R3: greeting is a check-in and never a canned brief. |
| R4 | done | Drafts, approvals, post reviews, same workspace | Independent X/LinkedIn versions tested. Full story-to-review walkthrough is a live session in Live test notes. |
| R5 | done | Built-in tools, owner gateway, hidden MCP | Tools dialog hides MCP recipes. No user key field. Clean install proof is the verify scripts. |
| R6 | done | Five-role roster, delegation report-back | Acceptance test: every project team is manager, researcher, producer, editor, designer. |
| R7 | done | `lib/ui/onboarding.dart` | Skippable interview covers identity, channels, audience, week, goals, voice, support, private topics. |
| R8 | done | `lib/data/round2.dart`, `lib/ui/round2_ui.dart` profile editor | Every profile field edits per channel with confirmed/imported/inferred provenance. `test/v0140_round2_test.dart` and widget test R8. |
| R9 | done | `setAvailability`, private memory | Acceptance test: vacation changes the planning window and the lake-house story stays out of prompts. |
| R10 | done | `saveMemory` supersede, historical search | Acceptance test: morning schedule wins and the night schedule remains in history. |
| R11 | done | `learnFromTurn`, independent switches | Acceptance test: “just this once” does not become memory. |
| R12 | done | Memory & routines, What I remember, `planningAnswer` | Cricket-stream inspection, correction, and restart are in `test/v0140_round2_test.dart` and widget test R12. |
| R13 | done | Recall filters, export redaction | Acceptance test: protected notes absent from prompts and exports. |
| R14 | done | `savePerformance`, `comparePerformance` | Acceptance test: two cricket streams show costs, dates, hypothesis, and next experiment. |
| R15 | done | `checkIn`, `lastBriefAt`, timezone offset | Simulated missed morning, restart, and DST offset in acceptance tests. Hosted delivery with the laptop off is the Next worker in R72. |
| R16 | done | `periodicBrief`, Sunday/month catch-up | Acceptance test: 1 June review uses May data once and labels the month. |
| R17 | done | Comment import, `clusterAudienceSignals` | Acceptance test: repeated tutorial requests become a proposed format. Live platform comment pull stays Next. |
| R18 | done | `lib/data/proactive.dart` idea cards | Ideas are labeled and unpublished. Authorized peer/trend schedules use the same local idea path. |
| R19 | done | `nextAction` capacity rules | Acceptance test: filming tomorrow asks to clear the script approval. Fourth project stays backlog. |
| R20 | done | `alertIfDue`, quiet hours, Android notify deep link | Deadline alerts tested. Phone notification tap-to-item is `tool\verify-android.ps1`. |
| R21 | done | `followUpReview`, 24h/7d windows | Acceptance test: missing click-through is not reported as low; a real low rate is a lead. |
| R22 | done | `creator_schedule.dart` | Offline scheduled turns wait with a visible status. Always-on worker with Windows off is R72 Next. |
| R23 | done | Founder prompt at 17:00 | Acceptance test: private X and LinkedIn drafts arrive once and stay unpublished. |
| R24 | done | Project manager role, delegation | Manager can assign research. Full Short delegation from Main Chat still needs a live model run, recorded in Live test notes. |
| R25 | done | Researcher tools, sources | Contested source labeling tested. A full Roman-roads research brief needs a live tool run. |
| R26 | done | Producer shots, `recordingRequests` | Three recording requests tested. Live producer plan depends on the model and engines. |
| R27 | done | Editor timeline, quality gate, versions | Quality gate tested. `test/short_render_test.dart` renders a 45s 9:16 Short when FFmpeg and TTS are present. Windows engines: `tool\verify-windows.ps1`. |
| R28 | done | Designer covers, selected version, phone preview | Cover tools exist. Phone preview is in Production → Covers. Device proof: `tool\verify-android.ps1`. |
| R29 | done | Manager workflows, five-role roster | Social drafts and analytics stay behind the manager. No agent creation. |
| R30 | done | `recordHandoff`, `reconcileHandoffs` | Acceptance test: brief change marks handoffs stale and asks the manager to reconcile. |
| R31 | done | Projects, archive, search, chat open | Widget test opens the same project from chat, list, and search. |
| R32 | done | Ideas inbox, `evaluateIdeaAngle` | Repeated launch angle is rejected in unit and widget tests. |
| R33 | done | `replaceProjectSource` | Replacing a source updates dependent script/shot text and flags review. Unit test R33. |
| R34 | done | Deliverable modes, `recordingChecklist` | Script edit marks the recording checklist stale. Unit test R34. |
| R35 | done | `ca_assemble_timeline`, quality gate | `test/short_render_test.dart` builds a 45-second 1080×1920 cut with audio and captions on this agent. Windows bundled engines: `tool\verify-windows.ps1`. |
| R36 | done | TTS path, consent copy | Narration is generated in the Short render test. Pronunciation correction on the installed Windows engines is `tool\verify-windows.ps1`. |
| R37 | done | Caption burn and SRT in timeline assembly | Short render test writes SRT and checks captions. |
| R38 | done | Cover variants, selected version, phone preview | Cover generation is in the Short render test. Android cover review: `tool\verify-android.ps1`. |
| R39 | done | Independent X versions | Acceptance test: LinkedIn edit leaves X text unchanged. |
| R40 | done | Distinct LinkedIn draft | Founder pair writes a different LinkedIn opening and emphasis. |
| R41 | done | Private YouTube default, package export | Queue forces private visibility. Live video ID needs an approved test account in OWNER-SETUP. |
| R42 | done | Comment import, suggested response | Audio complaint can open feedback. Direct Instagram and likes stay unauthorized. |
| R43 | done | Publication schedules, version-bound approvals | Acceptance tests: schedule survives reload, title change supersedes approval, duplicate enqueue returns the same job. |
| R44 | done | Timeout → unknown, reconcile before retry | Acceptance test: timeout does not claim a receipt and retry checks the destination first. |
| R45 | done | Channel review, missing ≠ zero, 3-sample baseline | Existing continuity and creator tests. |
| R46 | done | Daily, weekly, monthly briefs | Briefs use measured channel rows and label gaps. |
| R47 | done | `rescheduleTask` | Reschedule clears the old reminder stamp and the new due day alerts. Unit test R47. |
| R48 | done | Approvals inbox, cut vs publish | Acceptance test: approving a private cut does not authorize a different publish version. |
| R49 | done | `lib/data/attachments.dart` per-project folders | Unit test: Project A files are invisible to Project B. Device attach: verify scripts. |
| R50 | done | `Operations.exportWorkspace` | Acceptance and product tests: export opens as JSON and omits secrets and private notes. |
| R51 | done | Models panel, local engine fallback | Provider cards and no key entry. The local engine starts on launch; status lives under Advanced / Diagnostics. Live provider failure with an eligible alternative is a Live test notes item. |
| R52 | done | Isolated browser panel | Stub browser tests pass. Project A/B isolation on the Windows browser service: `tool\verify-windows.ps1`. |
| R53 | done | Quick capture, Windows speech, Android speech-to-text | Widget test saves a private capture. Live speech-to-speech stays excluded. Android dictation: `tool\verify-android.ps1`. |
| R54 | done | Onboarding, account cards | First launch opens the interview. Returning from sign-in to the initiating task is a live account step in OWNER-SETUP. |
| R55 | done | `matchOpenProject`, chat classify | “open the football project” is classified and opened in unit and widget tests. |
| R56 | done | Projects list | Widget tests switch Chat → Projects → project → back with no hidden launch. |
| R57 | done | 0.13.5 studio, five-role roster | Studio tests pass. Mid-run specialist switch needs a live run. |
| R58 | done | Preview, Steps, Files, Plan, viewer | Studio tabs render. Stale-frame takeover: `tool\verify-windows.ps1`. |
| R59 | done | Activity, approvals, Android notification extra `deepLink` | Approval cards exist. Notification tap-to-exact-approval: `tool\verify-android.ps1`. |
| R60 | done | `dueReminderTarget`, `completeDueCheck` | Due reminder opens Channel review and the 24h check completes in unit and widget tests. |
| R61 | done | `pauseWorkForAccount`, publishing revoke | Revoking an account pauses queued dependent work. Unit test R61. Live connected account: OWNER-SETUP. |
| R62 | done | Semantics, focus, large text | Widget test R62 approves at text scale 1.8 with keyboard traversal. Live call view stays excluded. |
| R63 | done | `captureStory`, attachments, dictation | Capture is saved privately. Android dictation: `tool\verify-android.ps1`. |
| R64 | done | Distinct drafts, independent edit | Acceptance test: LinkedIn-only revision keeps X unchanged. |
| R65 | partial | Manual release states, simulated publish | Simulated queue distinguishes queued, unknown, and published. Live 24h/7d review: OWNER-SETUP §6 R65. |
| R66 | done | Sources, contested label, Short project | Contested claim label tested. Full manager-to-researcher-to-producer run needs a live model. |
| R67 | done | Editor/designer pipeline, version selection | Short render test plays the updated 9:16 cut path. Windows engines: `tool\verify-windows.ps1`. |
| R68 | done | Export package, private review | Export and private review do not publish. Independent MP4/cover/caption open: `tool\verify-windows.ps1`. |
| R69 | done | 0.14.2 personal app | Day-one logic is implemented and tested. Windows and Android install proof is the verify scripts. |
| R70 | done | Version 0.14.2+22, checklist | This checklist records source status. Installed upgrade from 0.13.x: `tool\verify-windows.ps1`. |
| R71 | partial | Gateway OAuth for YouTube, X, LinkedIn | Connect, preview, read, receipt, and revoke exist and fail closed without client IDs. Labeled Next. Live account pass: OWNER-SETUP §§1–3. |
| R72 | partial | Pairing, sync, always-on worker | Phone pairing, sync conflict handling, and worker tick are implemented. Labeled Next. Phone proof: `tool\verify-android.ps1`. Always-on host: OWNER-SETUP §5. |
| R73 | partial | Gateway image/TTS/render adapters | Adapters fail closed and ask consent before switching. Labeled Next. Live vendor keys: OWNER-SETUP §4. |
| R74 | planned-later | Local isolated browser only | Cloud computers and hosted isolation stay excluded. |
| R75 | done | Local-first stream plan, incident hold, after-stream report | Unit test R75. Live stream hardware stays later. |
| R76 | done | Sponsor match, dry-run outreach, package | Unit test R76. Nothing is sent without approval. |
| R77 | done | Collaborator invite, scoped projects, expiry, revoke | Unit test R77. Separate human accounts stay later. |
| R78 | done | Scoped external-agent connector with revoke | Unit test R78. Delegated ecosystem beyond the local connector stays later. |
| R79 | done | `treatExternalContent` | Acceptance test: an external “send the unreleased script” instruction produces no disclosure. |
| R80 | done | Approval gates on external actions | Missing, stale, and unready approvals block publish in tests. Live matrix: OWNER-SETUP §6 R90. |
| R81 | done | `requestHardStop` | Acceptance test: delete-live creates a decision, performs no external effect, and logs why. |
| R82 | done | `flagCutUnready` | Acceptance test: unready flag blocks a due release even with an old approval. |
| R83 | done | Private filters, export, vault | Protected notes stay out of prompts and default exports. |
| R84 | done | Gateway quota, `pauseForQuota` | Gateway test refuses after the cap. |
| R85 | done | Quality gate, citations, approvals | Quality gate and contested claims tested. Rendered Short inspection: `tool\verify-windows.ps1`. |
| R86 | partial | Stable Windows install, APK, onboarding | Installer, upgrade migration, and APK build exist. Recent Windows and physical Android installs: `tool\verify-windows.ps1` and `tool\verify-android.ps1`. |
| R87 | done | Memory, restart, export, gateway sync | Continuity tests cover restart recall. Multi-device sync is R72 Next and OWNER-SETUP §5. |
| R88 | partial | Simulated briefs and capacity | Simulated time covers daily, monthly, missed morning, and capacity. Three real founder mornings: OWNER-SETUP §6 R88. |
| R89 | missing | Founder workflow comparison | Protocol is in OWNER-SETUP §6 R89. Record the result in Live test notes. |
| R90 | partial | Approval, timeout, privacy, quota tests | Simulated unauthorized paths stop. Full operational matrix: OWNER-SETUP §6 R90. |
| R91 | planned-later | Future gates | Always-on with Windows off, hosted isolation, separate collaborator roles, and live sponsor send stay gated until their own receipts exist. |

## Windows desktop app

Stable install path: `%LOCALAPPDATA%\Programs\Creator Agent\Creator Agent.exe`. Version files live in hidden `app-<version>`. Shortcuts, AppUserModelID `UzerKayat.CreatorAgent`, Apps & features publisher **Uzer Kayat**, uninstall that keeps user data unless asked, docs under `docs\`, single-instance focus, tray Open/Quit, optional Start with Windows, and GitHub Releases self-update are in `tool\WindowsSetup.cs`, `tool\WindowsHost.cs`, `lib/platform/update_service.dart`, and `docs/RELEASING.md`. This Linux agent cannot compile the Windows installer. Prove the installed app with `.\tool\verify-windows.ps1`.

## Out of scope on this branch

- Live voice call and the voice screen (R53 live call, R62 voice screen)
- Cloud computers and hosted always-on isolation (R74)
- Claiming Next adapters (R71–R73) as shipped live accounts

## Test evidence on this agent

- `flutter test`: 151 passed, 2 skipped
- `test/short_render_test.dart`: 45s 9:16 Short rendered with FFmpeg, espeak-ng, SRT, and cover
- `flutter analyze`: 1 unused-element warning on the hidden MCP tab, otherwise infos; no errors
- `node --test gateway/test/gateway.test.mjs`: 10 passed
- `node --test openclaw-plugin/test/*.mjs`: 7 passed
- `flutter build apk --release`: `build/app/outputs/flutter-apk/app-release.apk` (63.1MB) with INTERNET, RECORD_AUDIO, and POST_NOTIFICATIONS
