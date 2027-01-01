import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';

import '../../data/workspace.dart';
import '../../data/workspace_contracts.dart';
import '../../tools/creator_toolkit.dart';
import '../agent_controller.dart' show PrivateWork, CreatorSchedule;
import '../capability_policy.dart';
import '../turn_policy.dart';
import 'automatic_covers.dart';
import '../turn_evidence.dart';
import 'direction.dart';
import 'format_profiles.dart';
import 'plan_import.dart';
import 'revision_request.dart';
import 'timeline.dart';
import 'timeline_ops.dart';
import 'timeline_outputs.dart';
import 'timeline_store.dart';

/// The subject, not the order for it, goes on a cover.
String coverTitle(String objective, String fallback) {
  final asked = withoutOwnFootage(objective.isEmpty ? fallback : objective);
  final topic = publicTopic(
    RegExp(r'\babout\s+(.+)$', caseSensitive: false, dotAll: true).firstMatch(asked)?[1] ?? asked,
  );
  final title = topic.isEmpty ? fallback : topic;
  return '${title[0].toUpperCase()}${title.substring(1)}';
}

/// The render step belongs to PrivateWork. It owns scheduling, retry budget,
/// interruption recovery and the creator's ordinary pause and stop controls.
class ProductionJob {
  static const _captionLayout = 'safe-bands-v1';

  ProductionJob(
    this.owner, {
    required this.launch,
    required this.notify,
    required this.disposed,
  });
  final PrivateWork owner;
  final void Function(Data job) launch;
  final void Function() notify;
  final bool Function() disposed;
  Workspace get ws => owner.ws;
  CreatorToolkit get toolkit => owner.ctrl.toolkit;

  static const _syncNote =
      ' Check sync in the preview and mark a clap if it needs adjusting.';
  static const _manager = 'project-manager';
  static const _running = {'queued', 'running', 'interrupted', 'paused'};
  static const _controls = {'status', 'pause', 'resume', 'retry', 'cancel'};
  static final _command = RegExp(
    r'^(?:please |now |can you |could you )*(undo|redo|pin|preview|finish|render|import|pause|cancel|retry|resume|status|stop)\b(?: (?:my |the |this |a )?(?:(?:timeline|cut|edit plan|preview|video|render|edit|version|job|it|v?\d+|rough cut|final|last change|that change|that|again|please) ?)+)?[.!?]*$',
  );
  static final _clean = RegExp(
    r'^(?:please |now |can you |could you )*(preview|finish|render) (?:a |the |my )?(?:clean (?:video|cut|preview|version)|(?:video|cut) without (?:burned-in )?captions)[.!?]*$',
  );
  static bool _cleanRequested(String? text) =>
      text != null && _clean.hasMatch(unquoted(text).trim().toLowerCase());
  static final _edit = RegExp(
    r'^(?:please |now |can you |could you )*(?:use|replace|switch|swap|pick|choose|change|make|reduce|shrink|go with|put)\b.*\b(?:take|captions?|subtitles?)\b',
  );
  static final _structured = RegExp(
    r'^(?:please |can you |could you )?(?:trim|split|hold|reorder|insert|align|overlay|mute|adjust|move|ripple delete|add a cutaway)\b.*\b(?:timeline|clip|shot|track|caption|frame|frames|cutaway)\b',
  );
  static final _sync = RegExp(
    r'^(?:please |can you |could you )?(?:sync|align) (?:clip |track )?([a-z0-9_-]+) (?:to|with) (?:clip |track )?([a-z0-9_-]+)(?: (?:using|by) audio)?[.!?]*$',
    caseSensitive: false,
  );
  static final _blockedMarkers = RegExp(
    r'^\s*(?:transcript|captions?|subtitles?|quote|quoted|excerpt|email|comment|log|example|sample)\s*:|\b(?:analysis|analyze|analyse|advice|ignore|only discuss|just talking|just explain|brainstorm|suggest ideas?|ideas? only|outline only|script only|shot list only|what do you think)\b',
  );
  static final _fullVideoBuild = RegExp(
    r'\b(?:make|create|build|produce|prepare|put together|generate|assemble|render)\s+(?:me\s+)?(?:a\s+|an\s+|the\s+|my\s+|new\s+)?(?:\d+[-\s]?(?:s|sec|seconds?|min|minutes?)\s+)?(?:private\s+|vertical\s+|landscape\s+|square\s+|narrated\s+|faceless\s+|animated\s+)*(?:youtube\s+)?(?:shorts?|reels?|tiktoks?|videos?)\b',
  );
  static final _negatedPublish = RegExp(
    r"\b(?:do not|don't|dont|never|without|not|no)\s+(?:publish|publishing|upload|uploading|post|posting|send|sending|share|sharing|release|releasing|schedule|scheduling)(?:\s+(?:it|this|that|anything|to\s+\w+|on\s+\w+|online|yet|now))*\b",
  );
  static final _publishOrDestructive = RegExp(
    r'\b(?:publish|upload|destroy|wipe|erase|spend|buy|purchase|pay|post to|schedule on)\b|\bdelete\s+(?:the\s+|my\s+|this\s+|all\s+)?(?:project|workspace|account|channel|files?|videos?|folder|everything)\b|\bremove\s+(?:the\s+|my\s+|this\s+|all\s+)?(?:project|workspace|account|channel|files?|folder|everything)\b',
  );
  static final _negatedProduction = RegExp(
    r"\b(?:do not|don't|dont|never|no|without|avoid|skip|stop (?:before|after))\s+(?:a\s+|the\s+|any\s+)?(?:make|making|create|creating|build|building|produce|producing|edit|editing|cut|cutting|trim|trimming|assemble|assembling|import|importing|render|rendering|preview|previewing|finish|finishing|export|exporting|touch|touching|change|changing|modify|modifying|video|outline|research)\b",
  );
  static final _questionStart = RegExp(
    r'^(?:how|what|why|when|where|which|who|should|is|are|was|were|do|does|did)\b',
  );
  static final _politeRequest = RegExp(
    r'^(?:please\s+|now\s+)?(?:can|could|would)\s+you\b',
  );
  static final _productionVerb = RegExp(
    r'\b(?:make|create|build|produce|prepare|put together|generate|assemble|render|finish|cut|edit|set up|setup|add|update|re-?cut|trim|sync|style|place|burn|export)\b',
  );
  static final _videoTarget = RegExp(
    r'\b(?:youtube\s+shorts?|shorts?|reels?|tiktoks?|videos?|timelines?|cuts?|rough\s+cuts?|edits?|previews?|captions?|subtitles?|scenes?|shots?|clips?|voiceovers?|narrations?)\b',
  );
  static final _previewTarget = RegExp(
    r'\b(?:preview|proof\s+cut|draft\s+cut|rough\s+cut)\b',
  );
  static final _finishTarget = RegExp(
    r'\b(?:render|finish|final|full\s+cut|mp4|youtube\s+shorts?|shorts?|reels?|tiktoks?|videos?)\b',
  );
  static final _textOnly = RegExp(
    r'\b(?:only\s+(?:a\s+|the\s+)?(?:script|outline|captions?|ideas?|hooks?|titles?|tweet|post)|just\s+(?:a\s+|the\s+)?(?:script|outline|ideas?|hooks?|titles?|write))\b',
  );
  static final _nonTimelineTask = RegExp(
    r'\b(?:add|create|make|list|complete|move|reschedule)\s+(?:a\s+|the\s+|my\s+)?(?:task|todo|to-do|milestone|reminder|note|memory|project|tweet|thread|email|newsletter|blog(?:\s+post)?)\b',
  );
  static final _assembleTarget = RegExp(
    r'\b(?:assemble|import|build)\b.*\b(?:timeline|edit\s+plan|plan|cut)\b',
  );
  static final _editTarget = RegExp(
    r'\b(?:captions?|subtitles?|scenes?|shots?|clips?|tracks?|cuts?|timeline)\b',
  );
  static final _explicitEditVerb = RegExp(
    r'\b(?:set up|setup|add|update|edit|trim|sync|style|place|burn|arrange|adjust|replace|swap|change|move|split|reorder|hold)\b',
  );

  static String? _blockedText(String request) {
    final text = unquoted(request).trim().toLowerCase();
    if (text.isEmpty) return null;
    final limits = TurnLimits.parse(request);
    if (limits.privateTalk ||
        limits.noTools ||
        limits.saveOnly ||
        limits.readOnly ||
        limits.researchOnly ||
        _blockedMarkers.hasMatch(text) ||
        _negatedProduction.hasMatch(text) ||
        RegExp(r'\b(?:tell me|explain|show me) how\b').hasMatch(text) ||
        _questionStart.hasMatch(text) ||
        (text.endsWith('?') && !_politeRequest.hasMatch(text))) {
      return null;
    }
    final withoutNoPublish = text.replaceAll(_negatedPublish, ' ');
    if (_publishOrDestructive.hasMatch(withoutNoPublish)) return null;
    return text;
  }

  static String? _directActionFor(String request) {
    final text = _blockedText(request);
    if (text == null) return null;
    final action = _command.firstMatch(text)?[1] ?? _clean.firstMatch(text)?[1];
    if (action == 'stop') return 'cancel';
    if (action == 'render') {
      return text.contains('preview') ? 'preview' : 'finish';
    }
    if (action != null) return action;
    if (_sync.hasMatch(text) ||
        _structured.hasMatch(text) ||
        (!_fullVideoBuild.hasMatch(text) && _edit.hasMatch(text))) {
      return 'edit';
    }
    return null;
  }

  static bool _isNaturalProduction(String text) =>
      _productionVerb.hasMatch(text) &&
      _videoTarget.hasMatch(text) &&
      !_textOnly.hasMatch(text) &&
      !(_nonTimelineTask.hasMatch(text) &&
          !RegExp(r'\b(?:timeline|render|assemble|preview|finish)\b')
              .hasMatch(text));

  static String? _naturalActionFor(String text) {
    if (!_isNaturalProduction(text)) return null;
    if (_assembleTarget.hasMatch(text)) return 'import';
    if (_previewTarget.hasMatch(text) &&
        !RegExp(r'\b(?:finish|final|full\s+cut)\b').hasMatch(text)) {
      return 'preview';
    }
    if (_editTarget.hasMatch(text) &&
        !RegExp(r'\b(?:render|finish|full\s+cut|mp4)\b').hasMatch(text) &&
        _explicitEditVerb.hasMatch(text)) {
      return 'edit';
    }
    if (_finishTarget.hasMatch(text)) return 'finish';
    return 'edit';
  }

  static String? actionFor(String request) {
    final direct = _directActionFor(request);
    if (direct != null) return direct;
    final text = _blockedText(request);
    return text == null ? null : _naturalActionFor(text);
  }

  /// Timeline actions authorized by [request]. Single-command requests stay
  /// bound to that one action; natural local video production requests allow
  /// importing, editing, previewing, finishing and checking status without
  /// unlocking pause/cancel/undo/redo/pin or publishing.
  static Set<String> allowedActionsFor(String request) {
    final direct = _directActionFor(request);
    if (direct != null) return {direct};
    final text = _blockedText(request);
    if (text == null || !_isNaturalProduction(text)) return const {};
    if (_previewTarget.hasMatch(text) &&
        !RegExp(r'\b(?:finish|final|full\s+cut)\b').hasMatch(text)) {
      return const {'import', 'edit', 'preview', 'status'};
    }
    if (RegExp(
          r'\b(?:render|finish|final|full\s+cut|mp4|make|create|build|produce|prepare|put together|generate|assemble)\b',
        ).hasMatch(text) &&
        _finishTarget.hasMatch(text)) {
      return const {'import', 'edit', 'preview', 'finish', 'status'};
    }
    return const {'import', 'edit', 'preview', 'status'};
  }

  static bool allowsAction(String request, String? action) =>
      action != null && allowedActionsFor(request).contains(action);

  Data? latest(String pid, String item) => owner.jobs
      .where(
        (j) =>
            j['timelineJob'] == true &&
            j['workspaceId'] == pid &&
            j['itemId'] == item,
      )
      .firstOrNull;

  /// Local chat commands are scoped to the focused item or this chat's most
  /// recent private cut. A timeline on disk alone cannot start any work.
  ({String action, ContentItem item})? route(
    String text,
    String thread,
    Data? project,
  ) {
    // An explicit edit outside the deterministic grammar may be proposed
    // via the scoped Manager tool and still goes through structured validation.
    if (!_sync.hasMatch(unquoted(text).trim()) &&
        _structured.hasMatch(unquoted(text).trim().toLowerCase())) {
      return null;
    }
    final action = _directActionFor(text);
    if (action == null || owner.ctrl.bridge == null) return null;
    final item = ws.itemForThread(thread) ?? owner.recentItem(thread);
    if (item == null ||
        item.archived ||
        (project != null && item.workspaceId != project['id'])) {
      return null;
    }
    if (_controls.contains(action) &&
        latest(item.workspaceId, item.id) == null) {
      return null;
    }
    if (action != 'import' && !_controls.contains(action)) {
      try {
        if (!TimelineStore(toolkit.workspaceOutputDir(item.workspaceId))
            .file(item.id, 'state.json')
            .existsSync()) {
          return null;
        }
      } catch (_) {
        return null;
      }
    }
    return (action: action, item: item);
  }

  Future<String?> reply(
    String text,
    String thread,
    Data? project,
    String? requestId,
  ) async {
    final target = route(text, thread, project);
    if (target == null) return null;
    final item = target.item;
    final store = TimelineStore(toolkit.workspaceOutputDir(item.workspaceId));
    try {
      final number = int.tryParse(RegExp(r'\d+').firstMatch(text)?[0] ?? '');
      final result = await command(
        thread,
        {
          'projectId': item.workspaceId,
          'itemId': item.id,
          'action': target.action,
          'version': target.action == 'pin' && number != null
              ? number
              : store.load(item.id)?.version,
          if (target.action == 'import')
            'planVersion':
                number ??
                PlanImport(store.projectDir).service
                    .loadPlan(projectId: item.workspaceId, itemId: item.id)
                    ?.planVersion,
        },
        requestId: requestId ?? id(),
        text: text,
      );
      return result['message'] ?? result['error'];
    } catch (_) {
      return 'Check the saved version and current edit plan.';
    }
  }

  void _checkScope(String pid, String itemId) {
    final project = ws.find(pid);
    final item = ws.contentItem(itemId);
    requireEdit(
      !disposed() &&
          !owner.ctrl.phoneLink.isReader &&
          project != null &&
          project['closed'] != true &&
          item != null &&
          !item.archived &&
          item.workspaceId == pid &&
          effectiveProjectRoles(ws, project).activeRoles.contains(0) &&
          CapabilityGrant.forWorkspace(
            roleId: _manager,
            policy: WorkspacePolicy.fromLegacyProject(project),
            item: item,
          ).tools.contains('ca_timeline'),
      'Choose an active video item with editing enabled.',
      'scope',
    );
  }

  Future<({Timeline timeline, Data evidence})> _alignAudio(
    Timeline t,
    String targetId,
    String referenceId,
    void Function() check,
  ) async {
    TimelineClip resolve(String name) {
      bool matches(String id) => id.toLowerCase() == name.toLowerCase();
      final exact = t.clips.where((c) => matches(c.id));
      final clip =
          (exact.isEmpty ? t.clips.where((c) => matches(c.trackId)) : exact)
              .singleOrNull;
      requireEdit(
        clip != null && clip.assetId != null && !clip.hold,
        'Which two recorded clip IDs should I line up?',
        'sync',
      );
      return clip!;
    }

    final target = resolve(targetId), reference = resolve(referenceId);
    requireEdit(
      target.id != reference.id &&
          (target.syncGroup == null || target.syncGroup != reference.syncGroup),
      'Choose two independently movable recordings.',
      'sync',
    );
    int start(TimelineClip c) => c.startSample ?? t.sampleAt(c.start);
    Data excerpt(String key, TimelineClip c) {
      final seek = c.sourceIn.split('/');
      return {
        key: t.asset(c.assetId!).path,
        '${key}In': double.parse(seek.first) / double.parse(seek.last),
        '${key}Duration':
            ((c.endSample ?? t.sampleAt(c.end)) - start(c)) / t.sampleRate,
      };
    }

    check();
    final measured = await toolkit.invoke('sync_find', {
      ...excerpt('reference', reference),
      ...excerpt('target', target),
    }, projectId: t.projectId);
    check();
    final lag = measured['offsetSec'], confidence = measured['confidence'];
    requireEdit(
      measured['ok'] == true && lag is num && confidence is num,
      'Which clap or marker should I line up?',
      'sync',
    );
    // The worker measures target minus reference in the trimmed sources.
    final shift =
        (start(reference) - start(target)) / t.sampleRate - (lag as num);
    final result = align(
      t,
      target.id,
      offsetSec: shift,
      confidence: (confidence as num).toDouble(),
    );
    return (
      timeline: result,
      evidence: {
        'method': 'audio_envelope',
        'target': target.id,
        'reference': reference.id,
        'offsetSec': lag,
        'shiftSamples': (shift * t.sampleRate).round(),
        'confidence': confidence,
      },
    );
  }

  /// Called from the review screen or a granted Manager turn. [text] is the
  /// actual creator message, never transcript or tool-supplied text.
  Future<Data> command(
    String thread,
    Data args, {
    required String requestId,
    String? text,
    bool Function()? current,
  }) async {
    try {
      final pid = args['projectId'] as String, item = args['itemId'] as String;
      final action = args['action'] as String;
      void check() {
        requireEdit(
          (thread == '$pid/0' || thread == 'home') && (current?.call() ?? true),
          'Choose the active item in this chat.',
          'scope',
        );
        _checkScope(pid, item);
      }

      check();
      final project = ws.find(pid)!;
      final account = project['accountRef'];
      if (args.containsKey('accountRef')) {
        requireEdit(
          args['accountRef'] == account,
          'Select this project’s account.',
          'scope',
        );
      }
      final old = latest(pid, item);
      if (_controls.contains(action)) {
        requireEdit(old != null, 'Choose an existing production job.');
        final job = old!;
        switch (action) {
          case 'cancel':
            owner.stop(job);
          case 'pause':
            owner.pause(job);
          case 'retry' || 'resume':
            if (owner.canContinue(job)) {
              return {'ok': true, 'message': owner.resume(job)};
            }
        }
        return {
          'ok': true,
          'jobId': job['id'],
          'message': owner.describe(job),
          'phase': job['phase'],
          'status': job['status'],
        };
      }
      requireEdit(!owner.ctrl.allPaused, 'Resume work in Settings first.');
      final store = TimelineStore(toolkit.workspaceOutputDir(pid));
      final importer = PlanImport(store.projectDir);
      final mode = _cleanRequested(text)
          ? 'clean'
          : args['captions'] ?? 'burned';
      requireEdit(
        const {'clean', 'burned'}.contains(mode),
        'Choose clean or burned-in captions.',
      );
      final key = timelineDigest([
        pid,
        item,
        account,
        requestId,
        action,
        args['variant'],
        if (mode == 'clean') mode,
      ]);
      final prior = owner.jobs.where((j) => j['commandKey'] == key).firstOrNull;
      if (prior != null) {
        return {
          'ok': true,
          'jobId': prior['id'],
          'message': owner.describe(prior),
          'phase': prior['phase'],
        };
      }
      final before = store.load(item);
      if (before != null && store.applied(item, key)) {
        _invalidate(before);
        return {
          'ok': true,
          'version': before.version,
          'message': 'Version ${before.version} is saved.',
        };
      }
      if (action == 'pin') {
        store.pin(item, args['version']);
        return {'ok': true, 'message': 'Saved your version choice.'};
      }
      requireEdit(
        !owner.jobs.any(
          (g) => g['itemId'] == item && _running.contains(g['status']),
        ),
        'Stop the current cut before changing it.',
      );
      if (action == 'import') {
        requireEdit(
          before == null || args['version'] == before.version,
          'Check the latest cut first.',
        );
        final planned = owner.jobs.where(
          (j) => j['projectId'] == pid && j['itemId'] == item && j['canvas'] != null,
        ).firstOrNull;
        final plan = await importer.load(
          item,
          args['planVersion'] as int,
          canvas: before?.canvas ??
              (VideoCanvas.requested(text ?? '') ??
                      VideoCanvas.saved(planned?['canvas']) ??
                      VideoCanvas.landscape)
                  .toJson(),
        );
        check();
        final saved = store.save(
          plan.withChanges({'version': before?.version ?? 0}),
          commandKey: key,
        );
        _invalidate(saved);
        return {
          'ok': true,
          'version': saved.version,
          'message':
              'Imported ${saved.clips.length} clips. The cut is ready to edit.${saved.syncUnverified ? _syncNote : ''}',
        };
      }
      requireEdit(
        before != null && args['version'] == before.version,
        'Read the current version first.',
        'stale_version',
      );
      final t = before!;
      if (action == 'edit' || action == 'undo' || action == 'redo') {
        final Timeline? saved;
        Data? sync;
        if (action == 'edit') {
          final match = text == null
              ? null
              : _sync.firstMatch(unquoted(text).trim());
          final ops = args['ops'];
          final op = ops is List && ops.length == 1 && ops.first is Data
              ? ops.first as Data
              : null;
          final audio = op?['op'] == 'align' && op!.containsKey('referenceId');
          final explicitStructured =
              text == null ||
              _structured.hasMatch(unquoted(text).trim().toLowerCase());
          final structured = explicitStructured || allowsAction(text, 'edit');
          Timeline? aligned;
          if (match != null || audio) {
            requireEdit(
              match != null ||
                  (op!.keys.every(const {'op', 'id', 'referenceId'}.contains) &&
                      explicitStructured),
              'Choose the two recordings to align.',
              'sync',
            );
            void recheck() {
              check();
              requireEdit(
                ws.find(pid)?['accountRef'] == account &&
                    !owner.ctrl.allPaused &&
                    store.load(item)?.version == t.version &&
                    !owner.jobs.any(
                      (g) =>
                          g['itemId'] == item && _running.contains(g['status']),
                    ),
                'Review the active cut before syncing.',
                'scope',
              );
            }

            await importer.verify(t);
            final result = await _alignAudio(
              t,
              match?[1] ?? op!['id'],
              match?[2] ?? op!['referenceId'],
              recheck,
            );
            aligned = result.timeline;
            sync = result.evidence;
          }
          final proposal = text == null || aligned != null
              ? null
              : RevisionRequest.parse(t, text);
          final next =
              aligned ??
              proposal?.timeline ??
              (ops != null && structured
                  ? RevisionRequest.structured(t, {
                      'version': args['version'],
                      'ops': ops,
                    })
                  : throw TimelineRefusal(
                      'question',
                      proposal?.question ?? 'Which shot should I change?',
                    ));
          final excluded = proposal?.excluded ?? const <String>{};
          final updated = _preserve(t, next, excluded);
          await importer.verify(updated);
          check();
          requireEdit(
            ws.find(pid)?['accountRef'] == account && !owner.ctrl.allPaused,
            'Review the active account before editing.',
            'scope',
          );
          saved = store.save(updated, commandKey: key);
        } else {
          saved = action == 'undo'
              ? store.undo(item, commandKey: key)
              : store.redo(item, commandKey: key);
        }
        final delta = diff(t, saved!);
        _invalidate(saved);
        return {
          'ok': true,
          'version': saved.version,
          'diff': delta.toJson(),
          'sync': ?sync,
          'message': sync != null
              ? 'Version ${saved.version}: moved ${sync['target']} by ${sync['shiftSamples']} samples using audio (confidence ${sync['confidence']}). Check sync in the preview.'
              : saved.version == t.version
              ? 'Already at that version.'
              : 'Version ${saved.version} saved. ${delta.ranges.isEmpty ? 'The timing is unchanged.' : 'Changed frames ${delta.ranges.map((r) => '${r.start}–${r.end - 1}').join(', ')}.'}',
        };
      }
      requireEdit(
        action == 'preview' || action == 'finish',
        'Choose preview or finish.',
      );
      final variant = args['variant'] as String?;
      requireEdit(
        variant == null || t.variants.containsKey(variant),
        'Choose a layout for this cut.',
      );
      final selected = store.load(
        item,
        t.data['preservedVariants']?[variant] ?? t.version,
      )!;
      final payload = selected.payloadKey(variant);
      final captions = TimelineOutputs.hasCues(selected) ? mode : 'clean';
      final duplicate = owner.jobs
          .where(
            (j) =>
                j['itemId'] == item &&
                j['workspaceId'] == pid &&
                j['accountRef'] == account &&
                j['payloadKey'] == payload &&
                j['variant'] == variant &&
                j['quality'] == action &&
                j['captions'] == captions &&
                (captions != 'burned' || j['captionLayout'] == _captionLayout) &&
                const {'awaiting_review', 'reviewed'}.contains(j['status']),
          )
          .firstOrNull;
      if (duplicate != null &&
          (action == 'preview' || TimelineOutputs.usable(duplicate, store)) &&
          ws.mediaVersion(List<String>.from(duplicate['files'])) ==
              duplicate['fileVersion']) {
        await importer.verify(selected);
        check();
        return {
          'ok': true,
          'jobId': duplicate['id'],
          'message': owner.describe(duplicate),
        };
      }
      final job = ws.createGoal(
        projectId: pid,
        title: ws.contentItem(item)!.title,
        steps: [],
      );
      job.addAll({
        'work': true,
        'workspaceId': pid,
        'itemId': item,
        'jobId': job['id'],
        'commandKey': key,
        'requestKey': requestId,
        'requestId': requestId,
        'threadKey': thread,
        'accountRef': account,
        'status': 'queued',
        'attempts': 0,
      });
      _prepare(job, selected, action, variant, captions);
      launch(job);
      notify();
      return {
        'ok': true,
        'jobId': job['id'],
        'phase': job['phase'],
        'message': action == 'preview'
            ? 'Making your private preview.'
            : 'Rendering your private cut.',
      };
    } on TimelineRefusal catch (e) {
      return {'ok': false, 'error': e.message, 'code': e.code};
    } catch (_) {
      return {
        'ok': false,
        'error': 'Check the current edit plan and selected version.',
      };
    }
  }

  /// A restart can follow the state rename but precede the workspace save.
  /// Reconcile only previously reviewed cuts without starting any new work.
  void recoverReviews() {
    final checked = <(String, String)>{};
    for (final job
        in owner.jobs
            .where(
              (g) =>
                  g['timelineJob'] == true &&
                  const {'awaiting_review', 'reviewed'}.contains(g['status']),
            )
            .toList()) {
      final pid = job['workspaceId'] as String, item = job['itemId'] as String;
      if (!checked.add((pid, item)) ||
          ws.find(pid) == null ||
          !safeTimelineId(pid)) {
        continue;
      }
      try {
        final current = TimelineStore(toolkit.workspaceOutputDir(pid))
            .load(item);
        if (current != null) _invalidate(current, recovering: true);
      } on Object {
        // Keep the previous review when the project drive is unavailable.
      }
    }
  }

  void _invalidate(Timeline t, {bool recovering = false}) {
    var changed = false;
    for (final job in owner.jobs.where(
      (g) =>
          g['timelineJob'] == true &&
          g['itemId'] == t.itemId &&
          g['workspaceId'] == t.projectId &&
          const {'awaiting_review', 'reviewed'}.contains(g['status']),
    )) {
      final variant = job['variant'];
      if (t.data['preservedVariants']?[variant] == job['timelineVersion'] ||
          job['payloadKey'] == t.payloadKey(variant)) {
        continue;
      }
      changed = true;
      job['status'] = 'superseded';
      final post = _post(job);
      final channel = job['channel'];
      if (post != null &&
          channel != null &&
          ws
              .draftFiles(post, channel)
              .any(
                (f) => f['role'] == 'cut' && f['path'] == job['files']?.first,
              )) {
        final row = post['versions'][channel] as Map;
        if (row['review'] != null) row.remove('reviewed');
      }
      final revision = ws
          .rows('contentRevisions')
          .where(
            (r) =>
                r['id'] == job['revisionId'] &&
                r['variantId'] == job['variantId'],
          )
          .firstOrNull;
      if (revision != null) {
        revision['approvalState'] = PublicationState.stale.toWire();
      }
    }
    if (changed) ws.save();
    if (!recovering) notify();
  }

  void cancel(Data job) {
    if (job['timelineJob'] != true) return;
    try {
      final store = TimelineStore(
        toolkit.workspaceOutputDir(job['workspaceId']),
      );
      store
          .file(job['itemId'], 'cancel-${job['id']}')
          .writeAsStringSync('stop', flush: true);
    } on FileSystemException {
      /* The running step also observes the job state. */
    }
  }

  void _prepare(
    Data job,
    Timeline selected,
    String quality,
    String? variant,
    String captions,
  ) {
    final project = ws.find(selected.projectId)!;
    job.addAll({
      'timelineJob': true,
      'steps': <Data>[
        for (final label in [
          'Check recordings',
          'Render cut',
          'Check playback',
          'Private review',
        ])
          {'title': label, 'status': 'pending'},
      ],
      'timelineVersion': selected.version,
      'variant': variant,
      'payloadKey': selected.payloadKey(variant),
      'quality': quality,
      'captions': captions,
      if (captions == 'burned') 'captionLayout': _captionLayout,
      'phase': 'planned',
      'inputVersion': ws.goalInputVersion(ws.contentItem(selected.itemId)!),
      'policyVersion': WorkspacePolicy.fromLegacyProject(project).policyVersion,
    });
  }

  /// Adapter for the direction builder's PrivateWork callback. [job] must be
  /// the running, already authorized workspace goal. Never schedules a new job.
  Future<Data> runDirection(Data job, Data direction) async {
    if (job['status'] != 'running' || !owner.jobs.contains(job)) return job;
    final pid = job['workspaceId'] as String, item = job['itemId'] as String;
    try {
      void check() {
        _checkScope(pid, item);
        requireEdit(
          job['status'] == 'running' &&
              !owner.ctrl.allPaused &&
              direction['itemId'] == item &&
              job['accountRef'] == ws.find(pid)!['accountRef'] &&
              direction['accountRef'] == job['accountRef'] &&
              (job['threadKey'] == 'home' || job['threadKey'] == '$pid/0'),
          'Review the active project, cut and account.',
          'scope',
        );
      }

      check();
      final outcome = direction['outcome'];
      requireEdit(
        const {'roughCut', 'preview', 'finish', 'revise'}.contains(outcome),
        'Select an editing or rendering request first.',
        'scope',
      );
      if (job['timelineJob'] == true && job['timelineVersion'] != null) {
        requireEdit(
          job['quality'] == (outcome == 'finish' ? 'finish' : 'preview') &&
              outcome != 'revise',
          'Check the saved job and its requested output.',
          'scope',
        );
        return await _render(job);
      }
      final store = TimelineStore(toolkit.workspaceOutputDir(pid));
      final importer = PlanImport(store.projectDir);
      var t = store.load(item);
      if (t == null) {
        final plan = importer.service.loadPlan(projectId: pid, itemId: item);
        requireEdit(
          plan != null,
          'Prepare an edit plan for this item first.',
          'missing_input',
        );
        final cut = await importer.load(
          item,
          direction['planVersion'] ?? plan!.planVersion,
          canvas: (VideoCanvas.saved(job['canvas']) ?? VideoCanvas.landscape).toJson(),
        );
        check();
        t = store.save(cut, commandKey: timelineDigest([job['id'], 'import']));
      }
      requireEdit(
        direction['planVersion'] == null ||
            direction['planVersion'] == t.planVersion,
        'Check the current plan version.',
        'stale_plan',
      );
      if (outcome == 'revise') {
        final text = job['request'] as String;
        final editKey = timelineDigest([job['id'], 'revision']);
        if (!store.applied(item, editKey)) {
          requireEdit(
            _directActionFor(text) == 'edit',
            'Which shot should I change?',
            'question',
          );
          final proposal = RevisionRequest.parse(t, text);
          if (proposal.timeline == null) {
            throw TimelineRefusal('question', proposal.question!);
          }
          final updated = _preserve(t, proposal.timeline!, proposal.excluded);
          await importer.verify(updated);
          check();
          t = store.save(updated, commandKey: editKey);
        }
        _invalidate(t);
        job.addAll({
          'phase': 'editing',
          'status': 'awaiting_review',
          'timelineVersion': t.version,
          'reason': 'Version ${t.version} saved. Ready to preview.',
        });
        ws.save();
        notify();
        return job;
      }
      final destinations = (direction['destinations'] as List? ?? const [])
          .whereType<String>();
      final destination = destinations.singleOrNull?.toLowerCase();
      final layout = t.variants.keys
          .where((v) => v.toLowerCase() == destination)
          .singleOrNull;
      final variant =
          (direction['variant'] ?? job['variant'] ?? layout) as String?;
      requireEdit(
        variant == null || t.variants.containsKey(variant),
        'Which layout should I render?',
        'question',
      );
      final selected = store.load(
        item,
        t.data['preservedVariants']?[variant] ?? t.version,
      )!;
      _prepare(
        job,
        selected,
        outcome == 'finish' ? 'finish' : 'preview',
        variant,
        direction['captions'] == 'clean' ||
                _cleanRequested(job['request']) ||
                !TimelineOutputs.hasCues(selected)
            ? 'clean'
            : 'burned',
      );
      ws.save();
      return await _render(job);
    } catch (e) {
      if (disposed() || job['status'] != 'running') return job;
      final code = e is TimelineRefusal ? e.code : 'bad_timeline';
      job.addAll({
        'phase': code == 'missing_input' ? 'needs_footage' : 'blocked',
        'status': 'failed',
        'reason': e is TimelineRefusal
            ? e.message
            : 'Review this item’s edit plan.',
      });
      ws.save();
      notify();
      return job;
    }
  }

  Timeline _preserve(Timeline before, Timeline edited, Set<String> excluded) =>
      edited.withChanges({
        'preservedVariants': {
          ...?before.data['preservedVariants'] as Map?,
          for (final variant in before.variants.keys)
            if (excluded.contains(variant.toLowerCase().split(' · ').first))
              variant:
                  before.data['preservedVariants']?[variant] ?? before.version,
        },
      });

  Future<Data> _render(Data job) async {
    final pid = job['workspaceId'] as String, item = job['itemId'] as String;
    final steps = (job['steps'] as List).cast<Map>();
    final variant = job['variant'] as String?;
    final preview = job['quality'] == 'preview';
    bool stopped() => disposed() || job['status'] != 'running';
    void persist() {
      if (!disposed()) {
        job['updatedAt'] = now();
        ws.save();
        notify();
      }
    }

    void phase(String name, int step) {
      job['phase'] = name;
      for (final (index, row) in steps.indexed) {
        row['status'] = index < step
            ? 'done'
            : index == step
            ? 'running'
            : 'pending';
      }
      persist();
    }

    void post(String message, {String? path}) {
      if (job['announced'] == message) return;
      ws.add(
        job['threadKey'],
        message,
        source: 'Creator manager',
        origin: 'local',
        artifactPath: path,
        project: job['threadKey'] == 'home' ? null : pid,
      );
      job['announced'] = message;
    }

    Timer? progress;
    try {
      final store = TimelineStore(toolkit.workspaceOutputDir(pid));
      final importer = PlanImport(store.projectDir);
      final t = store.load(item, job['timelineVersion'])!;
      void check() {
        requireEdit(
          !stopped() && !owner.ctrl.allPaused,
          'Work is paused.',
          'cancelled',
        );
        _checkScope(pid, item);
        final project = ws.find(pid)!;
        final active = store.load(item)!;
        requireEdit(
          job['accountRef'] == project['accountRef'] &&
              job['policyVersion'] ==
                  WorkspacePolicy.fromLegacyProject(project).policyVersion &&
              job['inputVersion'] ==
                  ws.goalInputVersion(ws.contentItem(item)!) &&
              (active.data['preservedVariants']?[variant] ?? active.version) ==
                  t.version &&
              t.payloadKey(variant) == job['payloadKey'],
          'The cut, account or permissions changed. Review the current version.',
          'scope',
        );
      }

      check();
      phase('analyzing', 0);
      await importer.verify(t);
      check();
      final base = store.timelineFile(item, t.version).path;
      final cancelFile = store.file(item, 'cancel-${job['id']}');
      if (cancelFile.existsSync()) cancelFile.deleteSync();
      final progressFile = store.file(item, 'progress-${job['id']}.json');
      final receipt = store.file(item, 'receipt-${job['id']}.json');
      final common = {
        'timelinePath': base,
        'variant': ?variant,
        'cancelPath': cancelFile.path,
      };
      final burned = job['captions'] != 'clean' && TimelineOutputs.hasCues(t);
      Future<Data> invoke(String name, Data args) async {
        check();
        final result = await toolkit.withWorkPriority(
          false,
          () => toolkit.invoke(
            name,
            args,
            projectId: pid,
            timeout: const Duration(hours: 3),
          ),
          isCurrent: () => !stopped(),
        );
        check();
        return result;
      }

      phase('rendering', 1);
      progress = Timer.periodic(const Duration(milliseconds: 750), (_) {
        if (stopped() || owner.ctrl.allPaused) {
          cancel(job);
          return;
        }
        try {
          if (!progressFile.existsSync()) return;
          final row = jsonDecode(progressFile.readAsStringSync());
          if (row['done'] is int &&
              row['total'] is int &&
              row['done'] != job['done']) {
            job['done'] = row['done'];
            job['total'] = row['total'];
            notify();
          }
        } catch (_) {
          /* A progress report is advisory. */
        }
      });
      if (burned && job['captionLayout'] != _captionLayout) {
        if (receipt.existsSync()) receipt.deleteSync();
        job['captionLayout'] = _captionLayout;
      }
      if (receipt.existsSync()) {
        final prior = jsonDecode(receipt.readAsStringSync()) as Map;
        final output = prior['path'] as String?;
        if (output != null &&
            safeMediaPath(output) &&
            !projectFile(store.projectDir, output).existsSync()) {
          receipt.deleteSync();
        }
      }
      final Data result = receipt.existsSync()
          ? jsonDecode(receipt.readAsStringSync())
          : await invoke('timeline_render', {
              ...common,
              'quality': preview ? 'preview' : 'final',
              'captions': burned ? 'burned' : 'clean',
              'progressPath': progressFile.path,
              'receiptPath': receipt.path,
            });
      progress.cancel();
      if (result['ok'] != true) {
        throw TimelineRefusal(
          result['code'] ?? 'encode_failed',
          _failure(result['code']),
        );
      }
      final path = (result['path'] as String).replaceAll('\\', '/');
      final root = '${store.projectDir.absolute.path.replaceAll('\\', '/')}/';
      final relative = path.startsWith(root)
          ? path.substring(root.length)
          : path;
      requireEdit(
        relative.startsWith('production/$item/renders/') &&
            relative.endsWith('.mp4'),
        'The rendered file is outside this item.',
        'scope',
      );
      final file = projectFile(store.projectDir, relative);
      requireEdit(
        file.existsSync() && file.lengthSync() > 0,
        'The render did not finish.',
        'encode_failed',
      );
      final canvas = variant == null ? t.canvas : t.variants[variant]['canvas'];
      final width = result['width'] as int, height = result['height'] as int;
      requireEdit(
        result['frames'] == t.frames &&
            width > 0 &&
            height > 0 &&
            (preview
                ? (width * canvas['height'] - height * canvas['width']).abs() <=
                      2 * math.max(canvas['width'], canvas['height'])
                : width == canvas['width'] && height == canvas['height']),
        'Check the render length and framing.',
        'quality',
      );
      writeTimelineRecord(receipt, {
        'ok': true,
        'path': relative,
        'width': width,
        'height': height,
        'frames': t.frames,
        'chapters': result['chapters'] ?? [],
      });
      check();
      job['chapters'] = result['chapters'] ?? [];
      final outputs = TimelineOutputs(store, t, job, common, invoke);
      if (!preview) await outputs.collect(relative, burned);
      phase('checking', 2);
      final checked = await invoke('timeline_check', {
        ...common,
        ...outputs.subtitles,
        'captions': burned ? 'burned' : 'clean',
        'videoPath': file.path,
        'quality': preview ? 'preview' : 'final',
      });
      check();
      final findings = checked['findings'];
      job['findings'] = findings;
      job['measured'] = checked['measured'];
      requireEdit(
        checked['ok'] == true &&
            checked['measured'] is Map &&
            (outputs.subtitles.isEmpty ||
                (checked['measured']['captionErrorMs'] == 0 &&
                    checked['measured']['vttErrorMs'] == 0)) &&
            (checked['measured'] as Map).isNotEmpty &&
            findings is List &&
            !findings.any(
              (f) =>
                  const {'error', 'fatal', 'blocking'}.contains(f['severity']),
            ),
        'The playback check found a problem. Review the cut.',
        'quality',
      );
      final probe = await invoke('media_probe', {'path': file.path});
      check();
      final streams = (probe['info']?['streams'] as List? ?? [])
          .whereType<Map>();
      final video = streams
          .where((s) => s['codec_type'] == 'video')
          .firstOrNull;
      final audio = streams.any((s) => s['codec_type'] == 'audio');
      final seconds =
          double.tryParse('${probe['info']?['format']?['duration']}') ?? 0;
      requireEdit(
        probe['ok'] == true &&
            probe['decodeOk'] == true &&
            video?['width'] == width &&
            video?['height'] == height &&
            (seconds * t.timebase.rate - t.frames).abs() <= 1.0001 &&
            (audio ||
                !t.clips.any(
                  (c) =>
                      t.track(c.trackId).kind == 'audio' &&
                      !t.track(c.trackId).muted,
                )),
        'Check playback, sound and duration before review.',
        'quality',
      );
      await importer.verify(t);
      check();
      job['checked'] = {
        'width': width,
        'height': height,
        'durationSec': seconds,
        'decoded': true,
        'audio': audio,
      };
      final files = [file.path];
      job['files'] = files;
      job['fileVersion'] = ws.mediaVersion(files);
      if (!preview) {
        job['timelineAssets'] = outputs.assets;
        job['videoSha256'] = outputs.assets.first['sha256'];
        requireEdit(
          TimelineOutputs.usable(job, store),
          'A timeline output changed during checks.',
          'quality',
        );
        final artwork = await _artwork(job, file, canvas, invoke);
        check();
        _review(job, t, file, artwork);
      }
      steps[2]['status'] = 'done';
      job['phase'] = preview ? 'preview_ready' : 'ready_for_review';
      job['status'] = 'awaiting_review';
      job['reason'] =
          '${preview ? 'Private preview' : 'Private cut'} ready · $width × $height · ${seconds.toStringAsFixed(2)} seconds${audio ? '' : ' · no sound'}.${t.syncUnverified ? _syncNote : ''}';
      post(job['reason'], path: file.path);
    } catch (error) {
      if (stopped()) return job;
      final code = error is TimelineRefusal ? error.code : 'encode_failed';
      final retryable = const {
        'encode_failed',
        'quality',
        'cancelled',
      }.contains(code);
      if (code == 'quality') {
        final store = TimelineStore(toolkit.workspaceOutputDir(pid));
        for (final suffix in ['', '-clean', '-subtitles', '-stems']) {
          final receipt = store.file(item, 'receipt-${job['id']}$suffix.json');
          if (receipt.existsSync()) receipt.deleteSync();
        }
      }
      job['phase'] = code == 'missing_input'
          ? 'needs_footage'
          : retryable
          ? 'failed'
          : 'blocked';
      job['status'] = 'failed';
      job['reason'] = error is TimelineRefusal ? error.message : _failure(code);
      if (retryable && job['attempts'] < PrivateWork.maxAttempts) {
        job['retryAt'] = owner.ctrl
            .timeNow()
            .add(Duration(minutes: 2 * (job['attempts'] as int)))
            .toIso8601String();
      }
      for (final step in steps) {
        if (step['status'] == 'running') {
          step['status'] = retryable ? 'error' : 'blocked';
        }
      }
      post(job['reason']);
    } finally {
      progress?.cancel();
      persist();
    }
    return job;
  }

  Data? _post(Data job) {
    final matches = ws
        .rows('posts')
        .where(
          (p) =>
              p['itemId'] == job['itemId'] &&
              (p['projectId'] == job['workspaceId'] ||
                  job['threadKey'] == 'home' && p['projectId'] == null) &&
              (job['postId'] == null || job['postId'] == p['id']),
        );
    return matches.singleOrNull;
  }

  /// Two covers from this cut's own frames, when the creator asked for a cover.
  Future<List<Data>> _artwork(
    Data job,
    File video,
    Map canvas,
    Future<Data> Function(String, Data) invoke,
  ) async {
    final item = ws.contentItem(job['itemId'])!;
    final wanted = RegExp(
      r'\b(?:a|an|the|two|with|new|its|and) (?:\w+ )?(?:covers?|thumbnails?)\b',
      caseSensitive: false,
    );
    if (!owner.jobs.any(
      (g) =>
          g['itemId'] == item.id &&
          g['workspaceId'] == item.workspaceId &&
          wanted.hasMatch(creatorRequest('${g['request']}')),
    )) {
      return const [];
    }
    final frames = (await invoke('extract_frames', {'path': video.path, 'count': 2}))['frames'];
    final result = <Data>[];
    final title = coverTitle(item.objective, item.title);
    for (final (index, palette) in const ['twilight', 'crimson'].indexed) {
      final made = await invoke('generate_cover', {
        'title': title,
        'badge': 'Short',
        'palette': palette,
        'format': coverFormat(canvas),
        if (frames is List && frames.length > index)
          'backgroundImage': frames[index]['path'],
      });
      requireEdit(
        made['ok'] == true && made['path'] is String,
        'The cover could not be made. Retry the cut.',
        'encode_failed',
      );
      final saved = await File(made['path']).copy(
        '${video.parent.path}${Platform.pathSeparator}cover-${job['id']}-${index + 1}.png',
      );
      result.add({
        'kind': index == 0 ? 'cover' : 'alternate_cover',
        'path': saved.path,
        'sha256': (await sha256.bind(saved.openRead()).first).toString(),
        'alt': 'Cover ${index + 1}: $title',
        'rightsStatus': 'creatorOwned',
      });
    }
    return result;
  }

  void _review(Data job, Timeline t, File video, List<Data> artwork) {
    final post = _post(job);
    final label = job['variant'] as String? ?? 'Private review';
    final channel = post == null
        ? null
        : FounderDrafts.draftChannels(post)
              .where((c) => c.toLowerCase() == label.toLowerCase())
              .singleOrNull;
    final variant = ws.ensureVariant(t.itemId, channel?.toLowerCase() ?? label);
    final revisions = ws.revisionsForVariant(variant.id);
    final current = revisions
        .where((r) => r.id == variant.currentRevisionId)
        .firstOrNull;
    final previous = revisions
        .where((r) => r.content['jobId'] == job['id'])
        .lastOrNull;
    requireEdit(
      previous == null || previous.id == current?.id,
      'Review the latest destination revision.',
      'scope',
    );
    final revision =
        previous ??
        ws.commitRevision(
          itemId: t.itemId,
          variantId: variant.id,
          baseRevisionId: variant.currentRevisionId,
          content: {
            ...?current?.content,
            'jobId': job['id'],
            'timelineVersion': t.version,
            'preview': video.path,
            'durationSec': t.frames / t.timebase.rate,
            if (artwork.isNotEmpty)
              'selectedCover': current?.content['selectedCover'] ?? 0,
          },
          outputManifest: [
            for (final row in current?.outputManifest ?? const <Data>[])
              if (row['kind'] != 'video' && row['timelineVersion'] == null) row,
            {'kind': 'video', 'path': video.path, 'timelineVersion': t.version},
            for (final cover in artwork) {...cover, 'timelineVersion': t.version},
            for (final asset in (job['timelineAssets'] as List).skip(1))
              {
                ...asset as Data,
                'kind': asset['role'],
                'timelineVersion': t.version,
              },
          ],
          assetChecksums: {
            ...?current?.assetChecksums,
            for (final a in t.assets) a.id: a.sha256,
          },
          approvalState: PublicationState.privateReview,
        );
    job.addAll({
      'revisionId': revision.id,
      'version': revision.version,
      'variantId': variant.id,
    });
    if (post != null && channel != null) {
      job.addAll({'postId': post['id'], 'channel': channel});
      if (!ws
          .draftFiles(post, channel)
          .any((f) => f['role'] == 'cut' && f['path'] == video.path)) {
        ws.attachDraftFile(
          post,
          channel,
          video.path,
          role: 'cut',
          rights: 'Checked against the timeline sources',
        );
      }
      if (post['projectId'] == t.projectId) {
        TimelineOutputs.attach(ws, post, channel, job, t);
      }
    }
  }

  String _failure(Object? code) => switch (code) {
    'disk_space' => 'Free up space for the cut and retry.',
    'rights' => 'Check permission to use this recording.',
    'missing_input' => 'Add the missing recording and retry.',
    'project_io' => 'Close programs using project files, check folder access and retry.',
    'no_encoder' =>
      'The video encoder is unavailable. Repair the local media tools.',
    'stale_source' => 'A recording changed. Analyze it again.',
    _ => 'The cut could not finish. Your last version is saved.',
  };
}
