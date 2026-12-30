import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'gateway_client.dart';
import 'phone_sync.dart';
import '../data/secret_vault.dart';
import '../data/workspace.dart';

/// Links this device to the creator's own gateway, keeps a small brief snapshot
/// there, and brings back briefs the gateway wrote while the PC was off.
class PhoneLink {
  PhoneLink({required this.workspace, required this.vault, required this.gateway});

  final Workspace workspace;
  final SecretVault vault;
  final GatewayClient gateway;

  static const _minGap = Duration(minutes: 5);
  static const _shareGap = Duration(minutes: 1);
  DateTime? _lastBrief;
  DateTime? _lastTry;
  Future<String?>? _current;

  Data get _state =>
      (workspace.data['phoneLink'] ??= <String, dynamic>{}) as Data;

  /// True on the device that entered a code: it reads the PC's records.
  bool get isReader => _state['reader'] == true;
  bool get briefEnabled => _state['brief'] == true;

  /// Tasks, projects, approvals and requests, both ways.
  PhoneSync get shared =>
      PhoneSync(workspace, (_state['shared'] ??= <String, dynamic>{}) as Data, reader: isReader);
  bool get sharing => shared.on;
  String? get lastSync => _state['lastSync']?.toString();

  /// Clock changes in the coming year, so a brief written while the PC is off
  /// keeps its local time through daylight saving.
  static List<Data> clockChanges(DateTime from, {int Function(DateTime utc)? offsetAt}) {
    final offset = offsetAt ?? (utc) => utc.toLocal().timeZoneOffset.inMinutes;
    final changes = <Data>[];
    var at = from.toUtc();
    var current = offset(at);
    final end = at.add(const Duration(days: 370));
    while (at.isBefore(end)) {
      var next = at.add(const Duration(days: 1));
      final after = offset(next);
      if (after != current) {
        var low = at;
        while (next.difference(low) > const Duration(minutes: 1)) {
          final mid = low.add(next.difference(low) ~/ 2);
          offset(mid) == current ? low = mid : next = mid;
        }
        changes.add({'at': next.millisecondsSinceEpoch ~/ 60000 * 60000, 'utcOffsetMinutes': after});
        current = after;
      }
      at = next;
    }
    return changes;
  }

  /// Null when [raw] is a usable gateway address, otherwise what to fix.
  static String? addressProblem(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.host.isEmpty || !{'http', 'https'}.contains(uri.scheme)) {
      return 'Enter a full address, such as https://gateway.example.com';
    }
    if (uri.userInfo.isNotEmpty) return 'Remove the user name from the address.';
    if (uri.scheme == 'http' && !_isPrivateHost(uri.host)) {
      return 'Use https:// for an address on the internet.';
    }
    return null;
  }

  static bool _isPrivateHost(String host) {
    if (host == 'localhost' || host.endsWith('.local')) return true;
    final parts = host.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((x) => x == null || x > 255)) return false;
    final a = parts[0]!, b = parts[1]!;
    return a == 127 ||
        a == 10 ||
        (a == 192 && b == 168) ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 100 && b >= 64 && b <= 127);
  }

  /// Saves the address only after the gateway answers. Returns an error or null.
  Future<String?> connect(String raw) async {
    final problem = addressProblem(raw);
    if (problem != null) return problem;
    final address = raw.trim().replaceAll(RegExp(r'/+$'), '');
    final health = await GatewayClient(vault: vault, baseUrl: address).health();
    if (health['ok'] != true) {
      return 'No gateway answered at that address. Check that it is running.';
    }
    if (address != gateway.url) {
      vault.delete('gateway-install-token');
      if ((vault.read('gateway-install-address') ?? gateway.url) != address) {
        vault.delete('gateway-install-id');
      }
      workspace.data.remove('phoneLink');
    }
    if (health['companionOnly'] == true) {
      vault.write('gateway-companion', address);
    } else {
      vault.delete('gateway-companion');
    }
    vault.write('gateway-url', address);
    vault.write('gateway-install-address', address);
    try {
      await gateway.ensureToken();
    } catch (e) {
      vault.delete('gateway-url');
      return SecretVault.redact('The gateway refused this device: $e');
    }
    workspace.save();
    return null;
  }

  /// Returns an error and stays connected when the gateway could not unlink,
  /// unless [force] removes the connection from this device only.
  Future<String?> disconnect({bool force = false}) async {
    if (gateway.configured) {
      final res = await _call('pair_remove');
      if (res['ok'] != true && !force) {
        return 'The gateway did not confirm, so linked phones may still read your synced work. Try again, or remove it from this device only.';
      }
    }
    vault.delete('gateway-url');
    vault.delete('gateway-install-token');
    vault.delete('gateway-companion');
    workspace.data.remove('phoneLink');
    workspace.save();
    return null;
  }

  Future<Data> createCode() => _call('pair_start', {'device': 'windows'});

  Future<String?> enterCode(String code) async {
    final res = await _call('pair_complete', {'code': code.trim(), 'device': 'android'});
    if (res['ok'] != true) {
      return res['error']?.toString() ?? 'Could not connect with that code.';
    }
    _state['reader'] = true;
    workspace.save();
    await sync(force: true);
    return null;
  }

  Future<Data> status() => _call('pair_status');

  Future<Data> allowPhoneResearch(bool enabled) async {
    if (!gateway.configured || isReader || Platform.isAndroid ||
        (enabled && (_state['eraseDue'] == true || workspace.data['allPaused'] == true))) {
      return {'ok': false, 'error': 'Check the desktop pairing and pause settings.'};
    }
    return _call('research_phone', {'enabled': enabled});
  }

  Future<bool> _hasSourceAccess() async {
    if (!gateway.configured) return false;
    if (!isReader) return !Platform.isAndroid;
    final result = await status();
    return result['ok'] == true && result['linkedToOther'] == true &&
        result['phoneResearch'] == true && isReader;
  }

  // This permission belongs to a single topic, not to phone sync, a chat
  // transcript or a connected research account.
  Future<Data> scheduleSourceCheck({
    required String topic,
    required DateTime when,
    required String requestId,
    required bool confirmed,
  }) async {
    final query = topic.trim();
    final address = gateway.url;
    final phone = isReader;
    bool allowed() => confirmed && phone == isReader && gateway.configured &&
        address == gateway.url && _state['eraseDue'] != true &&
        workspace.data['allPaused'] != true &&
        !workspace.containsProtectedContent(query) &&
        !workspace.carriesForgotten(query);
    if (!allowed() || query.isEmpty || query.length > 160 ||
        RegExp(r'[\x00-\x1f@]|https?:|www\.|(?:token|key|password)\s*[:=]|\w+_live_', caseSensitive: false).hasMatch(query) ||
        SecretVault.redact(query) != query) {
      return {'ok': false, 'error': 'Check sharing, pause settings and the public topic. Leave out private details, links and credentials.'};
    }
    if (!await _hasSourceAccess() || !allowed()) {
      return {'ok': false, 'error': 'Allow source checks from the paired desktop first.'};
    }
    final health = await gateway.health();
    if (!allowed() || health['ok'] != true || health['publicResearch'] != true) {
      return {'ok': false, 'error': 'Background research is unavailable. No topic sent.'};
    }
    return _call('job_enqueue', {
      'kind': 'research',
      if (phone) 'fromPhone': true,
      'consent': 'public-wikipedia',
      'requestId': requestId,
      'payload': {'query': query, 'runAt': when.millisecondsSinceEpoch},
    });
  }

  Future<Data> sourceChecks() async {
    if (!await _hasSourceAccess()) return {'ok': false};
    final reply = await _call('job_list');
    if (reply['ok'] != true || reply['jobs'] is! List) return {'ok': false};
    return {
      'ok': true,
      'jobs': (reply['jobs'] as List).whereType<Data>()
          .where((j) => j['kind'] == 'research' && j['payload'] is Map && j['runAt'] is int)
          .toList().reversed.toList(),
    };
  }

  Future<Data> cancelSourceCheck(String jobId) async {
    if (!await _hasSourceAccess()) return {'ok': false};
    return _call('research_cancel', {'id': jobId});
  }

  Future<String?> setBrief(bool on) async {
    final before = briefEnabled;
    _state['brief'] = on;
    workspace.save();
    final problem = await sync(force: true);
    if (problem != null) {
      _state['brief'] = before;
      workspace.save();
    }
    return problem;
  }

  Future<String?> setSharing(bool on) async {
    shared.state['on'] = on;
    workspace.save();
    final problem = await sync(force: true);
    if (problem != null) {
      shared.state['on'] = !on;
      workspace.save();
    } else if (!on) {
      _state.remove('shared');
      workspace.save();
    }
    return problem;
  }

  /// Removes everything this PC put on the gateway. Tried again at the next
  /// sync when the gateway cannot be reached.
  Future<void> eraseShared() async {
    if (!gateway.configured || isReader) return;
    _state['eraseDue'] = true;
    workspace.save();
    await _eraseIfDue();
  }

  Future<String?> _eraseIfDue() async {
    if (_state['eraseDue'] != true) return null;
    final res = await _call('sync_erase');
    if (res['ok'] != true) return res['error']?.toString() ?? 'Sync failed.';
    _state
      ..remove('eraseDue')
      ..remove('shared');
    workspace.save();
    return null;
  }

  /// Titles, dates, progress and counts only. Private topics are left out.
  Data snapshot([DateTime? at]) {
    final time = at ?? DateTime.now();
    bool allowed(Object? text) => !workspace.containsProtectedContent(text.toString());
    final open = workspace.tasks.where((t) => t['done'] != true).toList();
    final dated = open.where((t) => allowed(t['text'])).toList()
      ..sort((a, b) => '${a["due"] ?? "9"}'.compareTo('${b["due"] ?? "9"}'));
    return {
      'enabled': briefEnabled,
      'dailyMinute': workspace.dailyMinute,
      'utcOffsetMinutes': time.timeZoneOffset.inMinutes,
      'clockChanges': clockChanges(time),
      'counts': {
        'projects': workspace.active.length,
        'tasks': open.length,
        'approvals': workspace.pendingApprovals.length,
        'drafts': workspace.rows('posts').length,
      },
      'tasks': [
        for (final t in dated.take(20))
          {'text': clip(t['text'].toString(), 120), 'due': ?t['due']},
      ],
      'projects': [
        for (final p in workspace.active.where((p) => allowed(p['name'])).take(8))
          {
            'name': clip(p['name'].toString(), 80),
            'status': Workspace.progress(p) == null ? 'Planning' : '${Workspace.progress(p)}% complete',
          },
      ],
    };
  }

  /// Sends the PC snapshot, or collects briefs on a phone. Returns an error or null.
  Future<String?> sync({bool force = false}) async {
    while (force && _current != null) {
      await _current;
    }
    if (!gateway.configured || _current != null) return null;
    final both = sharing || isReader;
    if (!both && !briefEnabled && _state['eraseDue'] != true && !force) return null;
    final time = DateTime.now();
    if (!force && _lastTry != null && time.difference(_lastTry!) < (both ? _shareGap : _minGap)) return null;
    _lastTry = time;
    try {
      return await (_current = _run(time, force));
    } finally {
      _current = null;
    }
  }

  Future<String?> _run(DateTime time, bool force) async {
    final due = await _eraseIfDue();
    if (due != null) return due;
    String? problem;
    if (isReader) {
      problem = await _collect();
    } else if (force || briefEnabled && (_lastBrief == null || time.difference(_lastBrief!) >= _minGap)) {
      problem = await _send(time);
      if (problem == null) _lastBrief = time;
    }
    if (problem != null || !isReader && shared.state.isEmpty) return problem;
    for (var round = 0; round < 3; round++) {
      final both = shared;
      final push = both.push();
      final res = await _call('sync_exchange', {
        'epoch': ?both.state['epoch'],
        'since': both.state['cursor'] ?? 0,
        'push': push,
      });
      if (res['ok'] != true) return res['error']?.toString() ?? 'Sync failed.';
      final again = both.apply(res, push);
      workspace.save();
      if (!again) break;
    }
    return null;
  }

  Future<String?> _send(DateTime time) async {
    final data = briefEnabled ? snapshot(time) : <String, dynamic>{'enabled': false};
    data['syncedAt'] = time.toUtc().toIso8601String();
    final res = await _call('sync_push', {
      'records': {
        'brief/snapshot': {
          'version': time.millisecondsSinceEpoch,
          'hash': jsonEncode(data).hashCode.toString(),
          'data': data,
        },
      },
    });
    if (res['ok'] != true) return res['error']?.toString() ?? 'Sync failed.';
    _state['lastSync'] = now();
    workspace.save();
    return null;
  }

  Future<String?> _collect() async {
    if ((await status())['linkedToOther'] == false) {
      shared.unlinked();
      _state.remove('reader');
      workspace.save();
      return 'Your PC removed this phone. Enter a new code to connect again.';
    }
    final res = await _call('job_list');
    if (res['ok'] != true) return res['error']?.toString() ?? 'Sync failed.';
    final seen = ((_state['seen'] as List?) ?? const []).map((x) => x.toString()).toList();
    final fresh = [
      for (final job in (res['jobs'] as List? ?? const []).whereType<Map>())
        if (job['kind'] == 'brief' &&
            job['status'] == 'completed' &&
            !seen.contains(job['id'].toString()))
          job,
    ];
    if (fresh.isNotEmpty) {
      final result = fresh.last['result'] as Map;
      workspace.add(
        'home',
        '${result["title"]} · ${result["day"] ?? ""}\n${result["body"]}',
        source: 'Scheduled brief',
        origin: 'local',
        state: 'local',
      );
      seen.addAll(fresh.map((job) => job['id'].toString()));
      _state['seen'] = seen.length > 200 ? seen.sublist(seen.length - 200) : seen;
    }
    _state['lastSync'] = now();
    workspace.save();
    return null;
  }

  Future<Data> _call(String tool, [Data args = const {}]) async {
    try {
      return await gateway.tool(tool, args);
    } catch (e) {
      return {'ok': false, 'error': SecretVault.redact('Gateway request failed: $e')};
    }
  }
}
