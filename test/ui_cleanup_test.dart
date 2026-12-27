import 'package:creator_agent/main.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

void configureView(WidgetTester tester, Size size, {double scale = 1}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('home navigation and top bar contain only the requested controls', (tester) async {
    configureView(tester, const Size(1280, 720));
    final workspace = Workspace(sqlite3.openInMemory());

    await tester.pumpWidget(CreatorApp(workspace));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextButton, 'Activity'), findsNothing);
    expect(find.text('Your work'), findsNothing);
    expect(find.text('My brief'), findsNothing);
    expect(find.byIcon(Icons.search), findsNothing);
    expect(find.byTooltip('Settings'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('AI accounts'), findsOneWidget);
    expect(find.text('ChatGPT and Google'), findsOneWidget);
    expect(find.text('YouTube, X, LinkedIn, Instagram'), findsOneWidget);
    expect(find.text('Voice'), findsOneWidget);
    expect(find.text('Connect a phone'), findsOneWidget);
    expect(find.text('Approvals'), findsOneWidget);
    expect(find.text('Updates'), findsOneWidget);
    expect(find.text('Export & erase'), findsOneWidget);
    expect(find.text('Troubleshooting'), findsOneWidget);
    expect(find.text('Creator profile'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace-navigation')),
        matching: find.text('Built-in tools'),
      ),
      findsNothing,
    );
    expect(find.text('Profile fields'), findsNothing);
    expect(find.text('Daily check-ins'), findsNothing);
    expect(find.text('Help'), findsNothing);
    expect(find.text('Studio workflows'), findsNothing);
    expect(find.text('Pause all work'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Social accounts'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Agents use these accounts only to post and reply as you, after your approval, and to read your own channel results. Research never uses your personal accounts.',
      ),
      findsOneWidget,
    );
    expect(find.text('Instagram'), findsOneWidget);
    expect(find.text('TikTok'), findsOneWidget);
    expect(find.text('Threads'), findsOneWidget);
    expect(find.text('Facebook'), findsOneWidget);
    expect(find.text('Sign in through the browser'), findsNWidgets(4));
    expect(find.text('Your channel results'), findsOneWidget);
    expect(find.text('Posting rules'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    workspace.dispose();
  });

  testWidgets('wide project sidebar lists six items; compact project page omits it', (tester) async {
    final workspace = Workspace(sqlite3.openInMemory());
    final project = workspace.create('Smoke workspace', 'Six items', 0);
    final otherProjects = [
      for (var i = 1; i <= 7; i++)
        workspace.create('Other project $i', 'Test project', 0),
    ];
    for (var i = 1; i <= 6; i++) {
      workspace.createContentItem(
        workspaceId: project['id'].toString(),
        title: 'Sidebar item $i',
      );
    }

    configureView(tester, const Size(1280, 720));
    await tester.pumpWidget(CreatorApp(workspace));
    await tester.pumpAndSettle();
    final desk = tester.state(find.byType(Desk)) as dynamic;
    desk.enter(project);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Home'), findsOneWidget);
    expect(find.text('Projects'), findsOneWidget);
    expect(find.byKey(const ValueKey('current-workspace-project')), findsOneWidget);
    expect(find.text('Smoke workspace'), findsWidgets);
    for (final other in otherProjects) {
      final name = other['name'].toString();
      await tester.ensureVisible(find.text(name));
      expect(find.text(name), findsOneWidget);
    }
    for (var i = 1; i <= 6; i++) {
      final title = find.text('Sidebar item $i');
      await tester.ensureVisible(title);
      expect(title, findsOneWidget);
    }
    await tester.ensureVisible(find.text('Other project 7'));
    await tester.tap(find.text('Other project 7'));
    await tester.pumpAndSettle();
    expect(desk.project['id'], otherProjects.last['id']);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace-navigation')),
        matching: find.text('Built-in tools'),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    configureView(tester, const Size(360, 720), scale: 1.25);
    await tester.pumpWidget(CreatorApp(workspace));
    await tester.pumpAndSettle();
    final compactDesk = tester.state(find.byType(Desk)) as dynamic;
    compactDesk.enter(project);
    await tester.pumpAndSettle();
    expect(find.text('Items'), findsNothing);
    expect(find.text('No items yet'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace-navigation')),
        matching: find.text('Built-in tools'),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    workspace.dispose();
  });
}
