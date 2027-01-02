import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'private_work_support.dart';

/// Stop, Continue and Retry pressed in the real app window. Tools are quick
/// stand-ins; the job, its storage and the buttons are the app's own.
void main() {
  for (final inProject in [false, true]) {
    final place = inProject ? 'a project' : 'Main Chat';
    testWidgets('Stop, Continue and Retry work from $place', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1500, 1000);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final p = (await t.runAsync(() async => WorkProfile((Directory('build')..createSync()).createTempSync('controls-').absolute)))!;
      final project = inProject ? p.ws.create('History', 'Private Shorts', 0) : null;

      Future<void> show() async {
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      }

      Future<void> press(String name) async {
        await show();
        final button = find.widgetWithText(TextButton, name);
        expect(button, findsOneWidget, reason: '$name should be offered while the job is ${p.job['status']}');
        await t.ensureVisible(button);
        await show();
        await t.runAsync(() async {
          await t.tap(button);
          await p.settle();
        });
        await show();
      }

      try {
        await t.pumpWidget(CreatorApp(p.ws, controller: p.app));
        await show();
        await t.runAsync(() async {
          await p.say(bridgeRequest, project: project);
          await p.settle();
        });
        if (inProject) {
          await show();
          await t.tap(find.text('History').first);
          await show();
        }
        expect(p.job['gate'], 'sources');

        await t.runAsync(() => p.say('pause it', project: project));
        expect(p.job['status'], 'paused');
        await press('Continue');
        expect(p.job['gate'], 'sources', reason: 'It carried on to the same question.');

        p.toolkit.failing = {'render_hyperframes'};
        await t.runAsync(() async {
          await p.say('I checked the sources', project: project);
          await p.settle();
        });
        expect(p.job['status'], 'failed');
        p.toolkit.failing = {};
        await press('Retry');
        expect(p.job['status'], 'awaiting_review', reason: '${p.job['reason']}');
        expect(p.toolkit.count('tts_generate'), 1, reason: 'Finished steps are kept.');
        final ready = p.job['id'];

        await t.runAsync(() async {
          await p.say('Make a 30-second Short about Roman aqueducts', project: project);
          await p.settle();
        });
        expect(p.job['id'], isNot(ready));
        await press('Stop');
        expect(p.job['status'], 'cancelled');
        await show();
        expect(find.widgetWithText(TextButton, 'Stop'), findsNothing);
        if (!inProject) {
          expect(find.widgetWithText(TextButton, 'Details'), findsNothing);
          expect(find.byTooltip('Other private work'), findsNothing);
        }
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.runAsync(() async => p.close());
        // One-shot timers of the closed window may still be waiting.
        await t.pump(const Duration(seconds: 21));
        try {
          p.root.deleteSync(recursive: true);
        } on FileSystemException {
          // Windows can hold a just-closed file for a moment.
        }
      }
    });
  }

  test('Approvals are named in plain words', () {
    expect(approvalTitle({'action': 'review_cut', 'destination': 'Private review'}), 'Watch your private video');
    expect(approvalTitle({'action': 'publish', 'destination': 'X'}), 'Publish · X');
    expect(approvalTitle({'action': 'paid_run'}), 'Paid run');
  });
}
