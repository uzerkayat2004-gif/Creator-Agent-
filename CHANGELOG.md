# Changelog

## 0.18.0+2040 · Phase 5 personal build

- Bring the research, editing, release review and recovery work into the installed Windows app.
- Pair a phone with the private companion. Desktop owners can grant and revoke access to public source checks separately from project sharing.
- Resume work across restarts, inspect server results and cancel checks. The local companion requires a running computer. Hosting is optional and stays disabled.
- Keep model calls and publication out of the restricted companion. Test draft persistence using opt-in live model checks and repeatable offline fixtures.

## 0.17.1+38 · Windows local build

- Questions about what is winning, most watched or trending now are always looked up, on every platform you name. What could not be checked is said, and figures or winners no source backs are left out.
- Views, scores and likes from different platforms are never turned into one overall winner.
- Every result is checked by itself: subject, date, length and views. “This week” starts on Monday in your time zone; “the last seven days” ends now.
- Saved results are read correctly in Main Chat and in projects with approved access. Zero, missing and old figures are told apart.
- The morning brief takes projects and platforms in turn, two a day, and names the ones still waiting.

## 0.16.6+33 · Windows local build

- Includes the 0.16.5 project sidebar, optional Researcher, first-message morning brief and voice call changes.
- In a project's manager chat, try “New short: Roman bridges” or “New item: Launch notes”. To resume an item, select it in the sidebar or type “Revise item: Roman bridges”. Start Goal also distinguishes new content from a revision. A new item has its own scenes, references, covers and versions.
- Project X and LinkedIn drafts keep separate revision histories. Existing unassigned Main Chat posts stay in their original library.
- The optional Researcher can use public search tools. A comparison of approved links records excerpts, source links and potentially conflicting numbers for review. It never marks an excerpt as a verified fact.
- To let a project manager use saved counts on this device, say “Allow local metrics for YouTube”, “Allow local metrics for X” or “Allow local metrics for LinkedIn”. One channel per project for up to 30 days. “Review local metrics” checks recent saved observations. “Revoke local metrics” ends that access. This does not grant live access to social accounts.
- Review mode covers the outgoing chat payload. Pausing scheduled work leaves manual chat available. Stopped replies and forgotten details are checked before saving. A browser action cannot establish publication, and a voice track cannot establish a video render.

## 0.16.2+29

- Simpler interface: the Activity page, search button, "Your work" card and brief buttons are gone; the app logo opens Settings; a clearer browser icon.
- The morning brief now arrives with your first message of the day instead of at a set time.
- Projects have a left sidebar listing their items, and a one-line header.
- Settings are grouped into Accounts, Phone, Safety and App; technical tools moved to Troubleshooting.

## 0.16.1+28

- Adding an ElevenLabs key now says exactly why a key fails (key ID instead of key, missing key permissions, rejected key, no connection). The key is checked before it is saved, and a saved key is no longer removed when ElevenLabs is briefly unreachable.

## 0.16.0+27

- One manager per workspace, with separate content items and versions; older projects move over with a backup.
- Fixes from the engine repair: project and memory privacy, interrupted-action recovery, account changes, phone requests, long-term memory and tool selection.
- ElevenLabs: add a key in Settings > Voice for natural voiceovers with matching captions and for live calls that ask your manager.

## 0.15.3+26

- Minimizing keeps Creator Agent in the taskbar. It used to hide in the tray, which looked like the app had closed. The X button still hides it in the tray, and now says so the first time.

## 0.15.2+25

- A plain greeting such as "hey" now goes to the AI. It used to get an instant ready-made reply naming your next task.

## 0.15.1+24

- Pick the model and its thinking level in the message box. ChatGPT and Google models are in one list, each model once.
- X opens in the app's browser. Sign in buttons for X, LinkedIn, YouTube and other sites appear in chat, and sign-ins are saved.
- Updates download only the app (about 15 MB) unless the bundled programs changed.

## 0.15.0+23

- The engine is built into the app. OpenClaw and its server are gone, so nothing has to start before you can chat.
- Requests are saved before they run, survive a restart and are not repeated.
- X and LinkedIn drafts keep every version, and changing one leaves the other alone.
- Data is backed up and checked before an upgrade. Restore is in the app.
- Link a phone for tasks, approvals and requests. Off by default.
- Voice calls, grouped notifications, pause all work, second opinion from your other plan.
- Each agent has its own browser sign-ins by default and cannot press public buttons.
- The first screen appears faster. The sky's grain texture held it back by up to several seconds.
- Smoother scrolling, and separate morning, day, evening and night skies.
- Share one folder with a project. Agents work on copies and never change your originals.
- Posting rules: choose which routine posts may go out without asking. They have no effect until posting is connected.
- Report a wrong post: everything waiting for that channel is held. The live post is never changed.
- Choose the days of the weekly and monthly reviews.
- A project whose milestones are all done is suggested for archiving.
- Read a channel number from a screenshot. It is saved only after you confirm it.
- The activity history can be searched and shows who, result and cost.
- Ideas opens from the quick actions menu, not only from an empty chat.
- Draft a reply to a viewer comment. It is never sent for you.
- The weekly and monthly reviews list logged posts and open work.
- A project with a waiting approval cannot be archived until you decide it.
- Fixed: a dismissed idea came back the next time Ideas opened.
- Fixed: a preference for today only no longer replaces the lasting one.
- Fixed: Accept on an idea refused every idea as a repeat of itself.
- Source files are grouped into `engine`, `tools`, `data`, `platform` and `ui`.

## 0.14.2+22

- Windows releases split into an app component and a runtime component. The app zip holds the Flutter executable, DLLs, assets, OpenClaw plugin, and docs. The runtime zip holds Node, OpenClaw, Python, Playwright, Piper, and media engines, identified by a content hash in `MANIFEST.json`.
- Installed engines live in a shared `runtime-<hash>` folder. An app update does not rewrite that folder unless the required runtime hash changed.
- **Settings → Updates** downloads the app zip, shows size and progress, verifies SHA-256, and swaps on restart after one click. The runtime zip downloads only when its hash differs. Nothing installs without that click.
- The release script always writes `Creator-Agent-App-<version>.zip`. It rebuilds the runtime zip only when the runtime hash changes, and reuses the cached zip otherwise. The full installer remains available for fresh installs and can fetch the runtime zip from the release.
- GitHub Releases publish the app zip, runtime zip, installer, update manifest, APK, and `SHA256SUMS`. Android updates stay an APK.
- Windows executables take the sparkles icon from `windows-version.res`. The release build no longer passes `/win32res` and `/win32icon` together. In-app updates refresh Apps & features, `Uninstall.exe.config`, and docs, and they remove superseded `runtime-*` folders.
- Packaging keeps runtime folders such as `yaml/dist/doc` and checks that the OpenClaw entry loads before the zip is written. Upgrades can overwrite hidden `current.txt`. Windows verify quotes the OpenClaw script path. Closing Models cancels provider status timers.

## 0.14.1+21

- Windows installer path-length failures are blocked at build time, and setup writes `%TEMP%\CreatorAgentSetup.log`.
- Bundled OpenClaw keeps `data/openclaw/openclaw.mjs` as a shim that loads `node_modules/openclaw/openclaw.mjs`, so `./dist` resolves beside the package.
- Release and verify scripts fail unless `node openclaw.mjs --version` succeeds and `dist/entry.(m)js` exists. Windows verify starts the local engine and checks its loopback health endpoint.
- The local engine starts on launch, waits for health, restarts with backoff, and picks a free port if 19489 is taken.
- Models no longer opens with an OpenClaw Gateway step. Local engine status, Restart, and Copy logs live under Advanced / Diagnostics. If the engine stays down after retries, the home screen shows a small status and Fix it.
