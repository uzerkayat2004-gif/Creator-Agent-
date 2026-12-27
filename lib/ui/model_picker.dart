import 'package:material_ui/material_ui.dart';

import '../engine/agent_controller.dart';
import '../engine/model_catalog.dart';
import 'design.dart';

/// The model in use, shown in the message box. Pressing it opens one list of
/// every ChatGPT and Google model with a thinking level beside it.
class ModelChip extends StatelessWidget {
  const ModelChip({
    super.key,
    required this.ctrl,
    required this.onManage,
    this.compact = false,
  });

  final AgentController ctrl;
  final VoidCallback onManage;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final choice = ctrl.activeChoice;
    final model = ctrl.activeModel;
    final name =
        choice?.label ??
        (model.isEmpty ? 'ChatGPT default' : model.split('/').last);
    final level = ctrl.activeThinking;
    final full = level.isEmpty ? name : '$name · ${thinkingLabel(level)}';
    // A narrow window has no room for the name beside the other buttons.
    if (compact) {
      return IconButton(
        tooltip: 'Choose a model · $full',
        visualDensity: VisualDensity.compact,
        onPressed: () => showModelPicker(context, ctrl, onManage),
        icon: Icon(Icons.tune_rounded, size: 20, color: muted),
      );
    }
    return Tooltip(
      message: 'Choose a model',
      child: InkWell(
        onTap: () => showModelPicker(context, ctrl, onManage),
        borderRadius: BorderRadius.circular(99),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 230),
          margin: const EdgeInsets.only(bottom: 5),
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          decoration: BoxDecoration(
            color: studioCard,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: studioLine),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  full,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: caption.copyWith(
                    color: ink,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(Icons.expand_more_rounded, size: 16, color: muted),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showModelPicker(
  BuildContext context,
  AgentController ctrl,
  VoidCallback onManage,
) => showDialog<void>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: .18),
  builder: (c) => Dialog(
    alignment: Alignment.bottomCenter,
    insetPadding: const EdgeInsets.fromLTRB(16, 24, 16, 96),
    backgroundColor: studioRaised,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(color: studioLine),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440, maxHeight: 560),
      child: ListenableBuilder(
        listenable: ctrl,
        builder: (_, _) => _ModelList(
          ctrl: ctrl,
          manage: () {
            Navigator.pop(c);
            onManage();
          },
        ),
      ),
    ),
  ),
);

class _ModelList extends StatelessWidget {
  const _ModelList({required this.ctrl, required this.manage});

  final AgentController ctrl;
  final VoidCallback manage;

  @override
  Widget build(BuildContext context) {
    final all = ctrl.modelCatalog;
    final active = ctrl.activeChoice;
    final busy = ctrl.activeRunCount > 0;
    final auth = ctrl.authStatus;
    Widget section(String title, String provider, bool connected) {
      final models = [
        for (final m in all)
          if (m.provider == provider) m,
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: caption.copyWith(
                      fontWeight: FontWeight.w600,
                      color: muted,
                    ),
                  ),
                ),
                if (!connected)
                  TextButton(onPressed: manage, child: const Text('Connect')),
              ],
            ),
          ),
          if (connected && models.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Loading its models…', style: caption),
            ),
          for (final m in models)
            _row(
              m,
              identical(m, active) ||
                  (active != null &&
                      m.ref == active.ref &&
                      m.provider == active.provider),
              busy,
            ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 0),
          child: Row(
            children: [
              Expanded(child: Text('Model', style: label)),
              TextButton(onPressed: manage, child: const Text('Accounts')),
            ],
          ),
        ),
        if (busy)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              'You can change the model when the reply finishes.',
              style: caption.copyWith(color: amber),
            ),
          ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: 6),
            children: [
              section('ChatGPT', 'openai', auth?.hasOpenAi == true),
              section('Google Antigravity', 'google', auth?.hasGoogle == true),
            ],
          ),
        ),
        if (active != null && active.levels.length > 1 ||
            active?.provider == 'openai') ...[
          Divider(height: 1, color: studioLine),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Thinking',
                  style: caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: muted,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final level in [
                      if (active!.provider == 'openai') 'auto',
                      ...active.levels,
                    ])
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        selected: ctrl.activeThinking == level,
                        label: Text(thinkingLabel(level)),
                        onSelected: busy
                            ? null
                            : (_) => ctrl.chooseModel(active, level: level),
                      ),
                  ],
                ),
                if (active.provider == 'openai') ...[
                  const SizedBox(height: 6),
                  Text(
                    'Auto thinks longer only when a message needs it.',
                    style: caption,
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _row(ModelChoice m, bool selected, bool busy) => InkWell(
    onTap: busy || selected
        ? null
        : () => ctrl.chooseModel(
            m,
            level: m.provider == 'google' ? m.defaultLevel : null,
          ),
    child: Container(
      margin: const EdgeInsets.symmetric(horizontal: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: selected ? studioCard : null,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              m.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: small.copyWith(
                color: ink,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
          if (!m.confirmed)
            Tooltip(
              message: 'Listed by ChatGPT on this PC. Confirmed for this account after its first reply here.',
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text('Not confirmed', style: small),
              ),
            ),
          if (selected) Icon(Icons.check_rounded, size: 18, color: mint),
        ],
      ),
    ),
  );
}
