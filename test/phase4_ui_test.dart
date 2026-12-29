import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  for (final size in [const Size(1184, 820), const Size(360, 800)]) {
    testWidgets('Release review from the actual draft library $size', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final w = Workspace(sqlite3.openInMemory());
      w.data['quietHoursStart'] = 0;
      w.data['quietHoursEnd'] = 0;
      final p = w.saveDrafts(
        source: 'Two days late',
        drafts: {'x': 'My launch took two more days.'},
        origin: 'Fixture',
        key: 'home',
      );
      w.reviewDraft(p, 'X', keep: true);
      await t.pumpWidget(CreatorApp(w));
      await t.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        expect(finder, findsWidgets);
        await t.ensureVisible(finder.last);
        await t.pumpAndSettle();
        await t.tap(finder.last);
        await t.pumpAndSettle();
      }

      await tap(find.byTooltip('Create or quick actions'));
      for (final label in [
        'Releases & results',
        'Choose draft',
        'Two days late',
        'Release review',
      ]) {
        await tap(find.text(label));
      }
      await t.enterText(find.byKey(const ValueKey('release-account')), 'demo');
      await t.pumpAndSettle();
      await tap(find.text('Preview exact version'));
      expect(
        w.rows('releaseDesk4'),
        isNotEmpty,
        reason: t
            .widgetList<Text>(find.byType(Text))
            .map((e) => e.data)
            .toList()
            .reversed
            .take(8)
            .join(' '),
      );
      await tap(find.text('Approve simulation'));
      expect(w.rows('releaseDesk4').single['state'], 'rehearsed');
      await tap(find.text('Practice results'));
      expect(find.text('Test data only'), findsOneWidget);
      expect(w.releases, isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }
}
