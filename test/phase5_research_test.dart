import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/platform/gateway_client.dart';
import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/platform/phone_link.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class _Gateway extends GatewayClient {
  _Gateway(SecretVault vault)
    : super(vault: vault, baseUrl: 'https://test.invalid');
  bool enabled = true;
  final calls = <Data>[];
  @override
  Future<Data> health() async => {'ok': true, 'publicResearch': enabled};
  @override
  Future<Data> tool(String name, Data args, {String? requestId}) async {
    calls.add({'tool': name, ...args});
    return {
      'ok': true,
      'jobs': [
        {'kind': 'brief'},
        {
          'kind': 'research',
          'id': 'a',
          'payload': {'query': 'stone'},
          'runAt': 1000,
        },
      ],
    };
  }
}

void main() {
  late Workspace ws;
  late Directory dir;
  late _Gateway gateway;
  late PhoneLink link;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('source-check-');
    ws = Workspace(sqlite3.openInMemory());
    ws.profile['private'] = 'private launch';
    final vault = SecretVault(dir.path);
    gateway = _Gateway(vault);
    link = PhoneLink(workspace: ws, vault: vault, gateway: gateway);
  });
  tearDown(() {
    ws.dispose();
    dir.deleteSync(recursive: true);
  });
  Future<Data> submit(String topic, {bool confirmed = true}) =>
      link.scheduleSourceCheck(
        topic: topic,
        when: DateTime.fromMillisecondsSinceEpoch(1000),
        requestId: 'test-request-123',
        confirmed: confirmed,
      );

  test(
    'Real local gateway and disk queue return source leads after restart',
    () async {
      late Process active;
      Future<String> start({required int every}) async {
        final server = await Process.start(
          'node',
          [
            '--input-type=module',
            '-e',
            r"""
        globalThis.fetch = async url => {
          const u = new URL(url);
          if (u.origin !== 'https://en.wikipedia.org' || u.searchParams.get('srsearch') !== 'stone') {
            throw new Error('Only the fixture topic is allowed');
          }
          return Response.json({query:{search:[{title:'Stone',pageid:123,snippet:'Synthetic reference'}]}});
        };
        await import('./gateway/src/server.mjs');
        """,
          ],
          environment: {
            'HOST': '127.0.0.1',
            'PORT': '0',
            'GATEWAY_DATA_DIR': dir.path,
            'GATEWAY_RESEARCH': '1',
            'GATEWAY_WORKER': '1',
            'WORKER_INTERVAL_MS': '$every',
            'GATEWAY_INSTALL_SECRET': 'isolated-test-only',
          },
        );
        active = server;
        addTearDown(() async {
          if (identical(active, server)) {
            server.kill();
            await server.exitCode;
          }
        });
        server.stderr.drain<void>();
        final line = await server.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 10));
        final address = line.split(' ').last;
        expect(address, startsWith('http://127.0.0.1:'));
        return address;
      }

      final vault = SecretVault(dir.path);
      PhoneLink client(String host) => PhoneLink(
        workspace: ws,
        vault: vault,
        gateway: GatewayClient(vault: vault, baseUrl: host),
      );
      // Wait long enough for the test to deliberately restart before a tick.
      final old = client(await start(every: 600000));
      final due = DateTime.now();
      final response = await old.scheduleSourceCheck(
        topic: 'stone',
        when: due,
        requestId: 'integration-check-1',
        confirmed: true,
      );
      expect(response['ok'], true, reason: response['error']);
      expect(response['jobStatus'], 'queued');
      active.kill();
      await active.exitCode;
      final host = await start(every: 100);
      final fresh = client(host);
      Data? result;
      for (int i = 0; i < 50; i++) {
        final current = await fresh.sourceChecks();
        expect(current['ok'], true);
        final row = (current['jobs'] as List).single as Data;
        if (row['status'] == 'completed') {
          result = row;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(result?['id'], response['id']);
      expect(result?['attempts'], 1);
      expect(result?['result']['results'][0]['excerpt'], 'Synthetic reference');
      final later = await fresh.scheduleSourceCheck(
        topic: 'stone',
        when: due.add(const Duration(hours: 1)),
        requestId: 'integration-check-2',
        confirmed: true,
      );
      expect((await fresh.cancelSourceCheck(later['id']))['ok'], true);
      expect(
        ((await fresh.sourceChecks())['jobs'] as List).first['status'],
        'cancelled',
      );
      final mobileWs = Workspace(sqlite3.openInMemory());
      addTearDown(mobileWs.dispose);
      final mobileVault = SecretVault(
        (Directory('${dir.path}/phone')..createSync()).path,
      );
      final mobile = PhoneLink(
        workspace: mobileWs,
        vault: mobileVault,
        gateway: GatewayClient(vault: mobileVault, baseUrl: host),
      );
      final code = await fresh.createCode();
      expect(await mobile.enterCode(code['code']), isNull);
      expect(mobile.isReader, isTrue);
      expect((await mobile.sourceChecks())['ok'], isFalse);
      expect((await fresh.allowPhoneResearch(true))['phoneResearch'], isTrue);
      expect((await mobile.sourceChecks())['jobs'], isEmpty);
      final phoneTime = DateTime.now();
      Future<Data> phoneCheck() => mobile.scheduleSourceCheck(
        topic: 'stone',
        when: phoneTime,
        requestId: 'integration-check-1',
        confirmed: true,
      );
      final phoneJob = await phoneCheck();
      expect(phoneJob['ok'], true);
      expect(phoneJob['id'], isNot(response['id']));
      expect((await phoneCheck())['id'], phoneJob['id']);
      Data? found;
      for (var i = 0; i < 50; i++) {
        found = ((await mobile.sourceChecks())['jobs'] as List).single as Data;
        if (found['status'] == 'completed') break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(found?['status'], 'completed');
      expect(found?['fromPhone'], true);
      expect(found?['attempts'], 1);
      expect((await fresh.sourceChecks())['jobs'], hasLength(3));
      expect((await fresh.allowPhoneResearch(false))['phoneResearch'], isFalse);
      expect((await fresh.sourceChecks())['jobs'], hasLength(2));
      expect((await mobile.sourceChecks())['ok'], false);
      expect((await phoneCheck())['ok'], false);
    },
  );

  test('Only a confirmed public topic reaches an enabled worker', () async {
    await submit('stone', confirmed: false);
    await submit('private launch today');
    await submit('token=private');
    await submit('https://private.invalid');
    ws.data['allPaused'] = true;
    await submit('stone');
    ws.data['allPaused'] = false;
    gateway.enabled = false;
    await submit('stone');
    expect(gateway.calls, isEmpty);
    gateway.enabled = true;
    expect((await submit('stone'))['ok'], true);
    expect(gateway.calls.single, {
      'tool': 'job_enqueue',
      'kind': 'research',
      'consent': 'public-wikipedia',
      'requestId': 'test-request-123',
      'payload': {'query': 'stone', 'runAt': 1000},
    });
    expect((await link.sourceChecks())['jobs'], hasLength(1));
    await link.cancelSourceCheck('a');
    expect(gateway.calls.last, {'tool': 'research_cancel', 'id': 'a'});
  });

  test('Restricted mode blocks AI and adapter bodies before transmission, including after restart', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <String>[];
    server.listen((req) async {
      calls.add(req.uri.path);
      await req.drain<void>();
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        jsonEncode({
          'ok': true,
          'companionOnly': true,
          if (req.uri.path == '/v1/install') 'token': 'test-install',
        }),
      );
      await req.response.close();
    });
    final vault = SecretVault(dir.path);
    final client = GatewayClient(vault: vault);
    final paired = PhoneLink(workspace: ws, vault: vault, gateway: client);
    expect(await paired.connect('http://127.0.0.1:${server.port}'), isNull);
    for (final gateway in [
      client,
      GatewayClient(vault: SecretVault(dir.path)),
    ]) {
      expect(gateway.companionOnly, isTrue);
      expect((await gateway.chat('private draft'))['sent'], isFalse);
      expect(
        (await gateway.tool('publish', {'draft': 'private'}))['sent'],
        isFalse,
      );
    }
    expect(calls, ['/health', '/v1/install']);
    expect((await paired.status())['ok'], isTrue);
    expect(calls.last, '/v1/tool');
  });

  test(
    'A paired reader cannot see, cancel or schedule owner lookups',
    () async {
      ws.data['phoneLink'] = <String, dynamic>{'reader': true};
      await submit('stone');
      await link.sourceChecks();
      await link.cancelSourceCheck('a');
      expect(gateway.calls, everyElement(equals({'tool': 'pair_status'})));
    },
  );
}
