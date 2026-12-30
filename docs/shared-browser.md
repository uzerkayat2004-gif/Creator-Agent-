# Creator Agent browser on Windows

Open the globe in Main Chat or a project conversation, use Ctrl+Shift+B, or click a web link in a reply. The panel opens on the right or fills a narrow window. Expand it for more room. You can type a web address or search term, switch tabs, scroll and click a preview, and inspect the page text, controls and console. The preview refreshes periodically. Use **Pop out window** for typing on the site or for continuous interaction.

## Sign in once per site

1. Enter the site's address and choose **Sign in** or **Pop out window**. Check the domain in the Chromium window.
2. Sign in directly on the site. Never paste a password or one-time code into chat. Agent browser actions using this profile pause during handoff.
3. Return to the same conversation and select **Resume agent**. If the window was closed, still resume in the app. Reopen the website in a different project to check the account.

Each specialist starts with its own separate sign-ins. **Shared sign-ins** is a choice you turn on with **Change**, and it stays on if you already used it. While it is on, every specialist, including those in new projects, can use the same signed-in websites. Tabs and the active page are grouped by project and specialist. These groups do not isolate accounts. For example, changing the active YouTube channel or signing out can affect all projects. Check the account before approving an external action. Site sessions can expire or require extra verification.

## What agents can and cannot do in the browser

Agents read, scroll and follow ordinary links. On a site you are signed in to, the app decides from what a control is, not from its wording, so it works the same in any language and for icon buttons:

- Agents can follow plain links, run a search form that only reads, and open a menu, tab or details section.
- Agents stop at any other button, checkbox, drop-down, form that sends data, upload, and any address that signs out, deletes, confirms, authorises or pays. This includes pressing Enter in a form, a link that redirects to such an address, a popup, and a page that tries to send something by itself. The action is not run and the agent tells you to do it yourself.
- Agents never type into password, one-time code or card fields, and never upload files, on any site.
- On sites you are not signed in to, agents can use ordinary controls for research. Controls that post, reply, message, follow, delete or pay are still blocked.
- In shared mode the Social manager can read pages but not click or type.

The moment you click, type, sign in, pop the window out or press **Pause**, the agent's action in progress stops, anything it had queued is dropped, and every control reference it holds stops working. The same happens when the page, tab or signed-in account changes. The agent must look at the page again before it can act, and the same rules apply when it does. While you sign in, agents see neither what you type nor the page.

Use **Change** to switch the whole app to separate profiles before opening a different client's account. Finish pending browser tasks before switching. This also gives access to existing project profiles from earlier versions. Switching modes keeps both sets of data. No sign-in from personal Chrome or an older profile is copied into the shared browser. **Clear shared sign-ins** removes the shared site data and saved tabs locally after confirmation. It does not revoke other devices or remove separate profiles.

## Implementation and verification

- The Windows client chooses the storage mode. The shared worker uses one persistent Chromium context under `shared-browser/site-data` in the local data directory. Never package this directory, include it in workspace exports, or put it in model memory. The profile is sensitive. Protect the Windows account.
- Shared commands run in order. Up to six tab groups stay warm. When a group sleeps, eligible URLs can reopen, but unsaved forms, session-only cookies and in-page state may not survive. Separate mode can run workers in parallel. No Android, remote computer or cross-device login sync is implied.
- From a configured Windows checkout, run `python -X utf8 test/browser_service_test.py -v` with Playwright Chromium installed. Then set `$env:CA_BROWSER_INTEGRATION='1'` and run `flutter test test/v0130_browser_test.dart`. These tests use temporary profiles and synthetic data.
