import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/monid_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'routing_trials_test.dart' show Box, boot;

Future<void> _waitFor(bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!ready() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void _finish(Box box, String session, String text) {
  box.link.push({
    'type': 'event',
    'event': 'chat',
    'payload': {
      'runId': 'trial',
      'sessionKey': session,
      'seq': 1,
      'state': 'final',
      'message': {
        'role': 'assistant',
        'content': [
          {'type': 'text', 'text': text},
        ],
      },
    },
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'project manager researches Monid on a new item and reports once',
    () async {
      var seenBody = <String, dynamic>{};
      Future<(int, String)> transport(
        String method,
        Uri url,
        Map<String, String> headers,
        Object? body, {
        required bool followRedirects,
      }) async {
        if (url.path == '/v1/inspect') {
          final endpoint = (body as Map)['endpoint'] as String;
          return (
            HttpStatus.ok,
            jsonEncode({
              'provider': 'sft',
              'endpoint': endpoint,
              'price': {
                'type': 'PER_CALL',
                'amount': {'value': 0, 'currency': 'USD'},
              },
              'tags': ['free'],
              'offer': {'label': 'Free tier'},
            }),
          );
        }
        if (url.path == '/v1/run') {
          final request = Map<String, dynamic>.from(body as Map);
          seenBody = Map<String, dynamic>.from(
            (request['input'] as Map)['body'] as Map,
          );
          return (
            HttpStatus.ok,
            jsonEncode({
              'status': 'COMPLETED',
              'providerResponse': {'httpStatus': 200},
              'output': [
                {
                  'title': 'Synthetic public bridge study',
                  'url': 'https://example.org/roman-bridge-study',
                },
              ],
            }),
          );
        }
        throw StateError('Unexpected fake Monid path: ${url.path}');
      }

      final box = await boot(monidTransport: transport);
      box.ctrl.vault.write(MonidClient.keyName, 'monid_test_SYNTHETIC123');
      final project = box.ws.create(
        'History Shorts',
        'Historical short videos',
        0,
      );
      final projectId = project['id'] as String;
      final managerThread = '$projectId/0';
      final researcherThread = '$projectId/1';
      final managerSession = box.ws.sessionKeyFor(managerThread);
      final researcherSession = box.ws.sessionKeyFor(researcherThread);
      const prompt =
          'Use Monid to find recent YouTube Shorts about Roman bridges';

      final sent = await box.ctrl.sendMessage(
        rawText: prompt,
        threadKey: managerThread,
        project: project,
        roleIdx: 0,
        forceAi: true,
      );
      expect(sent.outcome.name, 'sentToAi');

      final managerJob = box.ctrl.runProviderTool(
        managerSession,
        'ca_delegate_to_role',
        {
          'projectId': projectId,
          'role': 'Researcher',
          'instruction': prompt,
          'purpose': prompt,
          'requestId': 'monid-itemless-e2e',
          'waitForReply': true,
        },
      );
      await _waitFor(() => box.ctrl.isBusy(researcherThread));
      expect(box.ctrl.isBusy(researcherThread), isTrue);

      final search = await box.ctrl.runProviderTool(
        researcherSession,
        'ca_social_search',
        {'network': 'youtube', 'query': 'Roman bridges'},
      );
      expect(search['ok'], isTrue, reason: '$search');
      expect(seenBody, {'query': 'Roman bridges'});
      final item = box.ws.itemsForWorkspace(projectId).single;
      final proposal = await box.ctrl.runProviderTool(
        researcherSession,
        'ca_propose_sources',
        {
          'sources': [
            {
              'title': 'Synthetic Roman bridge study',
              'url': 'https://example.org/roman-bridge-study',
              'summary': 'Synthetic public evidence.',
              'supportedClaim': 'Roman bridge construction used stone arches.',
              'provider': 'web',
              'confidence': 'medium',
              'limits': 'Synthetic test evidence; independently unverified.',
            },
          ],
        },
      );
      expect(proposal['ok'], isTrue, reason: '$proposal');
      _finish(box, researcherSession, 'Compared a synthetic public source.');
      final completed = await managerJob.timeout(const Duration(seconds: 4));
      expect(completed['status'], 'complete');
      _finish(box, managerSession, 'The research assignment is complete.');
      await _waitFor(() => box.ctrl.activeRuns.isEmpty);

      final assignedItem = box.ws.contentItem(item.id)!;
      expect(assignedItem.title, 'Roman bridges Shorts research');
      expect(assignedItem.privacy, 'private');
      expect(assignedItem.sourceRefs, hasLength(1));
      expect(assignedItem.sourceRefs.single['status'], 'unverified');
      expect(assignedItem.sourceRefs.single['itemId'], item.id);
      expect(
        assignedItem.sourceRefs.single['revisionId'],
        item.currentRevisionId,
      );
      expect(box.ws.delegations, hasLength(1));
      expect(box.ws.delegations.single['itemId'], item.id);
      expect(box.ws.delegations.single['status'], 'complete');
      expect(
        box.ws
            .messages(managerThread)
            .where((message) => message['source'] == 'Researcher report'),
        hasLength(1),
      );
    },
  );
}
