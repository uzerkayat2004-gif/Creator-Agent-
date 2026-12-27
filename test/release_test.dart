import 'dart:io';

import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/platform/gateway_client.dart';
import 'package:creator_agent/data/publishing.dart';
import 'package:creator_agent/data/secret_vault.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// A gateway that takes the post, then loses the answer.
class _LostAnswer extends GatewayClient {
  _LostAnswer(SecretVault vault) : super(vault: vault, baseUrl: 'https://gateway.invalid');
  int sent = 0;
  final ids = <String?>[];
  Map<String, dynamic> answer = {'ok': false, 'error': 'timed out'};

  @override
  Future<Map<String, dynamic>> tool(String name, Map<String, dynamic> args, {String? requestId}) async {
    if (name == 'publish') {
      sent++;
      ids.add(requestId);
    }
    return answer;
  }
}

void main() {
  late Workspace ws;
  late Directory dir;
  late _LostAnswer gateway;
  late PublishingService publishing;
  late File video;

  setUp(() {
    ws = Workspace(sqlite3.openInMemory());
    dir = Directory.systemTemp.createTempSync('release-');
    final vault = SecretVault('${dir.path}/vault');
    gateway = _LostAnswer(vault);
    publishing = PublishingService(workspace: ws, vault: vault, gateway: gateway);
    video = File('${dir.path}/cut.mp4')..writeAsStringSync('version one');
  });
  tearDown(() {
    ws.dispose();
    dir.deleteSync(recursive: true);
  });

  Data approve(String body) {
    final approval = ws.createApproval(
      action: 'publish',
      destination: 'My channel',
      contentVersion: 'v1',
      preview: body,
      releaseDigest: PublishingService.releaseDigest(
        provider: 'x', destination: 'My channel', body: body, visibility: 'public', mediaPath: video.path,
      ),
    );
    ws.resolveApproval(approval['id'].toString(), approve: true);
    return approval;
  }

  Data queue(Data approval, String body) => publishing.enqueue(
    approvalId: approval['id'].toString(),
    provider: 'x',
    destination: 'My channel',
    contentVersion: 'v1',
    body: body,
    visibility: 'public',
    mediaPath: video.path,
  );

  test('An approval covers only the exact post that was reviewed', () async {
    final approval = approve('Three steps now.');
    expect(() => queue(approval, 'Three steps now!'), throwsStateError);
    final job = queue(approval, 'Three steps now.');
    publishing.vault.write('x-access-token', 'fake');
    video.writeAsStringSync('version two');
    expect((await publishing.dispatch('${job['id']}'))['ok'], isFalse);
    expect(job['status'], 'blocked');
    expect(gateway.sent, 0);
  });

  test('An approval without the exact content cannot reach a real account', () {
    final old = ws.createApproval(action: 'publish', destination: 'My channel', contentVersion: 'v1', preview: 'Hi');
    ws.resolveApproval('${old['id']}', approve: true);
    expect(() => queue(old, 'Hi'), throwsStateError);
  });

  test('An approval that expired after queueing blocks the send', () async {
    final approval = approve('Hi');
    final job = queue(approval, 'Hi');
    approval['expiresAt'] = '2020-01-01T00:00:00';
    await publishing.dispatch('${job['id']}');
    expect(job['status'], 'blocked');
    expect(gateway.sent, 0);
  });

  test('A lost answer is never sent a second time', () async {
    final approval = approve('Hi');
    final job = queue(approval, 'Hi');
    expect((await publishing.dispatch('${job['id']}'))['ok'], isFalse);
    expect(job['status'], 'failed', reason: 'no account was connected, so nothing left the device');

    publishing.vault.write('x-access-token', 'fake');
    final again = queue(approval, 'Hi');
    expect((await publishing.dispatch('${again['id']}'))['unknown'], isTrue);
    await publishing.dispatch('${again['id']}');
    expect(queue(approval, 'Hi')['id'], again['id']);
    expect(gateway.sent, 1);
    expect(gateway.ids.single, 'publish-${again['id']}', reason: 'the gateway can tell a repeat of this post from a new one');
  });

  test('A post cut off by closing the app is checked, not resent', () async {
    publishing.vault.write('x-access-token', 'fake');
    final job = queue(approve('Hi'), 'Hi')..['status'] = 'sending';
    expect((await publishing.dispatch('${job['id']}'))['unknown'], isTrue);
    expect(gateway.sent, 0);
  });

  test('An unconfirmed receipt is not reported as published', () async {
    publishing.vault.write('x-access-token', 'fake');
    gateway.answer = {'ok': true, 'receipt': {'id': '42'}};
    final job = queue(approve('Hi'), 'Hi');
    await publishing.dispatch('${job['id']}');
    expect(job['status'], 'unknown');
  });

  test('Travelling west does not repeat a scheduled day', () {
    final ctrl = AgentController(workspace: ws, dataDir: dir.path, autoStart: false);
    addTearDown(ctrl.dispose);
    final job = <String, dynamic>{
      'enabled': true, 'cadence': 'Every day', 'minute': 540, 'firstDay': '2026-01-01', 'lastDay': '2026-01-05',
    };
    expect(ctrl.dueTurn(job, DateTime(2026, 1, 4, 23)), isFalse);
    expect(ctrl.dueTurn(job, DateTime(2026, 1, 5, 23)), isFalse);
    expect(ctrl.dueTurn(job, DateTime(2026, 1, 6, 9)), isTrue);
  });
}
