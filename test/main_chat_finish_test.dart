import 'package:creator_agent/chat_finish.dart';
import 'package:creator_agent/main.dart';
import 'package:creator_agent/rich_text.dart';
import 'package:creator_agent/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('Main Chat keeps a compact reading column and fits short text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 850);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ws = Workspace(sqlite3.openInMemory());
    ws.add('home', 'Hi', me: true);
    ws.add('home', 'Hello. What are we editing today?', source: 'Creator manager');
    await tester.pumpWidget(CreatorApp(ws));
    await tester.pumpAndSettle();
    final shortBody = find.widgetWithText(RichMessageBody, 'Hi');
    expect(shortBody, findsOneWidget);
    expect(tester.getSize(shortBody).width, lessThan(100));
    expect(tester.getSize(find.byType(MainChatComposer)).width, lessThanOrEqualTo(760));
    expect(find.byKey(const ValueKey('nav-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-activity')), findsOneWidget);
    expect(find.byTooltip('Jump to latest message'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    ws.dispose();
  });

  for (final reduceMotion in [false, true]) {
    testWidgets('Main Chat jump-to-latest keeps the same scrollable (reduced motion $reduceMotion)', (tester) async {
      final sc = ScrollController();
      await tester.pumpWidget(MaterialApp(home: Scaffold(
        body: Builder(builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: Center(child: SizedBox(
            height: 300,
            width: 420,
            child: MainChatHistory(controller: sc, child: ListView.builder(
              controller: sc,
              reverse: true,
              itemExtent: 55,
              itemCount: 28,
              itemBuilder: (context, index) => Text('Message $index'),
            )),
          )),
        )),
      )));
      await tester.pumpAndSettle();
      final initialPosition = sc.position;
      expect(find.byTooltip('Jump to latest message'), findsNothing);
      sc.jumpTo(200);
      await tester.pumpAndSettle();
      expect(sc.position, same(initialPosition));
      expect(sc.offset, 200);
      final jump = find.byTooltip('Jump to latest message');
      expect(jump, findsOneWidget);
      await tester.tap(jump);
      await tester.pumpAndSettle();
      expect(sc.position, same(initialPosition));
      expect(sc.offset, 0);
      expect(jump, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      sc.dispose();
    });
  }
}