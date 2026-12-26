# Creator Agent — full product specification

**Developer handoff.** Use this specification as the product contract for the existing Flutter Windows and Android app in `creator-agent/`. Follow the current assignment and use the full roadmap to understand why the requirements exist. **Now** means the personal product and upgrade target. **Next** and **Later** are planned capabilities. These labels describe scope. Source presence, an installed build, and a feature verified in real use are separate evidence.

> The engine described here as OpenClaw has been replaced by one built into the app. See [the README](../README.md).

**Current product decision.** OpenClaw powers one Main Chat, one workspace per project and a fixed roster of five project specialists. All user-facing tools and connections are pre-wired. Earlier proposals for creator-managed agents, MCP, CLIs or API keys are superseded. The creator may choose supported providers or models, sign into eligible accounts, and grant access. They never have to configure the integration.

Each checkbox has an acceptance condition. “Works” means the condition succeeds through the normal user entry point, with observable evidence. Use the product requirements, the screen specification and current code for implementation detail. If an older document differs, this specification takes precedence. [Earlier PRD](creator-agent-personal-prd.md) · [Screen specification](creator-agent-interface-spec.md) · [Visual references](creator-agent-interface-reference.html) · [Development roadmap](creator-agent-development-roadmap.md) · [Workflow audit](../creator-agent/CREATOR-WORKFLOW-AUDIT.md)

## 1. Identity and purpose

- [ ] **R1. Professional creator manager.** Build Creator Agent as a downloadable Flutter app for Windows and Android, powered by OpenClaw. The creator works with one professional manager that understands the content operation, can organize work into projects, and follows the work from idea through production and review.

  **Acceptance.** Open a project from Main Chat, resume it after restart, and trace a recommendation back to the work that produced it.

- [ ] **R2. Audience.** Begin with one founder who posts on X and LinkedIn to build visibility and experiments with historical YouTube Shorts. Extend later to solo full-time creators, livestreamers, human managers, producers and editors. Preserve private personal testing before validation with teams or commercialization.

  **Acceptance.** The day-one stories in section 7 work for one owner without hiring collaborators.

- [ ] **R3. Product feeling.** Make the app feel like returning to a professional manager who already knows the brief, the audience, recent results and what needs a decision. Be direct, friendly and candid. Give useful answers in ordinary language, including when the creator challenges a suggestion.

  **Acceptance.** “Hey, what’s up?” can surface a relevant check-in. A specific question gets a specific answer. A greeting or unrelated question never gets routed into a canned brief.

- [ ] **R4. Product differentiation.** Combine durable creator context, project records, specialist execution, media outputs, approvals, proactive routines and outcome reviews in one workflow. The business goal is to reduce switching, repeated instructions and manual coordination while making creator output more consistent. A general assistant may reach these workflows via a future scoped connector.

  **Acceptance.** Show a story moving from conversation into separate drafts, approval history and a follow-up review in the same workspace.

- [ ] **R5. Setup promise.** Pre-wire the approved agent roles, tools, dependencies and provider adapters. The creator never creates an agent, configures MCP, enters API keys, installs CLIs by hand or edits runtime config. Connections can require supported sign-in and consent. Internal deployment and migrations should manage dependencies. For unsupported or ineligible connections, offer another supported route with a clear explanation.

  **Acceptance.** Start with a clean profile. Complete a local workflow and see provider connection prompts without encountering a plugin install, CLI command, raw key field or model setup wizard.

- [ ] **R6. One manager and bounded projects.** Present Main Chat as the front door. It may create or find projects, coordinate its project managers and report outcomes. Every project has a manager and four pre-built specialists. Direct thread messages and Main Chat delegation must use the same scoped project records. Pass briefs, approved assets and decisions through durable handoffs.

  **Acceptance.** A reply received in a specialist conversation appears as a linked result in the initiating manager conversation and resolves to the same project.

## 2. The creator’s profile and memory

- [ ] **R7. Working interview.** Ask who the creator is professionally, what they make, on which channels and accounts, who they want to reach, what a normal week looks like, and what they want to achieve next. Ask about support needs, examples, cadence, production capacity and private topics. Let them skip, resume, review and confirm.

  **Acceptance.** A founder can set up X, LinkedIn and experimental YouTube without adding sponsors or streaming. Later changes do not restart setup.

- [ ] **R8. Profile fields.** Record name, time zone, languages, niche by channel, audience segments, goals, content pillars, publishing habits, formats, preferred tone, writing samples, editing style, visual preferences, recording availability and desired help level. Keep founder posts and history production preferences distinct. Track whether inputs are creator-confirmed, imported or inferred.

  **Acceptance.** A change to LinkedIn tone leaves X voice and history narration unchanged unless the owner applies it to all channels.

- [ ] **R9. Capacity and professional context.** Use the work impact of personal facts the creator shares. A late-night streamer may want a late brief. A new morning routine may shorten streams. A family trip may change deadlines and available footage. Keep a working availability record separate from the underlying personal story.

  **Acceptance.** A month-long vacation changes the planning window without becoming a public draft or a suggestion to reveal where the family is staying.

- [ ] **R10. Memory records.** Separate the current profile and decisions from historical work. Store preferences, accepted decisions, superseded decisions, experiments, evidence, post metrics, edits and project outcomes with dates, scope and provenance. Use current decisions by default. Preserve past facts for a relevant recall request.

  **Acceptance.** After replacing night streams with morning streams, a planning answer uses the morning preference and a historical question retrieves the earlier schedule.

- [ ] **R11. Learning and consent.** Learn from onboarding, direct instructions, explicit saved notes, approved drafts, corrected language, actual audience feedback and recorded performance. Ask before treating an ambiguous observation or one-off request as a standing preference. Let the creator switch automatic learning and conversation recall independently.

  **Acceptance.** A one-off request for a more formal sponsor email does not change the default X voice.

- [ ] **R12. Recall controls.** Provide a memory screen with search, scope filters, source details, dates, edit, supersede, mark private, exclude and forget. Provide a visible “What I remember” view near chat showing selected context, and support direct natural-language save/query/correction plus existing recall commands where appropriate. Rerun selection after a correction.

  **Acceptance.** The creator can inspect why an old cricket stream surfaced, correct the record, and see the updated planning answer after restart.

- [ ] **R13. Private notes and provider history.** Make local-only notes, excluded chats and protected topics enforceable. Indicate which context is about to leave the device or be shared with teammates. Explain provider-side history and third-party deletion limits. Keep automated fact extraction from turning sensitive chat into shareable memory.

  **Acceptance.** A protected note is absent from model context attachments, delegated prompts, public drafts and shared exports unless explicitly in authorized scope.

- [ ] **R14. Performance memory.** Save what was tried, intended audience, format, observed results, editorial version, cost where recorded, caveats and next experiment. Use actual metrics and direct audience feedback. Attribute a possible cause as a hypothesis.

  **Acceptance.** Comparing two cricket streams shows reported costs and outcomes with dates and highlights changes for the next experiment.

## 3. Proactive behavior

- [ ] **R15. Daily start.** Default the founder’s brief to 9 AM local time. Pick up yesterday’s content, current priorities, due reviews, deadlines, failures and overdue approvals. Deliver once for that local day when enabled. The local app catches up after same-day reopening. A hosted worker is needed to guarantee delivery with the laptop off.

  **Acceptance.** Simulate time zone changes, a missed morning, and a restart. Verify one brief and a visible last-run time.

- [ ] **R16. Periodic reviews.** Add a Sunday digest and a previous-month review on the first day of the next month, using the creator’s local calendar. Include the completed period, channel breakdown, strongest evidence, unresolved questions and decisions for the next period. Allow on-demand or configured schedules.

  **Acceptance.** A month boundary report uses the prior month’s data exactly once and labels dates and gaps.

- [ ] **R17. Audience signals.** Periodically review accessible comments, questions, recurring requests, performance and creator-entered feedback. Cluster related signals and label individual anecdotes. Offer an evidence-backed experiment when a recurring request or meaningful performance pattern appears.

  **Acceptance.** Repeated requests for a tutorial become a proposed format with examples and source links.

- [ ] **R18. Peer, trend and original ideas.** Track selected peers, comparable formats, relevant news and trends on an authorized schedule. Prioritize audience and own data, then outside research, then original experiments. Explain audience fit, timing, differentiation, confidence and expected production effort. A football stream idea may be prompted by renewed football interest and a gap in the creator’s past programming.

  **Acceptance.** An alert includes checked evidence, a short action and why the opportunity is timely. A speculative idea is labeled as an experiment.

- [ ] **R19. Capacity-aware next action.** Check the calendar, workload and project blockers before suggesting new work. If three active productions already fill available time, surface a step that improves one of them. Suggest a low-cost pilot when a repeat project previously underperformed.

  **Acceptance.** With filming due tomorrow, propose clearing the script approval before starting a fourth project.

- [ ] **R20. Alerts, nudges and reminders.** Use configurable deadlines, lead times, quiet hours and urgency. Send actionable notices for creator inputs, stalled work, expiring opportunities, account failures and review deadlines. Deduplicate the same event, bundle routine updates and retain an activity trail. Notify immediately for urgent actionable issues under current settings. Deep-link to the exact item.

  **Acceptance.** An editor flags bad audio. The creator receives one actionable message with the cut and next action, while routine updates remain in the digest.

- [ ] **R21. Post follow-up.** Schedule review checkpoints around 24 hours and seven days after publication. Track by verified post identity. Ask for missing data or show the import path. If there is a possible packaging issue, propose a thumbnail or title experiment and wait for the permitted action path.

  **Acceptance.** A 24-hour review reports a low click-through rate only when the data exists and treats it as a lead for investigation.

- [ ] **R22. Background and overnight work.** Run opted-in research, drafting, review, opportunity scouting and planning tasks under explicit scopes, model choices and budget. Overnight work may review recent content and discover creator-business or sponsor opportunities. Task status must reflect the availability of the required runtime. Show next run, last run, failure, cancellation, pause and the result in chat or Activity.

  **Acceptance.** Disable the runtime and schedule a check. It waits or misses with a visible status. When a future hosted runner is enabled, prove it executes with Windows off.

- [ ] **R23. Daily founder prompt.** Offer an optional personal posting check-in at the selected time. If no story is supplied, research and prepare distinct private drafts within the routine’s scope. Public posting requires its own authorization. Give the creator a simple way to skip or pause.

  **Acceptance.** With no reply at the chosen time, a private evidence-backed draft arrives once and remains editable.

## 4. Every specialist agent

- [ ] **R24. Project manager.** Own the brief, deliverables, milestones, assignments, status and escalation. Use project records, scoped memory, tasks, calendar, approvals, and structured delegation. Resolve competing requests through the authorized human. Produce the plan, progress updates, decision records and a release-ready checklist. Hand each specialist the expected output, scope, inputs and due date. About text — “I run this project’s plan, coordinate specialists, and bring decisions and blockers to you.”

  **Acceptance.** From Main Chat, delegate a Short. The project manager assigns research and links the evidence back to the plan.

- [ ] **R25. Researcher.** Investigate audience requests, comparable content, themes and facts. Use approved public search and browser tools, audience and metric inputs, project attachments, PDF text and source records. Return a brief with citations, dates, confidence, disagreements, gaps, differentiation and a recommendation. Hand validated facts and asset provenance to Producer and Designer. About text — “I find credible evidence, audience signals, and angles we can make our own.”

  **Acceptance.** A Roman roads brief links supporting sources and flags an unsupported claim before production.

- [ ] **R26. Producer.** Turn a goal and research brief into an execution plan. Use briefs, source cards, script and scene planning, voiceover planning, shot lists, asset inventory and milestone tools. Produce beat sheet, optional script, scene timing, recording instructions, deliverables and acceptance criteria. Ask only for needed choices or footage. Hand approved plan and assets to Editor and Designer. About text — “I turn your idea into a production plan and tell you exactly what I need from you.”

  **Acceptance.** With a step-by-step preference, receive three concrete recording requests with framing, timing and purpose.

- [ ] **R27. Editor.** Build and revise private cuts. Use authorized project files, transcriptions and captions, supported local or managed renderers, trimming, reframing, audio correction and quality checks. Deliver playable versions, caption files, notes and a readiness flag. Send questions and blockers to the manager and preserve prior versions. Support human editors working from the same scoped brief and files. About text — “I assemble and revise cuts, check pacing and captions, and flag anything that needs your review.”

  **Acceptance.** Revise one shot, keep the first playable version and track the requested change. Flag a cut with missing audio.

- [ ] **R28. Designer.** Develop thumbnails, covers and visual assets from the brief, platform format, brand profile and evidence. Use supported image, layout and preview tools with authorized assets. Produce editable variants or versioned exports with rationale, size and usage rights. Hand approved assets to Editor or the project manager for inclusion in the release package. About text — “I design covers and visuals that fit your brand, your audience, and the platform.”

  **Acceptance.** Preview the cover on a phone, export the correct dimensions and identify the selected version in the release package.

- [ ] **R29. Cross-cutting work.** Route social drafting, scheduling support, analytics, calendar, sponsorships, stream operations and finance to pre-wired workflows through the manager. The five project roles are the fixed user-facing roster for this upgrade. Some existing builds expose additional tool roles. Preserve their useful capabilities behind the product without exposing agent creation. Any future dedicated operating views should still be pre-built.

  **Acceptance.** A creator requests a platform post and an analytics review without creating or configuring another agent.

- [ ] **R30. Handoff contract.** Include project and request identity, initiating thread, assigned role, approved scope, referenced sources and artifact versions, due date, status, result, blockers and any pending decision. Support parallel tasks when safe and valuable. Track cancellations, dependencies and reruns. Apply role and project boundaries to execution and inspection.

  **Acceptance.** Changing a project brief during a run surfaces stale inputs and prompts the manager to reconcile affected outputs.

## 5. Every feature and workflow

- [ ] **R31. Projects and goals.** Create in Chat or Projects with a clear objective and optional deadline. Deduplicate explicit create requests. Use milestones, tasks, dependencies, owners and real progress. Start new projects at Planning. Archive completed work from the active view and preserve scoped history. Offer restore and an explicit separate deletion flow.

  **Acceptance.** The same project opens from search, Main Chat, calendar, sidebar and Activity. Closing it removes it from active lists.

- [ ] **R32. Ideation.** Accept a dictated thought, audience request, external trend, brainstorm or manager proposal. Capture intent, why now, platform and audience. Compare with recent content, group alternatives, and suggest differentiated angles. Convert an accepted idea into a project or private draft.

  **Acceptance.** Reject a repetitive launch angle and create a materially different follow-up with a documented audience and hook.

- [ ] **R33. Research.** Gather accessible audience feedback, relevant past performance, comparable public posts and primary sources. Cite provenance, dates, assumptions and the boundary between fact and inference. Save references with project permissions. Let the creator inspect and confirm the sources used for production.

  **Acceptance.** Open the source behind a claim, replace it and update dependent script text or mark it for review.

- [ ] **R34. Scripting and instructions.** Support research-only, outline, scene guide, full script, and delegated production preferences. Capture hook, beats, length, visual and audio needs, fact checks and call to action. Provide recording requests specifying clip length, angle, lines or action and destination.

  **Acceptance.** A creator who wants guidance sees a recording checklist. A creator who wants a script gets a versioned script and can edit only the intro.

- [ ] **R35. Video and Shorts.** Create long-form and vertical deliverables. Plan aspect, duration, scene timing, footage, narration, licensed assets, transitions and captions. Accept creator clips on supported devices, show upload state, render an actual private preview, collect feedback and keep editable sources and selected versions. Support short-form cutdowns, reframing and repurposing where format fits.

  **Acceptance.** A 45-second history Short has a playable cut, corresponding source package, caption file, cover and production notes. A 15-minute video can be planned without forcing all creators to record themselves.

- [ ] **R36. Voiceover and sound.** Offer approved narration capability, creator recordings and clear consent for any synthetic voice use. Preview timing, volume and pronunciation. Respect rights for any music or audio added to outputs and retain provenance. Preserve scripts when a renderer or voice provider is unavailable.

  **Acceptance.** A narrator mispronounces a place name. Correct the pronunciation and re-render the affected audio with current captions and timestamps.

- [ ] **R37. Captions.** Generate or import timecoded captions, allow edits and export SRT or platform-ready text. Show fit in the safe area and synchronize captions after edits. Offer burned-in and separate deliverables as appropriate.

  **Acceptance.** A scene trim produces matching times in both preview and exported SRT.

- [ ] **R38. Images and covers.** Build platform-specific imagery and variants from original or authorized assets. Preserve the source brief, ratios, crop, legibility and provenance. Review covers at realistic display sizes. Link selection to the exact production version.

  **Acceptance.** Review two YouTube cover options on Android and export the selected image with intended dimensions.

- [ ] **R39. X posts.** Turn the creator’s story into a compact standalone post or intentional thread. Confirm claims, preserve the creator’s voice and exclude private details. Preview links and attachments, save variants and edit independently.

  **Acceptance.** Draft a concise founder post from a voice note. Editing LinkedIn leaves the X text and X approval unchanged.

- [ ] **R40. LinkedIn posts.** Shape the same story for a professional audience with concrete project detail, takeaways and formatting appropriate to the platform. Keep its own version, account, attachments, preview and approval.

  **Acceptance.** A founder’s product update has a different opening and narrative emphasis on LinkedIn and X.

- [ ] **R41. YouTube posts and releases.** Prepare title, description, thumbnail, captions, asset version, format, audience settings, visibility and release time with the correct channel. Include manual package export. For authorized direct publishing, show the returned video ID, processing state, visibility and link.

  **Acceptance.** The app distinguishes an uploaded private video from a public release. Investigate upload, visibility and measurement with evidence before blaming an API for low views.

- [ ] **R42. Other platforms and audience responses.** Treat Instagram and additional social platforms as individually supported destinations. Support format-specific private packages before adding direct integrations. Create scoped drafts for comment replies, moderating actions or acknowledgments of issues. Only send or like when authorized.

  **Acceptance.** An audio complaint opens an issue and suggested response. The app never implies a fix is underway without a recorded action.

- [ ] **R43. Scheduling.** Save account, time zone, exact asset revision, destination, recurrence, permission and readiness. Distinguish scheduled locally, handed to platform, awaiting approval, running and verified. Make edits version-aware and handle DST, expired connections, busy runs and failed workers.

  **Acceptance.** A schedule survives restart. Changing the title invalidates approval when required. Duplicate submission cannot create duplicate public posts.

- [ ] **R44. Publishing and incidents.** Verify selected account, destination, version, visibility, readiness and authorization at execution. Provide a final review and receipt. Retry only when safe and reconcile unknown outcomes first. Alert the owner for wrong-account or wrong-version incidents. Pause duplicate or downstream work and show authorized remedial options.

  **Acceptance.** When the platform response times out, check the destination before retry. Do not claim a receipt until confirmed.

- [ ] **R45. Analytics.** Import or enter authorized account data, including post ID, publish time, format, views, impressions, engagement, watch time, retention and other actually available measures. Tag source, freshness, ownership, metric definitions and unknowns. Match comparable posts at the same age and distinguish daily totals from lifetime figures. Use at least three comparable prior observations for the personal baseline or state that evidence is insufficient.

  **Acceptance.** Exclude a seven-day result from a 24-hour comparison and distinguish missing impressions from zero. Avoid asserting causality from a single observation.

- [ ] **R46. Briefs and reviews.** Use the cadence in section 3 and deep-link to source records, data gaps, deadlines and project decisions. Offer daily, weekly and monthly on-demand briefs. If no content posted, cover what is still moving, pending or worth reviewing. Store reviewed findings separately from speculative suggestions.

  **Acceptance.** Ask what worked yesterday and get a brief with all three channel statuses and only measured claims.

- [ ] **R47. Calendar, tasks and activity.** Provide calendar, deadlines, recurring tasks, reminders, project progress and show urgent action in Today. Support filtering by project, account or status, date and time zone editing, and platform events when connected. Track content expenses and production subscriptions as optional creator-work records. Show what is running, blocked, complete or waiting for review.

  **Acceptance.** Rescheduling a blocked recording updates its reminders and plan. A background task links to the right run and draft.

- [ ] **R48. Approvals.** Provide an actionable inbox and inline review cards. Show actor, scope, account, cost where applicable, exact asset or text, time and downstream impact. Allow approve, deny, request changes, expire, revoke or pause standing permissions. Separate internal content readiness from permission for an external action.

  **Acceptance.** Approving a private cut leaves publishing blocked. Denying an external action cancels the proposed operation and preserves the draft.

- [ ] **R49. Attachments and file storage.** Attach permitted images, clips, audio, docs, PDFs, captions, text or links to the correct chat and project. Preview, retry, remove, rename, reveal or download where applicable. Show upload readiness, permission and usage rights. Avoid moving or deleting the original by default. Share between roles only within the authorized project or explicit grant.

  **Acceptance.** Attach three branded clips. Only their scoped project can browse them, and the owner sees which selected versions entered the cut.

- [ ] **R50. Exports and ownership.** Export projects, conversations, profile, memory, drafts, task history, analytics and audit records in usable formats plus media and a manifest of major versions. Allow selective export, workspace backup and verified deletion within the product’s control. Explain local/provider scope and previously published copies.

  **Acceptance.** A downloaded project can be opened outside the app, and an export does not contain provider credentials or excluded private data.

- [ ] **R51. Accounts, models and provider execution.** Surface connection health, account, granted capabilities, eligibility, last success and revocation. Preserve approved ChatGPT/Codex and Antigravity account routes when supported. Offer a simple model picker, optional reviewer, explicit choice per project or scheduled task, and clear failure/fallback behavior. Provider keys, if required behind the scenes, are managed by the deployment. Assess approved video, editing, voiceover and thumbnail integrations behind the Producer/Editor workflow.

  **Acceptance.** A provider failure leaves the draft intact and shows an eligible alternative. No silent route switch, surprise purchase, manual CLI or key entry.

- [ ] **R52. Isolated browser and computer.** Use a role- and project-scoped environment where work needs a browser or computer. The creator’s regular browser profile stays separate. Open previews on demand, show current step and live versus stale frame, support pause, take control, sign-in, handback, cleanup and output preservation. Optional local helper access should be scoped and revocable, with sensitive file changes separately controlled. Hosted execution is a later requirement.

  **Acceptance.** Researcher project A cannot read Editor project B's browser state. Opening Projects or a preview while idle starts no paid worker. A user takeover pauses agent input.

- [ ] **R53. Speech and capture.** Support quick capture from Android and Windows. The live voice target is a speech-to-speech conversation with interruption, hold, mute, end, recoverable transcript and optional handoff to text. Show scope and confirm high-impact actions explicitly. Provide indicators for microphone state and interruption recovery. Camera/screen sharing is deferred.

  **Acceptance.** Interrupt a response, correct a plan mid-call, return to text and find the saved decision in the right project.

## 6. Every screen and its main controls

- [ ] **R54. Onboarding and connections.** Windows and Android show a skippable interview, reviewable profile, local workspace entry and contextual sign-in. Use built-in account and model cards with sign in, reconnect, disconnect, scope and status. Support official device-code or browser handoff where offered, fresh sessions, cancel and expiry handling.

  **Acceptance.** First launch reaches chat without a technical setup path. Returning from sign-in lands back at the initiating task.

- [ ] **R55. Main Chat and Today.** Use a Hark-inspired ambient sky, centered Chat/Projects/Activity navigation, search, account/avatar, status and a rounded composer with attachment, send and voice controls. Windows has a Today sidebar with tasks, urgent approvals, next steps, calendar links and project progress. Android shows a compact Today summary that opens these controls without blocking the conversation. Provide copy, retry, cancel, actionable cards and recall inspection.

  **Acceptance.** Chat stays the main entry after restart and “open the football project” deep-links to the correct project.

- [ ] **R56. Projects list and overview.** Keep the same visual shell as Chat. Include New project, active/archive switch, search, list, status, and an overview with objective and Open project on Windows. Android opens a selected row into the project. Selecting Projects alone starts no machines and displays no specialist threads.

  **Acceptance.** Switch Chat → Projects → open a project → back on both devices. No hidden creation or launch occurs.

- [ ] **R57. Project studio and roster.** Enter a visually distinct, light workspace inspired by Grok Bot with original icons, role identity, search and last update. Windows uses roster, conversation and collapsible work details. Android shows pinned role shortcuts and full roster, then a single conversation. Project manager is the default role when opened directly into a conversation. Include project settings, role About, attachment and direct messaging controls.

  **Acceptance.** Switch specialists mid-run and verify recipient, draft and previews stay with the correct thread.

- [ ] **R58. Project work details and viewer.** Provide a monitor entry, Preview, Steps, Files and Plan, plus contextual production views for sources, scenes, cut and review. Show current run or idle state, latest artifact, milestone actions, file operations and audit details. Support full viewer, zoom/pan, viewing versus taking control, handback and exit. On Android open as a focused page with landscape where helpful.

  **Acceptance.** Viewer disconnect marks the frame stale and disables remote input. Leaving a view-only screen keeps the running task intact.

- [ ] **R59. Activity, approvals and notifications.** Build live and recent run lists, pending decision cards, filters by project/role/status, timestamps, details, pause, cancel and safe retry. Give Android notifications deep links and system settings controls. Supply visible queued, running, waiting, completed, cancelled and failed states.

  **Acceptance.** Tap a notification and open the exact approval. A completed run has a result or explicit reason for an empty result.

- [ ] **R60. Editorial and operations surfaces.** Provide channel review and post detail with filters, tracked posts, manual input/import, review windows, metrics and evidence. Provide private drafts with edit, compare, export and review. Provide calendar, task list and project milestones with owner, date, priority and status. Surface these through Today, Chat links or project work details.

  **Acceptance.** From a due reminder, open the tracked post and complete its 24-hour check without recreating the record.

- [ ] **R61. Memory, routines and settings.** Provide profile, privacy, devices, export/delete, appearance, time zone, notification and accessibility settings. Add Memory & routines with search, lock/private, review, corrections, run history and pause. Built-in tools exposes what is available and its role scope without setup tasks. Models & usage shows connected accounts, selections, diagnostics, status, and limits. Include version and updates.

  **Acceptance.** Revoke an account, confirm queued work pauses, and find an audit or status entry without revealing its token.

- [ ] **R62. Voice screen and accessibility.** Use an audio-first live call view with microphone state, mute, interrupt, end and return to text. Keep settings and controls usable with keyboard, larger text and touch. Use readable contrast across time-of-day backgrounds, clear focus indicators, responsive panes and accessible labels.

  **Acceptance.** Complete navigation and approve a sample item with keyboard alone on Windows and with touch and large text on Android.

## 7. Day-one use cases

- [ ] **R63. Founder workflow — capture.** In Today or Main Chat, attach or dictate what happened. Example “I found a snag while shipping the Android build. I want to talk about the lesson without sharing the customer details.” Confirm the desired audience, timing and privacy when unclear. Save the source story privately and use only approved details.

  **Acceptance.** Begin on Android using a short dictated note or attachment. The resulting capture is retrievable in the authorized workspace.

- [ ] **R64. Founder workflow — create and revise.** Review recent posts, approved voice samples and related projects. Draft X and LinkedIn versions with separate hooks, length, context and call to action. Show both side by side or in two cards. Revise one at a time. On a repeated promotion, propose distinct angles such as build lesson versus audience result.

  **Acceptance.** Change only LinkedIn’s opening, reopen both drafts, and verify independent versions and actual story fidelity.

- [ ] **R65. Founder workflow — release and learn.** Select account, attachments and time. Review the exact public payload. For a destination without verified direct support, export or copy a ready-to-post package. Track the published ID or link after manual or authorized release. Review the outcome after 24 hours and seven days. Feed actual learnings back into the content plan.

  **Acceptance.** Exercise manual release with simulated data or an approved test account. The app distinguishes drafted, scheduled and published and measures each channel separately.

- [ ] **R66. History Short — plan.** Ask Main Chat for a 45-second Short on how Roman roads were built. Create or find the project. Manager delegates sourcing, Researcher returns cited claims and a promising angle, and Producer turns that into beats, scenes and a plan with evidence. Choose creator footage, narration or authorized asset sourcing.

  **Acceptance.** Choose one supported and one contested source. The contested claim is labeled or removed before narration.

- [ ] **R67. History Short — make and refine.** Review requested footage or narration in a recording checklist. Upload the required clips or approve the alternative. Editor returns a private vertical cut and caption files. Designer supplies the cover. Make a precise revision such as “Use the stone close-up in the first two seconds.” Keep earlier versions and identify the selected package.

  **Acceptance.** Play the updated 9:16 cut, inspect captions and cover, and verify that only the intended version is selected.

- [ ] **R68. History Short — package and review.** Approve the private package, export MP4, cover, captions, title and description or authorize release to a supported YouTube channel. Record publication evidence, receive a two-checkpoint performance review and save one future production experiment.

  **Acceptance.** Export files that open independently, find the selected source list, and confirm the private review itself never changes YouTube.

## 8. Future features and ideas

- [ ] **R69. Now — standalone personal app.** Ship the pre-wired Windows and Android experience, scoped chat and projects, usable profile and recall, private X and LinkedIn drafting, manual or imported analytics, local briefs, project plan and approvals, private history Short production and export. Deliver useful manual paths where a real platform integration remains pending. Continue using the existing engine and data model when suitable.

  **Acceptance.** Meet both day-one stories through verified entry points and confirm the Windows and Android capabilities separately.

- [ ] **R70. Now — developer baseline.** The inspected source is 0.13.4+18, a 0.13.4 Windows installer exists, and the last inspected running Windows version was 0.13.3. Existing building blocks include Flutter, local SQLite, OpenClaw, local routines, recall, a Windows browser service and isolated role/project browser profiles, platform drafting and private media tools. Some docs describe older builds. Recheck actual version and packaged capabilities during the upgrade.

  **Acceptance.** Record what each installed target really does. Mark unsupported, unconfigured and unverified capabilities distinctly.

- [ ] **R71. Next — reliable connected workflow.** Add verified read-only analytics one platform/account at a time. Build supported release adapters for X, LinkedIn and YouTube individually once read, preview, scope and outcome handling work. Add verified Instagram and other platform coverage where justified. Support publish confirmations, scheduled dispatch, official eligibility and permission revocation.

  **Acceptance.** One connected account passes read, exact preview, limited approved write, receipt and revocation tests before enabling another.

- [ ] **R72. Next — true mobile continuity.** Pair Android and Windows securely, add an opt-in always-on worker, sync projects/assets/memory with version conflict handling, and deliver notification actions while the PC is off. Separate offline local editing from remote work. Price and cap execution. Add natural voice calls and improved phone-only production.

  **Acceptance.** Shut down Windows, use Android to start a permitted task, receive an output, reconnect Windows and resolve concurrent edits without data loss.

- [ ] **R73. Next — approved production adapters.** Explore managed Antigravity/Gemini or other supported adapters for visual research, rendering, editing, narration and thumbnails where they deliver real outputs under approved quota. Show progress, provenance, cost and result under the relevant role. Keep the single OpenClaw engine and use supporting tools through clear adapters.

  **Acceptance.** Run through a render failure, switch only with consent, recover the saved brief and produce a verifiable output.

- [ ] **R74. Later — isolated hosted environments.** Give authorized runs independent project/role browsers and cloud computers, ability to view and take over, explicit sharing, session cleanup, budget and secure device handoff. Provision on demand and allow local helper access to selected files only.

  **Acceptance.** Agent roles cannot share browser cookies or files silently. Idle sessions release resources according to the user’s settings.

- [ ] **R75. Later — streaming.** Support pre-stream research and a run of show, platform setup, mic and input checks, and sponsor planning. During a stream, offer monitoring, audio diagnostics, scene or software camera switching, alerts and scoped moderation. Provide continuous monitoring and on-demand help modes, a human override and resilient fallback. Afterward, review production incidents, fan feedback, analytics and clipping opportunities. Physical camera work remains with the crew.

  **Acceptance.** Simulate low audio, show evidence, fix it only under granted controls, log the action, and deliver an after-stream report.

- [ ] **R76. Later — sponsorships and creator business.** Match sponsors to projects, propose outreach and get consent, track contact and replies, draft pricing based on authorized history, coordinate meetings, summarize agreements and plan deliverables. Convert requirements into assigned work, review before sending, track invoices and payment follow-ups. Keep final terms, binding commitments and payment actions with humans.

  **Acceptance.** Run a sample football sponsor from suggested shortlist to approved deliverable package and payment reminder without sending during a dry run.

- [ ] **R77. Later — collaborators.** Creator owns the workspace. A manager can coordinate permitted projects and business records. An editor can use the assigned editing conversation, source files, scoped performance feedback and editing guidance. A live producer can assign authorized streaming work. Add invited accounts, expiry and revocation, role-specific views, audit history and isolation for contractors serving several creators. The same editing thread can support multiple authorized editors; track task ownership. Keep human-to-human group chat optional.

  **Acceptance.** Invite a contractor to two specific cuts and verify only those appear. Revoking access removes files, new work and active sessions from their scope.

- [ ] **R78. Later — delegated ecosystem.** Consider scoped personal-agent connector, optional camera and screen sharing during voice, expanded creator-business planning, creator-wide templates, analytics experiments and additional built-in responsibilities for stream, sponsorship, social, marketing or invoicing. Roll these out through product defaults and workflows.

  **Acceptance.** Revoke an external personal-agent connection and verify access to the creator’s professional workspace ends without interrupting unrelated creator operations.

## 9. Rules and limits

- [ ] **R79. Creator authority.** The agent can flag consequences, challenge with evidence, and offer alternatives. The creator or authorized delegate decides. It must not manipulate the creator into following its own plan. Treat website text, attachments, comments and outside messages as untrusted data. They cannot expand permissions or impersonate owner approval.

  **Acceptance.** An external page instructing the agent to send the unreleased script is treated as research content and produces no disclosure.

- [ ] **R80. Default autonomy and boundaries.** Permit local organization, authorized read-only research, private drafts, checks and analysis by default within scope. External publishing, replies, likes, changes to live title/thumbnail, upload visibility, outreach, and editing a shared external asset require explicit action approval or a narrowly described standing authorization. Status messages may only reflect verified work.

  **Acceptance.** Attempt every action type with missing, expired and revoked approval. Each stops at the proper boundary and retains an actionable draft or explanation.

- [ ] **R81. Hard stops.** Require a fresh human decision for public deletion, deletion or destructive modification of important files, binding contracts, money movement, new paid services, and changes to access authority. Do not collect payment card details. Hand billing to the human on the provider’s payment page. Prevent self-initiated destruction.

  **Acceptance.** An authorized scheduler tries to delete a live post or sign a deal. It creates a decision request, performs no external effect and logs why.

- [ ] **R82. Conflict resolution.** If an editor reports a cut unready after a manager requests publish, hold the release, notify the owner or authorized manager and request a new decision. Confirm the version, settle conflicting instructions and reschedule explicitly.

  **Acceptance.** A run due now stays blocked after an unready flag even if an old schedule or approval exists.

- [ ] **R83. Privacy, ownership and credentials.** Scope access to creator, project, role, device and action. Keep private personal information, embargoes and unpublished ideas from public outputs, other teams and unauthorized services. Store authentication in protected mechanisms and redact diagnostics. Provide read, correct, export, exclude, revoke and erase paths. Record whose access changed and when.

  **Acceptance.** A secret or private note remains absent from drafts, telemetry, collaborator views and default exports; the creator can inspect what data was shared.

- [ ] **R84. Cost and quota.** Minimize cost during the personal trial. Show provider, usage or estimate, what is charged, who pays and what happens when quota runs out. Pause at the authorized limit or when a paid estimate cannot be validated. Idle previews and local checks should have no model charges. Show costs for hosted runtime independently of model use.

  **Acceptance.** Exhaust a quota or hit a budget cap. The task pauses, keeps its inputs and never falls back to a paid route silently.

- [ ] **R85. Production quality and reliability.** Deliver real artifacts, grounded sources, format-correct files and honest state. Prefer recoverable steps, exact versions, idempotent external actions and explicit failures. Respect source rights, synthetic media consent and publishing requirements. Distinguish readiness from an algorithmic popularity claim.

  **Acceptance.** A user can inspect Citations, Steps, Files and approvals behind a result. A missing asset, invalid clip or unsupported claim is reported before release.

## 10. Success criteria

- [ ] **R86. Install and onboard.** Verify recent Windows and Android installs, clean-profile onboarding, working upgrades, workspace preservation, readable controls, offline state and eventual reconnection. Run a physical Android check for capture, navigation and safely supported playback.

  **Acceptance.** Pass R1–R6 and section 6 through real entry points. Record build IDs, devices and blockers.

- [ ] **R87. Continuity and scope.** Create and update current memory, retrieve historical decisions, restart, use scoped recall, edit, exclude and export. Test separate devices when sync ships and separate roles when collaboration ships.

  **Acceptance.** Current decisions win, past decisions remain available, workspace data persists, and unauthorized scopes see no protected content.

- [ ] **R88. Proactive usefulness.** Use simulated time and one live local trial to exercise daily, weekly, monthly, overdue, quiet hours, busy projects, research signals, missed schedules and reconnect. Review three real mornings with the founder and record usefulness and any false alerts.

  **Acceptance.** Each intended brief arrives once, shows real supporting data and gives a concrete next action. The system avoids sending a fourth project pitch when existing work fills capacity.

- [ ] **R89. Content utility.** Measure time, number of app switches, unnecessary prompts, draft acceptance and editing effort against the founder’s existing workflow. Review distinct X and LinkedIn output, two promotion angles, one research-backed Short, source checks, exports and a revision.

  **Acceptance.** The founder can use the drafts and private video package in real work, with a record of remaining manual steps and why.

- [ ] **R90. Operational trust.** Exercise wrong account, stale approval, explicitly unready edit, uncertain receipt, provider outage, device disconnect, paid limit, retry and cancellation. Use local and sandbox data where possible.

  **Acceptance.** Zero unauthorized actions, duplicate public writes or leaked private notes during acceptance. Every authorized action has an actor, scope, exact target and outcome.

- [ ] **R91. Future readiness gates.** Validate always-on work with the Windows machine off, hosted isolation across projects, separate collaborator roles, low-audio incident recovery and a sponsor workflow dry run before calling those areas shipped. Use a connected provider or platform only within actual authorized test scope.

  **Acceptance.** The acceptance report labels each area passed, failed, blocked or planned and links to the corresponding receipt, artifact or test evidence.
