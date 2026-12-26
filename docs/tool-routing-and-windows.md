# Tool routing and Windows controls

Creator Agent uses the OpenClaw plugin and a project-scoped bridge. The CLI model route receives compact signatures generated from the same plugin tool definitions. It can request up to four calls in a batch and ten rounds in one turn. Regular OpenClaw models use their native tool protocol.

## What to try

| Ask | Expected first step |
| --- | --- |
| Open https://example.com | Open that URL in the current specialist’s browser before calling the model |
| Search YouTube for ancient bridges | Query the YouTube search tool if assigned to this role |
| Show my tasks | Read the workspace task list if assigned to this role |
| Click the second link on this page | Inspect current browser refs before choosing a link |
| Check the controls in VLC | Offer local window review on Windows |
| Just explain how a creator would use OBS | Respond from context without a desktop session |

The first three examples are explicit read requests. Other turns receive role-specific recommendations and the model chooses calls. Direct reads are disabled for automated turns and the paired draft shortcut. A successful static fetch containing an empty page or a short JavaScript-required notice gets one browser fallback. A denied request or a CAPTCHA does not qualify.

## Windows consent

1. Open the intended app and leave the window visible. The picker supports recognized processes for Notepad, Paint, Photos, VLC, OBS, Audacity, Shotcut, Clipchamp and Kdenlive. Windows app versions differ in which accessible controls they expose.
2. Ask for a specific interaction in the active thread. A local picker lets you choose a window. The model never receives the list of open windows.
3. Review the labels before selecting **Share once**. Labels can contain personal information. Shared labels go to your configured model. The helper sends no screenshot, input history or raw window handles to the model.
4. If the model requests a supported control, check the exact action and approve or cancel it. References are single-use, bound to one thread and expire after two minutes. The helper checks that the window and control still match. The review dialogs expire after 45 seconds apiece.
5. An action receipt means Windows accepted a request. Confirm the effect with a fresh observation. If a dialog is declined, stop until the creator makes another explicit request.

The helper supports a limited set of media and zoom buttons, selecting tabs, vertical scrolling, and inserting up to 1,000 characters into an empty Notepad field when Windows exposes a writable ValuePattern. It has no general mouse, keystroke, clipboard, terminal, upload or publishing interface. Use the isolated project browser for websites. Sign in and handle verification personally. Android does not run the Windows helper.

## Developer checks

- Regenerate CLI signatures after editing native schemas with `node tool/sync-tool-signatures.mjs`. Check drift with `node tool/sync-tool-signatures.mjs --check`.
- Run `node --test openclaw-plugin/test/*.test.mjs` and `flutter test --no-pub`.
- Run `.\tool\test-computer-use.ps1` on Windows. Its own temporary form verifies UI Automation without clicking in another program.
- Build with `.\tool\build-desktop.ps1`. Verify `data\ComputerUse.exe` and the plugin are present in the Windows app component. Keep the existing split runtime.
- Before distribution, manually verify the picker and consent flow with the creator's chosen provider and supported app versions. Confirm Cancel blocks the action and other projects cannot reuse a reference.
