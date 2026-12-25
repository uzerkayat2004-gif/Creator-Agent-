# Changelog

## 0.14.1+21

- Windows installer path-length failures are blocked at build time, and setup writes `%TEMP%\CreatorAgentSetup.log`.
- Bundled OpenClaw keeps `data/openclaw/openclaw.mjs` as a shim that loads `node_modules/openclaw/openclaw.mjs`, so `./dist` resolves beside the package.
- Release and verify scripts fail unless `node openclaw.mjs --version` succeeds and `dist/entry.(m)js` exists. Windows verify starts the local engine and checks its loopback health endpoint.
- The local engine starts on launch, waits for health, restarts with backoff, and picks a free port if 19489 is taken.
- Models no longer opens with an OpenClaw Gateway step. Local engine status, Restart, and Copy logs live under Advanced / Diagnostics. If the engine stays down after retries, the home screen shows a small status and Fix it.
