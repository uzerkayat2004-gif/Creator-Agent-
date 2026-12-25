# Architecture inspiration for Creator Agent 0.14.0

Focused notes from public docs. Creator Agent keeps its own product: one manager, pre-built specialists, Hark chat, 0.13.5 studio. These systems show how to run that product without user setup.

## OpenClaw (the engine already in this app)

OpenClaw is a local Gateway: WebSocket sessions, multi-agent routing, skills, plugins, memory search, cron, channels, sandboxing, and browser tools.

Adopt, do not re-invent:

- **Isolated Gateway profile.** Creator Agent already sets `OPENCLAW_HOME` / state / config so it never touches `~/.openclaw`. Keep that. Bundle Node + a pinned OpenClaw into `data/runtime` and `data/openclaw` so `locate()` finds them on a clean PC.
- **Per-agent sessions and allowlists.** Main Chat is `agent:creator-manager:main`. Specialists already have isolated sessions and `ca_*` allowlists. Keep deny lists for `exec`, raw `write`, native `browser`, and `cron`. Creator tools stay the single writer.
- **Skills as SKILL.md playbooks.** OpenClaw and the agentskills.io pattern match the existing per-role skills. Update playbooks when backends change (YouTube Data API, Exa, whisper.cpp, FFmpeg timeline). Do not ask the user to install skills.
- **Memory search.** OpenClaw can index transcripts (`memory.search`, `rememberAcrossConversations`). Creator Agent still owns the creator record in SQLite. Use OpenClaw memory as a helper, not as the source of truth. Local recall must survive restart without a hosted embedding key.
- **Cron.** OpenClaw cron can run jobs while the Gateway lives. Briefs stay in the app scheduler so they work even when the model is offline. Use OpenClaw cron only for authorized model turns the owner already schedules.
- **Browser.** OpenClaw’s native browser stays denied. Creator Agent’s per-project, per-role Chromium profiles are the isolation the PRD asks for (BOX-01). Bundle Playwright Chromium. Never attach to the owner’s Chrome.
- **Web search providers.** OpenClaw already knows Exa, Brave, Tavily, Firecrawl. Route those through the owner gateway. Keep Wikipedia as the offline fallback. Stop treating DuckDuckGo HTML as the product backend.
- **Mobile nodes.** OpenClaw documents Android pairing to a Gateway. Android Creator Agent should pair to the owner’s Windows engine or the owner gateway, not pretend to run Node on the phone.
- **Channels.** Telegram/Discord/etc. are out of scope. The product channels are X, LinkedIn, and YouTube through official OAuth.

## Hermes Agent (Nous Research)

Hermes is a self-improving agent: curated memory, skills that improve with use, FTS session recall, cron in natural language, and isolated subagents.

Adopt:

- **Learning loop.** After a turn, persist preferences, corrections, and approved lessons. Nudge the manager to save what matters. Creator Agent already auto-learns short statements; 0.14.0 adds today-only expiry, forget→draft recheck, and outcome lessons that do not become bans.
- **FTS-style recall.** Keyword overlap misses paraphrases. Improve local ranking (recency + terms + project names + decisions). Add a small local index only if continuity tests still fail. No client embedding key.
- **Skills on demand.** Role playbooks stay short and load when the job needs them (research, Shorts, covers, daily pipeline).
- **Cron with delivery into chat.** Daily brief, Sunday review, month review, and the 17:00 idea prompt deliver into Main Chat. Catch up if the app was closed on the due day.
- **Subagents.** Hermes `delegate_task` matches `ca_delegate_to_role` and parallel `@mention` delegation. Keep isolated specialist context. Only the summary returns to the manager.
- **Do not copy:** user-facing MCP setup, CLI `hermes tools` configuration, or autonomous skill publishing.

## Grok Bot (public behavior)

Public Grok Bot docs describe specialist Bots with an About/role, memory, routines, a computer/browser panel, approval cards, and a primary Bot that coordinates.

Adopt:

- **Primary manager + specialists.** Creator manager is the primary Bot. Project specialists stay pre-built. Users never create agents.
- **About / role lines.** The 0.13.5 roster already shows duty lines. Keep them.
- **Memory with About you vs role rules.** Shared: name, time zone, private topics. Per specialist: work log and role rules. “Why did you suggest this?” shows the record.
- **Routines.** Briefs and idea prompts belong to the manager. Specialist routines (research digest, cut review) stay visible in the project details pane and can pause.
- **Approval cards before external send.** Chat itself is direct. Publishing, spend, and contact wait on an approval card bound to the exact version.
- **Background helpers.** Delegations and goals show in Activity. One escalation per unresolved decision.
- **Browser panel.** Local isolated Chromium with preview, take control, hand back. Cloud computers stay later. Creator Agent keeps stronger isolation than a shared account computer: profiles do not share cookies across specialists.
- **Do not copy:** user-created Bots, shared cookies across specialists, or asking the user to add MCP servers.

## Creator tools (patterns only)

- **Opus Clip / Descript / CapCut Shorts:** research → script → voice → captions → vertical edit → cover → review. Honor the chosen stopping point. Keep the prior cut when revising one scene.
- **Buffer / Typefully:** distinct X and LinkedIn drafts, independent edits, schedule only after approval, per-destination results.

## What 0.14.0 actually changes in this repo

```text
Creator Agent
  ├─ bundled Windows runtime (fetch script, not git binaries)
  ├─ local ca_* tools + role allowlists
  ├─ proactive manager (ideas, briefs, capacity, next action)
  ├─ owner gateway (Exa, YouTube Data, Ideogram, optional TTS)
  └─ user OAuth for YouTube / LinkedIn / X, publish only after approval
```

Offline fallbacks stay: Wikipedia, saved sources, Kokoro/Piper, whisper.cpp, Pillow draft cover, FFmpeg edit, last imported analytics, copy/export handoff.
