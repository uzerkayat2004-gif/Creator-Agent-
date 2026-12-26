import 'dart:async';
import 'dart:io';

import 'package:creator_agent/action_protocol.dart';
import 'package:creator_agent/browser_service.dart';
import 'package:creator_agent/computer_use.dart';
import 'package:creator_agent/creator_bridge.dart';
import 'package:creator_agent/creator_toolkit.dart';
import 'package:creator_agent/role_capabilities.dart';
import 'package:creator_agent/tool_routing.dart';
import 'package:creator_agent/tool_signatures.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class _Page extends CreatorToolkit {
  _Page(String dir) : super(dataDir: dir);
  bool challenge = false;
  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async => challenge
      ? {'ok': false, 'error': 'CAPTCHA'}
      : {
          'ok': true,
          'engine': 'urllib',
          'status': 200,
          'text': 'Please enable JavaScript',
        };
}

class _Browser extends BrowserServiceClient {
  _Browser({required super.dataDir});
  final calls = <Data>[];
  @override
  Future<Data> call(
    Data payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    calls.add(payload);
    return {'ok': true, 'text': 'Rendered site'};
  }
}

void main() {
  test('text-only route validates required argument names, types, enums and role access', () {
    String? validate(String name, Data args) =>
        validateToolCall((tool: name, args: args), 'researcher');
    expect(
      validate('ca_youtube_search', {'query': 'bridges', 'maxResults': 3}),
      isNull,
    );
    expect(validate('ca_youtube_search', {'maxResults': 3}), contains('query'));
    expect(
      validate('ca_youtube_search', {
        'query': 'bridges',
        'maxResults': 'three',
      }),
      isNotNull,
    );
    expect(validate('ca_browser_act', {'action': 'delete'}), isNotNull);
    expect(
      validate('ca_computer_act', {
        'action': 'press',
        'ref': 'w1',
        'snapshot': 'id',
        'target': 0,
      }),
      isNotNull,
    );
    expect(validate('ca_video_edit', {}), contains('Unavailable'));
  });
  test('role routes use only allowed tools and match native signatures', () {
    expect(
      toolSignatures.keys.toSet(),
      roleToolAllowlist.values.expand((v) => v).toSet(),
    );
    for (final agent in roleToolAllowlist.keys) {
      for (final task in [
        'make a cover',
        'check current page',
        'search YouTube for ancient Rome',
        'show my tasks',
        'create video',
        'get metrics',
        'check OBS Studio',
        'write a tweet',
        'remember this',
      ]) {
        final plan = routeCreatorTurn(task, agent);
        expect(plan.tools.every((tool) => canRoleUseTool(agent, tool)), true);
      }
    }
    expect(buildToolLoopGuide('researcher'), contains('ca_browser_open('));
    expect(buildToolLoopGuide('researcher'), contains('url:string'));
  });
  test('direct reads, browser, local UI and casual turns stay distinct', () {
    ToolRoute route(String prompt) =>
        routeCreatorTurn(prompt, 'creator-manager', followUp: true);
    expect(
      route('Open https://example.com/CaseSensitive').first?.args['url'],
      'https://example.com/CaseSensitive',
    );
    expect(route('Open https://example.com/logout').first, isNull);
    expect(route('Open https://example.com/?token=x').first, isNull);
    expect(
      route('Search YouTube for Roman Empire').first?.tool,
      'ca_youtube_search',
    );
    expect(
      route('Search the web for latest news').first?.args['query'],
      'latest news',
    );
    expect(route('show my tasks').first?.tool, 'ca_list_tasks');
    expect(route('My analytics').first?.tool, 'ca_get_metrics');
    expect(route('Click the second link').tools.first, 'ca_browser_snapshot');
    expect(route('Inspect OBS Studio').tools.first, 'ca_computer_observe');
    expect(
      route('Research OBS Studio').tools,
      isNot(contains('ca_computer_observe')),
    );
    expect(route('no tools, explain this website').needsTools, false);
    expect(route('thanks!').needsTools, false);
    expect(route('continue').needsTools, true);
    expect(route('publish this').tools.first, 'ca_list_approvals');
  });
  test('bad batch cannot run a partial mutation', () {
    for (final bad in [
      '[false,{"tool":"ca_add_task"}]',
      '{"tool":"ca_add_task","args":"oops"}',
      '[{},{},{},{},{}]',
      '{',
    ]) {
      expect(parseCreatorTools('```creator-tool\n$bad\n```').calls, isEmpty);
    }
    expect(
      parseCreatorTools(
        '```creator-tool\n{"name":"ca_web_search","arguments":{"query":"x"}}\n```',
      ).calls.single.args['query'],
      'x',
    );
  });
  test(
    'parallel independent reads keep ordered writes and honor barriers',
    () async {
      final visits = <String>[];
      final both = Completer<void>();
      Future<Data> invoke(CreatorCall c) async {
        visits.add(c.tool);
        if (c.tool == 'read1') {
          await both.future.timeout(const Duration(seconds: 2));
        }
        if (c.tool == 'read2') both.complete();
        return {
          'result': {'ok': true, 'needsUser': c.tool == 'ca_browser_open'},
        };
      }

      await executeToolBatch(
        [
          for (final name in [
            'write',
            'read1',
            'read2',
            'ca_browser_open',
            'ca_browser_act',
          ])
            (tool: name, args: <String, dynamic>{}),
        ],
        {'read1', 'read2'},
        invoke,
        () => false,
      );
      expect(visits, ['write', 'read1', 'read2', 'ca_browser_open']);
    },
  );
  test('desktop controls are filtered, expiring, one-time and bound to the requesting thread', () async {
    var now = DateTime.utc(2026);
    final requests = <Data>[];
    final computer = ComputerUse(
      clock: () => now,
      transport: (req) async {
        requests.add(req);
        if (req['operation'] == 'act') return {'ok': true, 'verified': false};
        return {
          'ok': true,
          'app': 'vlc',
          'target': 'local-only-handle',
          'controls': [
            {
              'name': 'Play',
              'type': 'Button',
              'key': 'local-key',
              'actions': ['press'],
            },
            {'name': 'secret', 'type': 'Text', 'key': 'hidden', 'actions': []},
          ],
        };
      },
    );
    Future<Data> call(String thread, String tool, Data args) =>
        computer.execute(
          thread,
          'Editor',
          tool,
          args,
          privateText: (s) => s.contains('secret'),
        );
    Future<Data> inspect() => call('a', 'ca_computer_observe', {});
    final view = await inspect();
    expect(view.toString(), isNot(contains('local-')));
    expect(view.toString(), isNot(contains('secret')));
    final args = {'snapshot': view['snapshot'], 'ref': 'w1', 'action': 'press'};
    expect((await call('b', 'ca_computer_act', args))['ok'], false);
    expect((await call('a', 'ca_computer_act', args))['ok'], true);
    expect(requests.last['target'], 'local-only-handle');
    expect((await call('a', 'ca_computer_act', args))['ok'], false);
    args['snapshot'] = (await inspect())['snapshot'];
    now = now.add(const Duration(minutes: 3));
    expect((await call('a', 'ca_computer_act', args))['ok'], false);
    args['snapshot'] = (await inspect())['snapshot'];
    args['action'] = 'delete';
    expect((await call('a', 'ca_computer_act', args))['ok'], false);
    expect(requests.where((req) => req['operation'] == 'act').length, 1);
  });
  test('denied desktop access stays denied until a fresh owner turn', () async {
    var count = 0;
    final c = ComputerUse(
      transport: (req) async {
        count++;
        return {'ok': false, 'stop': true};
      },
    );
    Future<Data> ask() => c.execute(
      'a',
      'Researcher',
      'ca_computer_observe',
      {},
      privateText: (_) => false,
    );
    await ask();
    await ask();
    expect(count, 1);
    c.end('a');
    await ask();
    expect(count, 2);
  });
  test('JS shells get one scoped browser fallback, challenges and unrequested desktop calls stop', () async {
    final dir = Directory.systemTemp.createTempSync('ca-tool-test');
    final ws = Workspace(sqlite3.openInMemory());
    final page = _Page(dir.path);
    final browser = _Browser(dataDir: dir.path);
    final bridge = CreatorBridgeServer(
      workspace: ws,
      token: 'local',
      portFile: File('${dir.path}/port'),
      toolkit: page,
      browser: browser,
    );
    final caller = {
      'sessionKey': ws.sessionKeyFor('home'),
      'agentId': 'creator-manager',
    };
    try {
      final fetch = {'url': 'https://example.com'};
      expect(
        (await bridge.dispatch('ca_web_fetch', fetch, caller))['text'],
        'Rendered site',
      );
      expect(browser.calls.single['role'], 'creator-manager');
      page.challenge = true;
      expect(
        (await bridge.dispatch('ca_web_fetch', fetch, caller))['ok'],
        false,
      );
      expect(browser.calls.length, 1);
      expect(
        (await bridge.dispatch('ca_computer_observe', {}, caller))['ok'],
        false,
      );
    } finally {
      await bridge.stop();
      ws.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
