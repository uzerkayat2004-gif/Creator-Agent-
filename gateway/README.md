# Creator Agent owner gateway

Deploy this folder to Vercel. The Flutter app never receives vendor keys.

## Environment variables

| Name | Required | Purpose |
| --- | --- | --- |
| `GATEWAY_INSTALL_SECRET` | Yes | Signs per-install tokens. |
| `EXA_API_KEY` | For best search | Exa search and page contents. |
| `YOUTUBE_DATA_API_KEY` | For YouTube research | Public search, channels, video metadata. |
| `IDEOGRAM_API_KEY` | For covers | Thumbnail and cover generation. |
| `AZURE_SPEECH_KEY` | Optional | Licensed neural TTS. |
| `AZURE_SPEECH_REGION` | With Azure | Example: `eastus`. |
| `OPENAI_API_KEY` or `XAI_API_KEY` | For Android / gateway chat | Model route with a monthly cap. |
| `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` | For YouTube OAuth | Client secret stays here. |
| `LINKEDIN_CLIENT_ID` / `LINKEDIN_CLIENT_SECRET` | For LinkedIn OAuth | Confidential secret stays here. |
| `X_CLIENT_ID` / `X_CLIENT_SECRET` | For X OAuth | Confidential secret stays here. |
| `OAUTH_REDIRECT_URL` | Yes for connect | Exact redirect URI, usually `https://YOUR-HOST/oauth/callback`. |
| `GATEWAY_DATA_DIR` | For pairing, sync, OAuth poll | Writable folder on the always-on host. |
| `HOST` | For a phone on your network | Address to listen on. Defaults to `127.0.0.1`; use `0.0.0.0` to accept other devices. Needs `GATEWAY_INSTALL_SECRET`. |

Pairing, sync and the PC-off brief need a host that keeps running and has a writable `GATEWAY_DATA_DIR`. Vercel functions keep neither, so use a small always-on server for those.

Optional quota overrides: `QUOTA_SEARCH`, `QUOTA_EXTRACT`, `QUOTA_YOUTUBE`, `QUOTA_IMAGE`, `QUOTA_TTS_CHARS`, `QUOTA_CHAT`.

## Local

```bash
cd gateway
GATEWAY_INSTALL_SECRET=dev node src/server.mjs
node src/worker.mjs
node --test test/*.test.mjs
```

## Connect a phone

1. Run the gateway on an always-on machine, with HTTPS in front of it when it is reachable from the internet.
2. On the PC: Settings > Connect a phone, enter the gateway address, then create a code.
3. On the phone: same screen, same address, then enter the code.

The PC shares nothing until you turn on one of two switches:

- **Brief when this PC is off** sends open task titles, project names and progress, and counts.
- **Work from your phone** also sends project goals and steps, approval previews (which can contain a draft), requests typed on the phone and the replies to them. Turning it off removes them from the gateway and the phone.

Profile text, other chats, other drafts and private topics stay on the PC. Erasing everything on the PC also erases the gateway's copy.

## Phase 5 development · background source checks

This optional prototype supports a one-time English Wikipedia lookup of an explicitly confirmed public topic. It does not measure social trends, summarize a private project or publish. The existing desktop research routes are unchanged. A gateway on the same laptop will stop when the laptop sleeps or shuts down.

For the Windows review, run [Start Phase 5 Companion](../tool/Start-Phase5-Companion.cmd) with Node 24 installed. The dedicated launcher listens only on 127.0.0.1 port 18787, keeps its own signing key and store under Local AppData and checks every five seconds. It permits pairing, sync, approval records, briefs and public source checks. Paid adapters, chat models, social accounts and publishing are disabled on this server. Paired phone chat needs Work from your phone enabled on the PC. It waits for that PC to run its own model.

For development, run node gateway/src/companion.mjs with a private persistent GATEWAY_DATA_DIR. Set PORT if needed. Run only one process per store. The JSON store contains readable shared records. Keep the folder and companion.key private. Registration is local and open, so never expose this service directly to the internet. It has no public hosting or billing setup. A laptop-off trial needs an independent, protected host. The local launcher does not provide that.

In a development build, open Settings → Connect a phone → Background source checks on the desktop connected to that server. Choose the next check, one hour or eight hours. Review the exact query and confirm. Refresh status to read the excerpts and source links or cancel a pending check. Each task requires separate consent. A queued job is not proof of remote execution. A local pause cannot withdraw a request already sent to an offline server. Cancelling an in-flight lookup cannot retract a query already received by Wikipedia.

The worker claims one check per tick, expires checks over an hour late and retries unavailable sources once. Five checks can wait across the workspace with twelve retained requests per rolling day. The active worker prunes finished research after seven days. Unlinking the owner or erasing synced work clears its research queue. No account tokens from the desktop, chats or project files are included in the search.

After pairing, choose Allow current phones in Background source checks on the PC. Only devices already paired receive this permission. A phone can see and cancel its own checks. The PC can see and cancel all of them. New phones need a new grant. Revoking removes phone checks, including finished results, and interrupts pending work. Unlinking a single phone removes its checks. Searches already received by Wikipedia cannot be withdrawn.

Run node --test gateway/test/*.test.mjs from the project root. The Dart test in test/phase5_research_test.dart exercises the two clients against a restarted local server with a source fixture. The companion process test in gateway/test/companion.test.mjs retries a phone job and an approval record after killing the server. Set CA5_PUBLIC_LOOKUP=1 only for a deliberate live request about Roman bridges. This checks the server and the wire format. It does not operate physical phone hardware or publish anything.

## Cost sketch (planning figures)

- Exa auto: about $7 / 1,000 searches. Cap 1,500/month ≈ $10.
- YouTube Data API: no per-call fee; watch the 100 `search.list` daily quota.
- Ideogram: about $0.008–$0.10 / image. Cap 80/month.
- Azure Neural TTS: $15 / 1M characters.
- Model route: depends on the key you set. Keep the monthly chat cap visible in the app.
