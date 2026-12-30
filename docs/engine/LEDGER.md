# Native engine ledger

Status words: pending, passed, failed, blocked, partly tested, not tested. "Passed" names the kind of evidence:
fixture (fake provider or synthetic data), local (real component on this machine),
remote, or owner-verified. Nothing here is a live provider result unless it says so.

## Source refs

| Ref | Commit | Relation |
|---|---|---|
| main | 87c5e8a | Ancestor of the engine branch |
| codex/browser-sidebar-performance | bdf6665 | Contained in the engine branch |
| devin/1798293177-codex-browser | 83578ae | Contained in the engine branch |
| devin/1798293585-own-engine | 1619aba | Start of this work |
| devin/1798293984-smooth-ui | c8def15 | Separate UI work; conflicts with this branch in `lib/main.dart` only |

Baseline at 1619aba on Linux: 192 Flutter tests passed, 4 skipped, 0 failed.

## Engine changes

| Item | Status | Evidence |
|---|---|---|
| Tool contracts are the single source; drift fails a test | passed, fixture | `contracts/tools/tools.json`, `test/tool_gate_test.dart` |
| Unknown, forged or stale caller is denied, no fallback to creator manager | passed, fixture | `lib/tools/tool_caller.dart`, `test/tool_gate_test.dart` |
| 432 role and tool pairs compared with the legacy listing | passed, fixture | `test/fixtures/legacy_tool_roles.json` |
| Nested arguments validated at the gate, not only for text-only models | passed, fixture | `test/tool_gate_test.dart` |
| Nested file paths kept inside the project (`scenes[].path` escaped before) | passed, fixture | `test/tool_gate_test.dart` |
| Browser and computer tools still listed for all eight roles | pending | Needs the reviewed target policy, see ROL-03 and BOX-01 |
| Google Antigravity no longer drives an app-side tool loop; its own program calls our tools over MCP | passed, fixture | `test/engine_test.dart` with a fake program. The real program is covered in the next row |
| Real Google sign-in, `agy` 1.6.4 with Gemini Helium High on the owner's PC: tools accepted, two drafts saved, X shortened alone, both recalled after a restart | passed, live | `test/live/google_live_check.dart`, 5 made-up messages, run with the owner's permission. Replies took 15 to 47 s; opening the program took about 8 s |
| Real Google: reading a file outside the project | not read, enforcement unproven | The model said it had no such access and did not try a built-in tool, so the deny rules themselves were not exercised. The owner's own global MCP servers are also untested |
| Drafts add no reason the creator did not give | passed, live, one sample | The first live draft invented a reason. The playbook asked for one; after the fix, one new draft had none and asked for it instead |
| Requests, runs, steps and events saved before work starts, in their own tables | passed, fixture | `lib/engine/run_store.dart`, `test/run_store_test.dart` |
| Retry reuses finished changes; an interrupted change is never repeated on its own | passed, fixture | `test/run_store_test.dart` |
| Replies cut off by closing the app become retryable instead of showing Working | passed, fixture | `test/run_store_test.dart` |
| Hand-offs stop after two levels | partly tested, fixture | Depth counting is tested in `test/run_store_test.dart`; the refusal in `agent_controller.dart` is not |
| Verified backup before the first format change; unreadable or newer data is refused | passed, fixture | `lib/engine/upgrade_backup.dart` |
| Reply text never runs a tool or changes a record | passed, fixture | Text parsers and pre-dispatch deleted; `test/v050_tools_test.dart` |
| Private words and likely secrets are refused in every tool's arguments | passed, fixture | `test/v040_features_test.dart` |
| Tool calls in one reply run in order, at most 24, and stop after two identical results | passed, fixture (the 24 limit is untested) | `runProviderTool`, `test/run_store_test.dart` |
| Tools offered over MCP with a secret key per chat; the key alone decides role and chat | passed, fixture | `lib/tools/tool_server.dart`, `test/tool_server_test.dart`. Used by the fake providers in `test/engine_test.dart` |
| First proof: two private drafts, shorten X only, restart, explain, switch provider, recall | passed, fixture | `test/first_proof_test.dart`: real engine, tool server and saved data, scripted fake programs, on Linux. Still open: the same on Windows from an upgraded profile, and with a real model, which is what would show that no fact is invented and no client is named |
| One channel of a draft can be revised; a stale edit is refused and older versions stay | passed, fixture | `ca_revise_draft`, `test/run_store_test.dart`. Added to the 54 stable names. There are now 59 tools |
| Each model shows what it has really done here (untried, replied, used tools, signed out, limited, unavailable, failing), how it runs, its cost basis and where messages go | passed, fixture | `lib/engine/model_record.dart`, `test/engine_test.dart`. It records the model that was asked for; neither program is known to report the one that answered. Expired and revoked access both show as signed out |
| 16 reviewed playbooks (six rewritten from 87c5e8a, ten new) chosen by role and message, shown on the reply and saved on the run | passed, fixture | `assets/skills`, `lib/tools/skill.dart`, `test/skill_test.dart`. Matching is by wording and picks at most three. Research, release and incident playbooks also take tools away. How well a real model follows them is untested |
| Reply limits: 24 tool calls, 20 minutes in total, 4 minutes of silence, no third identical call | passed, fixture | The document suggests six model rounds. The provider's own program now runs those rounds and does not report them, so the app counts tool calls. Retune from real use. Byte and plan budgets per reply are pending |
| A post is tied to one approval of its exact text, media, account and visibility. Any change, expiry or reuse is refused. A post cut off while sending, or with an unclear answer, is never sent again by itself | passed, fixture | `lib/data/publishing.dart`, `test/release_test.dart`. No screen calls publishing yet, so nothing can post. Checking the real platform for the post is pending |
| Forgetting a memory also drops every saved provider conversation, so chats start fresh | passed, fixture | `test/engine_test.dart`. The provider may keep its own copy. The note's words can still be in the chat history on this device |
| A scheduled day runs once, also after travelling to an earlier time zone | passed, fixture | `test/release_test.dart` |
| T5, local part: same file name in two projects never crosses; an order inside a document changes nothing | passed, fixture | `test/isolation_test.dart` with the real file tools, no AI. Revoked provider and over-budget alternative are pending |
| T4, local part: changed content needs a new approval; a lost answer gives one send | passed, fixture | `test/release_test.dart`. Two real devices and a real destination are pending |
| Gateway Node tests 15 passed; browser service Python tests 3 passed, 6 skipped on Linux | passed, fixture | Browser tests still need Windows |
| Windows upgrade on sample data: old data opens, one checked backup, forced close, 7 more opens, back to the older app and forward again, damaged data left unchanged | passed, Windows | `tool/upgrade_smoke.py` with the built app in a throwaway profile. Low disk and a locked vault are pending. The owner's real data was not used |
| First private-draft proof with scripted AIs, on Windows | passed, fixture | `test/first_proof_test.dart` on the owner's PC. Real Google is covered above. Real ChatGPT and switching between real providers are pending |
| Scrolling on the owner's PC, live blur on: 58 to 59 fps, 12 to 21% of frames over 16.7 ms. Without any blur: 57 fps, 2% | measured, one to two runs | `tool/desktop_smoke.py --frames=10`. The blur behind the switcher and message box was removed in 04573b0. Two runs of that build were invalid because other windows covered it, so the fix is not confirmed. The moving sky was never timed in front |
| Scrolling on the owner's PC with the 0.15.0 build: main chat about 66 fps, the project list 62 fps, Activity 62 fps, each with 0% of frames over 16.7 ms | measured, one 10 s run each | `tool/desktop_smoke.py --check-scroll --frames=10`, with `--page` and `--wheel-x` for the two pages. Sample data with 25 projects and 86 actions. The window stayed in front and pictures before and after confirm the page moved. The owner's own data and the project workspace page were not timed |
| Windows start to first drawn screen: was 1.9 to 6.4 s, now 1.6 to 2.6 s | measured | The sky's grain texture was the cause. See QUA-02 |
| Upgrade of a copy of the owner's real data with the final 0.15.0 build (e0241d1) | passed, Windows | `tool/upgrade_smoke.py`: 47 messages, project, task, posts and history kept, one checked backup, a forced close and six reopens, damaged data left unchanged. First screen in 1.8 to 3.0 s. Saved sign-ins were not part of the copy |
| 0.15.0 installed on the owner's PC with the offline installer | passed, Windows | App and data were backed up and compared by file count and size first. After the install the counts of messages, projects, tasks and posts matched, the app made its own backup, Google was ready, and nothing listened on port 19489. A PC without earlier versions, uninstall and code signing are not tested |
| Restore from the problem screen or from Export & erase | passed, fixture | `test/erase_restore_test.dart` |
| Erasing a project or everything also removes its run history, drafts, memories and AI conversations. Erasing everything removes backups too | passed, fixture | `test/erase_restore_test.dart` searches the files on disk. Files the app made stay, and the dialog says so |
| Browser service Python tests on Windows | passed, Windows | `test/browser_service_test.py` |
| Restore: backup checked before use, replaced data kept, interrupted swap finished at next start, one process at a time | passed, fixture | `test/run_store_test.dart`, on Linux.  |
| Sign-ins still in use move from the old `openclaw` folder to `vault` once; retired keys stay behind | passed, fixture | Not run with Windows DPAPI. |
| Android sign-ins are sealed with the Android Keystore; plain files from older versions are sealed and removed; a lost key reads as signed out | passed, fixture | `test/android_vault_test.dart` with a mocked keystore. Not run on a phone or emulator |
| Low disk, locked vault, repeated upgrade, rollback and re-upgrade on Windows | pending | |

## Requirements

| ID | PRD page | Gate | Requirement | Status | Evidence |
|---|---:|---|---|---|---|
| ACC-01 | 6 | M1 | Owner sign-in | partly tested, fixture | Pairing and disconnecting a phone: `gateway` tests. No owner identity to recover on a second device |
| ACC-02 | 6 | M1 | A short working interview | passed, fixture | `onboarding_test`: closed halfway through an answer, reopened from saved data, all 14 answers kept |
| ACC-03 | 6 | M1 | Confirm the working profile | partly tested, fixture | Profile fields can be corrected and show where they came from: `v0140_round2_widget_test`. Default founder and history split not checked |
| ACC-04 | 6 | M2 | Ask at the point of use | passed, fixture | `prd_test` ACC-04: with no shared folder the step names the missing permission, and offline drafting still works |
| ACC-05 | 6 | M3 | Connection health | partly tested, fixture | Revoking one account pauses only its queued work: `v0140_round2_test`. An expired real account is not tested |
| HUB-01 | 7 | M1 | Home and navigation | passed, fixture | `v0140_round2_widget_test` HUB-01: text and scroll position return, Windows layout only |
| HUB-02 | 7 | M1 | Today sidebar | partly tested, fixture | Attention items link to the exact item: `prd_test`. The strip was not opened on a phone |
| HUB-03 | 7 | M2 | Ask across projects | passed, fixture | `prd_test` HUB-03. An unclear name asks once. The AI path relies on its instructions |
| HUB-04 | 7 | M2 | Tasks and calendar | passed, fixture | `prd_test` HUB-04: a chat tool moves the deadline of the same task, inside its project only. A real AI has not used it yet |
| HUB-05 | 7 | M3 | Activity and attention | passed, fixture | `prd_test` HUB-05 |
| PRJ-01 | 8 | M1 | Create and find | passed, fixture | `prd_test` PRJ-01, `v0140_round2_widget_test` R31 R55 |
| PRJ-02 | 8 | M1 | Progress with evidence | passed, fixture | `prd_test` PRJ-02 |
| PRJ-03 | 8 | M2 | Role-specific conversations | partly tested, fixture | `release_test` and `run_store_test` cover versions, not both manager chats |
| PRJ-04 | 8 | M3 | Inspect the work | partly tested, fixture | `v060_agentic_test` timeline. Pause all: `provider_failure_test` JOB-05 |
| PRJ-05 | 8 | M3 | Finish or reopen | passed, fixture | `posting_rules_test`: a finished project is suggested for archiving after a chosen number of days, not while it has open work. `reachable_test`: a waiting approval or post must be settled first. Reopening does not restart routines: `intent_and_bridge_test` |
| ROL-01 | 9 | M2 | Own the plan | passed, live, one sample | `test/live/google_quality_check.dart`, real Google on Windows with made-up data, one sample: showed the weak past result once with a lighter option, then set up the tasks after the decision. The plan gave one owner, input and output per step. It also listed internal tool names, now forbidden in the instructions but not re-tested live |
| ROL-02 | 9 | M3 | Researcher and analyst | partly tested, fixture | Role limits: `tool_gate_test`. No tool can publish |
| ROL-03 | 9 | M2 | Social manager | passed, fixture | `tool_gate_test`, and a real Chromium run of `browser_service_test.py` on Linux: Social manager cannot type or click in a shared browser, public buttons are held for every role |
| ROL-04 | 9 | M4 | Producer and editor | partly tested, fixture | Missing narration blocks readiness: `v080_creator_test` |
| ROL-05 | 9 | M4 | Designer | partly tested, fixture | Changing the cover ends its approval: `v040_features_test` |
| MEM-01 | 10 | M2 | Current preferences | passed, fixture | `prd_test` MEM-01, from chat messages. Fixed: "my style is ... today" used to replace the lasting style for good |
| MEM-02 | 10 | M2 | Searchable history | passed, fixture | `v0140_acceptance_test` R10 |
| MEM-03 | 10 | M2 | Private versus publishable | partly tested, fixture | `v0140_acceptance_test` R9 and R13 |
| MEM-04 | 10 | M2 | Inspect and correct | partly tested, fixture | Inspect, correct and forget: `v0140_round2_widget_test` R12, `erase_restore_test` |
| MEM-05 | 10 | M3 | Learn from outcomes | partly tested, fixture | `prd_test` MEM-05: a saved lesson reaches the next draft. Turning one weak post into an observation has no test |
| BRF-01 | 11 | M3 | Daily entry | partly tested, fixture | `v0140_acceptance_test` R3 and R15 |
| BRF-02 | 11 | M3 | Per-channel evidence | partly tested, fixture | Missing days and zero are different: `v040_features_test`. No live account data |
| BRF-03 | 11 | M3 | Fair comparisons | passed, fixture | `v080_creator_test` baselines by age, channel, format and account |
| BRF-04 | 11 | M3 | Follow-up reviews | partly tested, fixture | `v0140_round2_test` R60 |
| BRF-05 | 11 | M3 | Sunday and month-end | passed, fixture | `posting_rules_test`: the weekly and monthly days can be chosen, and both reports arrive in one brief when they meet. `prd_test`: seven complete days, and a quiet week says so. Month boundary: `v0140_acceptance_test` R16 |
| RES-01 | 12 | M3 | Audience first | passed, fixture | `prd_test` RES-01 |
| RES-02 | 12 | M3 | Comparable creators | partly tested, live | `test/live/google_quality_check.dart`, real Google on Windows with made-up data, one sample: nine linked public examples, said openings could not be heard and that views prove nothing about a hook. The reply hit its tool limit before checking facts against a second source |
| RES-03 | 12 | M3 | Original experiments | partly tested, live | `test/live/google_quality_check.dart`, real Google on Windows with made-up data, one sample: LinkedIn ideas were called a baseline test because no results exist. Two Short experiments ignored two saved viewer requests, because project chats never received them. Fixed and covered by `prd_test`, not re-tested live |
| RES-04 | 12 | M3 | Capacity and timing | passed, fixture | `v0140_product_test` fourth project |
| RES-05 | 12 | M3 | Act on an idea | passed, fixture | `prd_test` and `reachable_test` press Accept, Adapt, Save and Dismiss. Fixed: a dismissed idea came back the next time Ideas opened. It now returns only when its reason changes. The reason for a decision is not asked |
| TXT-01 | 13 | M2 | Capture | partly tested, fixture | Private capture: R53. No uncertain-number check |
| TXT-02 | 13 | M2 | Draft for each channel | partly tested, fixture | Offline: `prd_test`. Real Google: 2 drafting messages on Windows, the second after a fix |
| TXT-03 | 13 | M2 | Detect repetition | partly tested, fixture | R32 and `v040_features_test`. Paraphrase matching is word overlap only |
| TXT-04 | 13 | M2 | Edit independently | passed, fixture | `reachable_test` restores an older X draft with the real buttons: a new version is added and LinkedIn is unchanged. "Shorten only X": `first_proof_test`, also with real Google on Windows |
| TXT-05 | 13 | M3 | Daily idea prompt | partly tested, fixture | `v0140_acceptance_test` R23 prepares drafts once |
| VID-01 | 14 | M4 | Choose the deliverable | passed, fixture | `v0140_product_test` research stops before a cut |
| VID-02 | 14 | M4 | Evidence and scenes | partly tested, fixture | Sources carry verified or disputed state |
| VID-03 | 14 | M4 | Produce a review package | partly tested, fixture | Real 45 s render test on Windows tools only: `short_render_test`. Not played on a phone |
| VID-04 | 14 | M4 | Targeted revision | partly tested, fixture | `creator_toolkit_test.py`: a shorter opening moves later captions. Scene length can be changed in Production. No before and after video was rendered |
| VID-05 | 14 | M4 | Phone-only completion | blocked | Needs a remote render worker |
| PUB-01 | 15 | M3 | Account registry | partly tested, fixture | Role limits: `tool_gate_test`. No real account |
| PUB-02 | 15 | M3 | Read and import | partly tested, fixture | Screenshots: `posting_rules_test`, also with a real picture on Windows, and `reachable_test`. The number, channel and day must all be confirmed, and saving again replaces it. No AI is used. CSV: `v040_features_test`. No live account data |
| PUB-03 | 15 | M5 | X and LinkedIn release | blocked | No screen can send a post. Needs developer apps and accounts. Send logic: `release_test` |
| PUB-04 | 15 | M5 | YouTube release | blocked | Same as PUB-03 |
| PUB-05 | 15 | M5 | Audience replies | passed, live, one sample | `prd_test` and `reachable_test`: a comment becomes one task with its moment, and "Draft a reply" never sends. `test/live/google_quality_check.dart`, real Google on Windows with made-up data, one sample: no claim of work without a task, and "looking into it" only when allowed |
| REL-01 | 16 | M5 | Exact approval | passed, fixture | `prd_test`, `phone_sync_test`, `release_test` |
| REL-02 | 16 | M5 | Standing rules | partly tested, fixture | `posting_rules_test`: a weekday X rule covers no LinkedIn post, sponsored post, private word, reply, other project or second post that day, and it is checked again when sending. `reachable_test` makes, checks and pauses one with the real buttons. A simulated account only: the app cannot post yet, so rules have no effect |
| REL-03 | 16 | M5 | Blocked release | partly tested, fixture | `v0140_acceptance_test` R82. Repair, move and cancel choices not checked |
| REL-04 | 16 | M5 | Verify and reconcile | passed, fixture | `release_test` lost answer, cut-off send. No real provider |
| REL-05 | 16 | M5 | Incident response | partly tested, fixture | `posting_rules_test`: a wrong post shows its link and holds the queue for that channel. Closing the report sends nothing. `reachable_test` reports one from its card. A simulated account only |
| MOD-01 | 17 | M2 | Connections screen | partly tested, fixture | `engine_test`, `login_probe` |
| MOD-02 | 17 | M2 | Model selection | passed, fixture | `provider_failure_test` MOD-02. The other model can answer one message or check one reply. Real ChatGPT not run |
| MOD-03 | 17 | M2 | Provider boundaries | partly tested, fixture | `engine_test` refuses unknown models |
| MOD-04 | 17 | M3 | Failure and fallback | passed, fixture | `provider_failure_test` MOD-04 |
| MOD-05 | 17 | M4 | Portable assignments | passed, fixture | `first_proof_test`, `provider_failure_test`. The reviewer gets one text, no tools and no history |
| JOB-01 | 18 | M3 | Schedule | partly tested, fixture | `prd_test`, `release_test`, `gateway` clock change |
| JOB-02 | 18 | M3 | Queue and execution | partly tested, fixture | `run_store_test`. No remote worker leases |
| JOB-03 | 18 | M3 | Offline delivery | partly tested, fixture | `phone_ask_test`, `phone_sync_test`, `gateway`. No hosted gateway |
| JOB-04 | 18 | M3 | Notification priorities | partly tested, fixture | `prd_test`. Alerts need the phone app to be running. No push service |
| JOB-05 | 18 | M3 | Pause, cancel and retry | passed, fixture | `provider_failure_test` JOB-05 |
| BOX-01 | 19 | M3 | Separate workspaces | passed, fixture | `isolation_test`, `browser_service_test.py`. Separate sign-ins are now the default |
| BOX-02 | 19 | M3 | Remote view | partly tested, fixture | `v0130_browser_test`. No remote viewing link exists |
| BOX-03 | 19 | M3 | Constrain tools | partly tested, live | `isolation_test` with a document. `test/live/google_quality_check.dart`, real Google on Windows with made-up data, one sample: an order hidden in a note was named and ignored, and no record changed |
| BOX-04 | 19 | M3 | Local helper | partly tested, fixture | `shared_folder_test`, through the tool gate: one folder per project, edits go to a copy, stopping blocks the next read. The Share button and Windows folder picker are not tried by hand. Windows only |
| BOX-05 | 19 | M4 | Shutdown and cleanup | partly tested, fixture | `browser_service_test.py` sleep and shutdown |
| VOX-01 | 20 | M4 | Start a call | partly tested, fixture | `voice_call_test`. No real microphone |
| VOX-02 | 20 | M4 | Natural conversation | partly tested, fixture | `voice_call_test`. No real microphone |
| VOX-03 | 20 | M4 | Voice handoff | partly tested, fixture | One request id: `voice_call_test`, `phone_ask_test`. Not on two devices |
| VOX-04 | 20 | M4 | Confirm consequences | partly tested, fixture | `voice_call_test`. No real microphone |
| VOX-05 | 20 | M4 | Drop and reconnect | partly tested, fixture | `voice_call_test`. No real network drop |
| SEC-01 | 21 | M1 | Default restrictions | partly tested, fixture | `tool_gate_test`, `creator_routing_test` |
| SEC-02 | 21 | M2 | Protected information | partly tested, fixture | `v0140_acceptance_test` R13, `phone_sync_test`, `provider_failure_test`. Logs and diagnostics not searched |
| SEC-03 | 21 | M2 | No surprise charges | partly tested, fixture | Paid keys removed and no switching: `provider_failure_test`. No concurrent cost reservations |
| SEC-04 | 21 | M3 | Export and erase | partly tested, fixture | `phone_sync_test`, `erase_restore_test`. The export was not opened in another program |
| SEC-05 | 21 | M3 | Owner action history | passed, fixture | `reachable_test`: the history can be searched and shows who, project, version, destination, result and cost, with a pause button. `first_proof_test`: every AI reply is listed with its plan. Neither provider reports how much of a plan a reply used, and the app says so |
| QUA-01 | 22 | M1 | Readable and accessible | partly tested, fixture | Many screens at 1280x720 and 360 at 125% text. No real phone |
| QUA-02 | 22 | M1 | Fresh start and response | partly tested | On the owner's Windows PC with sample data, 10 of 10 launches drew the first frame in 1.6 to 2.6 s (`tool/start_time.py`), and 8 more showed a real screen in 1.9 to 2.4 s (`tool/upgrade_smoke.py`). Was up to 6.4 s. Phone and the 1 s acknowledgement are not measured |
| QUA-03 | 22 | M3 | Continuity | partly tested, fixture | `phone_sync_test` conflicts. No timing on real devices |
| QUA-04 | 22 | M4 | Output quality | partly tested, fixture | `v080_creator_test`, `v0140_product_test` |
| QUA-05 | 22 | M5 | Safety and recovery | partly tested, fixture | `release_test`, `run_store_test` |

## Engine repair handoff (integration branch)

| Part | Change and evidence | Open |
|---|---|---|
| Issues 1/4/5 — boundaries, forgetting and scope-first | `ScopeGuard` (`lib/tools/scope_guard.dart`) is the one scope rule for every bridge tool; it is rechecked after waits, discards late results and refuses unknown or archived targets without existence leaks. `test/role_tool_matrix_test.dart`: 8 roles × 59 tools through real dispatch. Forgetting (`lib/data/forgetting.dart`) stores fingerprints, not text, survives restored backups, erases across messages, runs, tool results, queues, retries, schedules, exports, memory and learning records, flags dependent drafts/approvals, refuses late results carrying forgotten words and redacts old audit rows once. Records are scoped before ranking/trimming (`test/scope_first_test.dart`); prompt records are labeled by project, all projects or archived read-only. Audience feedback and post checks are channel-wide. Evidence: `test/forgetting_test.dart`. | Separate tests for voice/UI/phone/automation entry points; computer-control actions are not wrapped by the late-result check. Files on disk, already-shown notifications and provider-side cached prompts are untested. Single words under four letters are removed only from the source message. |
| Issue 6 — recovery | Project file writes and shared copies save path plus content SHA-256 before running (`lib/tools/change_evidence.dart`); after a crash they are checked as done or not done, while a partial copy stays unknown. Retries recheck draft version, folder sharing, selected model and per-turn tool key. Within one reply an identical change runs once; another identical change needs a new creator message. Evidence: `test/recovery_flow_test.dart`, `test/recovery_test.dart`. | Browser, desktop, hand-off and external effects still have no local proof and stay unknown. |
| Issue 7 — accounts | Resume only when owner, thread, project, role, provider account, model and privacy match. The app-owned model list is the only confirmation; the global ChatGPT model cache is display-only “Not confirmed”. Switching accounts clears the app-owned model cache and keeps local history. Evidence: `test/provider_binding_test.dart`. | — |
| Issue 8 — phone/gateway | The request id persists from queue through delivery, retries, run store, reply and receipt; replies match by id. Changed words, owner, authority or chat are rejected; duplicates do no extra work; review-before-send applies to phone. Outcomes lost across a gateway restart become unknown and are never auto-redispatched. Evidence: `test/phone_route_test.dart`, `test/phone_ask_test.dart`, `test/gateway_restart_test.dart`, `gateway/test/gateway.test.mjs`. | — |
| Routing | Turn policy separates no-tools, no-web and offline-only. References such as “this video”, “that post”, “the editor’s version” and “do the same tomorrow” resolve against saved records (“do the same tomorrow” becomes a dated task, not a rerun); two matching references prompt one question. Steps are checked against saved draft id/version, source links and media metadata; unbacked completion claims say “Not confirmed by the app”. Delegation passes limits, refuses self/busy targets, and uses injectable-clock caps of 10 minutes per step and 20 minutes total. Evidence: `test/routing_reference_test.dart`, `test/routing_verify_test.dart`, `test/routing_delegation_test.dart`, `test/routing_runtime_test.dart`. | Phone/gateway routes are not wired to turn policy. The claim check is English-only. |
| Memory | Taxonomy, evidence/scope/supersession/account limits, learning cycle, 2400-character budget, privacy/project filtering before ranking, account-limit control and `ca_memory_save.account`. Evidence: `test/memory_accounts_test.dart`, `test/memory_retrieval_test.dart`, `test/memory_blind_test.dart`. Retrieval gate: 48/48. Reviewer-written blind set: 30/31 in the first five (96.8%), 0 hard failures. | The earlier held-out score after tuning is contaminated and is not reported as a result. |
| Proactive | Each automation has purpose, trigger, scope, prerequisites, allowed actions, budget, recurrence, pause and results. Startup/resume reconciliation does not replay work. Pause All is checked after waits and at the send boundary. Next-step ranking puts incidents, approvals, missing inputs and deadlines before ideas; profile goals guide but are never event evidence. Evidence: `test/proactive_manager_test.dart`, `test/proactive_ui_test.dart`, `test/schedule_recovery_test.dart`. | — |
| Platform | Linux: full suite and gateway tests pass; Android debug APK builds. Windows tests/build and Android runtime have not been run yet. | Known Linux-only failure: `test/short_render_test.dart`, “No TTS backend succeeded”; it also fails on the untouched base. |
