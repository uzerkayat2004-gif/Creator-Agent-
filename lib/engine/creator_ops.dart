import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../data/workspace.dart' hide clock;
import '../data/memory_meaning.dart' show destinationId;
import 'social_account_store.dart';
import 'production/timeline_outputs.dart';
import 'production/timeline_store.dart';

part 'release_lab.dart';
part 'release_learning.dart';
part 'release_studio.dart';

String _hash(Object? x) =>
    sha256.convert(utf8.encode(jsonEncode(x))).toString();
Data _clone(Data x) => jsonDecode(jsonEncode(x)) as Data;
DateTime _time(dynamic x) => DateTime.parse(x as String).toUtc();
void _check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

String _stamp(DateTime t) => t.toUtc().toIso8601String();

/// Local owner surface only. Deliberately no network, gateway or tool registration.
final class CreatorOps {
  CreatorOps(this.w, {this.accounts, Lab? lab, this.mediaRoot, this.owner})
    : lab = lab ?? Lab();
  final Workspace w;
  final SocialAccountStore? accounts;
  final Directory Function(String?)? mediaRoot;
  final bool Function()? owner;
  final Lab lab;
  bool busy = false;
  DateTime get clock => w.readClock().toUtc();
  List<Data> get jobs => w.rows('releaseDesk4');
  List<Data> get rules => w.rows('releaseRules4');
  List<Data> get pauses => w.rows('releasePauses4');
  bool get stopped =>
      owner?.call() == false ||
      w.data['allPaused'] == true ||
      (w.data['migrationState'] as Map?)?['status'] == 'in_progress';
  void guard() {
    _check(owner?.call() != false, 'Only the local owner can change this.');
  }

  List<Data> targets(String scope, String provider) {
    final s = accounts;
    if (s == null) return [];
    final out = <Data>[];
    for (final b in s.bindingsForWorkspace(scope, provider: provider)) {
      final c = s.connectionById(b.connectionId);
      final d = c?.destinationById(b.destinationId);
      if (c == null ||
          d == null ||
          !d.verified ||
          !c.isVerifiedAndUsable(clock) ||
          c.provider != b.provider ||
          c.externalAccountId != b.externalAccountId ||
          c.revocationGeneration != b.revocationGeneration ||
          c.activeChannelId != d.id ||
          (b.expiresAt != null &&
              !(DateTime.tryParse(b.expiresAt!)?.isAfter(clock) ?? false)))
        continue;
      out.add({
        'account': c.externalAccountId,
        'owner': c.ownerId,
        'channel': d.id,
        'binding': b.id,
        'connection': c.id,
        'generation': c.revocationGeneration,
        'policy': b.policyVersion,
        'label': '${c.displayLabel} · ${d.label} ${d.handle} (${d.id})',
      });
    }
    return out;
  }

  String zone(DateTime t) {
    final offset = w.data['timeZoneOffsetMinutes'];
    return offset is int
        ? 'fixed UTC offset $offset min'
        : '${t.toLocal().timeZoneName} (${t.toLocal().timeZoneOffset.inMinutes} min)';
  }

  String local(DateTime t) =>
      '${w.creatorLocal(t).toString().substring(0, 16)} · ${zone(t)}';
  DateTime resolve(String input) {
    final now = w.creatorLocal(clock);
    final s = input.toLowerCase().trim();
    final m = RegExp(
      r'^(today|tomorrow|\d{4}-\d\d-\d\d)(?: at)? (\d{1,2})(?::(\d\d))? ?(am|pm)?$',
    ).firstMatch(s);
    _check(m != null, 'Use tomorrow at 8 pm or YYYY-MM-DD HH:mm.');
    final day = m![1]!;
    final date = day.contains('-')
        ? DateTime.parse('${day}T00:00Z')
        : DateTime.utc(now.year, now.month, now.day + (day == 'today' ? 0 : 1));
    var hour = int.parse(m[2]!);
    final minute = int.parse(m[3] ?? '0');
    _check(
      (!day.contains('-') || _stamp(date).startsWith(day)) &&
          minute < 60 &&
          hour < 24 &&
          (m[4] == null ? m[3] != null : hour >= 1 && hour <= 12),
      'Specify a valid day and unambiguous time.',
    );
    if (m[4] != null) hour = hour % 12 + (m[4] == 'pm' ? 12 : 0);
    final wall = date.add(Duration(hours: hour, minutes: minute));
    final offset = w.data['timeZoneOffsetMinutes'];
    if (offset is int) return wall.subtract(Duration(minutes: offset));
    final choices = <DateTime>{};
    for (final h in [-36, 0, 36]) {
      final t = wall.subtract(
        wall.add(Duration(hours: h)).toLocal().timeZoneOffset,
      );
      final l = t.toLocal();
      if (DateTime.utc(l.year, l.month, l.day, l.hour, l.minute) == wall)
        choices.add(t);
    }
    _check(
      choices.length == 1,
      'That local time is missing or repeated. Choose another time.',
    );
    return choices.single;
  }

  void safe(String s) {
    _check(
      s.trim().isNotEmpty &&
          !w.containsProtectedContent(s) &&
          !w.carriesForgotten(s) &&
          !RegExp(
            r'(?:[a-z]:\\|file://|bearer\s+|monid_live_|[?&](?:token|access_token|api_key)=)',
            caseSensitive: false,
          ).hasMatch(s),
      'Check for missing or private information.',
    );
  }

  Directory exportSelected(Data j, Directory root) {
    guard();
    check(j);
    _check(
      j['state'] == 'ready' &&
          j['mode'] == 'manual' &&
          !held(j) &&
          j['approval'] == _signature(j),
      'Review this handoff first.',
    );
    final post = w.rows('posts').singleWhere((p) => p['id'] == j['post']);
    final files = <File>[];
    _snapshot(post, j['variant'], selected: files);
    root.createSync(recursive: true);
    final out = root.createTempSync('handoff-');
    var index = 0;
    for (final file in files) {
      final ext = file.path.split('.').last;
      final saved = file.copySync('${out.path}/asset-${index + 1}.$ext');
      _check(
        sha256.convert(saved.readAsBytesSync()).toString() ==
            j['payload']['files'][index++]['sha256'],
        'Media changed. Discard these files.',
      );
    }
    File('${out.path}/copy.txt').writeAsStringSync(j['payload']['text']);
    File('${out.path}/details.json')
        .writeAsStringSync(jsonEncode(_clone(j['payload'])..remove('files')));
    return out;
  }

  Data _snapshot(Data p, String c, {List<File>? selected}) {
    _check(
      w.rows('posts').contains(p) && w.draftReview(p, c) == 'approved',
      'Keep this exact private version first.',
    );
    final scope = p['projectId'] ?? 'general';
    _check(
      scope == 'general' ||
          w.active.any((x) => x['id'] == scope && x['cutReady'] != false),
      'Project closed or cut on hold.',
    );
    final v = (p['versions'] as Map)[c] as Map;
    final prod = (v['production'] as Map?) ?? {};
    _check(
      v['checkFacts'] != true &&
          p['privateOnly'] != true &&
          p['private'] != true &&
          p['discarded'] != true &&
          p['needsRecheck'] != true,
      'Resolve private or factual holds first.',
    );
    final files = <Data>[];
    final timeline = prod['timelineJobId'];
    if (timeline != null) {
      final job = w.goals.where((x) => x['id'] == timeline).singleOrNull;
      final revision = w
          .rows('contentRevisions')
          .where((x) => x['id'] == job?['revisionId'])
          .singleOrNull;
      _check(
        job != null &&
            revision?['approvalState'] == 'approvedPrivate' &&
            mediaRoot != null &&
            TimelineOutputs.current(
              w,
              TimelineStore(mediaRoot!(p['projectId'])),
              p,
              c,
              {
                ...prod.cast<String, dynamic>(),
                'projectId': scope,
                'itemId': p['itemId'],
              },
            ),
        'Approve the current private timeline and check source permissions.',
      );
    }
    void add(String path, Map a) {
      final f = File(path);
      _check(
        f.existsSync() &&
            f.lengthSync() > 0 &&
            RegExp(
              r'\.(mp4|webm|mov|png|jpg|jpeg|webp|srt|vtt|mp3|wav|gif)$',
              caseSensitive: false,
            ).hasMatch(path),
        'Choose a finished file.',
      );
      final rights = a['rightsStatus'] ?? a['rights'];
      _check(
        {
              'creatorOwned',
              'ccLicensed',
              'publicDomain',
              'Checked against the timeline sources',
            }.contains(rights) &&
            a['allowExport'] != false,
        'Confirm rights for the selected media.',
      );
      _check(
        a['sha256'] == sha256.convert(f.readAsBytesSync()).toString(),
        'A file changed. Reattach it and review again.',
      );
      if (files.any((x) => x['sha256'] == a['sha256'])) return;
      selected?.add(f);
      files.add({
        'name': f.uri.pathSegments.last,
        'role': a['role'],
        'sha256': a['sha256'],
        'rights': rights,
      });
    }

    for (final f in w.draftFiles(p, c)) {
      add(f['path'], f);
    }
    for (final a in (prod['assets'] as List? ?? []).cast<Map>()) {
      if (!{
        'video',
        'cut',
        'thumbnail',
        'cover',
        'captions',
        'image',
        'audio',
        'media',
        'render',
        'subtitle',
      }.contains(a['role']))
        continue;
      if ({'thumbnail', 'cover', 'captions'}.contains(a['role']) &&
          prod[a['role']] != a['path'])
        continue;
      final path = a['path'] as String;
      _check(
        mediaRoot != null &&
            !path.contains(RegExp(r'[:\\]')) &&
            !path.split('/').any((x) => {'', '..', '.'}.contains(x)),
        'Check project file access.',
      );
      _check(
        !(a['dependencies'] as List? ?? []).any(
          (d) => d['allowExport'] == false,
        ),
        'Missing source permission.',
      );
      final root = mediaRoot!(p['projectId']);
      add(projectFile(root, path).path, a);
    }
    final payload = <String, dynamic>{
      'text': FounderDrafts.draftOf(p, c),
      'files': files,
      for (final k in [
        'title',
        'description',
        'tags',
        'altText',
        'caption',
        'thread',
        'language',
        'crop',
        'format',
        'credits',
        'chapters',
        'audience',
      ])
        if (prod.containsKey(k)) k: prod[k],
    };
    safe(jsonEncode(payload));
    return _clone({
      'fingerprint': w.draftDigest(p, c),
      'timeline': timeline,
      'projectAccount': w.find(scope)?['accountRef'],
      'legacyGrants': [
        for (final b in w.rows('connectionBindings'))
          if ([
            v['account'],
            prod['accountRef'],
            w.find(scope)?['accountRef'],
          ].contains(b['id']))
            _hash(b),
      ],
      'revision': (p[c] as List).length,
      'scope': scope,
      'item': p['itemId'] ?? p['id'],
      'payload': payload,
      'accountRef': v['account'] ?? prod['accountRef'],
    });
  }

  Data prepare(
    Data p,
    String c, {
    required String account,
    required DateTime at,
    Data? target,
    String visibility = 'public',
    String mode = 'rehearsal',
    String? group,
    String? rule,
  }) {
    guard();
    safe(account);
    _check(
      {'public', 'private', 'unlisted'}.contains(visibility) &&
          {'rehearsal', 'manual'}.contains(mode),
      'Choose audience and delivery mode.',
    );
    final s = _snapshot(p, c);
    for (final ref in [s['accountRef'], s['projectAccount']]) {
      if (ref == null || ref == '' || ref == 'private-local') continue;
      final bound = w
          .rows('connectionBindings')
          .where((b) => b['id'] == ref)
          .singleOrNull;
      if (bound != null) {
        _check(
          target != null &&
              bound['active'] == true &&
              bound['externalAccountId'] == target['account'] &&
              bound['channelId'] == target['channel'] &&
              bound['workspaceId'] == s['scope'],
          'Select the verified channel linked to this version.',
        );
      }
    }
    final provider = destinationId(c.split(' · ').first);
    final j = <String, dynamic>{
      'id': id(),
      'group': group ?? p['id'],
      'post': p['id'],
      'variant': c,
      'provider': provider,
      ...s,
      'account': account.trim(),
      'target': ?target,
      'visibility': visibility,
      'at': _stamp(at),
      'zone': zone(at),
      'wall': local(at),
      'mode': mode,
      'rule': ?rule,
      'state': 'review',
      'operation': 'create',
      'cost': 0,
      'events': <Data>[],
    };
    _check(_identity(j), 'Select a current account and channel.');
    final prior = nextDecision(
      s['scope'],
      account.trim(),
      provider,
      mode: mode,
    );
    if (prior != null) j['experiment'] = prior['id'];
    j['reviewHash'] = _signature(j);
    jobs.insert(0, j);
    _event(j, 'review', 'Private preview. Nothing sent.');
    return j;
  }

  String _signature(Data j) => _hash({
    for (final k in [
      'id',
      'group',
      'post',
      'variant',
      'provider',
      'fingerprint',
      'timeline',
      'projectAccount',
      'legacyGrants',
      'experiment',
      'revision',
      'scope',
      'item',
      'payload',
      'accountRef',
      'account',
      'target',
      'visibility',
      'at',
      'zone',
      'wall',
      'mode',
      'rule',
      'operation',
      'cost',
    ])
      k: j[k],
  });
  bool _identity(Data j) =>
      j['target'] == null ||
      j['target']['account'] == j['account'] &&
          targets(
            j['scope'],
            j['provider'],
          ).any((x) => _hash(x) == _hash(j['target']));
  void check(Data j) {
    _check(
      jobs.contains(j) &&
          j['reviewHash'] == _signature(j) &&
          j['zone'] == zone(_time(j['at'])) &&
          _identity(j),
      'Selection, account or timezone changed.',
    );
    final p = w.rows('posts').where((x) => x['id'] == j['post']).firstOrNull;
    _check(p != null, 'Draft no longer available.');
    final current = _snapshot(p!, j['variant']);
    _check(
      current.keys.every((k) => _hash(current[k]) == _hash(j[k])),
      'Version changed. Review the current draft.',
    );
  }

  void _event(Data j, String state, String reason) {
    j['state'] = state;
    j['reason'] = reason;
    (j['events'] as List).add({
      'at': _stamp(clock),
      'state': state,
      'reason': reason,
      'attempt': ?j['attempt'],
    });
    w.save();
  }

  static const pending = {
    'review',
    'scheduled',
    'ready',
    'blocked',
    'missed',
    'failed',
  };
  void decide(Data j, String action) {
    guard();
    _check(
      jobs.contains(j) && pending.contains(j['state']),
      'This attempt is locked. Check its receipt.',
    );
    if (action == 'cancel' || action == 'reject') {
      j.remove('approval');
      _event(
        j,
        action == 'cancel' ? 'cancelled' : 'rejected',
        'No action taken.',
      );
      return;
    }
    _check(
      action == 'approve' && j['state'] == 'review',
      'Prepare a new review first.',
    );
    check(j);
    final due = _time(j['at']);
    _check(
      !due.isBefore(clock.subtract(const Duration(minutes: 10))),
      'Choose a new time.',
    );
    _check(
      !jobs.any(
        (x) =>
            x != j &&
            same(x, j) &&
            (({
                      'scheduled',
                      'ready',
                      'sending',
                      'processing',
                      'uncertain',
                    }.contains(x['state']) &&
                    _time(x['at']).difference(due).inMinutes.abs() < 10) ||
                ({
                      'incident',
                      'processing',
                      'uncertain',
                      'sending',
                      'scheduled',
                      'ready',
                      'reported',
                    }.contains(x['state']) &&
                    x['fingerprint'] == j['fingerprint'])),
      ),
      'Check the existing attempt or choose another slot.',
    );
    j['approval'] = _signature(j);
    j['expires'] = _stamp(due.add(const Duration(minutes: 15)));
    _event(j, 'scheduled', 'Approved locally. Keep this PC awake.');
  }

  bool same(Data x, Data j) =>
      x['provider'] == j['provider'] &&
      x['account'] == j['account'] &&
      x['target']?['channel'] == j['target']?['channel'] &&
      x['mode'] == j['mode'];
  void reschedule(Data j, DateTime at) {
    guard();
    _check(
      pending.contains(j['state']) && jobs.contains(j),
      'Already attempted.',
    );
    check(j);
    j
      ..remove('approval')
      ..remove('expires')
      ..['at'] = _stamp(at)
      ..['zone'] = zone(at)
      ..['wall'] = local(at);
    j['reviewHash'] = _signature(j);
    _event(j, 'review', 'Time changed. Review again.');
  }

  void pause(String key, bool on) {
    guard();
    pauses.removeWhere((x) => x['key'] == key);
    if (on) pauses.add({'key': key});
    w.save();
  }

  bool held(Data j) =>
      stopped ||
      pauses.any(
        (x) => {
          'all',
          'project:${j['scope']}',
          'account:${j['account']}',
          'provider:${j['provider']}',
          'job:${j['id']}',
          'rule:${j['rule']}',
        }.contains(x['key']),
      );
  Data founderRule(String account, String scope) {
    guard();
    safe(account);
    final r = <String, dynamic>{
      'id': id(),
      'account': account,
      'scope': scope,
      'provider': 'x',
      'until': _stamp(clock.add(const Duration(days: 30))),
      'zone': zone(clock),
      'active': true,
      'mode': 'rehearsal',
      'limit': 2,
    };
    r['version'] = _hash(r);
    rules.add(r);
    w.save();
    return r;
  }

  void revoke(Data r) {
    guard();
    r['active'] = false;
    w.save();
  }

  bool eligible(Data j) {
    final r = rules.where((x) => x['id'] == j['rule']).firstOrNull;
    if (r == null ||
        r['active'] != true ||
        r['version'] != _hash({...r}..remove('version')) ||
        j['mode'] != 'rehearsal' ||
        j['provider'] != 'x' ||
        j['account'] != r['account'] ||
        j['scope'] != r['scope'] ||
        r['zone'] != zone(clock) ||
        !clock.isBefore(_time(r['until'])))
      return false;
    final pay = j['payload'];
    if (pay['files'].isNotEmpty ||
        pay['thread']?.isNotEmpty == true ||
        RegExp(
          r'sponsor|#ad\b|paid|private|confidential|https?:|partner|sensitive',
          caseSensitive: false,
        ).hasMatch(pay['text']))
      return false;
    return jobs
            .where(
              (x) =>
                  same(x, j) &&
                  x['attemptAt'] != null &&
                  clock.difference(_time(x['attemptAt'])).inDays < 7,
            )
            .length <
        2;
  }

  static const unresolved = {'processing', 'incident', 'uncertain'};

  void closeRehearsal(Data j) {
    guard();
    _check(
      !busy &&
          jobs.contains(j) &&
          j['mode'] == 'rehearsal' &&
          unresolved.contains(j['state']),
      'Check the active rehearsal again.',
    );
    _event(
      j,
      'closed',
      'Owner ended this simulation without confirming a result. Any pauses remain in effect.',
    );
  }

  Future<void> tick({Data? receiptOnly}) async {
    if (busy || stopped) return;
    busy = true;
    try {
      for (final j in jobs.toList()) {
        if (receiptOnly != null &&
            (!identical(j, receiptOnly) ||
                !{'sending', 'uncertain', 'processing'}.contains(j['state'])))
          continue;
        if (held(j)) continue;
        if ({'sending', 'uncertain', 'processing'}.contains(j['state'])) {
          if (j['mode'] == 'rehearsal' &&
              _identity(j) &&
              j['approval'] == _signature(j)) {
            final receipt =
                lab.lookup(j['attempt']) ?? j['labReceipt'] as Data?;
            if (receipt != null) {
              _receipt(j, receipt);
            } else if (j['state'] == 'sending') {
              _event(
                j,
                'uncertain',
                'Interrupted. Verify the destination before taking action.',
              );
            }
          }
          continue;
        }
        if (jobs.any((x) => same(x, j) && unresolved.contains(x['state'])))
          continue;
        if (j['state'] != 'scheduled' || clock.isBefore(_time(j['at'])))
          continue;
        if (_time(j['expires']) !=
            _time(j['at']).add(const Duration(minutes: 15))) {
          _event(j, 'blocked', 'Review the time again.');
          continue;
        }
        if (!clock.isBefore(_time(j['expires']))) {
          _event(j, 'missed', 'Window closed. Choose a new time.');
          continue;
        }
        if (w.inQuietHours(w.creatorLocal(clock))) continue;
        if (jobs.any(
          (x) =>
              x != j &&
              same(x, j) &&
              x['attemptAt'] != null &&
              clock.difference(_time(x['attemptAt'])).inMinutes < 10,
        )) {
          _event(j, 'blocked', 'Another attempt was made within ten minutes.');
          continue;
        }
        try {
          check(j);
          _check(
            j['approval'] == _signature(j) &&
                (j['rule'] == null || eligible(j)),
            'Approval or rule no longer applies.',
          );
          if (j['mode'] == 'rehearsal') lab.validate(j);
        } on Object catch (e) {
          _event(
            j,
            'blocked',
            e is StateError ? e.message : 'Recheck the draft and attachments.',
          );
          continue;
        }
        if (held(j)) continue;
        if (j['mode'] == 'manual') {
          _event(j, 'ready', 'Post yourself, then record the link.');
          continue;
        }
        j['attempt'] = id();
        j['attemptAt'] = _stamp(clock);
        _event(j, 'sending', 'Rehearsal only. Checking simulated result.');
        Data? receipt;
        try {
          receipt = lab.submit(
            j,
            onAccepted: (accepted) {
              // Keep only the synthetic receipt. A new process can reconcile
              // after this write even if delivery of the response is interrupted.
              j['labReceipt'] = _clone(accepted);
              w.save();
            },
          );
        } on Object {
          _event(j, 'uncertain', 'Missing confirmation. Lookup only.');
          return;
        }
        _receipt(j, receipt);
        return;
      }
    } finally {
      busy = false;
    }
  }

  void _receipt(Data j, Data r) {
    if (j['mode'] != 'rehearsal' ||
        r['attempt'] != j['attempt'] ||
        r['remote'] is! String ||
        !(r['remote'] as String).startsWith('lab-') ||
        (j['remote'] != null && j['remote'] != r['remote']) ||
        r['published'] != j['attemptAt'] ||
        r['account'] != j['account'] ||
        r['visibility'] != j['visibility'] ||
        r['hash'] != j['approval'] ||
        r['channel'] != j['target']?['channel']) {
      pause('account:${j['account']}', true);
      _event(
        j,
        'incident',
        'Unexpected account, version or audience. Check before resuming.',
      );
      return;
    }
    j['remote'] = r['remote'];
    j['labReceipt'] = _clone(r);
    if (r['status'] == 'complete' && r['remote'] != null) {
      j['published'] = r['published'];
      _event(j, 'rehearsed', 'Simulation complete. No public post.');
    } else if (r['status'] == 'failed') {
      _event(j, 'failed', 'Refused before acceptance. Review a new attempt.');
    } else if (j['state'] != 'processing') {
      _event(j, 'processing', 'Awaiting a complete receipt.');
    }
  }
}
