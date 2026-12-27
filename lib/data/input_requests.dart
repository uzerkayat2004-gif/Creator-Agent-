part of 'workspace.dart';

/// One missing input of a project, asked for once however many roles miss it.
extension InputRequests on Workspace {
  List<Data> get inputRequests => rows('inputRequests');

  static Set<String> _words(String text) => RegExp(r'[a-z0-9]{3,}')
      .allMatches(text.toLowerCase())
      .map((m) => m[0]!)
      .where(
        (w) => !const {
          'the',
          'and',
          'for',
          'with',
          'clip',
          'shot',
          'scene',
          'video',
          'footage',
          'needs',
          'need',
          'missing',
          'one',
        }.contains(w),
      )
      .toSet();

  /// Two descriptions name the same thing when most of the shorter one's
  /// words are in the other.
  static bool sameThing(String a, String b) {
    final x = _words(a), y = _words(b);
    if (x.isEmpty || y.isEmpty) {
      return clean(a).toLowerCase() == clean(b).toLowerCase();
    }
    final shared = x.intersection(y).length;
    return shared / (x.length < y.length ? x.length : y.length) >= 0.6;
  }

  bool _stillNeeded(Data r) {
    final p = find(r['projectId']);
    if (p == null || p['closed'] == true) return false;
    if (r['source'] != 'shot') return true;
    return projectShots(p).any(
      (s) =>
          s['assetStatus'] == 'needed' &&
          sameThing('${s["visual"]}', '${r["what"]}'),
    );
  }

  List<Data> openInputs([String? projectId]) => inputRequests
      .where(
        (r) =>
            r['status'] == 'open' &&
            (projectId == null || r['projectId'] == projectId) &&
            _stillNeeded(r),
      )
      .toList();

  String inputLine(Data r) => [
    '${r["what"]}',
    if ('${r["framing"] ?? ""}'.isNotEmpty && r['framing'] != r['what'])
      'framing: ${r["framing"]}',
    if ('${r["action"] ?? ""}'.isNotEmpty) 'action: ${r["action"]}',
    if (r['durationSec'] != null) '${r["durationSec"]}s',
  ].join(' · ');

  /// Asks for one missing input. A second role missing the same thing joins
  /// the request that is already open.
  Data? requestInput({
    required String projectId,
    required String what,
    required String role,
    String framing = '',
    String action = '',
    int? durationSec,
    String source = 'role',
    String? researchBlockerKey,
  }) {
    final p = find(projectId);
    final text = clip(clean(what), 120);
    if (p == null || p['closed'] == true || text.isEmpty) return null;
    final open = inputRequests
        .where(
          (r) =>
              r['status'] == 'open' &&
              r['projectId'] == projectId &&
              (researchBlockerKey == null
                  ? r['researchBlockerKey'] == null && sameThing('${r["what"]}', text)
                  : r['researchBlockerKey'] == researchBlockerKey),
        )
        .firstOrNull;
    if (open != null) {
      final who = open['roles'] as List;
      if (!who.contains(role)) who.add(role);
      if ('${open["framing"] ?? ""}'.isEmpty) {
        open['framing'] = clip(clean(framing), 120);
      }
      if ('${open["action"] ?? ""}'.isEmpty) {
        open['action'] = clip(clean(action), 120);
      }
      open['durationSec'] ??= durationSec;
      return open;
    }
    final made = <String, dynamic>{
      'id': id(),
      'projectId': projectId,
      'what': text,
      'framing': clip(clean(framing), 120),
      'action': clip(clean(action), 120),
      'durationSec': ?durationSec,
      'roles': [role],
      'source': source,
      'researchBlockerKey': ?researchBlockerKey,
      'status': 'open',
      'at': now(),
    };
    inputRequests.insert(0, made);
    recordAudit(
      actor: role,
      projectId: projectId,
      action: 'input_requested',
      outcome: 'pending',
      detail: clip(text, 80),
    );
    return made;
  }

  void resolveInput(String requestId, {String by = 'creator'}) {
    final r = inputRequests
        .where((r) => r['id'] == requestId && r['status'] == 'open')
        .firstOrNull;
    if (r == null) return;
    r['status'] = 'resolved';
    r['resolvedAt'] = now();
    recordAudit(
      actor: by,
      projectId: '${r["projectId"]}',
      action: 'input_resolved',
      outcome: 'ok',
      detail: clip('${r["what"]}', 80),
    );
  }

  /// Keeps the requests of a project in step with its shot list: one request
  /// per clip that is still needed, and none for a clip that is now ready.
  void syncShotRequests(Data p, {String role = 'Creator'}) {
    final shots = projectShots(p);
    for (final s in shots.where(
      (s) =>
          s['assetStatus'] == 'needed' &&
          '${s["visual"] ?? ""}'.trim().isNotEmpty,
    )) {
      requestInput(
        projectId: '${p["id"]}',
        what: '${s["visual"]}',
        framing: '${s["visual"]}',
        action: '${s["narration"] ?? ""}'.isNotEmpty
            ? '${s["narration"]}'
            : '${s["caption"] ?? ""}',
        durationSec: (s['durationSec'] as num?)?.toInt(),
        role: role,
        source: 'shot',
      );
    }
    for (final r
        in inputRequests
            .where(
              (r) =>
                  r['status'] == 'open' &&
                  r['projectId'] == p['id'] &&
                  r['source'] == 'shot',
            )
            .toList()) {
      if (!_stillNeeded(r)) resolveInput('${r["id"]}', by: role);
    }
  }
}
