import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/publishing.dart';
import 'package:creator_agent/platform/gateway_client.dart';
import 'package:creator_agent/platform/phone_link.dart';
import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

final _hasNode = () {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}();

/// A PC and a phone talking through the real gateway program.
void main() {
  late Directory dir;
  late Process node;
  late Workspace pcWs, phoneWs;
  late PhoneLink pc, phone;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('sync-');
    final probe = await ServerSocket.bind('127.0.0.1', 0);
    final port = probe.port;
    await probe.close();
    node = await Process.start('node', ['gateway/src/server.mjs'], environment: {'PORT': '$port', 'GATEWAY_DATA_DIR': '${dir.path}/gw'});
    final url = 'http://127.0.0.1:$port';
    PhoneLink link(Workspace ws, String name) {
      final vault = SecretVault('${dir.path}/$name');
      return PhoneLink(workspace: ws, vault: vault, gateway: GatewayClient(vault: vault));
    }

    pc = link(pcWs = Workspace(sqlite3.openInMemory()), 'pc');
    phone = link(phoneWs = Workspace(sqlite3.openInMemory()), 'phone');
    var problem = await pc.connect(url);
    for (var i = 0; i < 40 && problem != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      problem = await pc.connect(url);
    }
    expect(problem, isNull);
    expect(await phone.connect(url), isNull);
    final code = (await pc.createCode())['code'].toString();
    expect(await phone.enterCode(code), isNull);
  });
  tearDown(() async {
    node.kill();
    await node.exitCode;
    pcWs.dispose();
    phoneWs.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<void> both() async {
    for (var i = 0; i < 2; i++) {
      expect(await pc.sync(force: true), isNull);
      expect(await phone.sync(force: true), isNull);
    }
    expect(await pc.sync(force: true), isNull);
  }

  test('Nothing is shared until the PC turns it on, and private topics never are', () async {
    pcWs.profile['private'] = 'divorce';
    pcWs.task('Film the opening');
    pcWs.task('Call about the divorce');
    await both();
    expect(phoneWs.tasks, isEmpty);
    expect(await pc.setSharing(true), isNull);
    await both();
    expect(phoneWs.tasks.map((t) => t['text']), ['Film the opening']);
    expect(File('${dir.path}/gw/gateway-store.json').readAsStringSync(), isNot(contains('divorce')));
    expect(await pc.setSharing(false), isNull);
    await both();
    expect(phoneWs.tasks, isEmpty);
    expect(phone.sharing, isFalse);
    expect(pcWs.tasks, hasLength(2));
  }, skip: !_hasNode);

  test('A phone keeps its tasks to itself until the PC shares, and sharing again loses nothing', () async {
    phoneWs.task('Phone only idea');
    pcWs.task('Film the opening');
    await both();
    expect(File('${dir.path}/gw/gateway-store.json').readAsStringSync(), isNot(contains('Phone only idea')));
    await pc.setSharing(true);
    await both();
    await pc.setSharing(false);
    await both();
    await pc.setSharing(true);
    await both();
    expect(pcWs.tasks.map((t) => t['text']), contains('Film the opening'));
    expect(phoneWs.tasks.map((t) => t['text']), contains('Film the opening'));
  }, skip: !_hasNode);

  test('Offline edits on both sides are kept, and a deletion is final', () async {
    final task = pcWs.task('Film the opening')!;
    final other = pcWs.task('Buy lights')!;
    final gone = pcWs.task('Old idea')!;
    final project = pcWs.create('Rome roads', 'Explain roads', 0);
    await pc.setSharing(true);
    await both();
    expect(phoneWs.find(project['id'].toString())!['name'], 'Rome roads');
    Data onPhone(Data t) => phoneWs.tasks.firstWhere((x) => x['id'] == t['id']);
    onPhone(task)['done'] = true;
    onPhone(other)['text'] = 'Buy two lights';
    onPhone(gone)['text'] = 'Old idea, edited';
    phoneWs.task('Added on the phone');
    task['text'] = 'Film the opening indoors';
    other['text'] = 'Rent lights';
    pcWs.tasks.remove(gone);
    await both();
    String view(Workspace ws) => jsonEncode(([for (final t in ws.tasks) '${t["text"]}|${t["done"]}']..sort()));
    expect(view(phoneWs), view(pcWs));
    expect(
      view(pcWs),
      jsonEncode(['Added on the phone|false', 'Buy two lights (your other version)|false', 'Film the opening indoors|true', 'Rent lights|false']),
    );
  }, skip: !_hasNode);

  test('REL-01 a phone approval counts only for the version it showed', () async {
    final workspaceId = pcWs.create('Phone release fixture', 'Drafts', 1)['id'] as String;
    Data ask(String text) {
      final item = pcWs.createContentItem(workspaceId: workspaceId, title: text);
      final variant = pcWs.ensureVariant(item.id, 'X');
      final revision = pcWs.commitRevision(itemId: item.id, variantId: variant.id,
          content: {'text': text});
      final intent = ReleaseCoordinator(pcWs).proposeReleaseIntent(
        ownerId: 'fixture', workspaceId: workspaceId, itemId: item.id,
        variantId: variant.id, revisionId: revision.id, revisionVersion: revision.version,
        destination: 'X', operation: 'publish',
      );
      return pcWs.approvals.firstWhere((a) => a['id'] == intent.id);
    }
    final kept = ask('First'), changed = ask('Second');
    await pc.setSharing(true);
    await both();
    for (final a in phoneWs.approvals) {
      expect(phoneWs.resolveApproval(a['id'].toString(), approve: true), isTrue);
    }
    changed['status'] = 'superseded';
    await both();
    expect(kept['status'], 'approved');
    expect(changed['status'], 'superseded');
    expect(phoneWs.approvals.firstWhere((a) => a['id'] == changed['id'])['status'], 'superseded');
    expect(pcWs.messages('home').last['body'], contains('Nothing was approved'));
  }, skip: !_hasNode);

  test('JOB-03 a phone request waits for the PC and is answered once', () async {
    await pc.setSharing(true);
    await both();
    phoneWs.add('home', 'What is next?', me: true, state: 'waiting')
      ..['ask'] = true
      ..['askThread'] = 'home';
    expect(await phone.sync(force: true), isNull);
    expect(phoneWs.messages('home').last['state'], 'waiting');
    expect(await pc.sync(force: true), isNull);
    final ready = pc.shared.readyAsks(DateTime.now());
    expect(ready.single.value['text'], 'What is next?');
    final work = ready.single.value as Data..['status'] = 'started'..['from'] = 0;
    pcWs.add('home', 'What is next?', me: true);
    pcWs.add('home', 'Film the opening.', state: 'complete')['record'] = 'run-1';
    await both();
    expect(pc.shared.readyAsks(DateTime.now()), isEmpty);
    expect(phoneWs.messages('home').last['state'], 'sent');
    pc.shared.collectReply(work, runId: 'run-1', state: 'completed');
    await both();
    await both();
    expect(phoneWs.messages('home').where((m) => m['body'] == 'Film the opening.'), hasLength(1));
    expect(pc.shared.asks, isEmpty);
  }, skip: !_hasNode);

  test('SEC-04 erased work does not come back from a phone that was offline', () async {
    pcWs.task('Film the opening');
    await pc.setSharing(true);
    await both();
    phoneWs.tasks.first['text'] = 'Edited while offline';
    pcWs.tasks.clear();
    pcWs.data.remove('phoneLink');
    await pc.eraseShared();
    await both();
    expect(phoneWs.tasks, isEmpty);
    expect(pcWs.tasks, isEmpty);
  }, skip: !_hasNode);
}
