import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart' show contentHash;
import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/capability_policy.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/engine/engine_events.dart';
import 'package:creator_agent/engine/model_catalog.dart';
import 'package:creator_agent/engine/model_record.dart';
import 'package:creator_agent/engine/role_capabilities.dart';
import 'package:creator_agent/tools/tool_server.dart';
import 'package:flutter_test/flutter_test.dart' hide EnginePhase;

const high = 'antigravity-cli/gemini-helium-high';
const low = 'antigravity-cli/gemini-helium-low';
const other = 'antigravity-cli/gemini-neon-high';
const chatGpt = 'openai/default';
const home = CreatorEngine.homeSession;
const one = 'agent:researcher:project-one';
const two = 'agent:researcher:project-two';

class _FakePrograms extends AccountBackend {
  _FakePrograms(this.log, String profile) : super(testHome: profile);
  final String log;

  /// What the stand-in Google program lists for the account signed in now.
  List<String> googleList = ['gemini-helium-high', 'gemini-helium-low', 'gemini-neon-high'];
  int listed = 0;

  /// Stands in for the folder ChatGPT's own program keeps outside the app.
  @override
  String get sharedCodexHome => '$testHome-shared';

  @override
  File? locate(Account account) => File('provider');

  @override
  Future<List<(String, String)>> googleCatalog() async {
    listed++;
    return [for (final id in googleList) (id, id)];
  }

  @override
  Future<Process> start(
    Account account,
    List<String> args, {
    String? directory,
    Map<String, String> extra = const {},
  }) => Process.start(
    Platform.isWindows ? 'python' : 'python3',
    ['${Directory.current.path}/test/fake_provider.py', ...args],
    workingDirectory: directory,
    environment: {'FAKE_PROVIDER_LOG': log, ...extra},
  );
}

/// Everything a chat must still match to continue with its provider, and what
/// is ended when it no longer does. The provider programs are local stand-ins.
void main() {
  late Directory dir;
  late String log;
  late _FakePrograms programs;
  late CreatorEngine engine;

  CreatorEngine open() => CreatorEngine(dataDir: dir.path, backend: programs);

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('ca-binding-');
    log = '${dir.path}/provider.log';
    programs = _FakePrograms(log, '${dir.path}/codex-profile');
    engine = open();
    await engine.start();
  });

  tearDown(() async {
    await engine.stop();
    engine.dispose();
    for (var tries = 0; ; tries++) {
      try {
        dir.deleteSync(recursive: true);
        break;
      } on FileSystemException {
        if (tries == 20) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  List<Map> starts() => [
    if (File(log).existsSync())
      for (final line in File(log).readAsLinesSync())
        if ((jsonDecode(line) as Map)['kind'] == 'start') jsonDecode(line) as Map,
  ];
  bool resumed(Map start) {
    final args = (start['args'] as List).join(' ');
    return args.contains('--conversation') || args.contains('resume');
  }

  String roleOf(String session) => session == home ? 'creator-manager' : 'researcher';

  /// Sends one message and returns the event that ended the reply.
  Future<EngineChatEvent> ask(
    String text, {
    String model = high,
    String session = home,
    String? role,
    String? effort,
    CreatorEngine? on,
  }) async {
    final e = on ?? engine;
    final done = Completer<EngineChatEvent>();
    final sub = e.chatEvents.where((x) => x.sessionKey == session).listen((event) {
      if (event.state != 'delta' && !done.isCompleted) done.complete(event);
    });
    try {
      await e.chatSend(
        sessionKey: session,
        agentId: role ?? roleOf(session),
        message: text,
        model: model,
        effort: effort,
      );
      return await done.future.timeout(const Duration(seconds: 20));
    } finally {
      await sub.cancel();
    }
  }

  /// Starts a reply that does not end by itself and returns its last event later.
  Future<Future<EngineChatEvent>> begin(String text, {String model = high, String session = home}) async {
    final done = Completer<EngineChatEvent>();
    late StreamSubscription<EngineChatEvent> sub;
    sub = engine.chatEvents.where((x) => x.sessionKey == session).listen((event) {
      if (event.state != 'delta' && !done.isCompleted) {
        done.complete(event);
        sub.cancel();
      }
    });
    await engine.chatSend(sessionKey: session, agentId: roleOf(session), message: text, model: model);
    return done.future.timeout(const Duration(seconds: 20));
  }

  Directory scratch(String session) => Directory('${dir.path}/engine/work/${contentHash(session)}');

  Future<int> callTool(Uri address, String key) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(address);
      request.headers.set('Authorization', key);
      request.headers.contentType = ContentType.json;
      request.write(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': {'name': 'ca_list_tasks', 'arguments': {}},
        }),
      );
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close(force: true);
    }
  }

  test('Each provider keeps its own chat across a switch to the other and back', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await engine.accountSeen(Account.codex, Connection.signedIn, identity: 'c');
    await ask('one');
    await ask('one', model: chatGpt);
    expect(engine.remembers(home, high), isTrue);
    expect(engine.remembers(home, chatGpt), isTrue);
    await ask('two', model: chatGpt);
    expect(resumed(starts().last), isTrue, reason: 'ChatGPT continues its own thread');

    // Another Google account: only Google's side of this chat ends.
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'b');
    expect(engine.remembers(home, high), isFalse);
    expect(engine.remembers(home, chatGpt), isTrue);
    await ask('three');
    expect(resumed(starts().last), isFalse);
    await ask('four', model: chatGpt);
    expect(resumed(starts().last), isTrue);
  });

  test('An account change stops a running reply and ends its program, tool key and scratch folder', () async {
    var ran = 0;
    final server = ToolServer((session, tool, args) async {
      ran++;
      return {'ok': true};
    });
    await server.start();
    addTearDown(server.stop);
    engine.tools = server;
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await ask('one');
    expect(engine.remembers(home, high), isTrue);

    final ending = await begin('please wait');
    final config = File('${scratch(home).path}/.agents/mcp_config.json');
    final saved = (jsonDecode(config.readAsStringSync()) as Map)['mcpServers']['creator'] as Map;
    final address = Uri.parse('${saved['serverUrl']}'), key = '${(saved['headers'] as Map)['Authorization']}';
    expect(await callTool(address, key), 200, reason: 'the key works while its account is signed in');
    expect(ran, 1);

    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'b');
    final last = await ending;
    expect(last.state, 'error');
    expect(last.errorMessage, contains('account changed'));
    expect(await callTool(address, key), 401, reason: 'the earlier account\'s key is dead');
    expect(ran, 1);
    expect(engine.remembers(home, high), isFalse);
    expect(File('${dir.path}/engine/sessions.json').readAsStringSync(), isNot(contains('google-chat-1')));
    for (var i = 0; i < 50 && scratch(home).existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(scratch(home).existsSync(), isFalse, reason: 'the folder holding the old key file is gone');

    // The chat itself still works, fresh, under the new account.
    expect((await ask('again')).state, 'final');
    expect(resumed(starts().last), isFalse);
    expect(starts(), hasLength(2));
  });

  test('A program opened ahead of time is replaced when the account changes', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await ask('one');
    await engine.warm(sessionKey: home, agentId: 'creator-manager', model: high);
    expect(starts(), hasLength(1), reason: 'the warm program is the open one');
    await engine.accountSeen(Account.google, Connection.signedOut);
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await ask('two');
    expect(starts(), hasLength(2));
    expect(resumed(starts().last), isFalse);
  });

  test('Providers register current assignment tools and discard a stale warm grant', () async {
    var stage = WorkflowStage.planning;
    final server = ToolServer(
      (session, tool, args) async => {'ok': true},
      resolveGrant: (session, role) => CapabilityGrant(
        roleId: role, profile: WorkspaceProfile.general, stage: stage,
      ),
    );
    await server.start();
    addTearDown(server.stop);
    engine.tools = server;
    final config = File('${scratch(home).path}/.agents/mcp_config.json');
    Map googleTools() => (jsonDecode(config.readAsStringSync()) as Map)['mcpServers']['creator'] as Map;

    await ask('one');
    final old = googleTools();
    expect((old['tools'] as Map).keys, contains('ca_record_draft'));
    stage = WorkflowStage.researchOnly;
    expect(await callTool(Uri.parse('${old['serverUrl']}'), '${old['headers']['Authorization']}'), 401);
    expect(engine.remembers(home, high), isTrue, reason: 'conversationStamp preserves continuity across stage changes');

    await ask('two');
    expect(starts(), hasLength(2));
    expect(resumed(starts().last), isTrue, reason: 'respawned process resumes the same conversation with narrowed tools');
    final expected = CapabilityPolicy.allowedTools(
      roleId: 'creator-manager', profile: WorkspaceProfile.general, stage: stage,
    );
    expect((googleTools()['tools'] as Map).keys.toSet(), expected);

    await ask('three', model: chatGpt);
    const prefix = 'mcp_servers.creator.enabled_tools=';
    final entry = (starts().last['args'] as List).cast<String>().singleWhere((a) => a.startsWith(prefix));
    expect((jsonDecode(entry.substring(prefix.length)) as List).toSet(), expected);
  });

  test('Hard capability boundaries (workspaceId, roleId, archived, retiredRoles) drop saved conversations', () async {
    var workspaceId = 'ws-a';
    var roleIdOverride = '';
    var stage = WorkflowStage.planning;
    var archived = false;
    var retiredRoles = <String>{};
    final server = ToolServer(
      (session, tool, args) async => {'ok': true},
      resolveGrant: (session, role) => CapabilityGrant(
        workspaceId: workspaceId,
        roleId: roleIdOverride.isEmpty ? role : roleIdOverride,
        profile: WorkspaceProfile.general,
        stage: stage,
        archived: archived,
        retiredRoles: retiredRoles,
      ),
    );
    await server.start();
    addTearDown(server.stop);
    engine.tools = server;

    await ask('seed');
    expect(engine.remembers(home, high), isTrue);

    // Changing workspaceId drops the conversation.
    workspaceId = 'ws-b';
    expect(engine.remembers(home, high), isFalse);
    await ask('after-ws');
    expect(resumed(starts().last), isFalse);

    // Changing archived flag drops the conversation.
    archived = true;
    expect(engine.remembers(home, high), isFalse);
    archived = false;
    await ask('after-unarchive');
    expect(resumed(starts().last), isFalse);

    // Retiring the active role drops the conversation.
    retiredRoles = {'creator-manager'};
    expect(engine.remembers(home, high), isFalse);
    retiredRoles = {};
    await ask('after-retire-reset');
    expect(resumed(starts().last), isFalse);

    // Changing roleId drops the conversation.
    roleIdOverride = 'researcher';
    expect(engine.remembers(home, high), isFalse);
    await ask('after-role');
    expect(resumed(starts().last), isFalse);
  });

  test('After a restart a chat resumes only under the same account, owner and role', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await ask('one', session: one);
    await engine.stop();

    // Positive control: nothing changed, so the cold start resumes.
    var next = open();
    await next.start();
    await next.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await ask('two', session: one, on: next);
    expect(resumed(starts().last), isTrue);
    await next.stop();
    next.dispose();

    // Another role asking through the researcher's chat.
    next = open();
    await next.start();
    expect(next.remembers(one, high), isTrue);
    await ask('three', session: one, role: 'writer', on: next);
    expect(resumed(starts().last), isFalse);
    await ask('four', session: one, on: next);
    await next.stop();
    next.dispose();

    // The same files opened for another owner of this PC.
    next = open()..owner = 'someone-else';
    await next.start();
    expect(next.remembers(one, high), isFalse);
    await ask('five', session: one, on: next);
    expect(resumed(starts().last), isFalse);
    await next.stop();
    next.dispose();

    // The account changed while the app was closed.
    next = open()..owner = 'someone-else';
    await next.start();
    expect(next.remembers(one, high), isTrue);
    await next.accountSeen(Account.google, Connection.signedIn, identity: 'b');
    expect(next.remembers(one, high), isFalse);
    await next.stop();
    next.dispose();
  });

  test('A chat in the home thread does not continue under another role', () async {
    await ask('one');
    await ask('two', role: reviewerAgentId);
    expect(resumed(starts().last), isFalse, reason: 'a reviewer never joins the manager\'s conversation');
  });

  test('A chat continues across thinking levels of one model, not across models', () async {
    await ask('one');
    await ask('two', model: low);
    expect(resumed(starts().last), isTrue, reason: 'same model, another thinking level');
    await ask('three', model: other);
    expect(resumed(starts().last), isFalse, reason: 'another model starts its own conversation');
    expect(engine.remembers(home, high), isFalse);

    await ask('one', model: chatGpt, session: one);
    await ask('two', model: chatGpt, session: one);
    expect(resumed(starts().last), isTrue);
    await ask('three', model: 'openai/gpt-9-test', session: one);
    expect(resumed(starts().last), isFalse);
  });

  test('A reply that started before a privacy edit or erasure saves nothing to resume', () async {
    engine.privacyStamp = 'v1';
    // Positive control: with no change, the slow reply is saved.
    expect((await ask('first slow', model: chatGpt)).state, 'final');
    expect(engine.remembers(home, chatGpt), isTrue);
    await engine.forgetConversations();
    expect(engine.remembers(home, chatGpt), isFalse);

    var ending = await begin('second slow', model: chatGpt);
    engine.privacyStamp = 'v2';
    expect((await ending).state, 'final', reason: 'the reply itself still arrives');
    expect(engine.remembers(home, chatGpt), isFalse);

    ending = await begin('third slow', model: chatGpt);
    await engine.forgetConversations();
    expect((await ending).state, 'final');
    expect(engine.remembers(home, chatGpt), isFalse);

    ending = await begin('fourth slow', model: chatGpt, session: one);
    await engine.forgetConversation(one);
    expect((await ending).state, 'final');
    expect(engine.remembers(one, chatGpt), isFalse);
    expect(File('${dir.path}/engine/sessions.json').readAsStringSync(), isNot(contains('codex-thread-1')));

    await ask('fifth', model: chatGpt);
    expect(resumed(starts().last), isFalse);
  });

  test('A privacy edit during a Google reply closes its program afterwards', () async {
    engine.privacyStamp = 'v1';
    await ask('one');
    final ending = await begin('two');
    engine.privacyStamp = 'v2';
    expect((await ending).state, 'final');
    expect(engine.remembers(home, high), isFalse);
    await ask('three');
    expect(starts(), hasLength(2));
    expect(resumed(starts().last), isFalse);
  });

  test('Erasing removes the copies ChatGPT\'s program kept and each idle scratch folder', () async {
    await ask('one', model: chatGpt);
    await ask('one', session: one);
    final rollouts = Directory('${programs.codexHome}/sessions/2026/01/01')..createSync(recursive: true);
    final mine = File('${rollouts.path}/rollout-2026-01-01-codex-thread-1.jsonl')..writeAsStringSync('{}');
    final unrelated = File('${rollouts.path}/rollout-2026-01-01-another-thread.jsonl')..writeAsStringSync('{}');
    final signIn = File('${programs.codexHome}/auth.json')..writeAsStringSync('{"synthetic":true}');
    expect(scratch(home).existsSync(), isTrue);
    expect(scratch(one).existsSync(), isTrue);

    await engine.forgetConversations();
    expect(mine.existsSync(), isFalse);
    expect(unrelated.existsSync(), isTrue, reason: 'only this chat\'s copy is removed');
    expect(signIn.readAsStringSync(), '{"synthetic":true}', reason: 'the sign-in file is left alone');
    expect(scratch(home).existsSync(), isFalse);
    expect(scratch(one).existsSync(), isFalse);
  });

  test('Two projects running at once keep separate chats, and one ending leaves the other', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    final both = await Future.wait([ask('one', session: one), ask('one', session: two)]);
    expect(both.map((e) => e.state), everyElement('final'));
    expect(starts().map((s) => s['pid']).toSet(), hasLength(2), reason: 'each project has its own program');
    expect(scratch(one).path, isNot(scratch(two).path));

    final running = await begin('please wait', session: two);
    await engine.forgetConversation(one);
    expect(engine.remembers(one, high), isFalse);
    expect(engine.remembers(two, high), isTrue);
    await engine.chatAbort(two);
    await ask('two', session: one);
    expect(resumed(starts().last), isFalse);
    await ask('two', session: two);
    expect(resumed(starts().last), isTrue, reason: 'project two was not touched');
    running.ignore();

    // An account change ends both at once.
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'b');
    expect(engine.remembers(one, high), isFalse);
    expect(engine.remembers(two, high), isFalse);
  });

  test('A model is checked against the list read under the account signed in now', () async {
    const status = AccountStatus(openAi: Connection.signedOut, google: Connection.signedIn);
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    expect(engine.lists(high), isNull, reason: 'no list read yet');
    await engine.models(status);
    expect(engine.lists(high), isTrue);
    expect((await ask('one')).state, 'final');
    expect(engine.records.proof(high), ModelProof.answered);

    // Account B offers fewer models. A's list and what A's models proved are dropped.
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'b');
    expect(engine.lists(high), isNull);
    expect(engine.records.proof(high), ModelProof.untried);
    programs.googleList = ['gemini-neon-high'];
    final before = programs.listed;
    await engine.models(status);
    expect(programs.listed, before + 1, reason: 'the list is read again, not reused');
    expect(engine.lists(high), isFalse);
    expect(engine.lists(other), isTrue);

    final began = starts().length;
    await expectLater(
      engine.chatSend(sessionKey: home, agentId: 'creator-manager', message: 'x', model: high),
      throwsA(isA<EngineException>().having((e) => e.message, 'message', contains('current model list'))),
    );
    await expectLater(
      engine.chatSend(sessionKey: 'agent:$reviewerAgentId:r1', agentId: reviewerAgentId, message: 'x', model: high),
      throwsA(isA<EngineException>()),
      reason: 'a reviewer request is checked the same way',
    );
    expect(starts(), hasLength(began), reason: 'no other model was started in its place');
    expect((await ask('two', model: other)).state, 'final');
  });

  test('A used-up plan gives an error and starts no other model', () async {
    await ask('one');
    final last = await ask('quota');
    expect(last.errorMessage, contains('plan limit'));
    expect(engine.records.proof(high), ModelProof.limited);
    expect(starts(), hasLength(1));
  });

  test('The reply reports the thinking level really used', () async {
    Directory(programs.codexHome).createSync(recursive: true);
    File('${programs.codexHome}/models_cache.json').writeAsStringSync(
      jsonEncode({
        'models': [
          {
            'slug': 'gpt-9-test',
            'display_name': 'Test model',
            'supported_reasoning_levels': [
              {'effort': 'low'},
              {'effort': 'high'},
            ],
          },
        ],
      }),
    );
    await engine.models(const AccountStatus(openAi: Connection.signedIn, google: Connection.signedIn));

    Future<ChatSendAck> send(
      String model,
      String? effort, {
      String role = 'creator-manager',
      String session = home,
    }) async {
      final done = engine.chatEvents.firstWhere((e) => e.sessionKey == session && e.state != 'delta');
      final ack = await engine.chatSend(
        sessionKey: session,
        agentId: role,
        message: 'hi',
        model: model,
        effort: effort,
      );
      await done.timeout(const Duration(seconds: 20));
      return ack;
    }

    String args() => (starts().last['args'] as List).join(' ');

    var ack = await send('openai/gpt-9-test', 'high');
    expect((ack.model, ack.effort), ('openai/gpt-9-test', 'high'));
    expect(args(), contains('model_reasoning_effort="high"'));

    ack = await send('openai/gpt-9-test', 'medium');
    expect(ack.effort, 'auto', reason: 'the model does not offer medium');
    expect(args(), isNot(contains('model_reasoning_effort')));

    // A scheduled run and a reviewer request go through the same check.
    ack = await send('openai/gpt-9-test', 'medium', role: reviewerAgentId, session: 'agent:$reviewerAgentId:r1');
    expect(ack.effort, 'auto');
    ack = await send('openai/gpt-9-test', 'low', session: 'agent:creator-manager:schedule-1');
    expect(ack.effort, 'low');
    expect(args(), contains('model_reasoning_effort="low"'));

    ack = await send(low, 'high');
    expect(ack.effort, 'low', reason: 'Google\'s level is the one in the model name');
    expect(args(), contains('--model gemini-helium-low'));

    await expectLater(
      engine.chatSend(
        sessionKey: home,
        agentId: 'creator-manager',
        message: 'hi',
        model: 'openai/gpt-missing',
        effort: 'low',
      ),
      throwsA(isA<EngineException>()),
    );
  });

  test('Right after sign-in the picker lists ChatGPT models, unconfirmed until the account has its own list', () async {
    void write(String home, List<String> slugs) {
      Directory(home).createSync(recursive: true);
      File('$home/models_cache.json').writeAsStringSync(
        jsonEncode({
          'models': [
            for (final slug in slugs)
              {
                'slug': slug,
                'display_name': slug.toUpperCase(),
                'supported_reasoning_levels': [
                  {'effort': 'low'},
                  {'effort': 'xhigh'},
                ],
                'default_reasoning_level': 'low',
              },
          ],
        }),
      );
    }

    const status = AccountStatus(openAi: Connection.signedIn, google: Connection.signedIn);
    ModelChoice pick(List<ModelChoice> list, String ref) => list.firstWhere((m) => m.ref == ref);
    write(programs.sharedCodexHome, ['gpt-9-shared', 'gpt-9-both']);
    File('${programs.sharedCodexHome}/auth.json').writeAsStringSync('{"synthetic":"shared"}');

    // Signed in a moment ago: the app's own profile has no list yet.
    await engine.accountSeen(Account.codex, Connection.signedIn, identity: 'a');
    var list = buildModelCatalog(await engine.models(status));
    expect(
      [for (final m in list.where((m) => m.provider == 'openai')) m.ref],
      ['openai/default', 'openai/gpt-9-shared', 'openai/gpt-9-both'],
    );
    expect(pick(list, 'openai/default').levels, ['low', 'medium', 'high']);
    expect(pick(list, 'openai/default').confirmed, isTrue);
    expect(pick(list, 'openai/gpt-9-shared').confirmed, isFalse);
    expect(pick(list, 'openai/gpt-9-shared').levels, ['low', 'xhigh']);
    // One entry per Google model, its levels folded in.
    expect(list.where((m) => m.provider == 'google').map((m) => m.ref), [high, other]);
    expect(pick(list, high).levels, ['low', 'high']);

    // The shared list proves nothing: it neither confirms nor refuses a model.
    expect(engine.lists('openai/gpt-9-shared'), isNull);
    expect(engine.lists('openai/gpt-not-anywhere'), isNull);
    expect(engine.records.proof('openai/gpt-9-shared'), ModelProof.untried);
    expect(engine.remembers(home, 'openai/gpt-9-shared'), isFalse);

    // It can be chosen and used before any reply was sent.
    var due = 0;
    engine.modelListDue = () => due++;
    expect((await ask('hello', model: 'openai/gpt-9-shared')).state, 'final');
    expect((starts().last['args'] as List).join(' '), contains('-m gpt-9-shared'));
    expect(due, 1, reason: 'the list is read again after the first ChatGPT reply');

    // The app's own list now exists and replaces the shared one entirely.
    write(programs.codexHome, ['gpt-9-both', 'gpt-9-own']);
    list = buildModelCatalog(await engine.models(status));
    expect(
      [for (final m in list.where((m) => m.provider == 'openai')) m.ref],
      ['openai/default', 'openai/gpt-9-both', 'openai/gpt-9-own'],
    );
    expect(list.every((m) => m.confirmed), isTrue);
    expect(engine.lists('openai/gpt-9-own'), isTrue);
    expect(engine.lists('openai/gpt-9-shared'), isFalse);
    await expectLater(
      engine.chatSend(sessionKey: home, agentId: 'creator-manager', message: 'x', model: 'openai/gpt-9-shared'),
      throwsA(isA<EngineException>()),
    );
    due = 0;
    await ask('again', model: 'openai/gpt-9-own');
    expect(due, 0);

    // Another account: the earlier account's own list is not carried over.
    await engine.accountSeen(Account.codex, Connection.signedIn, identity: 'b');
    expect(File('${programs.codexHome}/models_cache.json').existsSync(), isFalse);
    list = buildModelCatalog(await engine.models(status));
    expect(pick(list, 'openai/gpt-9-shared').confirmed, isFalse);
    expect(list.any((m) => m.ref == 'openai/gpt-9-own'), isFalse);
    expect(engine.lists('openai/gpt-9-own'), isNull);
    expect(File('${programs.sharedCodexHome}/auth.json').readAsStringSync(), '{"synthetic":"shared"}');

    // Google's list is read again for the account signed in now.
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'g2');
    programs.googleList = ['gemini-neon-high'];
    list = buildModelCatalog(await engine.models(status));
    expect(list.where((m) => m.provider == 'google').map((m) => m.ref), [other]);
  });

  test('Saved chat links hold fingerprints only, and an edited one is not trusted', () async {
    await engine.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    await ask('one', session: one);
    await engine.stop();
    final file = File('${dir.path}/engine/sessions.json');
    final all = jsonDecode(file.readAsStringSync()) as Map;
    final entry = all[one] as Map;
    expect(
      entry.keys,
      containsAll(['google', 'google.account', 'google.privacy', 'google.owner', 'google.role', 'google.model']),
    );
    expect(file.readAsStringSync(), isNot(contains(Platform.environment['USER'] ?? '\u0000')));

    for (final change in <void Function(Map)>[
      (e) => e.remove('google.owner'),
      (e) => e['google.role'] = 'writer',
      (e) => e['google.model'] = 'google/gemini-neon',
      (e) => e['google'] = '../../etc/passwd',
      (e) => e['google.account'] = 7,
    ]) {
      final copy = jsonDecode(jsonEncode(all)) as Map;
      change(copy[one] as Map);
      file.writeAsStringSync(jsonEncode(copy));
      final next = open();
      await next.start();
      await next.accountSeen(Account.google, Connection.signedIn, identity: 'a');
      expect(next.remembers(one, high), isFalse);
      await ask('again', session: one, on: next);
      expect(resumed(starts().last), isFalse);
      await next.stop();
      next.dispose();
    }

    // Positive control: the untouched file resumes.
    file.writeAsStringSync(jsonEncode(all));
    final next = open();
    await next.start();
    await next.accountSeen(Account.google, Connection.signedIn, identity: 'a');
    expect(next.remembers(one, high), isTrue);
    await next.stop();
    next.dispose();
  });
}
