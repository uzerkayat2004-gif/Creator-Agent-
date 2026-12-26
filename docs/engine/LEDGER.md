# Native engine ledger

Status words: pending, passed, failed, blocked. "Passed" names the kind of evidence:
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
| One channel of a draft can be revised; a stale edit is refused and older versions stay | passed, fixture | `ca_revise_draft`, `test/run_store_test.dart`. This is a 55th tool, added to the 54 stable names |
| Each model shows what it has really done here (untried, replied, used tools, signed out, limited, unavailable, failing), how it runs, its cost basis and where messages go | passed, fixture | `lib/engine/model_record.dart`, `test/engine_test.dart`. It records the model that was asked for; neither program is known to report the one that answered. Expired and revoked access both show as signed out |
| 16 reviewed playbooks (six rewritten from 87c5e8a, ten new) chosen by role and message, shown on the reply and saved on the run | passed, fixture | `assets/skills`, `lib/tools/skill.dart`, `test/skill_test.dart`. Matching is by wording and picks at most three. Research, release and incident playbooks also take tools away. How well a real model follows them is untested |
| Reply limits: 24 tool calls, 20 minutes in total, 4 minutes of silence, no third identical call | passed, fixture | The document suggests six model rounds. The provider's own program now runs those rounds and does not report them, so the app counts tool calls. Retune from real use. Byte and plan budgets per reply are pending |
| A post is tied to one approval of its exact text, media, account and visibility. Any change, expiry or reuse is refused. A post cut off while sending, or with an unclear answer, is never sent again by itself | passed, fixture | `lib/publishing.dart`, `test/release_test.dart`. No screen calls publishing yet, so nothing can post. Checking the real platform for the post is pending |
| Forgetting a memory also drops every saved provider conversation, so chats start fresh | passed, fixture | `test/engine_test.dart`. The provider may keep its own copy. The note's words can still be in the chat history on this device |
| A scheduled day runs once, also after travelling to an earlier time zone | passed, fixture | `test/release_test.dart` |
| T5, local part: same file name in two projects never crosses; an order inside a document changes nothing | passed, fixture | `test/isolation_test.dart` with the real file tools, no AI. Revoked provider and over-budget alternative are pending |
| T4, local part: changed content needs a new approval; a lost answer gives one send | passed, fixture | `test/release_test.dart`. Two real devices and a real destination are pending |
| Gateway Node tests 15 passed; browser service Python tests 3 passed, 6 skipped on Linux | passed, fixture | Browser tests still need Windows |
| Windows upgrade on sample data: old data opens, one checked backup, forced close, 7 more opens, back to the older app and forward again, damaged data left unchanged | passed, Windows | `tool/upgrade_smoke.py` with the built app in a throwaway profile. Low disk and a locked vault are pending. The owner's real data was not used |
| First private-draft proof with scripted AIs, on Windows | passed, fixture | `test/first_proof_test.dart` on the owner's PC. Real Google is covered above. Real ChatGPT and switching between real providers are pending |
| Scrolling on the owner's PC, live blur on: 58 to 59 fps, 12 to 21% of frames over 16.7 ms. Without any blur: 57 fps, 2% | measured, one to two runs | `tool/desktop_smoke.py --frames=10`. The blur behind the switcher and message box was removed in 04573b0. Two runs of that build were invalid because other windows covered it, so the fix is not confirmed. The moving sky was never timed in front |
| Windows start to first drawn screen: 1.9 to 6.4 s, the same in the older build | measured | Not caused by the engine. Belongs with the lag work |
| Restore from the problem screen or from Export & erase | passed, fixture | `test/erase_restore_test.dart` |
| Erasing a project or everything also removes its run history, drafts, memories and AI conversations. Erasing everything removes backups too | passed, fixture | `test/erase_restore_test.dart` searches the files on disk. Files the app made stay, and the dialog says so |
| Browser service Python tests on Windows | passed, Windows | `test/browser_service_test.py` |
| Restore: backup checked before use, replaced data kept, interrupted swap finished at next start, one process at a time | passed, fixture | `test/run_store_test.dart`, on Linux. There is no Restore button yet |
| Sign-ins still in use move from the old `openclaw` folder to `vault` once; retired keys stay behind | passed, fixture | Not run with Windows DPAPI. |
| Android sign-ins are sealed with the Android Keystore; plain files from older versions are sealed and removed; a lost key reads as signed out | passed, fixture | `test/android_vault_test.dart` with a mocked keystore. Not run on a phone or emulator |
| Low disk, locked vault, repeated upgrade, rollback and re-upgrade on Windows | pending | |

## Requirements

| ID | PRD page | Gate | Requirement | Status | Evidence |
|---|---:|---|---|---|---|
| ACC-01 | 6 | M1 | Owner sign-in | pending | |
| ACC-02 | 6 | M1 | A short working interview | pending | |
| ACC-03 | 6 | M1 | Confirm the working profile | pending | |
| ACC-04 | 6 | M2 | Ask at the point of use | pending | |
| ACC-05 | 6 | M3 | Connection health | pending | |
| HUB-01 | 7 | M1 | Home and navigation | pending | |
| HUB-02 | 7 | M1 | Today sidebar | pending | |
| HUB-03 | 7 | M2 | Ask across projects | pending | |
| HUB-04 | 7 | M2 | Tasks and calendar | pending | |
| HUB-05 | 7 | M3 | Activity and attention | pending | |
| PRJ-01 | 8 | M1 | Create and find | pending | |
| PRJ-02 | 8 | M1 | Progress with evidence | pending | |
| PRJ-03 | 8 | M2 | Role-specific conversations | pending | |
| PRJ-04 | 8 | M3 | Inspect the work | pending | |
| PRJ-05 | 8 | M3 | Finish or reopen | pending | |
| ROL-01 | 9 | M2 | Own the plan | pending | |
| ROL-02 | 9 | M3 | Researcher and analyst | pending | |
| ROL-03 | 9 | M2 | Social manager | pending | |
| ROL-04 | 9 | M4 | Producer and editor | pending | |
| ROL-05 | 9 | M4 | Designer | pending | |
| MEM-01 | 10 | M2 | Current preferences | pending | |
| MEM-02 | 10 | M2 | Searchable history | pending | |
| MEM-03 | 10 | M2 | Private versus publishable | pending | |
| MEM-04 | 10 | M2 | Inspect and correct | pending | |
| MEM-05 | 10 | M3 | Learn from outcomes | pending | |
| BRF-01 | 11 | M3 | Daily entry | pending | |
| BRF-02 | 11 | M3 | Per-channel evidence | pending | |
| BRF-03 | 11 | M3 | Fair comparisons | pending | |
| BRF-04 | 11 | M3 | Follow-up reviews | pending | |
| BRF-05 | 11 | M3 | Sunday and month-end | pending | |
| RES-01 | 12 | M3 | Audience first | pending | |
| RES-02 | 12 | M3 | Comparable creators | pending | |
| RES-03 | 12 | M3 | Original experiments | pending | |
| RES-04 | 12 | M3 | Capacity and timing | pending | |
| RES-05 | 12 | M3 | Act on an idea | pending | |
| TXT-01 | 13 | M2 | Capture | pending | |
| TXT-02 | 13 | M2 | Draft for each channel | pending | |
| TXT-03 | 13 | M2 | Detect repetition | pending | |
| TXT-04 | 13 | M2 | Edit independently | pending | |
| TXT-05 | 13 | M3 | Daily idea prompt | pending | |
| VID-01 | 14 | M4 | Choose the deliverable | pending | |
| VID-02 | 14 | M4 | Evidence and scenes | pending | |
| VID-03 | 14 | M4 | Produce a review package | pending | |
| VID-04 | 14 | M4 | Targeted revision | pending | |
| VID-05 | 14 | M4 | Phone-only completion | pending | |
| PUB-01 | 15 | M3 | Account registry | pending | |
| PUB-02 | 15 | M3 | Read and import | pending | |
| PUB-03 | 15 | M5 | X and LinkedIn release | pending | |
| PUB-04 | 15 | M5 | YouTube release | pending | |
| PUB-05 | 15 | M5 | Audience replies | pending | |
| REL-01 | 16 | M5 | Exact approval | pending | |
| REL-02 | 16 | M5 | Standing rules | pending | |
| REL-03 | 16 | M5 | Blocked release | pending | |
| REL-04 | 16 | M5 | Verify and reconcile | pending | |
| REL-05 | 16 | M5 | Incident response | pending | |
| MOD-01 | 17 | M2 | Connections screen | pending | |
| MOD-02 | 17 | M2 | Model selection | pending | |
| MOD-03 | 17 | M2 | Provider boundaries | pending | |
| MOD-04 | 17 | M3 | Failure and fallback | pending | |
| MOD-05 | 17 | M4 | Portable assignments | pending | |
| JOB-01 | 18 | M3 | Schedule | pending | |
| JOB-02 | 18 | M3 | Queue and execution | pending | |
| JOB-03 | 18 | M3 | Offline delivery | pending | |
| JOB-04 | 18 | M3 | Notification priorities | pending | |
| JOB-05 | 18 | M3 | Pause, cancel and retry | pending | |
| BOX-01 | 19 | M3 | Separate workspaces | pending | |
| BOX-02 | 19 | M3 | Remote view | pending | |
| BOX-03 | 19 | M3 | Constrain tools | pending | |
| BOX-04 | 19 | M3 | Local helper | pending | |
| BOX-05 | 19 | M4 | Shutdown and cleanup | pending | |
| VOX-01 | 20 | M4 | Start a call | pending | |
| VOX-02 | 20 | M4 | Natural conversation | pending | |
| VOX-03 | 20 | M4 | Voice handoff | pending | |
| VOX-04 | 20 | M4 | Confirm consequences | pending | |
| VOX-05 | 20 | M4 | Drop and reconnect | pending | |
| SEC-01 | 21 | M1 | Default restrictions | pending | |
| SEC-02 | 21 | M2 | Protected information | pending | |
| SEC-03 | 21 | M2 | No surprise charges | pending | |
| SEC-04 | 21 | M3 | Export and erase | pending | |
| SEC-05 | 21 | M3 | Owner action history | pending | |
| QUA-01 | 22 | M1 | Readable and accessible | pending | |
| QUA-02 | 22 | M1 | Fresh start and response | pending | |
| QUA-03 | 22 | M3 | Continuity | pending | |
| QUA-04 | 22 | M4 | Output quality | pending | |
| QUA-05 | 22 | M5 | Safety and recovery | pending | |
