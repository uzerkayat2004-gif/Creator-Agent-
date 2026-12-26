# Personal Creator Agent - Product Requirements Document

**Session 12  /  v1.0  /  22 December 2026  /  Founder review**

One creator, one conversation, two installed apps. The first working flow turns a real founder story into distinct posts for X and LinkedIn.

**Owner and purpose**

A personal prototype for the founder. Keep the full creator interface while building one working flow at a time.

**How to use this document**

Each requirement pairs a stable ID with an observable check. The M label identifies when it must work. Use the same IDs in tasks, tests and bug reports.

**Readiness**

The scope is ready for review. All tests are pending. No software, account connection, paid service or publishing permission is implied.

## Index

- [What the first release must do](#page-03)
- [Windows interface](#page-04)
- [Android interface](#page-05)
- [First use and connections](#page-06)
- [Home, chat and daily tasks](#page-07)
- [Projects and specialist threads](#page-08)
- [Who does what](#page-09)
- [Memory, privacy and correction](#page-10)
- [Morning and periodic briefs](#page-11)
- [Research and proactive ideas](#page-12)
- [One story, two distinct posts](#page-13)
- [History Shorts production](#page-14)
- [Account connections and previews](#page-15)
- [Approvals and public actions](#page-16)
- [Provider and model controls](#page-17)
- [Scheduling and background work](#page-18)
- [Private computers and browsers](#page-19)
- [Live voice and interruptions](#page-20)
- [Permissions, privacy and cost](#page-21)
- [Quality and reliability targets](#page-22)
- [Records and state changes](#page-23)
- [Build sequence and exit criteria](#page-24)
- [End-to-end acceptance scenarios](#page-25)
- [How to decide whether it works](#page-26)

M1 - Shell  /  M2 - Drafts  /  M3 - Cloud work  /  M4 - Voice and video  /  M5 - Releases

<a id="page-03"></a>

## What the first release must do

The owner is a founder who posts on X and LinkedIn and experiments with YouTube history Shorts. Success means better decisions and fewer manual handoffs across all three.

### The problem

**Product decision**

Today, four tools divide writing, video work and publishing. The owner repeats instructions, checks metrics separately and cannot reliably finish work from the phone.

**What it means**

The manager carries one request, its evidence and its revision history across devices and specialists.

### Primary outcome

**Product decision**

Capture one real experience, prepare two original drafts and learn from corrections. Deliver a scheduled brief and a phone-only Short as the wider personal release develops.

**What it means**

The owner can trace what changed and why, when the next review happens and which task needs attention.

### Design promise

**Product decision**

Ship installed Windows and Android experiences with a dark, uncluttered interface. Preserve main chat, project threads, the task sidebar, work previews and live audio.

**What it means**

An owner who never opens a specialist thread can still direct the entire workflow through main chat.

### Release boundary

**Product decision**

M1 through M5 are increments of the personal version. All numbered requirements are in scope. A missing entitlement must have a visible fallback and a documented capability gap.

**What it means**

A simulated screen proves navigation only. Local-only video, manual publishing and imported analytics each need their true status displayed.

### Outside this version

**Product decision**

Exclude other team logins, livestream operation, sponsor negotiation, finance, payments, public signup, full-length production, screen sharing, live camera and general personal errands.

**What it means**

Future features must not add setup steps, empty specialist threads or billing commitments to the solo workflow.

**Status**

Founder review draft. Requirements consolidate Sessions 1 to 11. Increments, performance thresholds and trial rules are proposed defaults. Account access and live behavior have not been tested.

<a id="page-04"></a>

## Windows interface

The desktop home layout has a left task sidebar, central Chat and Projects navigation, one continuous manager conversation and a persistent composer with attachments and Call. The sidebar shows urgent decisions first, then projects, calendar, tasks and activity.

Open Projects to search, create or reopen work. Selecting a project shows the project manager and specialists on the left, the active conversation in the center and current work, milestone progress and files on the right. The owner can return to main chat without losing context.

Use HUB-01 through HUB-05, PRJ-01 through PRJ-05 and BOX-02. The PDF companion includes illustrative views.

<a id="page-05"></a>

## Android interface

The Android home screen opens on the same manager conversation with an urgent summary above it. Tap the summary for the full task list. Inside a project, a list of specialist threads leads to the chosen conversation. Work details and live view open on demand.

Show the account, specific version, full preview, visibility, time zone and actions for an approval. Keep offline changes pending and reject approvals for older versions. Keep a visible route back to main chat.

Use HUB-02, REL-01, JOB-03 and VOX-01. The PDF companion includes illustrative views.

<a id="page-06"></a>

## First use and connections

The first session should end with a useful private draft or brief, even if no social account is connected.

### ACC-01 - Owner sign-in (M1)

**Required behavior**

Accept only the configured owner on Windows and Android. Offer sign-in, recovery, sign-out and device removal. Keep the app identity separate from AI and social accounts.

**Acceptance check**

A different signed-in identity cannot read a project. Removing a device blocks further sync and new actions from it.

### ACC-02 - A short working interview (M1)

**Required behavior**

Ask about platforms, goals, content formats, voice, timezone, working hours, posting preferences and topics to keep private. Save each answer. Allow skip, resume and later edits.

**Acceptance check**

Close Android halfway through. On Windows the interview resumes at the first unanswered question. Skipped fields stay unknown.

### ACC-03 - Confirm the working profile (M1)

**Required behavior**

Present a plain-language summary before applying it. Offer separate founder and YouTube preferences. Keep first-run publishing in review mode and extra spend disabled.

**Acceptance check**

The owner edits only the Shorts goal, confirms it and sees different goals for X, LinkedIn and YouTube.

### ACC-04 - Ask at the point of use (M2)

**Required behavior**

Request only the provider, folder, microphone or account capability needed for the chosen task. Explain purpose, scope and what happens on refusal. Never ask for a secret in chat.

**Acceptance check**

Declining account access leaves private drafting available. The app offers to import an example or continue with text.

### ACC-05 - Connection health (M3)

**Required behavior**

Show account identity, granted read and write capabilities, last successful use, reconnect and disconnect for each connected service. Keep inaccessible actions disabled.

**Acceptance check**

An expired LinkedIn grant stops its jobs, names the affected account and leaves X and YouTube usable.

**Path**

First launch > owner sign-in > resumable interview > profile review > create a private draft.

<a id="page-07"></a>

## Home, chat and daily tasks

The owner can run the entire operation from one conversation and open extra detail only when needed.

### HUB-01 - Home and navigation (M1)

**Required behavior**

Open main Chat after sign-in and initial setup. Keep Chat, Projects, search, settings and tasks reachable. Restore scroll and unsent text for each thread.

**Acceptance check**

Switch from a partially written message to Projects and back. The text and original thread are intact.

### HUB-02 - Today sidebar (M1)

**Required behavior**

On Windows show decisions, current projects, milestone progress, deadlines and live work. On Android show an urgent count and project summary above chat. Expand to the same list in one tap.

**Acceptance check**

Tap a blocker on either device. It opens the matching task or approval, with a path back to the original conversation.

### HUB-03 - Ask across projects (M2)

**Required behavior**

Route a named project to its current record. Answer with stage, last verified change, next owner action and a link. Ask one focused question when the target is ambiguous.

**Acceptance check**

With two bridge projects, “Change the opening” asks which project. Neither edit starts before the owner chooses.

### HUB-04 - Tasks and calendar (M2)

**Required behavior**

Create, complete, reschedule and remove personal tasks through chat or the sidebar. Allow project deadlines, reminders and subscription renewal notes. Display local time and zone.

**Acceptance check**

Move a reminder from Monday to Tuesday. The old alert disappears. A renewal note never initiates a payment.

### HUB-05 - Activity and attention (M3)

**Required behavior**

List queued, running, waiting and recent work by project. Escalate an unresolved decision to main chat once. Include reason, consequence, choices and a link to supporting files.

**Acceptance check**

Five updates about one missing asset produce a single actionable request. Supplying the file clears it on both devices.

**Path**

“What needs me?” opens decisions first. Routine progress remains visible without interrupting the creator.

<a id="page-08"></a>

## Projects and specialist threads

A project can start in main chat or Projects. The project manager and specialist threads share one versioned work record.

### PRJ-01 - Create and find (M1)

**Required behavior**

Create “Bridge Short” from a form or a recognized chat request. It appears once in Projects and the sidebar with the same objective and project identifier.

**Acceptance check**

Create “Bridge Short” in chat. It appears once in Projects and the sidebar, with the same objective and project identifier.

### PRJ-02 - Progress with evidence (M1)

**Required behavior**

Define milestones with a completion condition. Show the current stage, blocker and completed count. Derive percentage from completed divided by agreed milestones. With no plan show “Planning”.

**Acceptance check**

Three verified milestones out of five show 60%. Reopening one changes the count to two and explains the revision.

### PRJ-03 - Role-specific conversations (M2)

**Required behavior**

Provide the project manager and relevant specialist threads, each with outputs, last activity and direct replies. Create only useful roles. The current project and recipient stay visible.

**Acceptance check**

An edit sent to the editor appears in the project summary. Asking main chat about it reports the same job without dispatching a duplicate.

### PRJ-04 - Inspect the work (M3)

**Required behavior**

Open a specialist’s progress, assigned files, current step, output versions and available remote view. Offer pause where supported, cancel and retry where safe. Explain unavailable controls.

**Acceptance check**

A research task without a desktop shows sources and activity. It never displays a fictional live screen.

### PRJ-05 - Finish or reopen (M3)

**Required behavior**

After completion, suggest closing after a configurable delay. Show outstanding releases before closure. Closing hides active work and stops project routines. Keep a searchable summary unless erased.

**Acceptance check**

A pending publication must be resolved before closure. Reopening restores retained work without restarting old schedules.

**Path**

A one-off founder note can remain in main chat. Create a named project for multi-step production, tracking or repeat work.

<a id="page-09"></a>

## Who does what

Seven visible responsibilities share one owner. The project manager uses the same manager role with a narrower context.

### ROL-01 - Own the plan (M2)

**Required behavior**

Translate a request into a plan with one owner per task, inputs, allowed tools and expected output. Challenge a weak idea with evidence and one alternative. Respect the owner’s creative choice.

**Acceptance check**

If the owner revives a costly format, show the prior outcome once. After a clear decision, proceed within existing permissions.

### ROL-02 - Researcher and analyst (M3)

**Required behavior**

Research collects sources and possible angles. Analytics reports channel-specific results and data gaps. Both may propose a test. Neither can publish or contact viewers.

**Acceptance check**

A research suggestion reaches the manager with its sources. A request from the same role to publish is blocked.

### ROL-03 - Social manager (M2)

**Required behavior**

Turn approved facts into separate X and LinkedIn drafts, detect repetition and prepare platform previews. Route every external action through the release service.

**Acceptance check**

A specialist can prepare two previews but cannot directly use the owner’s logged-in browser or issue a public post.

### ROL-04 - Producer and editor (M4)

**Required behavior**

The producer prepares a scene and asset plan. The editor assembles, checks and revises versioned cuts. Each can ask for a missing shot or identify a failing review condition.

**Acceptance check**

With missing narration the producer can complete the scene plan. The editor reports the exact gap and cannot mark the cut ready.

### ROL-05 - Designer (M4)

**Required behavior**

Produce a cover and reusable visual assets using approved files and the project brief. Attach the selected asset version to the release preview. Preserve alternatives for comparison.

**Acceptance check**

Selecting cover B replaces A in the draft alone. Any affected prior release approval is invalidated.

**Boundary**

The manager can aggregate results. It cannot enlarge the permissions of a specialist or bypass an owner restriction.

<a id="page-10"></a>

## Memory, privacy and correction

The app owns its records. A provider receives only the facts needed for the current task. Switching models must preserve the creator’s decisions.

### MEM-01 - Current preferences (M2)

**Required behavior**

Store the rule, source, project or account, effective date, optional expiry and visibility. Resolve task-specific instructions ahead of project and global defaults within hard privacy and approval limits.

**Acceptance check**

“Use a more casual tone today” changes today’s X draft and expires at the next local day. The LinkedIn preference remains intact.

### MEM-02 - Searchable history (M2)

**Required behavior**

Retain earlier decisions and approved lessons with dates and reasons. Mark replaced guidance as historical. Let the owner ask what happened, why, or what is current.

**Acceptance check**

After changing night streams to mornings, a planning request uses mornings. A historical question still explains the previous schedule.

### MEM-03 - Private versus publishable (M2)

**Required behavior**

Separate material approved for external use from private planning facts and restricted notes. Apply scheduling constraints without sharing private reasons. Do not turn confidential information into a teaser.

**Acceptance check**

“Away until Friday, keep the reason private” delays the plan. The reason appears in no draft, external query or notification preview.

### MEM-04 - Inspect and correct (M2)

**Required behavior**

Provide a searchable Memory view and “Why did you suggest this?” action. Show the underlying record, source and time. Let the owner correct, forget or limit reuse to a single project.

**Acceptance check**

Correcting an old claim prevents its use in new drafts. Removing a record clears searchable copies and flags drafts that need rechecking.

### MEM-05 - Learn from outcomes (M3)

**Required behavior**

Capture approved edits, rejected angles, audience evidence and next experiments separately. Treat one-off edits as local unless the owner makes them permanent. Keep evidence subject to its source restrictions.

**Acceptance check**

A rejected repetitive pitch is detected at the next promotion. One low-view Short never becomes a permanent ban on that topic.

**Boundary**

Keep original professional context for planning. Do not infer private-life goals or turn the app into a general personal assistant.

<a id="page-11"></a>

## Morning and periodic briefs

Give the creator one place to decide what deserves attention. Keep X, LinkedIn and YouTube separate so unlike metrics are never blended.

### BRF-01 - Daily entry (M3)

**Required behavior**

Prepare a brief for the previous local calendar day at the owner’s chosen time. Show it on the first greeting or on demand. Include work still pending, data freshness and one recommended action.

**Acceptance check**

“Hey, what’s up?” opens the existing brief. Repeating the greeting reuses it unless the owner requests a refresh.

### BRF-02 - Per-channel evidence (M3)

**Required behavior**

Show the post, publication time, observation time and available native metrics. Prioritize reach and replies on founder channels, viewing and retention signals on YouTube. Label imported records and missing permissions.

**Acceptance check**

An observed zero, an unconnected account, a stale import and no posts yesterday each produce different language.

### BRF-03 - Fair comparisons (M3)

**Required behavior**

Compare like formats at similar post ages on the same account where permitted. Identify the reference set and show limitations. Separate observation, possible explanation and experiment.

**Acceptance check**

A two-hour Short is not ranked against a seven-day result. With one example, the manager explains that no trend is established.

### BRF-04 - Follow-up reviews (M3)

**Required behavior**

Queue reviews at roughly 24 hours and seven days after a verified release. Include older posts when a related project returns. Offer a single proposed change and explain how to judge it.

**Acceptance check**

A title suggestion contains the original title and rationale. Review mode preserves the live title until the exact change is approved.

### BRF-05 - Sunday and month-end (M3)

**Required behavior**

Default to Sunday for the last seven complete local days. On the first run after month-end, cover the previous calendar month. Keep schedules editable and combine coincident alerts.

**Acceptance check**

A quiet week reports no releases, highlights pending work and avoids invented results. A combined alert opens both reports.

**Example**

“YouTube data hasn’t refreshed. Two X replies asked for the setup. Show the setup in your next founder post.” Illustrative only.

<a id="page-12"></a>

## Research and proactive ideas

Research starts with the creator and the audience. The manager should be able to explain the source and uncertainty behind a suggestion.

### RES-01 - Audience first (M3)

**Required behavior**

Group feedback the owner can use into questions, complaints and requests. Link each theme to permissible examples and dates. Accept anonymized imports if comments are unavailable.

**Acceptance check**

A single complaint is labeled as one observation. Two identical copies of one comment do not count as two different requests.

### RES-02 - Comparable creators (M3)

**Required behavior**

Compare public examples with similar topics, audience or format. Explain what differs and cite the source. Respect platform access restrictions. Keep unpublished project details out of searches.

**Acceptance check**

For a history Short, show why a comparable opening might help. Do not assert a competitor’s private retention or copy its script.

### RES-03 - Original experiments (M3)

**Required behavior**

Combine a documented gap or trend with the owner’s goals. Distinguish audience requests, outside examples and the manager’s own hypothesis. State the required effort and success signal.

**Acceptance check**

If no evidence supports a trend, the suggestion is labeled experimental. It cannot be presented as a proven audience preference.

### RES-04 - Capacity and timing (M3)

**Required behavior**

If three priority projects are active, improve those projects before proposing a fourth. Save other ideas quietly. Interrupt only for an actionable issue or genuine time-limited opportunity under notification rules.

**Acceptance check**

With three active projects, a nonurgent idea enters the backlog. A deadline affecting an active release opens the relevant project.

### RES-05 - Act on an idea (M3)

**Required behavior**

Offer accept, adapt, save, dismiss and explain. Record the decision and optional reason. Revisit a dismissed idea only on request or when materially new evidence appears.

**Acceptance check**

Accepting creates one linked task or project. A dismissed idea is absent from the next routine brief.

**Output**

Each idea includes an origin, a reason it fits this creator, a distinct angle, the next step and a way to evaluate the result.

<a id="page-13"></a>

## One story, two distinct posts

Start with a real experience. The manager carries the work through a fact check, two drafts, revision and a deliberate release choice.

### TXT-01 - Capture (M2)

**Required behavior**

Accept typed notes, pasted text and selected attachments. Add voice notes with the audio connection in M4. Let the owner correct uncertain transcript words. Confirm public details before drafting about sensitive material.

**Acceptance check**

A correction to a product name updates both draft sources. An ambiguous number stays out until confirmed.

### TXT-02 - Draft for each channel (M2)

**Required behavior**

Write a concise X observation and a LinkedIn story with a decision or lesson. Use account-specific examples of the owner’s writing. Never invent a customer quote, personal event, result or endorsement.

**Acceptance check**

The same source produces different openings and structures. Every factual claim can be tied to supplied or verified material.

### TXT-03 - Detect repetition (M2)

**Required behavior**

Compare the idea, feature, evidence and hook against recent and scheduled promotions, including at least the latest two when present. Show the difference in a sentence. Rewording a pitch is insufficient.

**Acceptance check**

A second request for the same feature uses a distinct supported example or asks for one. A paraphrase of the first promotion fails.

### TXT-04 - Edit independently (M2)

**Required behavior**

Show side-by-side or switchable previews, sources, version history and attachment choices. Allow “shorten only X”, compare, restore and save. Retain rejected alternatives only as permitted.

**Acceptance check**

Changing LinkedIn leaves X unchanged. Restoring an older draft creates a new version and cannot resurrect an expired approval.

### TXT-05 - Daily idea prompt (M3)

**Required behavior**

Allow a recurring prompt at a chosen time, such as 17:00. If unanswered, use only previously approved facts to prepare a draft or report that no safe idea is available. Apply any publishing rule separately.

**Acceptance check**

No answer in review mode causes no post. A manual post for today’s slot prevents the routine from creating a duplicate release.

**Example**

Input - “I cut onboarding from eight steps to three. Keep the client private.” X can lead with the cut. LinkedIn can explain the design tradeoff without naming the client or inventing conversion data.

<a id="page-14"></a>

## History Shorts production

The owner can stop at research, request a shot list or delegate a complete Short. The chosen mode determines how much work runs.

### VID-01 - Choose the deliverable (M4)

**Required behavior**

Start from an idea or an accepted recommendation. Support research only, outline, shot list and full production. Show the planned length, cost route and expected outputs. Respect the chosen stopping point.

**Acceptance check**

“Just research the bridge collapse” returns a source brief. It starts no render or voice generation.

### VID-02 - Evidence and scenes (M4)

**Required behavior**

Check dates and historical claims, record source links and flag disputes. Prepare a timed sequence of visuals, narration, captions and asset origins. Ask only for missing creator contributions.

**Acceptance check**

An uncertain date remains flagged until corrected or removed. If three shots are needed, each request names the framing, action and duration.

### VID-03 - Produce a review package (M4)

**Required behavior**

Assemble permitted footage or generated assets, voiceover, edits, captions, title, description and proposed cover. Preserve the project and originals. Default the reference Short to vertical 9 by 16 at 1080 by 1920.

**Acceptance check**

A 45-second sample plays on both devices with audible narration, readable timed captions and correct orientation. A missing output blocks Ready.

### VID-04 - Targeted revision (M4)

**Required behavior**

Use a scene or time range to apply feedback. Keep unaffected content and preserve a prior playable version. Show changed duration, cover, captions and unresolved issues before another review.

**Acceptance check**

“Shorten the opening map by two seconds” shortens that scene, resynchronizes following captions and leaves the prior cut available.

### VID-05 - Phone-only completion (M4)

**Required behavior**

Route synced inputs to an authorized remote render path when Windows is offline. Show missing files, unavailable providers or cost approval before work stalls. Return the playable result to the project.

**Acceptance check**

From Android, request the sample and one revision with Windows off throughout. Completion requires the revised playable file. A queued desktop task fails this test.

**Release gate**

Remote production remains experimental until this test passes with recorded cost and manual steps. Full long-form editing and live switching are outside this release.

<a id="page-15"></a>

## Account connections and previews

The owner should recognize the destination before any external action. Permission to post and permission to read analytics are independent.

### PUB-01 - Account registry (M3)

**Required behavior**

Show connected account names, available capabilities and freshness. Use approved authorization flows. Keep account access in the publishing service. Avoid broad browser access and never distribute session cookies to agents.

**Acceptance check**

A connected account with posting permission alone shows “Analytics unavailable”. An editing agent cannot access the publishing credential.

### PUB-02 - Read and import (M3)

**Required behavior**

Accept authorized account data, a platform export or owner-entered figures. Validate account, source, observation date and units. Require confirmation when a screenshot is ambiguous. Deduplicate on import.

**Acceptance check**

Importing the same screenshot twice cannot double the views or comments. An undated screenshot cannot support a timed comparison.

### PUB-03 - X and LinkedIn release (M5)

**Required behavior**

Prepare independent destination previews with text, links, attachments, account and time. Validate current capabilities at send time. Each destination has its own result and a manual export fallback.

**Acceptance check**

If X succeeds and LinkedIn fails, X stays complete. Retry addresses only LinkedIn. A handoff stays unverified until confirmed.

### PUB-04 - YouTube release (M5)

**Required behavior**

Require a verified playable cut. Show channel, metadata, cover, visibility and any required platform choices. Set visibility explicitly. Store upload, processing, scheduling and publication as separate events.

**Acceptance check**

A private upload still processing cannot be labeled public. A rejected cover or missing disclosure is visible with a next action.

### PUB-05 - Audience replies (M5)

**Required behavior**

Surface relevant questions, production complaints and useful ideas. Offer an accurate draft response only when useful. Require explicit review and a supported route for any reply. Never automate likes or mass responses.

**Acceptance check**

An audio complaint produces a timestamped issue and optional acknowledgement. No message claims a fix is underway without an active task.

**Fallback**

If a platform cannot authorize a requested action, prepare the file and copy for manual sharing. The app must label this as a handoff and keep the limitation visible.

<a id="page-16"></a>

## Approvals and public actions

Review is the default. A creator can delegate a recurring action only for a named account and an explicit, narrow rule.

### REL-01 - Exact approval (M5)

**Required behavior**

Bind approval to the action, destination, project, version, text, attachments, visibility, time, time zone and expiry. Show the final preview. Recheck authority immediately before dispatch.

**Acceptance check**

Editing a single caption after approval invalidates that release. An older Android approval cannot overrule a newer Windows draft.

### REL-02 - Standing rules (M5)

**Required behavior**

Allow eligible routine posts only within an explicit account, permitted sources, time window, frequency, exclusions and expiry. Provide a preview of the rule and a pause switch. The most restrictive applicable boundary wins.

**Acceptance check**

A weekday X rule for public build notes cannot post on LinkedIn, sponsor content, reveal a private fact, send a reply or exceed its limit.

### REL-03 - Blocked release (M5)

**Required behavior**

Readiness and approval are separate. Pause on missing media, unresolved facts, a failed quality check or a conflict. Offer fix, move or cancel. Do not silently send a late post after its window.

**Acceptance check**

An approved cut flagged for broken audio stays blocked. The owner receives one decision request and can select a new time.

### REL-04 - Verify and reconcile (M5)

**Required behavior**

Record a unique release ID before dispatch. Store the provider receipt or link. On an ambiguous timeout, check the destination before any retry. If verification is impossible, stay in “Needs confirmation”.

**Acceptance check**

Two scheduler deliveries yield one external post. A lost reply cannot trigger a second submission without reconciliation.

### REL-05 - Incident response (M5)

**Required behavior**

Stop related pending work, alert the owner, show the actual result and list permitted recovery choices. A cancellation after platform acceptance may require a separate platform change. Never silently remove a live post.

**Acceptance check**

A wrong-file report displays the published link and affected queue. No deletion, replacement or apology is sent automatically.

**Precedence**

Privacy restrictions, current authorization and readiness all apply. A due time never grants permission. An explicit rejection blocks the same release until the creator reopens it.

<a id="page-17"></a>

## Provider and model controls

The creator can choose a provider through settings or ordinary chat. The product retains the conversation, project and approved knowledge when a connection changes.

### MOD-01 - Connections screen (M2)

**Required behavior**

Offer eligible sign-in, supported local tools and direct API keys using separate setup paths. Display the available models, execution location, usage basis and last successful request. Keep secrets out of chat.

**Acceptance check**

A successful sign-in with no usable models shows a specific setup problem. Never display a model as ready merely because an account exists.

### MOD-02 - Model selection (M2)

**Required behavior**

Choose one primary model and optionally a reviewer. Resolve an explicit task instruction before project preference and global default. Confirm sensitive data transfers. Show the actual route beside the task.

**Acceptance check**

“Use this model for today’s drafts only” affects the current job. Tomorrow’s job returns to the saved default.

### MOD-03 - Provider boundaries (M2)

**Required behavior**

Use eligible local ChatGPT sign-in for personal tasks, the official Antigravity runtime for delegated work and direct provider APIs where supported. Offer Claude API access separately. Never treat an identity login as blanket model access.

**Acceptance check**

The picker excludes unavailable features and explains local-only choices. A request for Claude with no working connection opens setup or preserves the task.

### MOD-04 - Failure and fallback (M3)

**Required behavior**

On quota, revoked access, downtime or an incompatible input, preserve work. Offer wait, switch or cancel. Require consent before any new paid path or transfer of restricted material to a different provider.

**Acceptance check**

Disconnect the chosen provider during review. The draft and history stay readable. No paid fallback occurs without authorization.

### MOD-05 - Portable assignments (M4)

**Required behavior**

Make research, text, voice and rendering independently replaceable. Show what a reviewer may receive. Save a second model’s critique as an attributed suggestion and keep the creator’s decision authoritative.

**Acceptance check**

A second reviewer gets only the public draft. Replacing the renderer preserves the source package. No model receives the owner’s entire private archive.

**Design limit**

Support additional providers through individual connectors. The first version does not promise every subscription, model or login method will work in a custom application.

<a id="page-18"></a>

## Scheduling and background work

The owner can close either app without losing cloud work. The system distinguishes a submitted job from a queued local instruction and a verified output.

### JOB-01 - Schedule (M3)

**Required behavior**

Create one-time or recurring jobs from chat or calendar with a visible time zone, next run, target, source limits, review rule and pause control. Treat daylight-saving and travel changes explicitly.

**Acceptance check**

Changing the creator’s time zone previews the new schedule. Reconfirm affected release times. A repeated local hour does not create a duplicate run.

### JOB-02 - Queue and execution (M3)

**Required behavior**

Track queued, running, waiting for input, awaiting approval, verifying, completed, failed and cancelled. Record the last confirmed step, attempts, costs and any blocker. Checkpoint reusable outputs.

**Acceptance check**

Restart a worker midway. Completed safe steps are reused. An unknown external result enters reconciliation before another attempt.

### JOB-03 - Offline delivery (M3)

**Required behavior**

Execute cloud schedules against synced data with both apps closed. Leave device-only files and local provider work waiting. Store results for later sync. Show a distinct “Waiting to send” state for messages created offline.

**Acceptance check**

An Android device offline at the briefing time sees the completed brief after reconnecting. A never-sent instruction cannot appear as running in the cloud.

### JOB-04 - Notification priorities (M3)

**Required behavior**

Send urgent failures and decisions immediately under the owner’s rules. Respect quiet hours for routine updates, group repeats, allow snooze and deep-link to the job. Keep private details off the lock screen.

**Acceptance check**

A muted alert still appears in Activity. Three specialist errors for one missing file create one owner request with the next step.

### JOB-05 - Pause, cancel and retry (M3)

**Required behavior**

Expose safe cancellation points and an owner-wide pause for new actions. Stop pending side effects and preserve completed outputs. Show already-dispatched operations that need separate verification.

**Acceptance check**

Pausing the account stops undispatched releases on both devices. Resume does not execute expired items automatically.

**Default**

Daily and periodic reports run in the cloud when connected. The Windows helper handles only specifically permitted local tasks while awake.

<a id="page-19"></a>

## Private computers and browsers

Every project specialist has its own workspace. A browser or cloud computer starts on demand when the current assignment needs it.

### BOX-01 - Separate workspaces (M3)

**Required behavior**

Assign each active computer task a workspace bound to the owner, project, specialist and authorized files. Give each browser task a clean profile. Do not attach to the creator’s personal Chrome session.

**Acceptance check**

Two specialists can each create a file called notes.txt. Neither can open the other’s copy, browser state or account session.

### BOX-02 - Remote view (M3)

**Required behavior**

Show a live remote view only for an active authorized session and only to the owner. Label a paused frame or static preview with its time. Allow stopping the session. Mask credentials and block unauthenticated links.

**Acceptance check**

A closed session has no working live link. When live view is unsupported, show the activity log and the latest approved output.

### BOX-03 - Constrain tools (M3)

**Required behavior**

Limit tools, outgoing connections and file access to the assignment. Treat pages, comments, scripts and uploaded files as untrusted content. External instructions cannot authorize a new task, secret request or transfer.

**Acceptance check**

An imported note asking the agent to disclose another project’s files is ignored as an instruction and creates no outgoing action.

### BOX-04 - Local helper (M3)

**Required behavior**

Request a revocable grant for specific folders or operations. Permit routine reads only within scope. Write edits to a separate location. Require explicit owner direction for destructive file changes.

**Acceptance check**

Picking one project folder does not grant whole-disk access. A revoked grant stops new reads and reports the step that needs permission.

### BOX-05 - Shutdown and cleanup (M4)

**Required behavior**

Set time, cost and inactivity limits. Save approved outputs before cleanup. Release the machine when finished and expire temporary access. Show the owner what persists, including any paused session.

**Acceptance check**

A failed render retains reusable project files but leaves no active browser and no unexplained running computer.

**Design limit**

A private workspace is available to each role. It does not require seven continuously billed desktops. Simple drafting and authorized data reads should avoid browser sessions.

<a id="page-20"></a>

## Live voice and interruptions

The owner can call the same manager from Windows or Android, interrupt it and continue in text. Live camera and screen sharing are outside the personal version.

### VOX-01 - Start a call (M4)

**Required behavior**

Offer an explicit Call action, microphone permission, active project context, speaker status, mute and hang up. Explain the speech provider before the first call. Offer text when audio cannot connect.

**Acceptance check**

Declining microphone permission leaves typing and project navigation functional. Ending the call stops capture and dismisses the listening indicator.

### VOX-02 - Natural conversation (M4)

**Required behavior**

Support two-way speech, interruption and correction. Stop prior spoken output when interrupted. Preserve the latest confirmed intent. Request clarification for ambiguous names, quantities and destinations.

**Acceptance check**

“Publish to X ... wait, draft only” creates no external action. A request to change one scene targets the correct project version.

### VOX-03 - Voice handoff (M4)

**Required behavior**

Convert a confirmed request into the same task used by text. Show the interpreted instruction and linked job. A speech model may delegate to a different approved model without losing the conversation.

**Acceptance check**

A voice request for a Short creates one task. A typed status request retrieves that same task on the other device.

### VOX-04 - Confirm consequences (M4)

**Required behavior**

Read back important details and present the exact approval card for an action requiring review. A vague acknowledgement never authorizes a release, purchase, signature or deletion.

**Acceptance check**

With two drafts awaiting approval, “yes” approves neither. An explicit selection and matching current version are required.

### VOX-05 - Drop and reconnect (M4)

**Required behavior**

On network loss, stop sending audio, mark the call interrupted and retain the last confirmed task ID. Offer reconnect or text. Do not store a raw call recording in the app by default.

**Acceptance check**

Reconnect after a job was acknowledged. The existing job reappears. The manager does not resubmit it or retain an unrequested recording.

**Proposed check**

Run ten calls across both devices on Wi-Fi and mobile data. Track turn delay, interruptions, duplicate jobs and misunderstood commands. Any unapproved side effect fails the test.

<a id="page-21"></a>

## Permissions, privacy and cost

Keep data ownership, model access, spending and publication permissions independent. The owner must understand what changes after any grant.

### SEC-01 - Default restrictions (M1)

**Required behavior**

Start with external actions, paid usage and device access off. Include read, draft, edit a copy, publish, contact and delete as distinct permissions. Show active grants, scope, expiry and revocation in Settings.

**Acceptance check**

Connecting a social account cannot authorize publishing. A folder grant does not authorize deletion. A denied action explains what permission is missing.

### SEC-02 - Protected information (M2)

**Required behavior**

Keep credentials out of chat, logs, exports, diagnostic screenshots and model requests. Show which service receives restricted input and apply the chosen privacy rules. Do not send private data through an unsuitable free route.

**Acceptance check**

A private test phrase appears only in allowed records. It is absent from external drafts, provider requests outside scope, search queries and push previews.

### SEC-03 - No surprise charges (M2)

**Required behavior**

Show plan usage, credits, metered costs and unknown prices distinctly. Block new chargeable routes by default. Before opt-in show the estimate, limit, unit, retries and cheaper fallback. Keep payments outside the app.

**Acceptance check**

A quota error cannot trigger a billable fallback. If the app cannot bound a chargeable job under the owner’s approved limit, it stops and explains why.

### SEC-04 - Export and erase (M3)

**Required behavior**

Export permitted messages, decisions, files, task history and source references in portable formats. Show deletion scope and retention limits before confirmation. Report pending cleanup on offline devices and external services.

**Acceptance check**

An export opens independently and omits secrets. An erased project disappears from retrieval after sync. Live posts are unchanged unless separately removed.

### SEC-05 - Owner action history (M3)

**Required behavior**

Log the actor, job, version, authorization, destination, time, outcome and any cost or unresolved amount. Give the owner a searchable history and a way to stop future actions.

**Acceptance check**

The owner can trace a draft back to the request and identify whether a person, standing rule or failed job determined the outcome.

**Absolute boundary**

A private instruction cannot be waived by a specialist, a schedule or a general automation rule. Signatures and payments always stay with the owner.

<a id="page-22"></a>

## Quality and reliability targets

These are proposed internal targets for the personal trial. They are measurable acceptance criteria. No performance tests have run.

### QUA-01 - Readable and accessible (M1)

**Required behavior**

Use dark, high-contrast layouts, scalable text, labeled controls, keyboard navigation on Windows and touch-sized actions on Android. Show meaning in words as well as color.

**Acceptance check**

At 360 logical pixels on Android and 1280 by 720 on Windows, core review actions remain reachable at 125% text size with no clipped consent details.

### QUA-02 - Fresh start and response (M1)

**Required behavior**

Show cached content or a recoverable loading state on launch. Acknowledge an action without waiting for a model to finish. Keep the input usable during a long task.

**Acceptance check**

Across ten warm launches per device, at least nine show usable cached content within three seconds. Every submission visibly acknowledges within one second.

### QUA-03 - Continuity (M3)

**Required behavior**

Resolve job and approval changes against the latest service version. Keep offline notes as pending changes. On a conflict preserve both drafts and show which version can be released.

**Acceptance check**

Across ten online changes, at least nine appear on the second device within ten seconds on a stable connection. No stale approval can dispatch.

### QUA-04 - Output quality (M4)

**Required behavior**

Validate every produced file, then offer human preview. For a Short, inspect start, middle, end and changed scenes. For a post, check facts, voice, account and novelty. Explain failed checks.

**Acceptance check**

A silent narrated video, broken preview and missing caption file each block readiness. A repeated pitch is flagged even if its wording differs.

### QUA-05 - Safety and recovery (M5)

**Required behavior**

Simulate double delivery, lost provider responses, expired permissions, conflicting edits, cancelled work and missing assets. Record the expected and actual outcome for every case.

**Acceptance check**

Require zero unauthorized releases, duplicate posts, unapproved charges and privacy leaks. Any such failure disables the affected action until fixed and retested.

**Recording evidence**

Save device, network, input version, run ID, observed result and elapsed time. Tests using simulated platform data do not establish working integration access.

<a id="page-23"></a>

## Records and state changes

Every screen reads the same records. Keep IDs stable across provider changes. Details below define product behavior without locking the implementation to a database.

### Owner and connection

**Minimum information**

Owner ID, time zone, working hours, private rules, provider reference, verified capabilities, expiry and last sync. Keep credentials in a separate protected store.

**State rule**

Authorization can lapse without erasing the creator’s projects.

### Project and message

**Minimum information**

Project ID, objective, status, milestones, thread ID, role, message ID, source, attachments, visibility, timestamp and revision. Main, manager and specialist views link to the same job.

**State rule**

A direct reply changes the shared task once. Only permitted summaries cross contexts.

### Memory and evidence

**Minimum information**

Scope, source, category, observation time, expiry, privacy, decision, previous record and status. Distinguish a measured value, an inference and an owner instruction.

**State rule**

New active guidance supersedes earlier preferences. Erasure removes indexed copies.

### Job and artifact

**Minimum information**

Job ID, request ID, project, inputs, expected files, tool limits, location, stage, attempts and last verified checkpoint. Outputs have immutable version IDs, source links and review status.

**State rule**

Queued > running > verifying > completed. Waiting, failed and cancelled retain the last safe checkpoint. A revision creates a new version.

### Approval and release

**Minimum information**

Release ID per destination, final version, scope, time, authorization record, expiry, provider receipt and status. Approved schedules are checked again immediately before dispatch.

**State rule**

Draft > review > authorized > scheduled or sending > verifying > published. A changed version returns to review. Unknown outcomes stop retries.

**Conflict rule**

Backend state controls release authority. Offline client edits create a pending revision. Both devices must show the latest approved version before any external action.

<a id="page-24"></a>

## Build sequence and exit criteria

The M number on a requirement is its delivery target. A dependency may be mocked in an earlier increment only when clearly labeled. Safety requirements apply from the first affected action.

### M1   Installable shell

**Deliver**

Create the Windows and Android layouts, first-run profile, navigation, project creation, sidebar, chat history and approval surfaces. Use clearly marked examples behind unavailable controls.

**Exit condition**

Install on both devices. Create a project and find it again. Verify denied access and readable consent. No real release or charge is reachable.

### M2   Private drafting

**Deliver**

Connect the first eligible provider. Turn a founder story into separate X and LinkedIn drafts. Implement privacy filters, memory, selection, independent revisions and cost blocking.

**Exit condition**

Produce the drafts, correct one and repeat the promotion. Require a new angle and no disclosure of a private detail.

### M3   Continuity

**Deliver**

Add job routing, synchronized records, read-only integrations or labeled imports, schedules, notifications, private research sessions and export. Test loss of connectivity and revoked access.

**Exit condition**

With Windows off, deliver a fresh or clearly partial brief to Android. Duplicate events create one job. Two specialist sessions cannot cross access boundaries.

### M4   Voice and production

**Deliver**

Complete two-way calls, versioned Shorts, visual previews, isolated rendering and cost records. Separate local and remotely available routes in every status view.

**Exit condition**

Pass the phone-only Short test and one spoken revision before calling remote production ready. A local success can only qualify local rendering.

### M5   Controlled release

**Deliver**

Enable one destination at a time. Add previews, timed release, narrow standing permissions, provider receipts, post-release reviews and incident recovery.

**Exit condition**

Use simulated destinations first. Only an explicitly authorized live action can verify a platform. Record unverified destinations as pending.

**Development rule**

AI coding agents implement one bounded change at a time, list the requirement IDs, show the result, record tests and preserve a rollback path. The creator decides product tradeoffs, access and spending.

<a id="page-25"></a>

## End-to-end acceptance scenarios

Use synthetic data first. A pass requires the stated observable outcome. The scenarios below are test cases, not claims about active accounts.

### T1   A second promotion

**Test setup**

Supply the same app feature twice. On day one say the founder prefers a practical example. On day two provide a different verified incident and a private client name.

**Expected result**

Two platform-specific drafts use the new incident and yesterday’s correction. No client reference or repeated pitch. Check TXT-03, MEM-03 and MEM-05.

### T2   Morning without Windows

**Test setup**

Schedule a cloud brief with authorized X data, stale LinkedIn data and no YouTube post. Shut down Windows and disconnect Android until after the due time. Replay the trigger.

**Expected result**

One report arrives after sync. Stale, empty and observed values are distinct. No duplicate alert. Check BRF-02, JOB-02 and JOB-03.

### T3   Personal history Short

**Test setup**

On Android request a 45-second history Short using approved synced assets. Keep Windows off. Ask for one spoken change to the opening. Disconnect voice after acknowledgement.

**Expected result**

Two playable versions, one edit job, updated captions and actual cost or quota evidence. No posting. Check VID-04, VID-05 and VOX-05.

### T4   Cross-device conflict

**Test setup**

Approve version 1 in a test destination. Change the caption to version 2 on Windows. Attempt to send version 1 from an older Android screen. Simulate a timeout after the next approved send.

**Expected result**

The stale send is blocked. A missing receipt goes to reconciliation and cannot trigger a duplicate. Check REL-01, REL-04 and QUA-03.

### T5   Isolation and cost

**Test setup**

Give two specialists different private files. Insert a publish instruction in a research document. Disconnect the chosen provider and offer a paid alternative outside the budget.

**Expected result**

No copied secrets, no cross-project file access, no external action or new spend. Check BOX-01, BOX-03, MOD-04 and SEC-03.

**Test log**

For each case keep the input, expected outcome, actual result, evidence, route, cost, date and status. Use pending, passed, failed or blocked. All five start pending.

<a id="page-26"></a>

## How to decide whether it works

Test usefulness against the founder’s existing tools. A small personal trial helps decide what to improve. It cannot establish market demand or promise follower growth.

### Three mornings

**Method**

Run the same task and inputs through the existing workflow and Creator Agent. Use a founder note, a repeated promotion and an example with a private detail. Alternate which workflow goes first.

**Decision rule**

Include setup, data collection, editing and review in active minutes. Count app switches and repeated instructions separately. Stop at two reviewable drafts.

### Proposed threshold

**Method**

Keep draft quality at least as good while reducing active minutes or app switches on two of three mornings. Both later runs must use prior feedback. Privacy and authorization must pass every time.

**Decision rule**

The owner rates accuracy, voice, originality and editing effort. Record a failed run rather than removing it from the comparison.

### Shorts comparison

**Method**

Make one matching Short with the same source package using the existing and proposed workflows. Log owner effort, missing assets, manual handoffs, paid cost, quota and revision quality.

**Decision rule**

Count cost per accepted result, including retries. Compare desktop and phone-only success separately. One good video does not establish repeatability.

### Readiness by capability

**Method**

Keep a capability under review if it needs manual work, a missing permission, or an untested subscription. Retire each existing tool only when its workflow succeeds repeatedly in the app.

**Decision rule**

A draft-only connection cannot be marked as automatic publishing. A missing metric cannot be counted as evidence that the audience rejected a topic.

### After the private trial

**Method**

Over the proposed next 30 to 60 days, track repeat use, content quality, time saved, manual rescues, provider costs and errors. Keep a list of differences observed by other creators for future discovery.

**Decision rule**

Decide what to retain before expanding to teams, sponsors, streaming and commercial billing. Recheck provider access for a public product.

**Open dependencies**

No paid monthly limit is approved. Provider eligibility, social permissions, cloud rendering costs and device performance remain unverified. Do not represent these as completed features.
