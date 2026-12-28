# Phase 3 editing handoff

Phase 2 measures creator-supplied footage locally, links evidence, asks for missing coverage, assesses rights and saves a private plan. Phase 3 turns approved decisions into an editable timeline, previews and renders. An `edit_plan` is not an edited video, even when `analyzeOnly` is false.

## Tested sample plan — Local, Linux

The input was a synthetic two-second H.264 clip at 320×180, 30 fps, with no audio. The request supplied the founder take and asked for founder and reaction beats. Real FFprobe/FFmpeg analysis and the Dart planner selected the founder take, requested only the missing reaction, and wrote private JSON and Markdown. There was no transcription, semantic vision, rendering or playback review. The hash identifies the tested file; an encoder on a different build may produce different bytes.

```json
{
  "projectId": "founder-demo",
  "itemId": "product-demo",
  "planVersion": 1,
  "artifactKind": "edit_plan",
  "analyzeOnly": true,
  "timebase": "30/1",
  "shotRoles": ["founder", "reaction"],
  "decisions": [
    {
      "projectId": "founder-demo",
      "itemId": "product-demo",
      "sourceAssetId": "take-2",
      "sourceVersion": "3710b6f00418b9436a7b9ae49b94fa22244501c51c89bb0ac227295c4c66b442",
      "sourceInSec": 0.0,
      "sourceOutSec": 2.0,
      "timelineInSec": 0.0,
      "timelineOutSec": 2.0,
      "shotRole": "founder",
      "confidence": 0.65,
      "evidenceRef": "inventory.json#asset=take-2&sha256=3710b6f00418b9436a7b9ae49b94fa22244501c51c89bb0ac227295c4c66b442",
      "rightsStatus": "creatorOwned"
    }
  ],
  "missingInputRequests": ["Supply a usable, rights-cleared shot for reaction."],
  "qualityFlags": [],
  "suggestions": ["founder → take-2: No blocking technical interval detected. Review story and delivery manually."],
  "validationErrors": []
}
```

Re-run `flutter test --no-pub test/footage_analysis_test.dart test/footage_wiring_test.dart`. The bridge test uses the same synthetic clip recipe and checks persistence, evidence-backed selection, the missing reaction, rights triage, refusal of foreign paths and no renderer calls. The larger service fixtures additionally compare exact time ranges against synthetic silence, loudness, black frames, scene changes and SRT conflicts, and verify replacement and invalidation.

## Media exchange

| Record | Contract and use |
| --- | --- |
| Inventory | `FootageInventory` scopes `ClipAssetAnalysis` records by project and item. Resolve each asset ID and project-relative path inside that project; verify `contentHash` against the plan's `sourceVersion` before editing. Metadata includes duration, dimensions, orientation, rational FPS/timebase, codecs, audio presence/channels/sample rate, source start times, technical issue intervals, timecoded evidence and supplied SRT cues/conflicts. |
| Director and rights | `DirectorShotList` pairs missing roles with practical recording direction. `VisualRightsManifest` records source, attribution, license, status, evidence, permitted use, restrictions and alternatives. Search evidence is not rights evidence. Unknown or competitor material cannot enter an approved cut; permitted reference is for inspiration, not automatic reuse. |
| Plan | `RoughEditPlan` declares a version and rational frames per second. Each `EditDecision` links project/item, asset/version, source and timeline ranges in seconds, shot role, confidence, evidence and rights. Treat out points as exclusive and retain exact frame positions in any Phase 3 model. Confidence describes the selection heuristic, not creative quality. |
| Artifacts | `<project>/footage_analysis/<item>/inventory.json`, `edit_plan_v<N>.json`, `shot_sheet_v<N>.md` and `latest_plan.json`. A newer inventory can supersede older evidence; reject stale versions instead of silently relinking. Keep originals immutable and do not export these private records or media to public services. |

Phase 2 supports read-only local measurement, SRT checks, candidate ranking, linear trim suggestions, rights-aware preflight, missing shot requests, scoped caching and versioned plan export. The plan validator checks source and timeline bounds, gaps, overlaps and versions; uncertain sync and frame-rate conversion are flagged for review. Existing tools separately support probing, frame extraction, narration/transcription where available, trim, vertical reframe, caption burn-in, audio normalization, assembly and private graphics rendering. They do not execute this plan as a timeline. Phase 2 does not verify speech or visual intent without evidence, sync separate tracks, author a multitrack sequence, mix audio, render or establish improved playback quality.

## Production backlog, in quality order

1. **Story and pacing.** Choose an evidence-backed opening, remove redundant setup and poor takes, and preserve meaningful pauses. Plan B-roll and visual changes by beat. Use distinct structures for founder demos, historical explainers, authentic reactions and long chapters; avoid blanket jump cuts and repeated stock motion. Validate beat order against the brief and preview the transitions.
2. **Timeline and precision editing.** Build a non-destructive multitrack timeline with source trims, ripple edits, J/L cuts, overlays, picture-in-picture and reaction layouts. Synchronize separate face and screen tracks; combine generated and supplied material without overwriting either. Support chapter rendering, multiple aspect ratios, readable framing and selective revisions with undo. Validate sync, frame conversion, stale media, overlap and revision scope.
3. **Sound and captions.** Synchronize, clean, level and mix permitted dialogue/audio while protecting intelligibility and peaks. Time captions to verified speech, support speaker labels and corrections, check safe zones and line breaks, and export editable subtitles. Never invent words. Listen through previews and check peak levels, drift and caption timing.
4. **Visual design.** Check framing, focus and exposure; match color and white balance. Add maps, diagrams, labels, lower thirds, deliberate motion and cover variants in the creator's style. Prioritize relevant footage and legibility over decoration. Review sampled frames across aspect ratios and check interface readability.
5. **Output and review.** Generate private previews, inspect frames and listen to audio. Check sync, missing media, aspect ratios, subtitle crop, duration and rights before separate platform exports and editable handoff. Accept plain-language revisions, preserve the previous cut, and show the creator exactly what changed.

## Phase 3 pass test

From the same authorized inputs, privately compare the previous cut and revised cut for a 30-second founder clip, a historical Short, an authentic multitrack reaction and a 15-minute chaptered landscape export. Inspect facts and source rights, pacing, dialogue intelligibility, composition, sync and caption quality; audition audio and check sampled frames and exports. Ask the owner to judge both cuts privately and record disagreements separately from technical checks. Demonstrate one localized revision and undo; verify untouched items and source files are unchanged. Record Local playback and Owner verified judgment separately. None of these render or owner acceptance checks was performed for Phase 2.
