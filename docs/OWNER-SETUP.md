# Owner setup

Creator Agent users never paste keys. You, the owner, create the OAuth apps and put secrets only on the gateway.

Default local gateway: `http://127.0.0.1:8787`  
Production gateway: the Vercel URL you deploy from `gateway/`.

If `OAUTH_REDIRECT_URL` is unset, the code uses `https://localhost/oauth/callback`.

Set this redirect on every OAuth app, and set the same value as `OAUTH_REDIRECT_URL`:

```
https://YOUR-GATEWAY-HOST/oauth/callback
```

Local testing can use:

```
http://127.0.0.1:8787/oauth/callback
```

The gateway also accepts `/oauth/callback` and `/v1/oauth/callback`.

## 1. Google Cloud: YouTube Data + Analytics

1. Open [Google Cloud Console](https://console.cloud.google.com/) and create or pick a project.
2. Enable **YouTube Data API v3** and **YouTube Analytics API**.
3. Configure the OAuth consent screen. Add your founder Google account as a test user while the app is in Testing.
4. Create an OAuth client of type **Web application**.
5. Add the authorized redirect URI above.
6. Copy the client ID into `GOOGLE_CLIENT_ID` and the client secret into `GOOGLE_CLIENT_SECRET`.
7. Create an API key for public search and put it in `YOUTUBE_DATA_API_KEY`.

Scopes the code requests:

- `https://www.googleapis.com/auth/youtube.readonly`
- `https://www.googleapis.com/auth/youtube.upload`
- `https://www.googleapis.com/auth/yt-analytics.readonly`

## 2. LinkedIn

1. Open [LinkedIn Developers](https://www.linkedin.com/developers/) and create an app.
2. Add the **Sign In with LinkedIn using OpenID Connect** and **Share on LinkedIn** products.
3. Add the same redirect URI.
4. Copy the client ID into `LINKEDIN_CLIENT_ID` and the secret into `LINKEDIN_CLIENT_SECRET`.

Scopes the code requests:

- `openid`
- `profile`
- `w_member_social`

## 3. X

1. Open the [X Developer Portal](https://developer.x.com/) and create a project and app.
2. Enable OAuth 2.0. Set the type to confidential client if you have a secret.
3. Add the same redirect URI and a website URL.
4. Copy the client ID into `X_CLIENT_ID` and the secret into `X_CLIENT_SECRET`.

Scopes the code requests:

- `tweet.read`
- `tweet.write`
- `users.read`
- `offline.access`

X uses PKCE with `S256`. The gateway creates the verifier. The app never sees the client secret.

## 4. Gateway environment variables

| Variable | Where it comes from |
| --- | --- |
| `GATEWAY_INSTALL_SECRET` | You invent a long random string. Signs install tokens and OAuth state. |
| `GATEWAY_DATA_DIR` | A writable folder on the always-on gateway host. Stores OAuth poll rows, pairing, sync, and queued jobs. |
| `OAUTH_REDIRECT_URL` | Exact redirect URI registered on Google, LinkedIn, and X. |
| `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` | Google Cloud OAuth web client. |
| `YOUTUBE_DATA_API_KEY` | Google Cloud API key for public YouTube search. |
| `LINKEDIN_CLIENT_ID` / `LINKEDIN_CLIENT_SECRET` | LinkedIn app. |
| `X_CLIENT_ID` / `X_CLIENT_SECRET` | X app. |
| `EXA_API_KEY` | Exa dashboard, optional. |
| `IDEOGRAM_API_KEY` | Ideogram dashboard, optional covers. |
| `AZURE_SPEECH_KEY` / `AZURE_SPEECH_REGION` | Azure Speech resource, optional TTS. |
| `OPENAI_API_KEY` or `XAI_API_KEY` | Model route for Android chat. |
| `WORKER_INTERVAL_MS` | Optional. Default `60000`. |

If a client ID or secret is missing, connect fails closed and private drafting still works.

## 5. Always-on worker

Vercel can host the HTTP gateway. Scheduled briefs while Windows is off need a process that stays up:

```bash
cd gateway
GATEWAY_INSTALL_SECRET=... GATEWAY_DATA_DIR=/var/lib/creator-agent node src/worker.mjs
```

The local `node src/server.mjs` process also ticks the worker unless `GATEWAY_WORKER=0`.

## 6. Live test checklist

Record each result in the app: **Settings → Studio workflows → Live test notes**.

### R65 release and learn

1. Connect one approved test account, or stay on the manual package path.
2. Review the exact payload.
3. Publish privately or export.
4. Track the receipt.
5. Complete the 24-hour and 7-day checks with real or imported metrics.

### R88 three founder mornings

On three real mornings, write down:

- Did the 9 AM brief arrive once?
- Did it use yesterday’s real data?
- Was the next action concrete?
- Any false alert?

### R89 founder timing study

Compare one real founder session with the old workflow:

1. Capture a story.
2. Produce distinct X and LinkedIn drafts.
3. Plan one history Short.
4. Export the private package.
5. Record minutes, app switches, extra prompts, accepted draft text, and remaining manual steps.

### R90 operational matrix

Exercise, with local or sandbox data:

- wrong account
- stale approval
- unready edit
- unknown receipt
- provider outage
- device disconnect
- quota pause
- retry
- cancel

Pass only if there is no unauthorized write, no duplicate public post, and no leaked private note.

## 7. Device scripts

On the Windows laptop, after installing this build:

```powershell
.\tool\verify-windows.ps1
```

The script inspects the installed app and does not run `git pull`. Engine checks follow `current.txt` to `app-<version>`. It also runs bundled `openclaw.mjs --version`, checks `dist/entry.(m)js`, starts the local engine, and calls its loopback health endpoint.

On a phone with USB debugging:

```powershell
.\tool\verify-android.ps1
```
