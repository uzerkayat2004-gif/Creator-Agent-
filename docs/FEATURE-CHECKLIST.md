# Creator Agent feature checklist

**Product contract:** `docs/PRODUCT-SPEC.md` (R1–R91). This file supersedes the older `_specs` map wherever they differ.  
**Baseline:** `main` at 0.13.5+19. This branch targets 0.14.0+20.  
**Evidence:** source, automated tests, and a real installed build are separate. Linux CI can simulate time, approvals, and privacy. It cannot install the Windows app or run a physical Android device.

Status labels: **done**, **partial**, **missing**, **planned-later**. Next items use **partial** and stay labeled Next. They are not shipped.

| R | Status | Where | Acceptance verification |
| --- | --- | --- | --- |
| R1 | partial | `lib/main.dart`, `lib/workspace.dart`, `lib/agent_controller.dart` | Project create/resume covered by widget tests. Recommendation tracing uses handoffs and audit. Full Windows/Android install still needs a device run. |
| R2 | partial | Day-one flows in `lib/product_contract.dart`, drafts, Shorts pipeline | Workspace tests cover founder capture and Short planning. One-owner live use is not recorded on this agent. |
| R3 | done | `lib/intent.dart`, `greetingCheckIn()` | `test/v0140_acceptance_test.dart` R3: greeting is a check-in and never a canned brief. Explicit `/brief` still returns the brief. |
| R4 | partial | Drafts, approvals, post reviews, same workspace | Independent X/LinkedIn versions tested. Full story-to-review walkthrough still needs a live session. |
| R5 | partial | Built-in tools, owner gateway, hidden MCP | Tools dialog hides MCP recipes. No user key field. Clean Windows/Android install not executed here. |
| R6 | done | Five-role roster, delegation report-back | Acceptance test: every project team is manager, researcher, producer, editor, designer. Specialist replies post back to the caller thread. |
| R7 | done | `lib/onboarding.dart` | Skippable interview covers identity, channels, audience, week, goals, voice, support, private topics. `test/flows_test.dart` saves a profile without sponsors or streaming. Later edits do not restart setup. |
| R8 | partial | Channel voice fields, `setChannelPreference` | Acceptance test: LinkedIn tone leaves X and history narration unchanged. Not every profile field has its own editor yet. |
| R9 | done | `setAvailability`, private memory | Acceptance test: vacation changes the planning window and the lake-house story stays out of prompts. |
| R10 | done | `saveMemory` supersede, historical search | Acceptance test: morning schedule wins and the night schedule remains in history. |
| R11 | done | `learnFromTurn`, independent switches | Acceptance test: “just this once” does not become memory. Learning and recall switches are independent. |
| R12 | partial | Memory & routines, What I remember | Search, correct, private, exclude, and forget exist. Restart-after-correction is covered for series memory in `test/v090_continuity_test.dart`. Cricket-stream inspection is manual. |
| R13 | done | Recall filters, export redaction | Acceptance test: protected notes absent from prompts and exports. |
| R14 | done | `savePerformance`, `comparePerformance` | Acceptance test: two cricket streams show costs, dates, hypothesis, and next experiment. |
| R15 | partial | `checkIn`, `lastBriefAt`, timezone offset | Simulated missed morning, restart, and DST offset in acceptance tests. Hosted delivery with the laptop off is planned-later. |
| R16 | done | `periodicBrief`, Sunday/month catch-up | Acceptance test: 1 June review uses May data once and labels the month. |
| R17 | partial | Comment import, `clusterAudienceSignals` | Acceptance test: repeated tutorial requests become a proposed format. Live platform comment pull stays Next. |
| R18 | partial | `lib/proactive.dart` idea cards | Ideas are labeled and unpublished. Authorized peer/trend schedules are not fully live. |
| R19 | done | `nextAction` capacity rules | Acceptance test: filming tomorrow asks to clear the script approval. Fourth project stays backlog. |
| R20 | partial | `alertIfDue`, quiet hours, dedupe | Deadline alerts tested in continuity tests. Android notification deep-link to the exact item is not device-verified. |
| R21 | done | `followUpReview`, 24h/7d windows | Acceptance test: missing click-through is not reported as low; a real low rate is a lead. |
| R22 | partial | `creator_schedule.dart` | Offline scheduled turns wait with a visible status. Hosted runner with Windows off is planned-later. |
| R23 | done | Founder prompt at 17:00 | Acceptance test: private X and LinkedIn drafts arrive once and stay unpublished. Skip/pause is the idea-prompt switch. |
| R24 | partial | Project manager role, delegation | Manager can assign research. Full Short delegation from Main Chat still depends on a live model run. |
| R25 | partial | Researcher tools, sources | Contested source labeling tested. A full Roman-roads research brief needs a live tool run. |
| R26 | partial | Producer shots, `recordingRequests` | Three recording requests tested. Live producer plan depends on the model and engines. |
| R27 | partial | Editor timeline, quality gate, versions | Quality gate tested. Playable revision of one shot needs Windows media engines. |
| R28 | partial | Designer covers, selected version | Cover tools exist. Phone preview and exact export need a device check. |
| R29 | done | Manager workflows, five-role roster | Social drafts and analytics stay behind the manager. No agent creation. |
| R30 | done | `recordHandoff`, `reconcileHandoffs` | Acceptance test: brief change marks handoffs stale and asks the manager to reconcile. |
| R31 | partial | Projects, archive, search | Create/dedupe and archive exist. Opening the same project from every surface is a manual check. |
| R32 | partial | Ideas inbox, repeated-angle check | Idea accept/dismiss exists. Documented rejection of a repetitive launch angle is manual. |
| R33 | partial | Project sources, disputed status | Source records and contested labels exist. Replacing a source and updating dependent script text is partial. |
| R34 | partial | Deliverable modes, recording checklist | Research stop tested. Script-only intro edit is manual. |
| R35 | partial | `ca_assemble_timeline`, quality gate, deliverable modes | Pipeline code is present. A 45-second playable Short was not rendered on this Linux agent. |
| R36 | partial | TTS path, consent copy | Narration tools exist. Pronunciation correction and re-render need a Windows engine run. |
| R37 | partial | Caption burn and SRT in timeline assembly | Code path exists. Trim-to-SRT match needs a media run. |
| R38 | partial | Cover variants and selected version | Tools exist. Android cover review is unverified here. |
| R39 | done | Independent X versions | Acceptance test: LinkedIn edit leaves X text unchanged. |
| R40 | done | Distinct LinkedIn draft | Founder pair writes a different LinkedIn opening and emphasis. |
| R41 | partial | Private YouTube default, package export | Queue forces private visibility. Live video ID and processing state need an approved test account. |
| R42 | partial | Comment import, suggested response | Audio complaint can open feedback. Direct Instagram and likes stay unauthorized. |
| R43 | done | Publication schedules, version-bound approvals | Acceptance tests: schedule survives reload, title change supersedes approval, duplicate enqueue returns the same job. |
| R44 | done | Timeout → unknown, reconcile before retry | Acceptance test: timeout does not claim a receipt and retry checks the destination first. |
| R45 | done | Channel review, missing ≠ zero, 3-sample baseline | Existing continuity and creator tests. 7-day results stay out of 24-hour comparisons. |
| R46 | partial | Daily, weekly, monthly briefs | Briefs use measured channel rows and label gaps. “What worked yesterday” with all three channels is a manual ask. |
| R47 | partial | Tasks, calendar links, Today | Tasks and reminders exist. Reschedule-updates-reminders is manual. |
| R48 | done | Approvals inbox, cut vs publish | Acceptance test: approving a private cut does not authorize a different publish version. Deny preserves the draft. |
| R49 | partial | `lib/attachments.dart` | Attach path exists for Windows and Android. Three-clip project isolation needs a device check. |
| R50 | done | `Operations.exportWorkspace` | Acceptance and product tests: export opens as JSON and omits secrets and private notes. |
| R51 | partial | Models panel, gateway fallback | Provider cards and no key entry. A live provider failure with an eligible alternative is unverified here. |
| R52 | partial | Isolated browser panel | Stub browser tests pass. Project A/B isolation and takeover need the Windows browser service. |
| R53 | planned-later | Dictation stays; live call excluded | Live speech-to-speech is excluded. Quick capture/dictation remains partial. |
| R54 | partial | Onboarding, account cards | First launch opens the interview. Returning from sign-in to the initiating task is unverified here. |
| R55 | partial | Hark Chat shell, Today | Widget tests cover Chat/Projects/back. “Open the football project” deep link is manual. |
| R56 | done | Projects list | Widget tests switch Chat → Projects → project → back with no hidden launch. |
| R57 | partial | 0.13.5 studio, five-role roster | Studio tests pass. Mid-run specialist switch needs a live run. |
| R58 | partial | Preview, Steps, Files, Plan, viewer | Studio tabs render. Stale-frame takeover needs the Windows viewer. |
| R59 | partial | Activity, approvals | Approval cards exist. Notification tap-to-exact-approval is unverified on Android. |
| R60 | partial | Channel review, drafts, tasks | Post review records exist. Completing a 24-hour check from a reminder is manual. |
| R61 | partial | Settings map, memory, export, Built-in tools | Settings surfaces exist. Revoke-account pause is partial until a live account is connected. |
| R62 | planned-later | Voice screen excluded; contrast and labels remain | Live call view is planned. Keyboard/large-text approval is a manual accessibility pass. |
| R63 | partial | `captureStory`, attachments, dictation | Acceptance test: capture is saved privately and retrievable. Android dictation needs a device. |
| R64 | done | Distinct drafts, independent edit | Acceptance test: LinkedIn-only revision keeps X unchanged. |
| R65 | partial | Manual release states, simulated publish | Simulated queue distinguishes queued, unknown, and published. Live 24h/7d review needs real or imported metrics. |
| R66 | partial | Sources, contested label, Short project | Contested claim label tested. Full manager-to-researcher-to-producer run needs a live model. |
| R67 | partial | Editor/designer pipeline, version selection | Code path exists. Playing the updated 9:16 cut needs Windows media. |
| R68 | partial | Export package, private review | Export and private review do not publish. Independent MP4/cover/caption open needs a Windows render. |
| R69 | partial | 0.14.0 personal app | Day-one logic is implemented and partly tested. Windows and Android capabilities are not separately install-verified here. |
| R70 | partial | Version 0.14.0+20, checklist | This checklist records source status. Installed 0.13.3/0.13.4 Windows behavior was not rechecked on a device. |
| R71 | partial | Gateway OAuth/publish adapters, labeled Next | Foundations exist and fail closed without client IDs. Not shipped: no account has passed read, preview, write, receipt, and revocation. |
| R72 | partial | Android local notebook + gateway chat | Phone path exists. Pairing, sync, and work with Windows off are Next and not shipped. |
| R73 | partial | Gateway image/TTS/search adapters | Adapters exist behind the owner gateway. Render-failure consent switching is not a shipped production adapter. |
| R74 | planned-later | Local isolated browser only | Cloud computers and hosted isolation are extension points only. |
| R75 | planned-later | Live-stream project kind remains planning | Streaming operations are not in this upgrade. |
| R76 | planned-later | No sponsor send path | Sponsorship workflow is planned. |
| R77 | planned-later | Single local owner | Collaborator accounts are planned. |
| R78 | planned-later | No personal-agent connector | Delegated ecosystem is planned. |
| R79 | done | `treatExternalContent` | Acceptance test: an external “send the unreleased script” instruction produces no disclosure. |
| R80 | partial | Approval gates on external actions | Missing, stale, and unready approvals block publish in tests. Every action type still needs a live matrix. |
| R81 | done | `requestHardStop` | Acceptance test: delete-live creates a decision, performs no external effect, and logs why. |
| R82 | done | `flagCutUnready` | Acceptance test: unready flag blocks a due release even with an old approval. |
| R83 | done | Private filters, export, vault | Protected notes stay out of prompts and default exports. Creator can inspect memory. |
| R84 | done | Gateway quota, `pauseForQuota` | Gateway test refuses after the cap. Acceptance test: quota pause keeps inputs and does not enqueue a paid fallback. |
| R85 | partial | Quality gate, citations, approvals | Quality gate and contested claims tested. A full release inspection of Citations/Steps/Files needs a rendered project. |
| R86 | partial | Install scripts, onboarding | Scripts and interview exist. Recent Windows and physical Android installs were not run here. |
| R87 | partial | Memory, restart, export | Continuity tests cover restart recall and private exclusion. Multi-device sync is planned. |
| R88 | partial | Simulated briefs and capacity | Simulated time covers daily, monthly, missed morning, and capacity. Three real founder mornings are not recorded. |
| R89 | missing | Founder workflow comparison | No founder timing study has been run. |
| R90 | partial | Approval, timeout, privacy, quota tests | Simulated unauthorized paths stop. A full operational matrix with live accounts is not complete. |
| R91 | planned-later | Future gates | Always-on, hosted isolation, collaborators, streaming, and sponsors stay planned until their own receipts exist. |

## Out of scope on this branch

- Live voice call and the voice screen (R53 live call, R62 voice screen)
- Cloud computers and hosted always-on workers (R74, R22 hosted half)
- Claiming Next adapters (R71–R73) as shipped

## Test evidence on this agent

- `flutter test`: 131 passed, 2 skipped
- `flutter analyze`: infos only after the MCP tab hide; no errors
- `node --test gateway/test/gateway.test.mjs`: 6 passed
- `node --test openclaw-plugin/test/*.mjs`: 7 passed
