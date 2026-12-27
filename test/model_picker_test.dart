import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/accounts.dart';
import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/engine.dart';
import 'package:creator_agent/engine/model_catalog.dart';
import 'package:creator_agent/ui/model_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fake_engine.dart';

const _listed = [
  EngineModel(id: 'default', provider: 'openai', label: 'ChatGPT default', levels: ['low', 'medium', 'high']),
  EngineModel(
    id: 'gpt-6.2-sol',
    provider: 'openai',
    label: 'GPT-6.2-Sol',
    levels: ['xhigh', 'low', 'high', 'medium'],
    defaultLevel: 'medium',
  ),
  EngineModel(id: 'gemini-3.8-flash-xhigh', provider: 'google', label: 'Gemini 3.8 Flash (XHigh)'),
  EngineModel(id: 'gemini-3.8-flash-high', provider: 'google', label: 'Gemini 3.8 Flash (High)'),
  EngineModel(id: 'gemini-3.8-flash-medium', provider: 'google', label: 'Gemini 3.8 Flash (Medium)'),
  EngineModel(id: 'gemini-3.8-flash-low', provider: 'google', label: 'Gemini 3.8 Flash (Low)'),
  EngineModel(id: 'claude-opus-4-6-thinking', provider: 'google', label: 'Claude Opus 4.6 (Thinking)'),
];

void main() {
  test('each model is listed once with its thinking levels', () {
    final list = buildModelCatalog(_listed);
    expect([for (final m in list) m.label], [
      'ChatGPT default',
      'GPT-6.2-Sol',
      'Gemini 3.8 Flash',
      'Claude Opus 4.6 (Thinking)',
    ]);
    expect(list[1].ref, 'openai/gpt-6.2-sol');
    expect(list[1].levels, ['low', 'medium', 'high', 'xhigh']);
    expect(list[2].levels, ['low', 'medium', 'high', 'xhigh']);
    expect(list[2].defaultLevel, 'high');
    expect(list[2].variants['low'], '${googlePrefix}gemini-3.8-flash-low');
    expect(list[2].owns('${googlePrefix}gemini-3.8-flash-medium'), isTrue);
    expect(list[3].levels, isEmpty);
    expect(list[3].ref, '${googlePrefix}claude-opus-4-6-thinking');
    expect(list.first.owns(''), isTrue);
    expect(list.first.owns(openAiDefaultModel), isTrue);
    expect(list.first.ref, openAiDefaultModel);
    expect(thinkingLabel('xhigh'), 'Extra high');
  });

  test('ChatGPT gets the chosen thinking level and nothing for Auto', () {
    List<String> args(String? effort) => CreatorEngine.codexArguments('openai/gpt-6.2-sol', 'dir', effort: effort);
    expect(args('xhigh'), containsAllInOrder(['-c', 'model_reasoning_effort="xhigh"']));
    expect(args('auto').join(' '), isNot(contains('model_reasoning_effort')));
    expect(args('x"; rm').join(' '), isNot(contains('model_reasoning_effort')));
  });

  testWidgets('the message box lists both providers and saves the model and level', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(900, 900);
    addTearDown(t.view.reset);
    final dir = Directory.systemTemp.createTempSync('ca-models-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final ws = Workspace(sqlite3.openInMemory());
    final ctrl = AgentController(workspace: ws, dataDir: dir.path, engine: buildFakeEngine(FakeLink()), autoStart: false)
      ..availableModels = _listed
      ..authStatus = const AccountStatus(openAi: Connection.signedIn, google: Connection.signedIn);
    var managed = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (_, _) => Align(
              alignment: Alignment.bottomRight,
              child: ModelChip(ctrl: ctrl, onManage: () => managed++),
            ),
          ),
        ),
      ),
    );
    expect(find.text('ChatGPT default · Auto'), findsOneWidget);

    await t.tap(find.byType(ModelChip));
    await t.pumpAndSettle();
    expect(find.text('ChatGPT'), findsOneWidget);
    expect(find.text('Google Antigravity'), findsOneWidget);
    expect(find.text('Gemini 3.8 Flash'), findsOneWidget);
    expect(find.text('Gemini 3.8 Flash (High)'), findsNothing);

    await t.tap(find.text('GPT-6.2-Sol'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ChoiceChip, 'Extra high'));
    await t.pumpAndSettle();
    expect(ctrl.activeModel, 'openai/gpt-6.2-sol');
    expect(ws.thinkingMode, 'xhigh');
    expect(ctrl.classifyTurnEffort('hi'), 'xhigh');
    // A level this model lacks is left out, so ChatGPT uses the model's usual one.
    ws.thinkingMode = 'ultra';
    expect(ctrl.supportedEffort(ctrl.activeModel, ctrl.classifyTurnEffort('hi')), 'auto');
    ws.thinkingMode = 'xhigh';
    expect(ctrl.supportedEffort(ctrl.activeModel, 'xhigh'), 'xhigh');

    await t.tap(find.text('Gemini 3.8 Flash'));
    await t.pumpAndSettle();
    expect(ctrl.activeModel, '${googlePrefix}gemini-3.8-flash-high');
    expect(find.widgetWithText(ChoiceChip, 'Auto'), findsNothing);
    await t.tap(find.widgetWithText(ChoiceChip, 'Low'));
    await t.pumpAndSettle();
    expect(ctrl.activeModel, '${googlePrefix}gemini-3.8-flash-low');

    // A model without levels offers none, and ChatGPT drops a level it lacks.
    await t.tap(find.text('Claude Opus 4.6 (Thinking)'));
    await t.pumpAndSettle();
    expect(find.text('Thinking'), findsNothing);
    await t.tap(find.text('ChatGPT default'));
    await t.pumpAndSettle();
    expect(ws.thinkingMode, 'auto');
    await t.tap(find.widgetWithText(ChoiceChip, 'High'));
    await t.pumpAndSettle();
    expect(ws.thinkingMode, 'high');
    // The saved name is one that scheduled work accepts.
    expect(ctrl.activeModel, openAiDefaultModel);

    await t.tap(find.text('Accounts'));
    await t.pumpAndSettle();
    expect(managed, 1);
    expect(find.text('ChatGPT default · Auto'), findsOneWidget);
    ctrl.dispose();
    ws.dispose();
  });
}
