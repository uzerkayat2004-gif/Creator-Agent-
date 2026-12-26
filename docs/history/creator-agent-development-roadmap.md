# Creator Agent development roadmap

**Session 13 · Personal Windows and Android apps · Proposed build order**

Use the [Session 12 PRD](creator-agent-personal-prd.md) for the full acceptance checks. Each numbered task owns the listed requirements. All implementation and device tests are pending.

## Start here

Follow the [interface decisions](creator-agent-interface-spec.md) and [interactive reference](creator-agent-interface-reference.html). Chat and the Projects list share one layout. Only opening a specific project reveals its agent workspace. Ship supported creator tools with the app and request account access when needed.

**The first thing the founder should be able to do is create a project, close the app and come back to it.** Review the design in the installed apps using the five reference screenshots. The first useful AI result follows in task 08.

### Before coding

1. Check the existing toolchain again before installing anything. Git, Python and FFmpeg were found on this PC. Flutter, Android SDK tools and a Visual Studio C++ installation were not located in the initial check.
2. Follow Flutter’s [Windows setup](https://docs.flutter.dev/platform-integration/windows/setup) and [Android setup](https://docs.flutter.dev/platform-integration/android/setup). Check the Flutter SDK, Visual Studio Desktop development with C++ workload and Android SDK. Run `flutter doctor -v` and `flutter devices`. Record any missing components. An emulator can support development until the founder’s phone is connected.
3. Use one Flutter project under `creator-agent/` for Windows and Android. Keep planning documents in `output/`. Target a Windows build and an installable Android APK. Start locally with SQLite. Keep new spending at zero unless the owner explicitly approves a change.

### First coding task · Bridge Short

- Open main Chat. Type “Create a project called Bridge Short to explain how Roman bridges were built.” Support this specific creation request locally and offer the same action through Projects. Both routes use the same project creation logic.
- Save one project ID, its name, objective and separate project conversation. Open it from Projects and the Windows sidebar or Android summary. Check that every entry points to the same record.
- Display **Planning** until milestones exist. Complete three of five agreed milestones and verify 60%. Reopen one, verify 40% and show the reason for the change.
- Leave an unsent message, switch conversations, return and restart the app. Confirm that the project, progress and draft survive on each device. Label work stored only on this device until sync is available.
- Keep unavailable actions clearly disabled. Never show invented agent activity, analytics, costs or successful publishing.

**First review** · Can the founder find the project, see what is blocked and return to the original conversation without losing work? Fix usability issues directly in the app.

## Build sequence

Work in order. Check a task off only after its linked PRD checks pass. Record the tested device, result and remaining gaps.

### M1   Install the app and keep real work

- [ ] **01 · Create a project from main chat**  
  Build Chat, Projects and local project storage. Run the Bridge Short check above on both devices. Keep unsent messages and scroll position per thread.  
  HUB-01 · PRJ-01 · PRJ-02

- [ ] **02 · Show what needs attention**  
  Link each blocker to its task or approval. Check both layouts at 125% text size. Run the ten warm launches per device and the submission timing check in the PRD.  
  HUB-02 · QUA-01 · QUA-02

- [ ] **03 · Limit access to the owner**  
  Before syncing any real data, verify the owner, reject a second identity and test device removal. Separate read, draft, copy edits, publish, contact and delete. Start with spending, external actions and device access off.  
  ACC-01 · SEC-01

- [ ] **04 · Resume setup across devices**  
  Save interview progress per owner. Stop on Android, resume on Windows and confirm distinct founder and YouTube preferences. Sync only the profile at this step. Verify that release and billing are unreachable.  
  ACC-02 · ACC-03


### M2   Turn one founder story into two private drafts

- [ ] **05 · Connect one eligible model**  
  Ask for access when needed. Show which model, account, execution location and cost apply. Block unknown or unapproved costs before sending a request. Confirm which tasks the selected account actually supports.  
  ACC-04 · SEC-02 · SEC-03 · MOD-01 · MOD-02 · MOD-03

- [ ] **06 · Remember the creator’s choices**  
  Save current preferences separately from past decisions. Correct one preference and verify the old one stays historical. Exclude private facts from publishable material and unnecessary provider input.  
  MEM-01 · MEM-02 · MEM-03 · MEM-04

- [ ] **07 · Coordinate work from one chat**  
  Let the manager route a task to the correct project and social thread. Show the same work and due date from either conversation. Ask for clarification when the project is ambiguous.  
  HUB-03 · HUB-04 · PRJ-03 · ROL-01 · ROL-03

- [ ] **08 · Draft, revise and repeat**  
  Capture a real founder note. Generate different X and LinkedIn drafts. Change one and preserve the other. Run T1 on a second promotion and compare the angle against prior content. Keep everything private.  
  TXT-01 · TXT-02 · TXT-03 · TXT-04


### M3   Deliver a morning brief with Windows switched off

- [ ] **09 · Sync work and track changes**  
  Sync versioned projects, messages and files. Surface conflicting edits, activity and blockers. Inspect work, close and reopen a project, then verify export and erasure.  
  PRJ-04 · PRJ-05 · SEC-04 · SEC-05 · QUA-03 · HUB-05

- [ ] **10 · Read channel evidence**  
  Register the exact account for each channel. Test read access or an explicitly labeled import. Show missing metrics, timestamps and expired access separately. Keep publishing disabled.  
  ACC-05 · PUB-01 · PUB-02

- [ ] **11 · Run scheduled jobs remotely**  
  Schedule one prompt in the owner’s time zone. Deduplicate triggers, handle lost connectivity, pause and retry. Deliver once on Android. Show a blocked task when its provider runs only on Windows.  
  JOB-01 · JOB-02 · JOB-03 · JOB-04 · JOB-05 · MOD-04 · TXT-05

- [ ] **12 · Isolate each specialist’s work**  
  Open two separate browser workspaces. Verify remote viewing, tool limits and folder boundaries. Keep personal Chrome separate. Make local help optional. Implement shutdown before any metered run, then verify it again in task 14.  
  BOX-01 · BOX-02 · BOX-03 · BOX-04

- [ ] **13 · Report results and suggest the next move**  
  Run T2. Show available results for X, LinkedIn and YouTube with evidence gaps visible. Schedule day-one, day-seven, weekly and monthly reviews. Use audience feedback, comparable creators and original experiments. Improve the three active projects before proposing a fourth.  
  BRF-01 · BRF-02 · BRF-03 · BRF-04 · BRF-05 · ROL-02 · MEM-05 · RES-01 · RES-02 · RES-03 · RES-04 · RES-05


### M4   Produce a private history Short from Android

- [ ] **14 · Prepare the production workspace**  
  Check model assignments after switching devices. Separate local and remote availability. Test cancellation, timeout, cleanup and cost reporting with T5 before using metered resources.  
  MOD-05 · BOX-05

- [ ] **15 · Produce a reviewable cut**  
  Choose production depth, verify sources and plan scenes. Render a version with narration, captions and thumbnail. Change one scene, preserve the previous cut and check the output against the PRD.  
  ROL-04 · ROL-05 · VID-01 · VID-02 · VID-03 · VID-04 · QUA-04

- [ ] **16 · Revise by voice with Windows off**  
  Run T3. Start a call from Android, interrupt and reconnect, then request one spoken change to a 45-second Short. Review the new private render on the phone. Record local-only success separately.  
  VOX-01 · VOX-02 · VOX-03 · VOX-04 · VOX-05 · VID-05


### M5   Enable public actions one destination at a time

- [ ] **17 · Prove approvals and recovery**  
  Use a test destination. Bind approval to the account, exact content version, visibility and time. Test an expired rule, a stale approval and a missing receipt. Run T4 and verify no duplicate release.  
  REL-01 · REL-02 · REL-03 · REL-04 · REL-05 · QUA-05

- [ ] **18 · Verify each publishing route**  
  Test X, LinkedIn, YouTube and audience replies separately. Show the final preview. Only attempt a live action with explicit authorization. Verify the result at the destination and record the receipt. Keep unsupported routes marked manual or pending.  
  PUB-03 · PUB-04 · PUB-05

## When to replace the existing tools

After task 08, compare both workflows over three mornings. Use a founder story, a repeat promotion and a story containing a private detail. Include time spent gathering context and correcting drafts.

| Measure | Proposed decision |
| --- | --- |
| Effort | Reduce active minutes or app switches on at least two mornings. |
| Quality | Preserve accuracy, voice and originality. Check that both later runs use prior feedback. |
| Control | Keep private details out of drafts and prevent every unauthorized action. |
| Replacement | Retire each existing tool only when its own workflow succeeds repeatedly. A successful draft alone leaves publishing unverified. |

Keep team accounts, live production, sponsorships, payments and camera sharing outside this personal build. Record any blocked integration by capability so the rest of the app can progress.
