@echo off
setlocal
cd /d "%~dp0.."
set "PORT=18787"
set "GATEWAY_DATA_DIR=%LOCALAPPDATA%\CreatorAgent-Phase5-Companion"
echo Creator Agent - private local companion
echo Keep this window open during the test. Press Ctrl+C to stop.
echo In Creator Agent, open Settings, Connect a phone and enter http://127.0.0.1:18787
node "gateway\src\companion.mjs"
if errorlevel 1 (
  echo The service could not start. Check Node.js and whether another copy is running.
  pause
)
