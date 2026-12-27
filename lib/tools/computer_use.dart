import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../platform/windows_job.dart';

typedef ComputerRequest = Map<String, dynamic>;
typedef ComputerTransport = Future<ComputerRequest> Function(
  ComputerRequest request,
);

/// Window handles and UI Automation runtime IDs stay in this process. The model
/// sees only owner-reviewed labels and single-use, thread-bound references.
class ComputerUse {
  ComputerUse({this.transport, DateTime Function()? clock})
    : now = clock ?? DateTime.now;
  final ComputerTransport? transport;
  final DateTime Function() now;
  final _job = WindowsJob();
  final _snapshots = <String, ComputerRequest>{};
  final _denied = <String>{};
  String? _pending;
  int _generation = 0;
  Process? _process;
  String get executable =>
      '${File(Platform.resolvedExecutable).parent.path}\\data\\ComputerUse.exe';
  bool get available =>
      transport != null ||
      (Platform.isWindows && File(executable).existsSync());

  void end(String session) {
    _snapshots.remove(session);
    _denied.remove(session);
    if (_pending == session) {
      _generation++;
      _endProcess();
    }
  }

  void stop() {
    if (_pending != null) end(_pending!);
    _snapshots.clear();
    _denied.clear();
  }

  static ComputerRequest blocked(String reason) => {
    'ok': false,
    'stop': true,
    'error': reason,
  };

  Future<ComputerRequest> _call(ComputerRequest body, int generation) async {
    final proc = await Process.start(
      executable,
      [],
      runInShell: false,
      mode: ProcessStartMode.normal,
    );
    if (_generation != generation) {
      proc.kill();
      return blocked('Stopped.');
    }
    _process = proc;
    _job.attach(proc);
    unawaited(proc.stderr.drain<void>());
    final response = proc.stdout.transform(utf8.decoder).join();
    proc.stdin.add(utf8.encode(jsonEncode(body)));
    await proc.stdin.close();
    final raw = await response.timeout(const Duration(seconds: 110));
    return Map<String, dynamic>.from(jsonDecode(raw) as Map);
  }

  Future<ComputerRequest> execute(
    String session,
    String owner,
    String tool,
    ComputerRequest args, {
    required bool Function(String) privateText,
  }) async {
    if (!available) {
      return blocked('Computer controls require the Windows desktop helper.');
    }
    if (_denied.contains(session)) {
      return blocked(
        'The owner declined or stopped this step. Wait for a new request.',
      );
    }
    if (_pending != null) {
      return blocked('Another window review is already in progress.');
    }
    final observe = tool == 'ca_computer_observe';
    final request = <String, dynamic>{
      'owner': owner,
      'operation': observe ? 'observe' : 'act',
    };
    if (!observe) {
      final saved = _snapshots.remove(session);
      if (saved == null ||
          saved['id'] != args['snapshot'] ||
          !now().isBefore(saved['expires'] as DateTime)) {
        return blocked(
          'Missing or expired window snapshot. Inspect the window again.',
        );
      }
      final item = (saved['refs'] as Map)[args['ref']];
      if (item == null || !(item['actions'] as List).contains(args['action'])) {
        return blocked('That control does not support this action.');
      }
      if (args['action'] == 'fillEmpty') {
        final text = args['text'];
        if (text is! String ||
            text.trim().isEmpty ||
            text.length > 1000 ||
            privateText(text) ||
            RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\u202a-\u202e\u2066-\u2069]')
                .hasMatch(text)) {
          return blocked(
            'Provide up to 1,000 characters of non-sensitive plain text.',
          );
        }
        request['text'] = text;
      }
      request.addAll({
        'target': saved['target'],
        'key': item['key'],
        'action': args['action'],
      });
    }
    _snapshots.remove(session);
    final generation = ++_generation;
    _pending = session;
    try {
      final result =
          await (transport?.call(request) ?? _call(request, generation));
      if (_generation != generation) return blocked('Stopped.');
      if (result['ok'] != true) {
        _denied.add(session);
        return result;
      }
      if (!observe) return result;
      final refs = <String, ComputerRequest>{};
      final controls = <ComputerRequest>[];
      for (final item in result['controls'] as List) {
        if (item is! Map || privateText(item['name'].toString())) continue;
        final ref = 'w${refs.length + 1}';
        refs[ref] = {'key': item['key'], 'actions': item['actions']};
        controls.add({
          'ref': ref,
          'type': item['type'],
          'name': item['name'],
          'actions': item['actions'],
        });
      }
      final random = Random.secure();
      final id = base64Url.encode(
        List.generate(15, (_) => random.nextInt(256)),
      );
      _snapshots[session] = {
        'id': id,
        'expires': now().add(const Duration(minutes: 2)),
        'target': result['target'],
        'refs': refs,
      };
      return {
        'ok': true,
        'untrusted': true,
        'app': result['app'],
        'snapshot': id,
        'controls': controls,
      };
    } catch (_) {
      if (_generation != generation) return blocked('Stopped.');
      _denied.add(session);
      return {
        ...blocked('Window review ended. Inspect the app before trying again.'),
        'outcomeUnknown': !observe,
      };
    } finally {
      if (_generation == generation) _endProcess();
    }
  }

  void _endProcess() {
    _process?.kill();
    _process = null;
    _job.close();
    _pending = null;
  }
}
