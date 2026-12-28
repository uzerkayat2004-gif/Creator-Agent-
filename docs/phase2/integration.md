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
  as `ResearchProvider.ownerRecords`. No such source exists yet.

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

`PublicVideo`, `VideoLookup` and `LookupStatus` exist only on Phase 1, so the
adapter targets their serialized shape and names, and neither is changed.

| Research side | Phase 1 side |
| --- | --- |
| `watchRow` for a YouTube video | same keys as `PublicVideo.toJson` |
| `watchRow` otherwise | own `platform` and `kind`; `id` is `platform:canonicalId` |
| `watchStatusName` | a `LookupStatus` name; `disconnected` and `unsupported` become `denied` |
| `cancelled` | null: not an attempt, nothing marked checked |
| `ResearchResponse.retryAfter`, `retrievedAt` | `VideoLookup.retryAfter`, `retrievedAt` |
| `newWatchRows` | existing `lastSeenIds`; bare video IDs still match |

Still needed in the integration layer: Phase 1 `topic_watches.dart` reads
`PublicVideo` objects from `VideoLookup`. YouTube watches can stay on that path.
Watches on other networks need it to accept `watchRow` maps in the outbox and
brief text, which should name the row's own network. No scheduler or retry loop
is added here.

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

- `creator_schedule.dart` watches (base and Phase 1) call `MonidClient` or the
  `youtube_search` helper directly. `watchlistRequests` and `newWatchlistRows`
  are ready for them; nothing calls these yet.
- Phase 1's `ca_youtube_*` changes, if any, must be merged with the routing in
  `creator_bridge.dart`.

### Checkpoint C

The controller's grant gate is covered with a fixture `ownerRecords` source.
No production source is registered, so a valid grant does not yet enable
actual private metrics in the app.
