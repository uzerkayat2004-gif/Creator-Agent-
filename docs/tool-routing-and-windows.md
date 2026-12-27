# Tool routing and Windows controls

Tools are defined once in `contracts/tools/tools.json`. While a chat is open, the app runs a private tool server on this computer, and Google's or OpenAI's program calls it. Each chat has its own key and only sees the tools for its role and project.

## What to try

The app does not run a tool before the model on these requests. It gives the model a short tool plan for the request, and the model asks for each step. Every step the model asks for passes the same checks below before it runs.

| Ask | What happens |
| --- | --- |
| Open https://example.com | The plan names the project browser. The model asks to open that exact address and reports the real page |
| Search YouTube for ancient bridges | The plan names YouTube search, if this role has it |
| Show my tasks | The model reads the saved task list, if this role has it |
| Offline only: show my tasks | Answered on this device from the saved list. No model is called |
| Click the second link on this page | The model inspects the current page references before choosing a link |
| Check the controls in VLC | The app offers a local window review on Windows |
| Just explain how a creator would use OBS | No tools. The model answers from context |
| Is "open https://example.com now" a good caption? | Nothing is opened. Quoted text, code and pasted quote lines are material to discuss |
| Do the second one (with two projects and no list in the last reply) | The app asks once which one you mean and waits. Your answer carries on the original request |

A static fetch that returns an empty page or a short JavaScript-required notice gets one browser attempt, through the same checks and with its own saved step. A denied request or a CAPTCHA does not qualify.

## Limits you can state

Each limit is read only from your own words, not from quoted text, and applies to that reply and to any work it hands to a specialist.

| You say | Effect |
| --- | --- |
| No tools, just explain | No tool of any kind runs |
| No web, do not search | Search, fetch, download and browser steps are refused. Saved tasks, drafts, memory and files still work |
| Offline only, stay offline | Nothing is sent to an AI provider or the web. Saved tasks, analytics, drafts, projects, approvals, the brief and saved decisions are answered on this device. Anything else is kept unsent with the reason |
| Do not touch my computer | Windows control steps are refused |
| Do not open anything | Browser steps are refused |
| Do not publish, private preview | Approval requests, browser actions and Windows actions are refused |
| Research only | Drafts, shots, voice, images and renders are refused |
| Do not change anything | Every step that saves or changes something is refused |

A refused step is shown under the reply as "was not run". The model is told why and cannot override it.

## One set of checks for every route

Steps asked for by the model, a button in the app, an offline answer, a specialist working on a handed-on task and the browser attempt after a fetch all go through one dispatch:

1. The chat's own key, the role's allowed tools, the tools switched on in settings, the input shape, private content, project scope and archived projects.
2. The limits stated for the reply and the playbook restrictions. Restrictions come from every playbook that matches the request, not only the three shown to the model. The incident and "did it go out?" playbooks are mandatory: no other playbook lifts what they block.
3. A saved step with its own id, recorded before the work starts. A retry reuses a finished change. An interrupted change is reported as unknown and is not repeated.
4. The result check. A step that reports a file counts as done only when that file exists on this device and is not empty.

Fixed limits for one reply. The model cannot raise them.

| Limit | Value |
| --- | --- |
| Tool steps | 24 |
| The same call returning the same result | 2, then tools stop for the reply |
| The same call in total | 8 |
| The same saved change with the same input | Made once. Asking again returns the first result |
| Refused requests | 6, then tools stop for the reply |
| Tasks handed to specialists | 4, at most 2 levels deep, one at a time per specialist |
| Wait for a specialist | 210 seconds. Stopping the reply stops the handed-on work |
| One step's input | 400,000 characters |
| One step's result returned to the model | 48,000 characters, shortened with a note |
| One step's run time | 10 minutes |
| All steps' run time | 20 minutes |

A specialist's reply is its own account. The manager also receives the steps and files the app itself recorded for that work, and is told to report only those as done. The reply shown to you lists a step as done only when the app ran it. A model saying "done" without a step shows no completed step.

What is not checked: whether a web page or search result is true, whether a browser or Windows action had the effect the model wanted (a fresh look at the page or window is needed), and the content quality of a file that exists.

## Windows consent

1. Open the intended app and leave the window visible. The picker supports recognized processes for Notepad, Paint, Photos, VLC, OBS, Audacity, Shotcut, Clipchamp and Kdenlive. Windows app versions differ in which accessible controls they expose.
2. Ask for a specific interaction in the active thread. A local picker lets you choose a window. The model never receives the list of open windows.
3. Review the labels before selecting **Share once**. Labels can contain personal information. Shared labels go to your configured model. The helper sends no screenshot, input history or raw window handles to the model.
4. If the model requests a supported control, check the exact action and approve or cancel it. References are single-use, bound to one thread and expire after two minutes. The helper checks that the window and control still match. The review dialogs expire after 45 seconds apiece.
5. An action receipt means Windows accepted a request. Confirm the effect with a fresh observation. If a dialog is declined, stop until the creator makes another explicit request.

The helper supports a limited set of media and zoom buttons, selecting tabs, vertical scrolling, and inserting up to 1,000 characters into an empty Notepad field when Windows exposes a writable ValuePattern. It has no general mouse, keystroke, clipboard, terminal, upload or publishing interface. Use the isolated project browser for websites. Sign in and handle verification personally. Android does not run the Windows helper.

## Developer checks

- Edit tools in `contracts/tools/tools.json`, then run `dart run tool/generate_tools.dart`. Add `--check` to find drift.
- Run `flutter test --no-pub`. `test/routing_trials_test.dart` holds the routing trials and prints their totals.
- Run `.\tool\test-computer-use.ps1` on Windows. Its own temporary form verifies UI Automation without clicking in another program.
- Build with `.\tool\build-desktop.ps1`. Verify `data\ComputerUse.exe` and the toolkit are present in the Windows app component. Keep the existing split runtime.
- Before distribution, manually verify the picker and consent flow with the creator's chosen provider and supported app versions. Confirm Cancel blocks the action and other projects cannot reuse a reference.
