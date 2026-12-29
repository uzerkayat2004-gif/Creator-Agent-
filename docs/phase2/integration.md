# Phase 2 integration notes: research (checkpoints A and B)

Base: `5ed38ab095a99009ae91dc401b7e4ac2dee025e8`. Phase 1 read for compatibility:
`192dd0ff9021bf1e50507f9146a08e00bf5213f5`.

## Checkpoint A: contracts

Checkpoint A added new files only, under `lib/engine/research/`.

| File | Contents |
| --- | --- |
| `research_contracts.dart` | Request, response, evidence, status, resource, caller, grant interface |
| `research_dispatch.dart` | `researchRoutes` (platform to provider), `ResearchGate`, `ResearchDispatcher`, `ResearchSource` |
| `research_watch_adapter.dart` | Watch status names, watch rows, `EvidenceRecord` mapping |
| `research_intake.dart` | Public topic and network names to one request per network |

Every read goes through `ResearchDispatcher.dispatch`. A `ResearchSource` must
not be called directly.

`researchRoutes` states which operations have an approved source in principle.
An operation a provider client cannot verify must be answered by that source as
`unsupported`.

## For other pieces

### Identity and grants (checkpoint C)

- `ResearchAccountGrant.fromAnalytics` adapts a verified
  `SocialAccountGrant` for the analytics operation; ordinary account read
  grants do not authorize metrics. The controller supplies its own
  `SocialAccountStore` to `ResearchService`. Without a grant the read is
  `denied`; a stale grant or one the store did not issue is `disconnected`.
- `destinationId` is the channel, profile or page. It and
  `revocationGeneration`, `channelEpoch`, and `bindingEpoch` are part of
  `ResearchRequest.fingerprint`. A grant for another destination is `denied`.
- `ResearchGate.grantCurrent` delegates to `SocialAccountStore.isGrantCurrent`
  before dispatch and again before a result is returned. It checks the active
  identity, operation, expiry and revocation; relinking a project does not
  reactivate its prior grants.
- Only `project-manager` and the app's own screens (`ResearchCaller.ownerRole`)
  may make private reads. App code sets the role; `ResearchNeed.fromModelArgs`
  rejects role, account, provider and endpoint arguments.
- The only private operation is `accountMetrics`, served by a source registered
  as `ResearchProvider.ownerRecords`. This source reads saved observations only.

### Browser (checkpoint D)

No browser operation is part of these contracts.

### Footage and playbooks (checkpoint E)

Cite public findings by `ResearchEvidence.ref`. `missing` lists what a source
did not return; a null metric is unknown, not zero.

## Phase 1 mapping

The base has no Phase 1 types, so the integration layer passes plain values.

| Phase 1 | Research |
| --- | --- |
| `requestId` | prefix of `operationId` |
| `threadKey` | `ResearchCaller.threadKey` |
| `projectId`, `CreatorIntent.itemId` | `ResearchRequest.projectId`, `itemId` |
| `CreatorIntent.destinations` | `planTopicResearch(platforms:)` |
| `needsFreshEvidence` | `maxAge` of 12 hours, otherwise 24 |
| `accountId` | resolved by the identity service into `ResearchRequest.grant` |
| `WorkingBrief`, message text | not passed; the caller supplies a short public `topic` |

`CreatorIntent.destinations` are where content will be published. They are not
always where to research; the integration layer chooses.

`planTopicResearch` reports networks it cannot search (`skipped`) and never
substitutes another.

## Watches

`PublicVideo`, `VideoLookup` and `LookupStatus` are the Phase 1 watch types.
The compatibility runner adapts typed public results before handing them to
the same delivery path.

| Research side | Phase 1 side |
| --- | --- |
| `watchRow` for a YouTube video | `PublicVideo` fields, including an optional handle for matching |
| `watchRow` otherwise | own `platform`, `kind`, canonical ID, URL, excerpt, and observation time; the deduplication ID is platform-scoped |
| `watchStatusName` | a `LookupStatus` name; `disconnected` and `unsupported` become `denied` |
| `cancelled` | null: not an attempt, nothing marked checked |
| `ResearchResponse.retryAfter`, `retrievedAt` | `VideoLookup.retryAfter`, `retrievedAt` |
| `newWatchlistRows` | deduplicates adapted results; the runner still uses `lastSeenIds` to suppress repeats |

`topic_watches.dart` uses the existing watch's request ID, call budget, retries,
outbox and check-in schedule. The workspace monitor form lets the creator choose
YouTube, TikTok, Reddit, Instagram, X, or LinkedIn. Existing watches still
default to YouTube. Each network uses only its approved public operations:
YouTube searches and channel uploads, TikTok searches and profile uploads,
Reddit searches and subreddit posts, Instagram and X searches, and LinkedIn
member and company posts. Non-YouTube watches require scheduled consent for
their own provider and never fall back to YouTube. The monitor records the
number of unidentified rows without presenting their raw payloads as findings.
The existing chat-created watches and unanswered check-in settings still use
YouTube; use the workspace monitor form for other networks.

## Checkpoint B: providers and wiring

| File | Contents |
| --- | --- |
| `monid_source.dart` | `ResearchSource` over the existing `MonidClient.lookup` |
| `treg_client.dart`, `treg_source.dart` | Fixed `:free` endpoint list, token, permissions, HTTP |
| `research_quota.dart` | Device-wide Treg allowance, `workspace.data['tregQuota']` |
| `research_cache.dart` | In-memory cache and in-flight sharing per provider |
| `research_rows.dart` | Provider rows to `ResearchEvidence` |
| `research_synthesis.dart` | Combined answers, watchlists, feedback groups, format comparison |
| `research_service.dart` | Builds the sources; answers research tool calls |

Contract changes since checkpoint A: `ResearchOperation.trends` (web, served by
Treg), `ResearchResponse.copyWith(retrievedAt:, cost:)`,
`ResearchDispatcher.forget` and `fallbacks`. `ResearchGrant` and
`ResearchRequest` are unchanged.

Shared files touched:

| File | Change |
| --- | --- |
| `monid_client.dart` | Calls under way count against quota; `MonidResult.retrievedAt` (as Phase 1); disconnect clears the cache |
| `creator_bridge.dart` | `research` service, `toolsFor`, research tools routed through it |
| `agent_controller.dart` | Builds `TregClient` and `ResearchService`; `tregTransport` for tests |
| `contracts/tools/tools.json`, `tool_catalog.g.dart` | New networks and `alsoNetworks` on the social tools |
| `tool_routing.dart` | Turns naming Instagram, Facebook, Threads or LinkedIn research offer the social tools |
| `main.dart`, `ui/dialogs.dart` | Treg card in Research sources |

### Routing of the existing tools

- `ca_youtube_search`, `ca_youtube_channel`, `ca_youtube_transcript`,
  `ca_x_search`, `ca_reddit_search` use the approved provider when it is
  connected and, for scheduled runs, permitted. Otherwise, or when the provider
  cannot do the read (`unsupported`, `unavailable`, `malformed`, Shorts-only
  search, a single post URL, a subreddit filter), the previous free helper
  answers and the result carries `sourceSubstitution`. A refusal or a limit is
  never retried through the helper.
- `ca_social_*` for YouTube, Reddit and TikTok keep the direct `MonidClient`
  path, unless `alsoNetworks` asks for a combined answer.
- Treg results are never used for YouTube, Reddit or TikTok.
- An uploads read with confirmed formats and public view counts carries
  `formatComparison`. `ca_social_comments` carries `feedbackGroups`, a keyword
  reading of the returned comments.

### Still on their own paths

- YouTube watches still use the direct YouTube helper when the existing
  fallback policy allows it; they retain the legacy Monid adapter when the
  typed service is absent.
- Phase 1's `ca_youtube_*` changes, if any, must be merged with the routing in
  `creator_bridge.dart`.

### Checkpoint C

In project Accounts → Saved stats, the owner can import daily `date,count`
CSV (blank means unknown) or explicitly associate a saved channel day with a
verified destination. A changed channel count does not inherit that association.
The Project Manager's `ca_get_metrics` reads that scope via the dispatcher,
without public fallback or answer reuse. When no destination is bound, the
separate "Allow local metrics for YouTube" permission (also X and LinkedIn)
exposes channel totals and that project's imports, never a signed-in identity.

Public provider rows have `access: public`; private records have
`access: saved_only` and preserve source and observation day. There is no
authenticated fresh dashboard route. Account or browser control changes
invalidate pending grants. A new binding or revocation generation needs
new associations/imports. These records are not a scheduled watch source.
