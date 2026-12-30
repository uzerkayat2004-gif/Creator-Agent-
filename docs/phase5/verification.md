# Creator Agent · Phase 5 local review

This is a separate personal review build. Open **build/phase5-review/Creator Agent.exe** from the project folder, keeping the files alongside it. It has a separate workspace and may ask you to sign in. The Android review APK is **build/phase5-android/Creator-Agent-Phase5-arm64.apk**. It is a local test package, signed with a debug key under studio.creator.creator_agent.review5. Do not distribute it as a production release.

## What was exercised

| Check | Evidence | Boundary |
|---|---|---|
| Founder story | Google and ChatGPT each processed one synthetic Main Chat request using real sign-ins. Both saved distinct X and LinkedIn drafts. Both drafts kept the eight-to-three change, omitted the client's invented name and reopened from disk. | Included model quota. No public post. This tests draft persistence, not month-long conversational recall. |
| Short video | Offline Windows narration with real rendered vertical 1080 × 1920 cuts, 30 and 28 seconds, both with AAC audio. | Controlled editing test. Creative quality needs human review. No long render. |
| Source checks | One real public search returned five leads. The companion test used two simulated devices, an actual process restart, resubmission of the same job and the same approval record and return of one result and one decision. | A server restart on the same PC. No physical handset or paid cloud server. No release executed. |
| Access | Default deny, paired devices, later pairing, isolated results, cancellation, in-flight revocation, unlink, erasure, source failure and retry are covered by automated tests. The restricted client test observes the HTTP requests after reopening the vault. | This is a single-owner private service with a single disk writer. No open internet deployment. |
| Recovery | Phone requests wait for the PC, stale decisions fail, offline edits survive reconnect and saved work is not blindly sent a second time. | Automated fixtures. An approval record does not establish a platform receipt. |
| Windows | Isolated review process reached first frame and exited cleanly after a normal quit signal. | Startup smoke check. No changes to the installed app. |

## Run a private rehearsal

1. Start [the companion](../../tool/Start-Phase5-Companion.cmd) on the Windows machine with Node 24 installed. Keep that window open. It listens on the PC itself. Stop it with Ctrl+C. Closing the desktop app leaves the companion running while that window and the computer remain on.
2. In the Windows review app, go to **Settings → Connect a phone** and enter **http://127.0.0.1:18787**. Open **Background source checks** and try a public topic. Review exactly what will leave the device. Use **Refresh status**. Each search has separate consent and may send the public query to Wikipedia twice on a retry.
3. For the USB hardware check, install only the isolated Android APK. When one authorized Android device is connected by USB, use Android platform-tools to forward its local port with `adb reverse --no-rebind tcp:18787 tcp:18787`. This is a local test. The PC needs to stay awake. Use the same address on the phone, generate the pairing code on the PC and enter it on the phone within ten minutes.
4. On the desktop, enable **Allow current phones** in Background source checks. On the phone, refresh access and confirm one public topic. Close just the desktop app. Reload the phone list, reopen the PC app and verify one matching result. Disable phone searches and confirm the phone results disappear while desktop checks remain. This grant is independent of sharing project data.
5. To test ordinary phone chat, review the sync scope and enable **Work from your phone** on the PC. Use a made-up story. Interrupt USB, queue a message, restore the forwarding rule after reconnect and check exactly one reply. Change a draft before approving its previous revision on mobile. The older decision must not authorize the changed draft. Keep posting disabled.
6. Disconnect inside the app when finished and remove your test forwarding rule with `adb reverse --remove tcp:18787`. A forced local disconnect during an outage cannot erase remote records. Keep the companion folder and signing key private. The JSON store contains readable shared records. Unlinking and erasing shared data are separate operations.

## Remaining acceptance work

- Verify the Android hardware flows above, microphone, voice, notifications, cold start and offline recovery. No authorized phone was connected during the desktop review.
- Verify genuine laptop-off operation using an independently hosted, access-controlled service and a private encrypted connection. A USB bridge and a server on this PC both stop being usable when the PC is off. The local service only handles synchronization, scheduled snapshots and opted-in English Wikipedia checks. It cannot perform remote AI production, signed-in browsing, social monitoring, rendering or publishing.
- Finish resumable media transfer, protected backup and restoration on another device, and end-to-end remote cancellation and cost reporting before trusting unattended production. Keep private provider credentials and browser profiles off the companion.
- Run a real 30-day personal trial using a copy of [the private trial log](trial-template.csv). Count a delivery only after opening the artifact or verifying the platform receipt. Track time, interruptions and privacy failures even if the draft is rejected. Keep synthetic runs out of the trial. Use counts only and leave unknown costs blank. Do not commit the filled log.

## Reproduce

Use the local SDK settings in tool/environment.ps1. The Windows review builder is `tool/phase4-review.ps1 -Phase5` with the matching bundled runtime. Android uses `tool/phase5-android.ps1` in a clean staging folder, regenerating the release plugin list and checking the lockfile, APK signature and package name. Run `node --test gateway/test/*.test.mjs` for the service and `flutter test test/phase5_research_test.dart` for the client integration checks. Live model tests are opt-in and consume plan quota. Do not run them as part of unattended test discovery.
