# Creator Agent feature checklist

**Source of truth:** `_specs/creator-agent-personal-prd.md`, `_specs/creator-agent-interface-spec.md`, `_specs/creator-agent-development-roadmap.md`, `_specs/creator-agent-interface-reference.html`.  
**Also used:** `_specs/creator-agent-gap-review-0.13.5.md` (engineering gaps, not the full product).  
**Baseline:** `main` at `0.13.5+19`. This checklist is the 0.14.0 implementation map.  
**Out of scope now:** live speech-to-speech (VOX-*), hosted cloud computers, always-on cloud execution with the laptop off, phone-only Short render (VID-05), cross-device sync (QUA-03 / M3). Those stay listed as **Later**.

Status labels:

| Label | Meaning |
| --- | --- |
| **Working** | The documented job can succeed on the intended device. |
| **Limited** | A real path exists and the documented job still fails. |
| **Stubbed** | UI or a tool name claims the job; the result is not the documented one. |
| **Missing** | No implementation. |
| **Later** | Docs mark this as a later milestone or it is excluded by the owner. Scaffold only. |
| **0.14.0** | Target of this upgrade. Updated as stages land. |

Current column is 0.13.5. Target column is the 0.14.0 job.

---

## Product promise (PRD pages 03–05, interface spec)

The owner is a founder who posts on X and LinkedIn and makes YouTube history Shorts. Creator Agent is a proactive content manager: one Main Chat, a workspace per project, pre-built specialists, briefs, drafts, research, production, tracking, and later verified publishing. Users never create agents. Chat and Projects keep the Hark style. An opened project keeps the 0.13.5 studio.

| Item | Current | Target | Where |
| --- | --- | --- | --- |
| One continuous manager conversation | Limited | Working | `lib/main.dart`, `lib/agent_controller.dart` |
| Projects list; specialists only after opening a project | Working | Working | `lib/main.dart` `go` / `enter` |
| Android: project list → roster → conversation | Limited | Working | compact layout in `lib/main.dart` |
| Proactive ideas and next moves from goals, memory, performance, trends | Missing | Working | `lib/proactive.dart` (new) |
| Whole-operation planning across projects | Limited | Working | manager prompts, capacity, idea inbox |
| Learn identity, voice, preferences over time | Limited | Working | interview + memory + outcome lessons |
| Zero setup: no MCP recipes, CLIs, or pasted keys | Missing | Working | installer + gateway + Built-in tools |
| Live voice / Call | Later | Later | composer Call stays labeled later |
| Cloud computers | Later | Later | local isolated Chromium stays |

---

## First use and connections

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| ACC-01 | Owner sign-in, recovery, device list, second identity rejected | Missing | Later (local single-owner trial) | Local workspace stays single-user. Settings lists this device. Multi-device identity waits for sync. |
| ACC-02 | Resumable working interview | Limited | Working | `lib/onboarding.dart`. First launch opens it. Skip per field. |
| ACC-03 | Confirm profile; founder vs YouTube goals; publishing and spend off | Working | Working | Confirm step already exists. First launch uses it. |
| ACC-04 | Ask at the point of use; never ask for a secret in chat | Limited | Working | Model sign-in, folder, mic, social OAuth. No API-key field. |
| ACC-05 | Connection health: identity, scopes, last use, reconnect | Limited | Working | Models plus Accounts rows for YouTube / LinkedIn / X / gateway. |

---

## Home, chat, daily tasks

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| HUB-01 | Chat after setup; restore scroll and unsent text | Working | Working | `lib/main.dart` drafts/scroll |
| HUB-02 | Today sidebar; Android urgent summary | Working | Working | `today()` + compact banner. Keep both. |
| HUB-03 | Named project routing; ask when ambiguous | Limited | Working | Status command asks. Free-text edits with two matches must ask before any edit. |
| HUB-04 | Tasks, deadlines, reminders, local time | Working | Working | `Workspace` tasks, `lib/dialogs.dart` |
| HUB-05 | Activity; one escalation per unresolved decision | Limited | Working | `lib/activity_panel.dart`. Collapse repeats. |

---

## Projects and specialists

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| PRJ-01 | Create and find; one ID | Working | Working | `Workspace.create` |
| PRJ-02 | Milestones; Planning until a plan exists | Working | Working | `Workspace.status` |
| PRJ-03 | Role threads; only useful roles; users never create agents | Limited | Working | Daily-content team gains Designer. General projects stay manager-first. |
| PRJ-04 | Inspect progress, files, steps, versions | Working | Working | Studio Preview / Browser / Steps / Files / Plan |
| PRJ-05 | Close/reopen; outstanding releases before close | Limited | Working | Archive checks pending releases once a queue exists. |

Roles stay: Creator manager, Project manager, Researcher, Analyst, Social manager, Producer, Editor, Designer.

---

## Who does what

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| ROL-01 | Plan, challenge weak ideas, respect the owner | Limited | Working | Manager rules + proactive next action |
| ROL-02 | Research and analytics; cannot publish | Limited | Working | Official/gateway search; YouTube Analytics |
| ROL-03 | Distinct X/LinkedIn drafts; approval for release | Limited | Working | Draft quality, attachments, read tools |
| ROL-04 | Scene plan and versioned cuts | Stubbed | Working | Real timeline, captions, quality gate |
| ROL-05 | Covers, alternatives, selected version | Stubbed | Working | A/B covers, gateway image or Pillow draft |

---

## Memory, privacy, correction

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| MEM-01 | Preferences with expiry; “casual tone today” | Limited | Working | Today-only path + Memory UI |
| MEM-02 | Searchable history; restart follow-up uses yesterday’s decision | Limited | Working | Stronger local recall; embeddings only if tests still miss |
| MEM-03 | Private reasons stay out of drafts and notifications | Limited | Working | Interview private topics + confirm before a sensitive detail enters a draft |
| MEM-04 | Inspect, correct, forget; flag drafts that need recheck | Limited | Working | Forget/correct marks affected drafts |
| MEM-05 | Learn from outcomes; one flop is not a ban | Limited | Working | Lessons stay local unless the owner makes them permanent |

---

## Briefs and reviews

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| BRF-01 | Daily brief at chosen time; greeting opens it | Limited | Working | On by default after interview. Greeting reuses today’s brief. |
| BRF-02 | Per-channel evidence; missing ≠ zero | Limited | Working | YouTube Analytics when connected; X/LinkedIn labeled missing or imported |
| BRF-03 | Fair comparisons | Working | Working | Existing window math |
| BRF-04 | 24h and 7d follow-ups | Limited | Working | Imported metrics feed the same windows |
| BRF-05 | Sunday weekly; first run after month-end | Limited | Working | Catch-up if the due day was missed |

---

## Research and proactive ideas

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| RES-01 | Audience questions, complaints, requests | Limited | Working | Manual import stays. YouTube comments after OAuth. Dedupe stays. |
| RES-02 | Comparable creators with citations | Limited | Working | Source cards with fetch time. No private retention claims. |
| RES-03 | Original experiments labeled as hypotheses | Limited | Working | Idea records distinguish audience / example / hypothesis |
| RES-04 | Three active priority projects before a fourth | Limited | Working | Manager rule + quiet backlog |
| RES-05 | Accept, adapt, save, dismiss, explain | Missing | Working | Idea inbox in Main Chat and Today |

The manager must think about content without waiting for `/goal`. Local proactive cards use goals, memory, pending work, and stored performance. When the model and gateway are available, research tools refresh trend notes. Suggestions never publish.

---

## Founder posts

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| TXT-01 | Typed notes, paste, attachments | Limited | Working | Composer Attach. PDF/image text extracted locally when possible. |
| TXT-02 | Distinct X and LinkedIn drafts from real facts | Limited | Working | Model path plus labeled local templates |
| TXT-03 | Repetition by idea, claim, hook | Limited | Working | Angle/claim/hook check, not only source-term overlap |
| TXT-04 | Independent channel edits and versions | Working | Working | `lib/studio.dart` |
| TXT-05 | Optional daily idea prompt (e.g. 17:00) | Missing | Working | Local routine; review mode creates no post |

---

## History Shorts

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| VID-01 | Research / outline / shot list / full cut stop at that point | Stubbed | Working | `runProjectGoal` reads `deliverableMode` |
| VID-02 | Checked sources and timed scenes | Limited | Working | Asset binding, license, owner check stays |
| VID-03 | 45s 1080×1920 with narration, timed captions, cover | Stubbed | Working | FFmpeg timeline, whisper.cpp, Kokoro, Commons media |
| VID-04 | Scene revision; prior cut kept | Limited | Working | New version id; prior MP4 retained |
| VID-05 | Phone-only completion with Windows off | Later | Later | Android can play a Windows-produced Short. Phone render stays later. |

---

## Accounts, publishing, approvals

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| PUB-01 | Account registry; read ≠ publish | Missing | Working | Connect YouTube / LinkedIn / X. Decline leaves private drafting. |
| PUB-02 | Authorized data, export, or owner figures; screenshot confirm | Limited | Working | YouTube import first. CSV/manual remain. Screenshot import with confirm and dedupe. |
| PUB-03 | Independent X and LinkedIn results; manual fallback | Missing | Working | Official APIs behind approval. Handoff labeled unverified. |
| PUB-04 | YouTube upload private by default; receipt | Missing | Working | `privacyStatus=private` explicit. Thumbnail set. |
| PUB-05 | Audience replies stay draft-only | Limited | Working | Surface comments; draft a reply; never auto-like |
| REL-01 | Approval binds action, destination, account, version, visibility, time | Limited | Working | Extend approval record before dispatch |
| REL-02 | Standing publish rules | Later | Later | Scaffold store + pause; off until one-off posts work |
| REL-03 | Readiness and approval stay separate | Limited | Working | Quality gate before the approval card |
| REL-04 | Receipt; timeout reconciles; no double post | Missing | Working | Durable queue + simulated destinations in tests |
| REL-05 | Incident: stop, show result, no silent delete | Missing | Working | Incident record and owner choices |

---

## Models, jobs, browsers

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| MOD-01 | Connections screen; no secret in chat | Limited | Working | One-click subscription sign-in or gateway model with a visible cap |
| MOD-02 | Primary model; optional reviewer | Limited | Working | Existing picker; usage row |
| MOD-03 | Provider boundaries | Working | Working | Isolated OpenClaw profile; keys stripped |
| MOD-04 | Failure keeps work; no silent paid fallback | Working | Working | Keep `refreshStatus` refusal |
| MOD-05 | Research, text, voice, render replaceable | Limited | Working | Local engines + gateway fallbacks labeled |
| JOB-01 | Schedule with time zone, pause | Limited | Working | Existing local scheduler + idea prompt |
| JOB-02 | Queue states and checkpoints | Limited | Working | Goals, delegations, publication queue |
| JOB-03 | Cloud brief with both apps closed | Later | Later | Honest copy: briefs run while the Windows app or tray is alive |
| JOB-04 | Notifications; quiet hours; no private lock-screen text | Limited | Working | Windows toast for the 9 AM brief. Android notification scaffold. |
| JOB-05 | Pause, cancel, retry | Working | Working | Existing pause + publication pause |
| BOX-01 | Separate specialist workspaces and browser profiles | Working | Working | Keep per-project, per-role Chromium |
| BOX-02 | Inspect local browser; take control; hand back | Limited | Working | Existing Windows browser panel. No cloud computer. |
| BOX-03 | Tool and file limits; untrusted page text | Working | Working | Allowlists + `untrusted: true` |
| BOX-04 | Folder grant for a chosen project folder | Limited | Working | Attachments cover day one. Optional folder grant. |
| BOX-05 | Stop session; keep approved outputs | Working | Working | Browser stop + gateway stop |

---

## Live voice (excluded)

| ID | Current | Target |
| --- | --- | --- |
| VOX-01 … VOX-05 | Missing | Later. Composer keeps Windows dictation. Call stays labeled later. |

---

## Permissions, privacy, cost, quality

| ID | Requirement | Current | Target | Implementation |
| --- | --- | --- | --- | --- |
| SEC-01 | Default deny publish, spend, device access | Limited | Working | Approvals settings: read, draft, edit a copy, publish, contact, delete |
| SEC-02 | Secrets out of chat, logs, exports | Working | Working | Keep vault + redaction |
| SEC-03 | No surprise charges; visible remaining budget | Limited | Working | Gateway quotas; local engines labeled free |
| SEC-04 | Export without secrets; real erase | Limited | Working | File export; erase project / erase all with warning |
| SEC-05 | Searchable owner action history | Working | Working | Audit log |
| QUA-01 | Readable at 360 and 1280, 125% text | Working | Working | Keep 0.13.5 layouts |
| QUA-02 | Cached launch; submit ack | Limited | Working | Keep local workspace first paint |
| QUA-03 | Cross-device continuity | Later | Later | Label phone work “on this device” |
| QUA-04 | Quality gate: captions, aspect, audio, novelty | Limited | Working | Shorts gate + draft repetition |
| QUA-05 | Double delivery, timeout, stale approval | Limited | Working | Publication tests with simulated destinations |

---

## Interface spec screens

| Screen / flow | Current | Target |
| --- | --- | --- |
| Hark Chat + Projects overview | Working | Keep |
| 0.13.5 project studio | Working | Keep; add UI only for new capabilities |
| Composer Attach | Missing | Working |
| Composer Call | Later | Later, labeled |
| Built-in tools (not MCP recipes) | Missing | Working |
| Settings: General, Computer, Accounts, Built-in tools, Models & usage, Approvals, Memory & routines, Updates | Limited | Working map in Settings |
| Android urgent summary | Working | Keep |
| Search projects | Working | Keep |
| Roster footer: Built-in tools, Main chat, Settings | Limited | Rename Tools & MCP → Built-in tools |

---

## Roadmap tasks

| Task | Current | Target |
| --- | --- | --- |
| 01–02 Shell, attention | Working | Keep |
| 03 Owner lock | Later | Scaffold device row |
| 04 Interview | Limited | First launch |
| 05–08 Model, memory, drafts | Limited | 0.14.0 stages 2–3 |
| 09 Sync / export / erase | Limited | Export + erase now; sync later |
| 10 Channel evidence | Limited | YouTube Analytics |
| 11 Remote jobs | Later | Local scheduler stays honest |
| 12 Isolated browsers | Working | Keep local isolation |
| 13 Briefs, research, ideas | Limited | 0.14.0 stages 4 + proactive |
| 14–15 Shorts production | Stubbed | 0.14.0 stage 5 |
| 16 Voice revision with Windows off | Later | Excluded with live voice |
| 17–18 Approvals and publishing | Missing | 0.14.0 stage 6 |

---

## Gap-review engineering items (still required)

Runtime R1–R10, Android A1–A7, tools S1–S14, video V1–V11, design D1–D5, captions Cpn1–Cpn4, publishing P1–P9, analytics N1–N7, briefs B1–B8, memory M1–M6, approvals Ap1–Ap5, attachments At1–At3, tests T1–T8, keys K1–K10, other O1–O8. See `_specs/creator-agent-gap-review-0.13.5.md`. 0.14.0 implements every P0/P1 item that is not marked Later above.

---

## Stage plan (updated for the full docs)

1. **Docs and research** — this checklist, `docs/ARCHITECTURE-INSPIRATION.md`, specs in `_specs/`.
2. **Windows runtime and installer** — bundle Node, OpenClaw, Python, FFmpeg, Chromium, whisper.cpp, TTS assets via a fetch script. Fix `release-windows.ps1`. First-launch health.
3. **Direct chat, memory, proactive manager** — direct send default, greeting→brief, first-run interview, hide MCP, idea inbox, capacity, today-only memory, stronger recall.
4. **Founder drafts and attachments** — Attach, distinct drafts, repetition, social/designer file tools.
5. **Briefs, reviews, analytics** — 9 AM on, catch-up, YouTube Analytics, missing-data language.
6. **History Short pipeline** — deliverable mode, real edit, captions, stock media, covers, quality gate.
7. **Official publishing** — OAuth, approval-bound queue, receipts, simulated-destination tests.
8. **Android** — INTERNET, Keystore, pair with desktop engine or owner gateway, roster flow, play Windows cuts.
9. **Remaining docs items** — settings map, export/erase, notifications, comment import, standing-rule scaffold, version 0.14.0, README, tests.

Later, listed and scaffolded only: live voice, cloud computers, always-on cloud briefs, phone-only render, cross-device sync, owner multi-device identity, standing publish rules beyond a paused store.
