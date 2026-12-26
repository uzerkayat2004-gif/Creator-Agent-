# Creator Agent 0.10.0 | Personal workflow review

Version 0.10 brings a softer sky and translucent controls to Chat and Projects. Open a project for the white studio, colorful specialist icons and a dedicated chat. Your existing local workspace and connection settings carry over.

## Why follow-up questions failed in 0.8

The app saved chat history to SQLite but relied on the current provider session to remember it. Each new request received only the five newest eligible structured notes. The regression command was `flutter test --no-pub -r expanded test/v090_continuity_test.dart`. The original build failed both the restart case (missing “Bronze Compass”) and older decision case (missing “blue kit”). The improved app passes those cases. A separate two-turn Antigravity check recovered a randomized episode label after reopening a test database with a fresh gateway profile.

0.9 selects up to nine recent and keyword-matched excerpts plus up to eight relevant notes, with a date and source. Main Chat can draw on project chats. Project specialists are scoped to their own project and shared creator preferences. Retrieval uses local text matching, not paid embeddings. Paraphrases, implicit decisions and long conversations can still need an explicit search or correction. Shared chat excerpts can be sent to the selected provider. Local private notes are excluded. Per-provider history is separate.

The old daily-brief setting had no active timer. Offline cron registration could show an enabled job with no gateway ID. The new local scheduler checks every 30 seconds while running. It reserves each due AI task before dispatch, waits on busy or disconnected chats and shows the last outcome. It avoids blind retries. Review interrupted work manually. There is no cloud scheduler or unattended publishing.

## Where the app fits

The Windows app can organize one creator's projects, coordinate specialists through OpenClaw, save drafts and decisions, make local preview cuts and review entered results. This release keeps the 0.8 workspace and provider routes. The Android build is a separate local workspace. There is no always-on mobile connection to the Windows runtime.

| Your workflow | What is available | What is still missing |
| --- | --- | --- |
| One professional manager | Main Chat, project conversations, specialist threads, task list, project progress, Activity and approvals. OpenClaw runs the conversations. | A learned production routine per creator, with a complete onboarding interview and per-channel autonomy. |
| Use subscriptions | Existing Codex and Antigravity CLI routes and model settings on Windows. | Subscription access and model availability depend on the provider and local sign-in. The release check does not spend account quota. |
| Wake up to results | Daily totals, CSV input, weekly and monthly reviews. Posts adds individual results, due checks and comparisons for X, LinkedIn and YouTube. | Automatic read-only account imports, reliable off-device reminders and automatic audience comment collection. Missing data cannot support performance claims. |
| Learn from an audience | Feedback, research sources, experiments and notes. The owner can save a post lesson as a test. | Full automatic experiment evaluation, competitor monitoring and attribution to changes in editing or hooks. |
| Make a history Short | Review sources, plan scenes, prepare narration, render a vertical draft and generate a cover. A private review follows successful output. | A text-based vertical composition cannot replace filmed material, original historical footage, long-form editing or a final editorial check. |
| Publish founder updates | Separate X and LinkedIn drafts, history and review decisions. | Reliable scheduled publishing, verified platform receipts, automatic retries and post-publication changes. An approved draft or cut is still local. |
| Work away from the laptop | Windows tray and local routines while the required processes are running. A browser snapshot can capture a page. | Remote execution, separate hosted computers for specialists, interactive remote browsers, continuous voice calls and shared phone state. |
| Stream, run deals and work with editors | Planning, scoped tools, files, assignments and specialist decisions. | Live OBS control and recovery, sponsor inbox, contracts, invoices and payment tracking, human team invitations and secure multi-user permissions. Role restrictions in one account do not provide multi-user isolation. |

## How to check the next release against a real creator day

1. Add one published founder post and one history Short to Channel review → Posts. Enter cumulative results as observed. Keep daily totals separate. A 24-hour review accepts 18–30 hours, a seven-day review accepts 6–8 days. The app uses up to ten earlier posts on the same platform, account, format and age window. Fewer than three matches means insufficient history. A difference is an observation, never proof of a cause.
2. In the brief, check the next action and missing data. Save one lesson as an experiment. Compare the next post at the same age before repeating the change.
3. In a Short project, inspect a reference, mark it checked, add the scenes and review the narration. The goal can use online speech synthesis. Only proceed with text you are willing to send. Check the MP4 and cover in Files before deciding in Activity. A failed render cannot count as a successful review.
4. Keep delivery and payment decisions with the creator. No social accounts or external services need new permissions for manual review.

## Suggested next engineering order

1. Start with read-only YouTube analytics and per-post import fixtures. Reconcile source IDs, account ownership, time zones, duplicate rows and delayed metrics. Show the last successful sync and allow manual corrections.
2. Add a durable publication queue with the exact approved asset, account, destination and time. Require a platform receipt before reporting success. Test failure recovery without double-posting.
3. Pair Android securely and move scheduled jobs to an optional always-on worker with explicit cost limits. Verify that a job succeeds with the laptop off.
4. Add team permissions, stream controls and brand operations only after their separate approvals and recovery procedures can be demonstrated.

