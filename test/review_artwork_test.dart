import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/production/deliverables.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/tools/visual_tool.dart';
import 'package:creator_agent/ui/production/review.dart';
import 'package:creator_agent/ui/production/review_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'private_work_support.dart';
import 'production_review_test.dart' show size, press, retainPackage;
import 'visual_bridge_test.dart' show covers;

Future<Data> render(WorkProfile p, {required bool home}) async {
  final project = home ? null : p.ws.create('Bridges', 'History', 0);
  final item = project == null ? null : p.ws.startBrief(project, 'Bridges').id;
  final result =
      await VisualTool(p.ws, p.toolkit, project?['id'], item, () => true).run({
        'action': 'render',
        'channel': home ? 'YouTube' : 'Instagram',
        'kind': home ? 'cover' : 'carousel',
        'pages': covers,
      });
  expect(result['ok'], true, reason: '$result');
  return p.ws.rows('posts').single;
}

WorkProfile profile() {
  final p = WorkProfile(
    (Directory(
      'build',
    )..createSync()).createTempSync('review visual ').absolute,
    media: true,
  );
  addTearDown(() {
    p.close();
    p.root.deleteSync(recursive: true);
  });
  return p;
}

void main() {
  for (final home in [true, false]) {
    final what = home ? 'Main Chat covers' : 'project carousel';
    test(
      '$what: review saved artwork, compare, approve and reopen one real private package',
      () async {
        final p = profile();
        final post = await render(p, home: home);
        final scope = artworkScope(p.ws, post)!;
        var store = productionReviewStore(p.app, scope);
        final original = (await store.load()).single;
        final first = original.current;
        expect(first.missingMedia, isFalse);
        final images = home ? first.covers : first.slides;
        expect(images, hasLength(2));
        expect(images.last.alt, covers.last['altText']);
        expect(original.actions, isNot(contains(ReviewAction.export)));
        await expectLater(
          store.apply(
            ReviewCommand(scope, ReviewAction.export, variant: original),
          ),
          throwsStateError,
        );
        await store.apply(
          ReviewCommand(
            scope,
            ReviewAction.feedback,
            variant: original,
            text: 'Private first version note',
          ),
        );
        expect((await store.load()).single.feedback, [
          'Private first version note',
        ]);
        if (home) {
          expect(original.actions, isNot(contains(ReviewAction.approve)));
          await store.apply(
            ReviewCommand(
              scope,
              ReviewAction.cover,
              variant: original,
              cover: 1,
            ),
          );
        } else {
          final clarify = await store.apply(
            ReviewCommand(
              scope,
              ReviewAction.revise,
              variant: original,
              slide: 1,
              text: 'Change that',
            ),
          );
          expect(clarify.question, isNotEmpty);
          expect((await store.load()).single.current.number, 1);
          await store.apply(
            ReviewCommand(scope, ReviewAction.approve, variant: original),
          );
          await store.apply(
            ReviewCommand(
              scope,
              ReviewAction.revise,
              variant: original,
              slide: 1,
              text: 'Change the title to A steady hand',
            ),
          );
        }
        p.restart();
        store = productionReviewStore(p.app, scope);
        final revised = (await store.load()).single;
        expect(revised.current.number, 2);
        expect(revised.before!.id, first.id);
        expect(revised.feedback, isEmpty);
        expect(revised.beforeFeedback, ['Private first version note']);
        expect(revised.approved, isFalse);
        if (home) {
          expect(revised.current.cover, 1);
          expect(revised.before!.cover, isNull);
        } else {
          expect(revised.current.slides.first.path, images.first.path);
          expect(revised.current.slides.last.path, isNot(images.last.path));
          expect(revised.before!.slides.last.path, images.last.path);
        }
        await expectLater(
          store.apply(
            ReviewCommand(scope, ReviewAction.approve, variant: original),
          ),
          throwsStateError,
        );
        await store.apply(
          ReviewCommand(scope, ReviewAction.approve, variant: revised),
        );
        final approved = (await store.load()).single;
        expect(approved.approved, isTrue);
        final exported = await store.apply(
          ReviewCommand(scope, ReviewAction.export, variant: approved),
        );
        expect(exported.question, isEmpty, reason: exported.question);
        final pid = home ? 'general' : scope.projectId;
        final dir = p.toolkit.workspaceOutputDir(pid);
        final zip = dir
            .listSync(recursive: true)
            .singleWhere((f) => f.path.endsWith('.zip'));
        final opened = await Deliverables(p.ws, p.toolkit).open(
          projectId: pid,
          itemId: scope.itemId,
          path: zip.path
              .substring(dir.path.length + 1)
              .replaceAll(Platform.pathSeparator, '/'),
        );
        expect(opened['ok'], true, reason: '$opened');
        final manifest = opened['manifest'];
        expect(manifest['variants'].single['revision'], 2);
        retainPackage(zip.path, home ? 'cover' : 'carousel');
        expect(
          jsonEncode(manifest),
          isNot(contains('Private first version note')),
        );
        expect(p.ws.rows('publications'), isEmpty);
        expect(p.ws.approvals, isEmpty);
        expect(p.model.prompts, isEmpty);
        final visual = home
            ? approved.current.covers.last
            : approved.current.slides.last;
        File(visual.path).writeAsStringSync('changed bytes');
        expect((await store.load()).single.current.missingMedia, isTrue);
        await expectLater(
          store.apply(
            ReviewCommand(scope, ReviewAction.export, variant: approved),
          ),
          throwsStateError,
        );
        if (!home) {
          p.ws.archiveContentItem(scope.itemId);
          expect(store.status, throwsStateError);
        }
      },
    );
    testWidgets('$what opens from chat without a fake job', (t) async {
      size(t, Size(home ? 360 : 1184, 780));
      final p = profile();
      final post = (await t.runAsync(() => render(p, home: home)))!;
      expect(p.app.work.jobs, isEmpty);
      await t.pumpWidget(CreatorApp(p.ws, controller: p.app));
      await t.pump(const Duration(milliseconds: 400));
      if (!home) {
        await t.tap(find.text('Bridges').first);
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      }
      await press(t, find.text('Review artwork').last);
      await t.pumpAndSettle();
      if (home) {
        expect(find.text('Cover 2'), findsOneWidget);
      } else {
        await press(t, find.byTooltip('Next slide'));
        expect(find.text('Slide 2 of 2'), findsOneWidget);
        await t.enterText(find.byType(TextField), 'Title: New bridge');
        await press(t, find.byTooltip('Previous slide'));
        expect(
          t.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty,
        );
        await press(t, find.byTooltip('Next slide'));
        expect(find.text('Title: New bridge'), findsOneWidget);
      }
      final change = find.text(home ? 'Cover 2' : 'Revise');
      await t.ensureVisible(change);
      await t.pumpAndSettle();
      final channel = home ? 'YouTube' : 'Instagram';
      await t.runAsync(() async {
        await t.tap(change);
        final clock = Stopwatch()..start();
        while ((post[channel] as List).length < 2 &&
            clock.elapsed < const Duration(seconds: 20)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      await t.pumpAndSettle();
      expect(post[channel], hasLength(2));
      expect(find.text('Before'), findsOneWidget);
      await press(t, find.text('Approve privately'));
      expect(p.ws.draftReview(post, channel), 'approved');
      expect(find.text('Export'), findsOneWidget);
      expect(p.ws.rows('publications'), isEmpty);
      expect(t.takeException(), isNull);
      // Windows must allow moving the artwork even while its preview is live.
      final displayed = t
          .widgetList<Image>(find.byType(Image, skipOffstage: false))
          .map((widget) => widget.image)
          .whereType<FileImage>()
          .map((image) => image.file.path)
          .where(
            (path) => path.startsWith(p.root.path) && path.endsWith('.png'),
          )
          .toSet();
      expect(displayed, isNotEmpty);
      for (final path in displayed) {
        File(path).renameSync('$path.moved').renameSync(path);
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 21));
    });
  }
}
