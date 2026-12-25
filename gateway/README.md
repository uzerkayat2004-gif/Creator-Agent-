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

Optional quota overrides: `QUOTA_SEARCH`, `QUOTA_EXTRACT`, `QUOTA_YOUTUBE`, `QUOTA_IMAGE`, `QUOTA_TTS_CHARS`, `QUOTA_CHAT`.

## Local

```bash
cd gateway
GATEWAY_INSTALL_SECRET=dev node src/server.mjs
node src/worker.mjs
node --test test/*.test.mjs
```

## Cost sketch (planning figures)

- Exa auto: about $7 / 1,000 searches. Cap 1,500/month ≈ $10.
- YouTube Data API: no per-call fee; watch the 100 `search.list` daily quota.
- Ideogram: about $0.008–$0.10 / image. Cap 80/month.
- Azure Neural TTS: $15 / 1M characters.
- Model route: depends on the key you set. Keep the monthly chat cap visible in the app.
