import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  for (final size in [const Size(1280, 720), const Size(360, 760)]) {
    testWidgets('Profile, private drafts and independent changes $size', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final w = Workspace(sqlite3.openInMemory());
      await t.pumpWidget(CreatorApp(w));
      await t.pumpAndSettle();
      Future<void> hit(String text) async {
        final f = find.text(text).last;
        await t.pumpAndSettle();
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await t.tap(find.byTooltip('Settings (Ctrl+,)'));
      await t.pumpAndSettle();
      await hit('Creator profile');
      await t.enterText(find.byType(TextField).last, 'Mia');
      await hit('Next');
      for (int i = 0; i < 12; i++) {
        await hit('Skip');
      }
      await hit('Review summary');
      await hit('Save profile');
      expect(w.profile['name'], 'Mia');
      await hit('Draft a post');
      await t.enterText(
        find.byType(TextFormField).first,
        'I made the first build.',
      );
      await t.enterText(
        find.byType(TextFormField).at(1),
        'A smoke test is worth it.',
      );
      await t.pumpAndSettle();
      await hit('Make local drafts');
      final post = w.rows('posts').single;
      final linked = post['LinkedIn'].last;
      await t.enterText(find.byType(TextFormField).first, 'My edit');
      await t.pumpAndSettle();
      await hit('Save X revision');
      expect(post['X'].length, 2);
      expect(post['LinkedIn'].single, linked);
      await t.tap(find.byTooltip('Close'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      w.dispose();
    });
  }
}
