import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/data/workspace_contracts.dart';
import 'package:creator_agent/engine/account_broker.dart';
import 'package:creator_agent/tools/browser_service.dart';
import 'package:creator_agent/tools/computer_use.dart';
import 'package:creator_agent/tools/creator_bridge.dart';
import 'package:creator_agent/tools/sign_in_sites.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class _Browser extends BrowserServiceClient {
  _Browser(String dataDir) : super(dataDir: dataDir);
  final requests = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> call(
    Map<String, dynamic> payload, {
    bool allowLazyStart = true,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    requests.add(payload);
    return {
      'ok': true,
      'url': 'https://x.com/i/flow/login',
      'needsUser': true,
      'blockerReason': 'Sign-in page',
    };
  }
}

void main() {
  late Workspace workspace;
  late Directory root;
  late String bound, unrelated;
  late _Browser browser;
  late CreatorBridgeServer bridge;
  late AccountBroker broker;
  AccountActor? actor;

  setUp(() async {
    root = (Directory('build')..createSync(recursive: true)).createTempSync('w07-');
    workspace = Workspace(sqlite3.openInMemory());
    bound = workspace.create('Bound', '', 0)['id'] as String;
    unrelated = workspace.create('Other', '', 0)['id'] as String;
    for (final id in [bound, unrelated]) {
      workspace.find(id)!['team'] = [0, 1];
    }
    browser = _Browser(root.absolute.path);
    await browser.useShared(true);
    broker = AccountBroker(ownerId: 'owner', deviceId: 'desktop', metrics: (_, _) => [])
      ..bind(ConnectionBinding(
        id: 'synthetic-login', ownerId: 'owner', provider: 'youtube',
        externalAccountId: 'account', channelId: 'channel', workspaceId: bound,
        purpose: 'Performance review', permittedOperations: ['read', 'analytics'], active: true,
      ));
    actor = null;
    bridge = CreatorBridgeServer(
      workspace: workspace, dataDir: root.absolute.path, browser: browser,
      accountBroker: broker, accountActor: (_) => actor,
      allowDesktop: (_) => true,
      computer: ComputerUse(transport: (_) async => throw StateError('Desktop must not run')),
    );
  });

  tearDown(() async {
    await bridge.stop();
    workspace.dispose();
    root.deleteSync(recursive: true);
  });

  Future<Data> run(String project, int role, String tool, [Data args = const {}]) =>
      bridge.dispatch(tool, args, {
        'sessionKey': workspace.sessionKeyFor(project == 'home' ? 'home' : '$project/$role'),
      });

  test('bound manager gets connector summary, not a browser session; stale grant is denied', () async {
    expect(await run(bound, 0, 'ca_get_metrics'), {'ok': true, 'review': []});
    expect(await run(bound, 0, 'ca_sign_in_request', {'site': 'youtube'}), containsPair('needsUser', true));
    for (final project in [unrelated, 'home']) {
      expect(await run(project, 0, 'ca_get_metrics'), containsPair('ok', false));
      expect(await run(project, 0, 'ca_sign_in_request', {'site': 'youtube'}), containsPair('ok', false));
    }
    for (final source in [AccountActor.delegated, AccountActor.phone]) {
      actor = source;
      expect(await run(bound, 0, 'ca_get_metrics'), containsPair('ok', false));
      expect(await run(bound, 0, 'ca_sign_in_request', {'site': 'youtube'}), containsPair('ok', false));
    }
    actor = null;
    broker.signOutConnection('synthetic-login');
    expect(await run(bound, 0, 'ca_get_metrics'), containsPair('ok', false));
    expect(browser.requests, isEmpty);
  });

  test('public research, redirect and old link never select the owner profile', () async {
    expect(browser.shared, isTrue);
    for (final (project, role, url) in [
      (bound, 1, 'https://example.test/public'),
      ('home', 0, 'https://example.test/redirect'),
      ('home', 0, 'https://x.com/home'),
    ]) {
      final result = await run(project, role, 'ca_browser_open', {'url': url});
      expect(result['ok'], isTrue, reason: '$project/$role: $result');
      expect(signInAsked('ca_browser_open', result), isNull);
      expect(browser.requests.last, allOf(
        containsPair('shared', false), containsPair('anonymous', true),
      ));
    }
    expect(browser.browserRequest({'action': 'set_paused', 'paused': true}), allOf(
      containsPair('shared', true), containsPair('paused', true),
    ));
  });

  test('cross-workspace paths and desktop cannot reach the owner session', () async {
    expect(await run(unrelated, 1, 'ca_browser_open', {
      'url': 'https://example.test/public', 'projectId': bound,
    }), containsPair('ok', false));
    expect(await run('home', 0, 'ca_computer_observe'), containsPair('error', contains('private browser')));
    expect(await run('home', 0, 'ca_read_project_file', {
      'relativePath': r'..\..\shared-browser\site-data\Default\Cookies',
    }), containsPair('error', contains('storage is private')));
    expect(browser.requests, isEmpty);
  });
}
