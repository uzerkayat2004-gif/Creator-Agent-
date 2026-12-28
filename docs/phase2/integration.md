# Phase 2 integration notes: research (checkpoints A and B)

Base: `5ed38ab095a99009ae91dc401b7e4ac2dee025e8`. Phase 1 read for compatibility:
`192dd0ff9021bf1e50507f9146a08e00bf5213f5`.

## Checkpoint A: contracts

New files only, under `lib/engine/research/`. No existing file changed, and
nothing in the running app calls these yet.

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

- Accounts side: implement `ResearchGrant` (`connectionId`, `externalAccountId`,
  `destinationId`, `revocationGeneration`, `workspaceId`, `platform`) and pass
  `ResearchGate.grantCurrent`. Without the callback every private read is
  `disconnected`; without a grant it is `denied`.
- `p2/accounts` at `650c42e` has no grant class yet. Its
  `ProjectDestinationBinding` carries these fields under the same names, with
  `provider` as the platform name (`ResearchPlatform.tryParse`).
- `destinationId` is the channel, profile or page. It and
  `revocationGeneration` are part of `ResearchRequest.fingerprint`, so channels
  under one login never share a cache or dedupe key. A request may also name
  `destinationId`; a grant for another destination is `denied`.
- `grantCurrent` must check revocation generation, expiry and the signed-in
  identity. It is called before dispatch and again before a result is returned.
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

## Not wired yet

- `ca_*` research tools, the "search X for" shortcuts in `tool_routing.dart`,
  base `creator_schedule.dart` watches and Phase 1 watches still use their
  existing paths.
- `GrantedTools` should be given the live `CapabilityGrant.tools` from
  `CreatorBridge`; `scheduledAllowed` the per-provider background setting.
