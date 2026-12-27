# Creator Agent • Interface decisions before implementation

[Walk through the interface](creator-agent-interface-reference.html) · [Product requirements](creator-agent-personal-prd.md) · [Development roadmap](creator-agent-development-roadmap.md)

**The Projects button opens a list. Only opening a particular project reveals its agents.** A creator can still run an entire project from main Chat by asking the manager.

This is an interface and interaction specification for the personal Windows and Android apps. The local HTML walkthrough illustrates the navigation using fictional data. It holds changes in memory until reload. Remote work, permissions, account connections, voice, model requests and publishing are simulated or described. The native apps remain unbuilt.

## 1. What the references establish

| Evidence | What to carry into this app |
| --- | --- |
| Founder screenshots 1 and 4, [Hark product guide](https://hark.com/using-hark) | One continuous conversation, daily cards, a soft sky backdrop, rounded composer and compact navigation. Hark separates Home, Chat and Projects. The desktop reference shows Home information alongside Chat. |
| Founder screenshot 2, [Hark product overview](https://hark.com/) | Keep the wallpaper and top navigation while browsing project names. Hark organizes work in topical threads. The founder’s explicit project-opening rule determines where we switch layouts. |
| Screenshots 3 and 5, [Grok Bot design article](https://grok.com/news/designing-grok-bot) | Persistent specialists with distinct shapes and colors, a last update, inline results, direct delegation and a computer that can be inspected without losing the chat. |
| [Grok Bot computer guide](https://docs.grok.com/grok-bot/computer-and-apps) and [mobile guide](https://docs.grok.com/grok-bot/mobile) | Inspect the preview from a conversation, take control for a blocked step and explicitly hand it back. The current guide says separate screens share one account computer. Our requirement BOX-01 calls for stronger separation. |
| [Bot organization](https://docs.grok.com/grok-bot/bots) and [routines](https://docs.grok.com/grok-bot/skills-routines-and-automations) | Keep recognizable roles, pinned shortcuts, search, details and recurring work. Hiding a thread and pausing work are separate actions. |
| [Settings](https://docs.grok.com/grok-bot/settings-and-notifications) and [changelog](https://grok.com/product/bot/changelog) | Separate application preferences from individual agent details. Support a visible way out of full screen and let the owner retry the viewer independently of the task. |

**Evidence boundary.** The sources are the five provided images and public first-party documentation. No signed-in app was inspected. The exact current browser chrome, every dialog, spacing and platform-specific gestures remain unverified. The dimensions, settings grouping, example projects, palette and controls below are proposed adaptations. The paper trail above takes priority over guesses about either product’s internals.

## 2. Navigation contract

| Destination | Windows | Android |
| --- | --- | --- |
| Main Chat | Left Today sidebar. Centered Chat / Projects switch above one thread. Search and profile on the right. Attach, type or call at the bottom. | Same switch, concise Today summary and full-width chat. Tap the summary to expand urgent decisions, tasks, calendar and activity. |
| Projects | Keep the same background and switch. Replace Today with New project and a searchable name list. Hover or focus shows a summary, progress and Open project. | Show the project list first. Tap a row to enter. |
| One project | Replace the global layout with the project’s roster, active conversation and collapsible details. The project manager opens first. | Show the project name, pinned roles and threads. Tap a role to open its chat, then the monitor to open details. |
| Computer | Use the pinned preview, then expand inside the app. Keep the project and agent visible. | Open the full viewer from details. Offer fit, zoom, pan and landscape support in the installed app. |

### Entry and return

- Selecting Projects alone cannot start a computer, switch the chat recipient or display a specialist. No automatic entry into the most recent project.
- New project asks for a name and objective. Mentioning a project in Chat retrieves context without navigating. An explicit create request saves it once and returns an Open project card. Creating via the form can open the newly saved project directly.
- A sidebar shortcut, decision card or notification can deep-link to a particular project or specialist. Resolve the owner and project before rendering any work. If access is unavailable, keep the current screen and explain why.
- Back from the viewer restores the same agent. Back from a phone thread returns to its roster. Back from the project restores the list and scroll position. Main chat is always available through the roster. Preserve the draft, scroll position and selection independently for every thread.
- On project close, remove it from active lists, stop future routines after confirmation and retain approved history under the PRD retention rules. Reopening does not reactivate schedules automatically.

### Visual defaults

Use the dark sky treatment on entry, with a daylight option matching the lighter screenshots. Use local gradients without requesting location. The global desktop sidebar takes about 26% of the width. Limit the conversation to about 640 logical pixels. Use translucent cards, generous spacing, high-contrast responses and one compact segmented switch. Use a neutral solid surface in projects so the agent colors and work previews stand out.

On wide desktops, start near 23% roster, 51% chat and 26% details. Below 1050 logical pixels, allow details to overlay the chat. Below 760, use one pane at a time. Treat these as starting points. Verify at 125% text scale and 360 logical pixels, with the keyboard visible, before fixing the breakpoints. Use text and accessible labels for every state shown in color.

## 3. Predetermined roles

The global creator manager owns the cross-project conversation and daily brief. Each project gets one manager. Its objective selects the relevant specialists from the built-in set. No agent-builder, plugin wizard or unrelated empty threads.

| Role | Responsibility | Output visible in chat |
| --- | --- | --- |
| Project manager | Plan, assign work, reconcile blockers and summarize decisions | Milestones, owner decisions and links to work |
| Researcher | Review audience requests, comparable work and evidence | Sources, missing facts and original angles |
| Analyst | Compare similar posts over matching time windows | Results, missing metrics and follow-up dates |
| Social manager | Turn approved facts into different X and LinkedIn drafts | Separate previews and version history |
| Producer | Break a Short into scenes and identify missing inputs | Shot list, timing and creator requests |
| Editor | Assemble, caption, check and revise the cut | Versioned playback, changes and issues |
| Designer | Prepare covers and supporting visuals | Alternatives and selected asset version |

**Example assignments.** Bridge Short opens with manager, researcher, producer, editor and designer. Founder notes opens with manager, social manager and analyst. Audience review opens with manager, analyst and researcher. These are examples of automatic selection. Add another predefined role when the work requires it.

Each roster row shows an avatar, role, latest update, time and attention state. Display needs review, working, unread, blocked or done in words. Pin active roles above the list on phones. Opening a role changes the recipient, visible files, routines, screen and permissions together. Clear the old preview immediately on a switch. A task delegated in Chat and opened in a specialist thread must keep one task ID and one result.

## 4. Computer and browser behavior

The [Grok design article](https://grok.com/news/designing-grok-bot) describes a monitor indicator, pinned preview and full-screen takeover. The following controls adapt that sequence to the creator’s isolation and budget requirements.

| State or action | Required behavior |
| --- | --- |
| Idle | Show the role’s task and files. If there is no computer session, say so. Opening details alone incurs no charge. |
| Working | Highlight the monitor with an accessible status. Show a current action on hover or tap. Start a workspace only for an authorized task that requires one. |
| Monitor or agent header | The monitor toggles details. The name opens role details. Show the authorized screen, current step, milestones, routines, files and tool access. |
| Expand preview | Open the selected role’s computer in viewing mode. Show the project, specialist, connection state and exit control. A frozen frame always displays its time. |
| Browser | Focus the agent’s browser inside its remote environment. If closed, an authorized task may launch it there. Desktop shows the same workspace. Switching between these views never launches the owner’s Chrome. |
| Take control | Wait for confirmed suspension of agent input. Only one owner device may drive this session. Show who has control. Keep credentials out of chat, screenshots and recordings. |
| Hand back | Release human input, recheck the active session, current page and task scope, then resume only the approved step. A sign-in alone cannot approve publication. |
| Exit viewer | While watching, leave the job running. During takeover, keep it paused and surface a pending handback. Preserve the original thread. |
| Connection lost | Mark the frame stale, stop remote input and reconnect the viewer to the existing task. Reconcile task status before permitting another attempt. Never replay an uncertain upload. |
| Stop session | Confirm the target, stop the job, preserve approved outputs and release the workspace. Show what was saved and what remains incomplete. |

**Example.** In Bridge Short → Researcher, the monitor opens a source page. The creator takes control to complete a required login and hands it back. Opening Editor now shows the editing task. Only an explicitly shared source asset can cross from research to editing. The researcher’s browser session stays separate.

A workspace is bound to owner, project, role and task. An inactive chat does not reserve a running machine. Allow parallel work only within the approved budget. The exact hosting provider and remote-control protocol remain implementation decisions.

## 5. Built-in tools and settings

The creator sees **Built-in tools** in the roster footer and account menu. This replaces the manual installation experience shown as Plugins in screenshot 3. The product ships the supported integrations. External account access still depends on provider eligibility, sign-in and task permissions. [Grok’s connection guide](https://docs.grok.com/grok-bot/computer-and-apps) also distinguishes installation and authentication.

| Capability | First use | If unavailable |
| --- | --- | --- |
| Projects, memory, task list, local drafts | Available after owner setup | Keep unsynced work labeled on device |
| Research and browser | Check assignment, allowed sources and cost | Use supplied sources or mark the research incomplete |
| X, LinkedIn, YouTube | Show exact account and requested read or publish scope | Offer labeled imports or private export. Never silently substitute another account. |
| Video, thumbnail, captions, narration | Check available renderer and generation entitlement | Preserve the scene plan and identify the missing capability |
| Model connections | Offer eligible subscription, supported local tool or API path | Wait, switch with consent or cancel. No automatic paid fallback. |
| Local media | Request a specific folder when needed | Allow an explicit file attachment |

Every connection row should display its status, account, last successful use, allowed actions and a contextual action such as Sign in, Reconnect, Review access or Disconnect. After authentication, return to the pending task. Revocation blocks new work and queued actions. Never ask the creator for a plugin URL or server command.

### Settings destinations

| Entry point | Contents in the installed product |
| --- | --- |
| Profile or Ctrl+, | General, appearance, language, time zone, microphone, notifications, input and accessibility |
| Computer | Workspace status, limits, local folder grants, stop, recovery and cleanup |
| Accounts & privacy | Owner devices, revocation, protected connections, private topics, export and erasure |
| Built-in tools | Included capabilities, connected accounts and tool-level access |
| Models & usage | Primary model, optional reviewer, execution location, eligibility, usage and cost blocking |
| Approvals | Separate permissions for read, draft, edit a copy, publish, contact and delete. Default to review. |
| Memory & routines | Current preferences, searchable history, corrections, schedules and pause controls |
| Updates | Version, update status and diagnostics with secrets removed |
| Project settings | Objective, milestones, files, default model, relevant roles and project closure |
| Agent name or settings icon | Role, assigned tools, allowed context, files, computer, routines and narrower permissions |

The [Grok settings guide](https://docs.grok.com/grok-bot/settings-and-notifications) places account, computer, vault, usage and updates at app level. We retain the relevant functions, add the founder’s model picker and omit payment cards, automatic purchases and commercial billing. Each routine belongs to an agent. Show its next run, time zone, last result and pause state. Editing a routine must preserve approval boundaries.

## 6. Acceptance checks for the actual build

1. Open Projects repeatedly, including after restarting with a previous project. No specialist UI appears until a specific project opens.
2. Open Bridge Short from the list and from Chat. Both resolve to the same project. A new empty project starts at Planning.
3. Switch from Researcher to Editor during remote activity. Verify that neither a stale frame nor a file from the previous workspace appears.
4. Exit while watching and while controlling. The first job continues. The second waits for handback. Disconnect a device and confirm that control is revoked.
5. Start a second project using the same specialist. Verify separate memory, browser profile and grants. A shared file requires explicit scope.
6. Start with zero connected accounts. Use local features without installing plugins. Connect one account for reading, revoke it and verify that publishing stays blocked.
7. Review the Windows and Android paths with larger text, keyboard navigation, touch targets and poor connectivity. Verify that a saved draft and its intended recipient survive navigation.
8. Attempt a paid fallback without a budget and an external release with stale approval. Both must stop with a clear explanation.

**Implementation order.** Build main Chat, Projects and the selected-project workspace in milestone 1. Add live specialist conversations in milestone 2, isolated computers and routines in milestone 3, and media, voice and controlled publishing as specified in milestones 4 and 5. No new design sign-off is required to start the first coding task.
