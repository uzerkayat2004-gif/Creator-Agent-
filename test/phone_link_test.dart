import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/platform/gateway_client.dart';
import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/platform/phone_link.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('gateway addresses need https unless they are on a private network', () {
    expect(PhoneLink.addressProblem('https://gateway.example.com'), isNull);
    expect(PhoneLink.addressProblem('http://192.168.1.4:8787'), isNull);
    expect(PhoneLink.addressProblem('http://100.90.1.2:8787'), isNull);
    expect(PhoneLink.addressProblem('http://gateway.example.com'), contains('https'));
    expect(PhoneLink.addressProblem('http://10.evil.example.com'), contains('https'));
    expect(PhoneLink.addressProblem('gateway'), isNotNull);
    expect(PhoneLink.addressProblem('https://me:pw@example.com'), isNotNull);
  });

  test('connects, syncs titles only, and collects each brief once', () async {
    final calls = <Map<String, dynamic>>[];
    var refuse = false;
    var linked = true;
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      Object out = {'ok': true};
      if (req.uri.path == '/v1/install') out = {'ok': true, 'token': 'a.b.c'};
      if (req.uri.path == '/v1/tool') {
        final body = jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
        calls.add(body);
        if (refuse) out = {'ok': false, 'error': 'down'};
        if (body['tool'] == 'pair_status') out = {'ok': true, 'linkedToOther': linked};
        if (body['tool'] == 'job_list') {
          out = {
            'ok': true,
            'jobs': [
              {
                'id': 'j1',
                'kind': 'brief',
                'status': 'completed',
                'result': {'title': 'Daily brief', 'day': '2030-05-02', 'body': '1 open task'},
              },
            ],
          };
        }
      }
      req.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(out));
      await req.response.close();
    });

    final dir = Directory.systemTemp.createTempSync('link');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ws = Workspace(sqlite3.openInMemory());
    addTearDown(ws.dispose);
    ws.profile['private'] = 'divorce';
    ws.task('Record the opening');
    ws.task('Call about the divorce');
    ws.step(ws.create('Roads of Rome', 'A secret brief body', 0), 'Interview the source');
    final vault = SecretVault(dir.path);
    final link = PhoneLink(
      workspace: ws,
      vault: vault,
      gateway: GatewayClient(vault: vault),
    );

    expect(await link.sync(), isNull);
    expect(calls, isEmpty);
    expect(await link.connect('http://127.0.0.1:${server.port}/'), isNull);
    expect(await link.setBrief(true), isNull);
    final sent = jsonEncode(calls.single);
    expect(sent, contains('Record the opening'));
    expect(sent, contains('Roads of Rome'));
    expect(sent, isNot(contains('divorce')));
    expect(sent, isNot(contains('secret brief body')));
    expect(sent, isNot(contains('Interview the source')));

    final upload = link.sync(force: true);
    expect(await link.setBrief(false), isNull);
    await upload;
    expect(jsonEncode(calls.last), contains('"enabled":false'));

    expect(await link.enterCode('abcd'), isNull);
    expect(await link.sync(force: true), isNull);
    final briefs = ws.messages('home').where((m) => m['source'] == 'Scheduled brief');
    expect(briefs, hasLength(1));
    expect(briefs.single['body'], contains('1 open task'));

    linked = false;
    expect(await link.sync(force: true), contains('new code'));
    expect(link.isReader, isFalse);

    refuse = true;
    expect(await link.disconnect(), contains('did not confirm'));
    expect(link.gateway.configured, isTrue);
    expect(await link.disconnect(force: true), isNull);
    expect(link.gateway.configured, isFalse);
  });
}
