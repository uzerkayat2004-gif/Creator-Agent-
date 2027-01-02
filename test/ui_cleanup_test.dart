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
  testWidgets('call messages collapse into one expandable Voice call card', (
    tester,
  ) async {
    final workspace = Workspace(sqlite3.openInMemory());
    final approval = workspace.createApproval(
      action: 'review',
      destination: 'YouTube',
      contentVersion: 'call-review',
      preview: 'Call-created review',
    );
    for (final (index, body) in [
      (0, 'First question from the call'),
      (1, 'First answer from the manager'),
      (2, 'Second question from the call'),
      (3, 'Second answer from the manager'),
    ]) {
      final message = workspace.add(
        'home',
        body,
        me: index.isEven,
        source: index.isEven ? null : 'Creator manager',
        clientMessageId: 'call-${index + 1}',
        origin: 'local',
        state: 'complete',
        approvalId: index == 1 ? approval['id'].toString() : null,
      );
      message['via'] = 'call';
    }
    workspace.add(
      'home',
      'An ordinary typed message',
      me: true,
      origin: 'local',
    );

    configureView(tester, const Size(1280, 720));
    await tester.pumpWidget(CreatorApp(workspace));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('voice-call-card-call-1')),
      findsOneWidget,
    );
    expect(find.text('Voice call · 2 questions'), findsOneWidget);
    expect(find.text('First question from the call'), findsNothing);
    expect(find.text('First answer from the manager'), findsNothing);
    expect(find.text('An ordinary typed message'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('voice-call-card-call-1')));
    await tester.pumpAndSettle();
    expect(find.text('First question from the call'), findsOneWidget);
    expect(find.text('First answer from the manager'), findsOneWidget);
    expect(find.text('Second question from the call'), findsOneWidget);
    expect(find.text('Second answer from the manager'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    workspace.dispose();
  });

  testWidgets(
    'home navigation and top bar contain only the requested controls',
    (tester) async {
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
      expect(find.text('Research sources'), findsOneWidget);
      expect(find.text('Monid · Not connected'), findsOneWidget);
      expect(find.text('Monid public research'), findsNothing);
      expect(find.text('Inspects the free YouTube search only'), findsNothing);
      expect(
        find.text('Validated before saving to the app vault'),
        findsNothing,
      );
      expect(find.text('Connect a phone'), findsOneWidget);
      expect(find.text('Approvals'), findsOneWidget);
      expect(find.text('Updates'), findsOneWidget);
      expect(find.text('Export & erase'), findsOneWidget);
      expect(find.text('Troubleshooting'), findsOneWidget);
      expect(find.text('Creator profile'), findsNothing);
      expect(find.text('Profile fields'), findsNothing);
      expect(find.text('Daily check-ins'), findsNothing);
      expect(find.text('Help'), findsNothing);
      expect(find.text('Studio workflows'), findsNothing);
      expect(find.text('Pause all work'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final socialAccounts = find.text('Social accounts');
      await tester.ensureVisible(socialAccounts);
      await tester.tap(socialAccounts);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Posting and replies require your approval. Saved stats use local records and imports, not live dashboard access. Public research never uses your personal accounts.',
        ),
        findsOneWidget,
      );
      expect(find.text('Instagram'), findsOneWidget);
      expect(find.text('TikTok'), findsOneWidget);
      expect(find.text('Threads'), findsOneWidget);
      expect(find.text('Facebook'), findsOneWidget);
      expect(find.text('No social accounts connected yet. Public research still works without signing in.'), findsNothing);
      expect(find.text('My channels & handles'), findsOneWidget);
      expect(find.text('Add handles'), findsOneWidget);
      expect(find.text('Sign in'), findsNWidgets(3));
      expect(find.text('Sign in through the browser'), findsNWidgets(4));
      expect(find.text('Optional: Direct auto-posting'), findsOneWidget);
      expect(find.text('Your channel results'), findsOneWidget);
      expect(find.text('Posting rules'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      workspace.dispose();
    },
  );

  testWidgets('project chat rail and compact drawer expose workspace actions', (
    tester,
  ) async {
    final workspace = Workspace(sqlite3.openInMemory());
    final project = workspace.create('Smoke workspace', 'Six items', 0);
    final emptyProject = workspace.create('Empty workspace', 'No items', 0);
    final managerOnly = workspace.create(
      'Manager-only workspace',
      'No research',
      1,
    );
    for (final role in [1, 4, 5, 6]) {
      workspace.add(
        '${project['id']}/$role',
        'Legacy role $role thread',
        source: roles[role],
        origin: 'local',
      );
      workspace.add(
        '${managerOnly['id']}/$role',
        'Legacy role $role thread',
        source: roles[role],
        origin: 'local',
      );
    }
    for (var i = 1; i <= 7; i++) {
      workspace.create('Other project $i', 'Test project', 0);
    }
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
    final sidebar = find.byKey(const ValueKey('workspace-sidebar'));
    expect(find.byTooltip('Back to projects'), findsOneWidget);
    expect(find.text('Chats'), findsOneWidget);
    expect(
      find.byKey(ValueKey('workspace-thread-${project['id']}-0')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('workspace-thread-${project['id']}-1')),
      findsOneWidget,
    );
    for (final role in [4, 5, 6]) {
      expect(
        find.byKey(ValueKey('workspace-thread-${project['id']}-$role')),
        findsNothing,
      );
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace-chats')),
        matching: find.text('Project manager'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace-chats')),
        matching: find.text('Researcher'),
      ),
      findsOneWidget,
    );
    expect(
      workspace.messages('${project['id']}/5').single['body'],
      'Legacy role 5 thread',
    );
    expect(find.text('Smoke workspace'), findsOneWidget);
    await tester.tap(
      find.byKey(ValueKey('workspace-thread-${project['id']}-1')),
    );
    await tester.pumpAndSettle();
    expect((tester.state(find.byType(Desk)) as dynamic).agent, 1);
    desk.enter(project);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sidebar, matching: find.text('Projects')),
      findsNothing,
    );
    for (final title in [
      'Items',
      'Sources & Insights',
      'Schedule',
      'Main chat',
    ]) {
      expect(
        find.descendant(of: sidebar, matching: find.text(title)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: sidebar, matching: find.text('Files')),
      findsNothing,
    );
    for (var i = 1; i <= 6; i++) {
      final title = find.text('Sidebar item $i');
      await tester.ensureVisible(title);
      expect(title, findsOneWidget);
    }
    desk.enter(emptyProject);
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('workspace-thread-${emptyProject['id']}-1')),
      findsOneWidget,
    );
    expect(workspace.messages('${emptyProject['id']}/1'), isEmpty);
    expect(
      find.text(
        'I find credible evidence, audience signals, and angles we can make our own.',
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sidebar, matching: find.text('Items')),
      findsOneWidget,
    );
    expect(find.text('No items yet'), findsNothing);
    desk.enter(managerOnly);
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('workspace-thread-${managerOnly['id']}-0')),
      findsOneWidget,
    );
    for (final role in [1, 4, 5, 6]) {
      expect(
        find.byKey(ValueKey('workspace-thread-${managerOnly['id']}-$role')),
        findsNothing,
      );
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('workspace-chats')),
        matching: find.text('Researcher'),
      ),
      findsNothing,
    );
    expect(
      workspace.messages('${managerOnly['id']}/1').single['body'],
      'Legacy role 1 thread',
    );
    desk.enter(project);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back to projects'));
    await tester.pumpAndSettle();
    final lastProject = find.text('Other project 7').last;
    await tester.ensureVisible(lastProject);
    expect(lastProject, findsOneWidget);
    expect(find.text('Built-in tools'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    configureView(tester, const Size(360, 720), scale: 1.25);
    await tester.pumpWidget(CreatorApp(workspace));
    await tester.pumpAndSettle();
    final compactDesk = tester.state(find.byType(Desk)) as dynamic;
    compactDesk.enter(project);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('workspace-sidebar-open-button')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('workspace-sidebar-open-button')),
    );
    await tester.pumpAndSettle();
    final drawer = find.byKey(const ValueKey('workspace-sidebar-drawer'));
    expect(drawer, findsOneWidget);
    for (final title in [
      'Chats',
      'Items',
      'Sources & Insights',
      'Schedule',
      'Main chat',
    ]) {
      expect(
        find.descendant(of: drawer, matching: find.text(title)).hitTestable(),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: drawer, matching: find.text('Files')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    workspace.dispose();
  });
}
