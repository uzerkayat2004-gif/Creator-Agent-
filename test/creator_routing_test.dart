import 'dart:io';

import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/tools/computer_use.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:creator_agent/engine/role_capabilities.dart';
import 'package:creator_agent/engine/tool_routing.dart';
import 'package:creator_agent/tools/tool_signatures.dart';
import 'package:creator_agent/tools/tool_catalog.g.dart';
import 'package:creator_agent/data/workspace.dart';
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
  test('tool contracts validate required argument names, types and enums', () {
    String? validate(String name, Data args) =>
        toolCatalog[name]!.problem(args);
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
  });
  test('production routes use the workspace manager, not a specialist', () {
    final main = routeCreatorTurn('make a cover', 'creator-manager');
    expect(main.tools, contains('ca_delegate_to_role'));
    expect(main.guidance, contains('Project manager'));

    final manager = routeCreatorTurn('make a cover', 'project-manager');
    expect(manager.tools, contains('ca_generate_cover'));
    expect(manager.tools, isNot(contains('ca_delegate_to_role')));

    final unavailable = routeCreatorTurn('make a cover', 'researcher');
    expect(unavailable.guidance, contains('which capability is missing'));
    expect(unavailable.guidance, isNot(contains('specialist')));
  });

  test('Monid readiness routes platform research automatically', () {
    const ownerPrompt =
        'Use Monid to find recent YouTube Shorts about Roman bridges';
    final ready = routeCreatorTurn(
      ownerPrompt,
      'project-manager',
      monidReady: true,
    );
    expect(ready.tools.take(4), [
      'ca_social_search',
      'ca_social_post',
      'ca_social_transcript',
      'ca_social_comments',
    ]);
    expect(ready.tools, contains('ca_youtube_search'));
    expect(ready.guidance, contains('do not ask the creator first'));
    expect(ready.guidance, contains('default YouTube'));

    final notReady = routeCreatorTurn(ownerPrompt, 'project-manager');
    expect(notReady.tools, isNot(contains(startsWith('ca_social_'))));
    expect(notReady.tools, contains('ca_youtube_search'));
    expect(
      notReady.guidance,
      contains(
        'Monid is not connected; say so in one line and use the free direct tools.',
      ),
    );

    final trending = routeCreatorTurn(
      'research trending Shorts about Roman bridges',
      'researcher',
      monidReady: true,
    );
    expect(trending.tools.first, 'ca_social_search');
    expect(trending.tools, contains('ca_youtube_search'));
    final trendingWithoutMonid = routeCreatorTurn(
      'research trending Shorts about Roman bridges',
      'researcher',
    );
    expect(
      trendingWithoutMonid.tools,
      isNot(contains(startsWith('ca_social_'))),
    );
  });

  test('generic Monid research is additive and Main Chat stays delegated', () {
    final generic = routeCreatorTurn(
      'research Roman bridge construction',
      'project-manager',
      monidReady: true,
    );
    expect(generic.tools, contains('ca_social_search'));
    expect(generic.tools, contains('ca_web_search'));

    final main = routeCreatorTurn(
      'Use Monid to research my project',
      'creator-manager',
      monidReady: true,
    );
    expect(main.tools, [
      'ca_list_projects',
      'ca_find_project',
      'ca_delegate_to_role',
    ]);
    expect(main.tools, isNot(contains('ca_social_search')));
  });

  test('direct reads, browser, local UI and casual turns stay distinct', () {
    ToolRoute route(String prompt) =>
        routeCreatorTurn(prompt, 'creator-manager', followUp: true);
    expect(route('Open https://example.com/page').tools.first, 'ca_browser_open');
    expect(
      route('Search YouTube for Roman Empire').tools.first,
      'ca_youtube_search',
    );
    expect(route('show my tasks').tools.first, 'ca_list_tasks');
    expect(route('My analytics').tools.first, 'ca_get_metrics');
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
    final bridge = CreatorBridgeServer(dataDir: dir.path,
      workspace: ws,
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
