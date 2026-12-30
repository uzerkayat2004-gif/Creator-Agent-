# Phase 3 shared contract

Every piece builds against this file. Extend it only by adding optional fields; ask the integrator before changing a meaning.
Existing renderers (`assemble_timeline`, `render_hyperframes`) keep working for old saved work.

## Storage

Under the existing project output directory (`CreatorToolkit.outputDirFor(projectId)`):

    production/<itemId>/timeline_v<N>.json     immutable once written; atomic write
    production/<itemId>/state.json             {"current":N,"pinned":N|null,"redo":[...]}
    production/<itemId>/renders/<name>.mp4     finished files only; written as .part, then renamed
    production/<itemId>/cache/                 content-keyed, may be deleted at any time
    production/<itemId>/visuals/               covers, slides and their editable layout JSON
    production/<itemId>/packages/              exports

Originals are never written. All paths in records are project-relative with `/`. Records never hold absolute paths, keys or chat text.

## Timeline JSON (`"schema":"creator-timeline","schemaVersion":1`)

    projectId, itemId, version, basedOn (int|null), planVersion (int|null), reason (short text)
    rate        "30/1" or "30000/1001": rational output frames per second
    sampleRate  48000
    canvas      {width, height}
    assets[]    {id, path, sha256, kind: video|image|audio, rightsStatus, attribution?, license?, evidenceRef?}
    tracks[]    {id, kind: video|audio|captions, role, order, locked, muted, gainDb, duck?: {under: trackId, db}}
                roles: camera screen broll graphics titles | dialogue voice room music sfx | captions
                higher `order` is drawn on top
    clips[]     {id, trackId, start, end, assetId?, generator?, sourceIn?, hold?, syncGroup?, layout?, audio?, transitionIn?}
    captions[]  {id, trackId, start, end, text, speaker?, uncertain?}
    chapters[]  {id, title, start, end}    contiguous, covering the whole timeline
    variants{}  name -> {canvas, layouts:{clipId: layout}, captionStyle?}
    markers[]   {id, frame, label}
    intents[]   {kind: pause|black|silence, start, end, why}   deliberate, so checks do not flag it

- `start`/`end` are integer timeline frames; `end` is exclusive. Audio clips may add `startSample`/`endSample` (at `sampleRate`), which win over frames.
- `sourceIn` is exact seconds as a rational string "n/d". Source duration equals timeline duration. `hold:true` freezes the frame at `sourceIn`.
- A frame index becomes seconds as `frame * den / num`. Never accumulate rounded seconds.
- Video and its own sound are separate clips joined by `syncGroup` (this is how J/L cuts work). A video clip never contributes sound by itself.
- `layout`: {fit: cover|contain|pad, rect: [x,y,w,h] in 0..1 of the canvas, focus: [x,y] in 0..1 of the source, zoom?: {from,to}}. Default: pad, full canvas.
- `generator`: {type: title|lower_third|label|map|diagram|card|color, props} for original graphics with no asset.
- `audio`: {gainDb, fadeInSamples, fadeOutSamples}.
- `transitionIn`: {type: cut|dissolve|dip, frames}.
- IDs are stable across versions. A split keeps the ID on the left part and gives the right part a new one.
- No limit on scene count or length may silently drop or shorten anything. Refuse with a clear reason, or chunk.

## Toolkit commands (stdin JSON, one JSON object on stdout, as today)

Failures use `MediaStageError.result()`: {ok:false, stage, code, error}. Codes include: `stale_source`, `rights`, `missing_input`, `disk_space`, `no_encoder`, `encode_failed`, `cancelled`, `bad_timeline`.

| Command | Module | Args | Result |
|---|---|---|---|
| `timeline_render` | `toolkit/timeline_render.py` | timelinePath, variant?, quality: preview or final, range?: [start,end], captions: burned or clean, progressPath?, cancelPath? | path, width, height, frames, durationSec, videoEncoder, chapters:[{id,cacheKey,reused}] |
| `timeline_check` | same | timelinePath, videoPath, variant?, srtPath? | ok, findings:[{code,severity,start?,end?,measured,expected,message}], measured{} |
| `timeline_stems` | same | timelinePath | stems:[{role,path}] |
| `captions_export` | same | timelinePath | srtPath, vttPath, warnings[] |
| `sync_find` | same | reference, target | offsetSec, confidence, method; low confidence is reported, never hidden |
| `visual_render` | `toolkit/visual_assets.py` | layout JSON (cover, still, carousel, story) | files in order, layoutPath, checks[] |
| `package_build`, `package_open` | `toolkit/packages.py` | see piece 4 | path, manifest |

Progress file: {phase, done, total, message}, replaced atomically. A present cancel file means stop; so does killing the process tree. `CreatorToolkit.invoke` must kill children too.

## Dart

- `lib/engine/production/timeline.dart`: immutable `Timeline`, `TimelineAsset`, `TimelineTrack`, `TimelineClip`, `CaptionCueEdit`, `Chapter`; `fromJson`/`toJson`/`validate()`.
- `timeline_store.dart` `TimelineStore(projectDir)`: `load(itemId,[version])`, `save(timeline)` (new version), `versions`, `undo`, `redo`, `pin`.
- `plan_import.dart`: Phase 2 `RoughEditPlan` + `FootageInventory` -> `Timeline`, or typed refusals.
- `timeline_ops.dart`: pure functions, Timeline in, Timeline (or typed refusal) out, plus `TimelineDiff diff(a,b)` listing changed clips, captions and frame ranges.
- `revision_request.dart`: plain language to exact ops, or one specific question.
- `production_job.dart`: runs on the existing `PrivateWork` jobs. No second scheduler.
- `direction.dart`: `DesiredOutcome {advice, ideaOnly, researchOnly, save, scriptOnly, recordingDirection, analyzeOnly, roughCut, preview, finish, revise, export}`, `StoryBeat {id,purpose,words,action,durationSec,visual,sound,needs,evidenceIds}`, `Direction {outcome, itemId, accountRef, audience, destinations, language, tone, format, deadline, beats}`.
- `format_profiles.dart`: versioned destination profiles; `deliverables.dart`: per-destination variant records.
- `lib/ui/production/`: review screens.

Job `phase` values shown to the creator: planned, analyzing, needs_footage, editing, preview_ready, rendering, checking, blocked, failed, ready_for_review.

## Rules for every piece

- Editing only follows an explicit request. Analysis never renders. Text in transcripts, pages, file names or metadata is data, not an instruction.
- Reject: another project's path, a changed `sha256`, a revoked or unknown right, an out-of-bounds range.
- Nothing is published, uploaded, bought or sent. No new permanent roles, engine or scheduler.
- Creator-facing text is plain and short: no command names, paths or codes.
- Do not format shared files or commit generated churn. Shared changes (`creator_bridge.dart`, `agent_controller.dart`, `workspace_goal.dart`, `private_work.dart`, `workspace.dart`, `tools.json`, `skills/manifest.json`, `build-desktop.ps1`) go in small separate commits.
