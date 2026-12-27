import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../engine/accounts.dart';
import 'google_panel.dart';
import '../engine/agent_controller.dart';
import 'design.dart';
import '../engine/model_record.dart';
import '../engine/engine.dart';
import '../data/workspace.dart';
import 'smooth_scroll.dart';

/// Models control panel.
///
/// Keeps provider sign-in, model choice and the last successful reply separate,
/// so being signed in is never mistaken for a working model.
class ModelPanel extends StatefulWidget {
  const ModelPanel({
    super.key,
    required this.controller,
    required this.backend,
    required this.onChanged,
  });

  final AgentController controller;
  final AccountBackend backend;
  final VoidCallback onChanged;

  @override
  State<ModelPanel> createState() => _ModelPanelState();
}

class _ModelPanelState extends State<ModelPanel> {
  AgentController get ctrl => widget.controller;
  Workspace get ws => ctrl.workspace;

  bool loadingRefresh = false;
  SignInSession? _login;
  String? _loginNotice;
  late TextEditingController _modelField;

  @override
  void initState() {
    super.initState();
    _modelField = TextEditingController(text: ctrl.activeModel);
    ctrl.addListener(_onCtrlUpdate);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refreshAll());
    });
  }

  @override
  void dispose() {
    ctrl.removeListener(_onCtrlUpdate);
    _login?.dispose();
    _modelField.dispose();
    super.dispose();
  }

  void _onCtrlUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshAll() async {
    setState(() => loadingRefresh = true);
    try {
      await ctrl.refreshStatus();
    } finally {
      if (mounted) setState(() => loadingRefresh = false);
    }
  }

  String _phaseLabel(EnginePhase p) => switch (p) {
    EnginePhase.ready => 'Ready',
    EnginePhase.starting => 'Starting…',
    EnginePhase.missing => 'Setup needed',
    EnginePhase.offline => 'Offline',
    EnginePhase.stopped => 'Stopped',
  };

  Color _phaseColor(EnginePhase p) => switch (p) {
    EnginePhase.ready => mint,
    EnginePhase.starting || EnginePhase.missing => amber,
    _ => muted,
  };

  void _startOpenAiLogin() {
    _login?.dispose();
    final session = SignInSession(Account.codex, widget.backend);
    session.addListener(() {
      if (!mounted || _login != session) return;
      setState(() {
        if (session.finished) {
          _loginNotice = session.phase == SignPhase.connected
              ? 'Signed in. Choose Use ChatGPT to answer with it.'
              : session.issue ?? 'Sign-in did not complete.';
        }
      });
      if (session.phase == SignPhase.connected) unawaited(_refreshAll());
    });
    setState(() {
      _login = session;
      _loginNotice = 'Getting your sign-in code…';
    });
    unawaited(session.start());
  }

  void _cancelOpenAiLogin() {
    _login?.dispose();
    setState(() {
      _login = null;
      _loginNotice = 'Sign-in cancelled.';
    });
  }

  Future<void> _copyText(String s, String label) async {
    await Clipboard.setData(ClipboardData(text: s));
    if (mounted) {
      setState(() => _loginNotice = '$label copied.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ctrl.phase;
    final auth = ctrl.authStatus;
    final login = _login;
    final openAiLoginActive = login != null && !login.finished;
    final models = ctrl.availableModels;
    const openAiRef = openAiDefaultModel;
    final hasAnyAuth = auth?.hasOpenAi == true;
    final googleActive = ctrl.activeModel.startsWith(googlePrefix);
    final verified = const {ModelProof.answered, ModelProof.usedTools}.contains(
      ctrl.engine.records.proof(ctrl.activeModel),
    );

    return Dialog(
      backgroundColor: shade,
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: line),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 820),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Models',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.5,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Choose which AI answers in chat',
                          style: small,
                        ),
                      ],
                    ),
                  ),
                  action(
                    Icons.refresh,
                    'Refresh status',
                    loadingRefresh ? null : _refreshAll,
                  ),
                  action(Icons.close, 'Close', () => Navigator.pop(context)),
                ],
              ),
              gap,
              Flexible(
                child: SmoothScroll(builder: (scroll) => SingleChildScrollView(controller: scroll, 
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Provider auth stays first. Local engine controls are under Advanced.

                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'ChatGPT / Codex',
                                    style: label,
                                  ),
                                ),
                                statusBadge(
                                  auth == null
                                      ? 'Checking'
                                      : hasAnyAuth
                                      ? 'Signed in'
                                      : 'Not connected',
                                  color: hasAnyAuth ? mint : amber,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              auth?.openAiSummary ?? 'Checking your sign-in…',
                              style: small,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'This sign-in is separate from Codex in your terminal.',
                              style: caption,
                            ),
                            if (_loginNotice != null) ...[
                              const SizedBox(height: 8),
                              Text(
                                _loginNotice!,
                                style: small.copyWith(color: iris),
                              ),
                            ],
                            if (openAiLoginActive) ...[
                              const SizedBox(height: 10),
                              const LinearProgressIndicator(),
                              const SizedBox(height: 8),
                              if (login.code != null)
                                Wrap(
                                  spacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    SelectableText(
                                      login.code!,
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 2,
                                      ),
                                    ),
                                    TextButton.icon(
                                      onPressed: () => _copyText(
                                        login.code!,
                                        'Device code',
                                      ),
                                      icon: const Icon(Icons.copy, size: 15),
                                      label: const Text('Copy code'),
                                    ),
                                  ],
                                ),
                              if (login.url != null)
                                TextButton.icon(
                                  onPressed: () {
                                    if (!openProviderPage(
                                      Account.codex,
                                      login.url!,
                                    )) {
                                      unawaited(
                                        _copyText(
                                          login.url.toString(),
                                          'Sign-in URL',
                                        ),
                                      );
                                    }
                                  },
                                  icon: const Icon(Icons.open_in_new, size: 16),
                                  label: const Text('Open OpenAI sign-in page'),
                                ),
                              TextButton(
                                onPressed: _cancelOpenAiLogin,
                                child: const Text('Cancel sign-in'),
                              ),
                            ] else if (Platform.isWindows) ...[
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  if (hasAnyAuth)
                                    FilledButton(
                                      onPressed: ctrl.activeRunCount > 0
                                          ? null
                                          : () {
                                              _modelField.text = openAiRef;
                                              ws.data['activeOpenClawModel'] =
                                                  openAiRef;
                                              ws.save();
                                              widget.onChanged();
                                              setState(() {});
                                            },
                                      child: const Text('Use ChatGPT'),
                                    ),
                                  OutlinedButton.icon(
                                    onPressed: ctrl.activeRunCount > 0
                                        ? null
                                        : _startOpenAiLogin,
                                    icon: const Icon(
                                      Icons.login_rounded,
                                      size: 17,
                                    ),
                                    label: Text(
                                      auth?.hasOpenAi == true
                                          ? 'Re-authorize ChatGPT / Codex'
                                          : 'Connect ChatGPT / Codex',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                        color: studioCard,
                      ),
                      gap,

                      ...[
                        GooglePanel(
                          backend: widget.backend,
                          active: ctrl.activeModel,
                          locked: ctrl.activeRunCount > 0 || openAiLoginActive,
                          select: (v) {
                            _modelField.text = v;
                            ws.data['activeOpenClawModel'] = v;
                            ws.save();
                            widget.onChanged();
                            setState(() {});
                          },
                        ),
                        gap,
                      ],
                      // Smart thinking speed (Auto picks Fast for chat, Deep for research)
                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Thinking speed', style: label),
                            const SizedBox(height: 4),
                            Text(
                              'Auto uses the Google model exactly as you chose it, and matches ChatGPT to your message. Fast, Balanced and Deep pick that level of your Google model.',
                              style: caption,
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final mode in const [
                                  ('auto', 'Auto'),
                                  ('low', 'Fast (Low)'),
                                  ('medium', 'Balanced (Med)'),
                                  ('high', 'Deep (High)'),
                                ])
                                  ChoiceChip(
                                    selected: ws.thinkingMode == mode.$1,
                                    label: Text(mode.$2),
                                    onSelected: (_) {
                                      ws.thinkingMode = mode.$1;
                                      ws.save();
                                      setState(() {});
                                    },
                                  ),
                              ],
                            ),
                          ],
                        ),
                        color: studioCard,
                      ),
                      gap,
                      // 3. Model availability & selection
                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Model',
                                    style: label,
                                  ),
                                ),
                                statusBadge(
                                  !ctrl.isConnected
                                      ? 'Not connected'
                                      : models.isEmpty
                                      ? (googleActive
                                            ? 'Antigravity'
                                            : 'No models listed')
                                      : '${models.length} available',
                                  color: !ctrl.isConnected
                                      ? muted
                                      : models.isEmpty
                                      ? amber
                                      : mint,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (googleActive)
                              Text(
                                'Using the Google model selected above. Choose a different route to switch away from Antigravity.',
                                style: small,
                              )
                            else if (hasAnyAuth &&
                                ctrl.isConnected &&
                                models.isEmpty)
                              Text(
                                'Signed in, but no models are listed. Check your plan or model access.',
                                style: small.copyWith(color: amber),
                              )
                            else
                              Text(
                                'Leave this blank for the default, or enter a provider/model name. It never switches to a paid model on its own.',
                                style: small,
                              ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _modelField,
                              enabled: ctrl.activeRunCount == 0,
                              readOnly: googleActive,
                              inputFormatters: [
                                TextInputFormatter.withFunction(
                                  (old, next) =>
                                      RegExp(
                                        r'^(?!sk-|AIza)[a-zA-Z0-9_.:/-]{0,144}$',
                                      ).hasMatch(next.text)
                                      ? next
                                      : old,
                                ),
                              ],
                              autocorrect: false,
                              enableSuggestions: false,
                              decoration: InputDecoration(
                                labelText: 'Model name (optional)',
                                hintText:
                                    'ChatGPT default',
                                suffixIcon: models.isNotEmpty
                                    ? PopupMenuButton<String>(
                                        tooltip: 'Available models',
                                        onSelected: (v) {
                                          _modelField.text = v;
                                          ws.data['activeOpenClawModel'] = v;
                                          ws.save();
                                          widget.onChanged();
                                          setState(() {});
                                        },
                                        itemBuilder: (_) => [
                                          const PopupMenuItem(
                                            value: '',
                                            child: Text('ChatGPT default'),
                                          ),
                                          for (final m in models)
                                            PopupMenuItem(
                                              value: m.ref,
                                              child: Text(m.label ?? m.ref),
                                            ),
                                        ],
                                      )
                                    : null,
                              ),
                              onChanged: (v) {
                                setState(() {});
                                ws.data['activeOpenClawModel'] = v.trim();
                                ws.save();
                                widget.onChanged();
                              },
                            ),
                          ],
                        ),
                        color: studioCard,
                      ),
                      gap,

                      // 4. Last successful request (distinct from sign-in!)
                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Last reply',
                                    style: label,
                                  ),
                                ),
                                statusBadge(
                                  verified ? 'Verified' : 'Not yet verified',
                                  color: verified ? mint : muted,
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              modelProofText(ctrl.engine.records, ctrl.activeModel),
                              style: small,
                            ),
                          ],
                        ),
                        color: studioCard,
                      ),
                      gap,

                      // Chat sending consent mode
                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Chat sending preference', style: label),
                            const SizedBox(height: 4),
                            Text(
                              'Consent to send chat to your selected provider is separate from permission to publish, delete, or spend.',
                              style: caption,
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                ChoiceChip(
                                  label: const Text('Review every message'),
                                  selected: ws.chatMode == chatModeReview,
                                  onSelected: (_) {
                                    ws.chatMode = chatModeReview;
                                    ws.save();
                                    widget.onChanged();
                                    setState(() {});
                                  },
                                ),
                                ChoiceChip(
                                  label: const Text('Send directly on Enter'),
                                  selected: ws.chatMode == chatModeDirect,
                                  onSelected: (_) {
                                    ws.chatMode = chatModeDirect;
                                    ws.save();
                                    widget.onChanged();
                                    setState(() {});
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                        color: studioCard,
                      ),
                      gap,

                      Material(
                        color: studioCard,
                        borderRadius: BorderRadius.circular(16),
                        child: ExpansionTile(
                          title: const Text('Advanced / Diagnostics'),
                          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text('Built-in engine', style: label),
                                ),
                                statusBadge(
                                  _phaseLabel(p),
                                  color: _phaseColor(p),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              ctrl.engine.lastError ??
                                  'Runs inside Creator Agent and talks directly to Google and ChatGPT. No separate server.',
                              style: small,
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: ctrl.bootstrapping
                                      ? null
                                      : () => ctrl.restartEngine(),
                                  icon: const Icon(Icons.restart_alt, size: 17),
                                  label: const Text('Restart'),
                                ),
                                TextButton.icon(
                                  onPressed: () => unawaited(
                                    _copyText(ctrl.engineLogs(), 'Engine logs'),
                                  ),
                                  icon: const Icon(Icons.copy, size: 16),
                                  label: const Text('Copy logs'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      gap,

                      Row(
                        children: [
                          TextButton.icon(
                            onPressed: () {
                              final diag = const JsonEncoder.withIndent('  ')
                                  .convert(ctrl.diagnostics());
                              unawaited(
                                _copyText(diag, 'Sanitized diagnostics'),
                              );
                            },
                            icon: const Icon(
                              Icons.bug_report_outlined,
                              size: 17,
                            ),
                            label: const Text('Copy sanitized diagnostics'),
                          ),
                          const Spacer(),
                          FilledButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Done'),
                          ),
                        ],
                      ),
                    ],
                  ),
                )),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where the selected model runs, what it costs, where messages go, and what it
/// has really done here.
String modelProofText(ModelRecords records, String model) {
  final google = model.startsWith(googlePrefix);
  final owner = google ? 'Google' : 'OpenAI';
  final at = records.lastReply(model)?.toLocal().toString().substring(0, 16);
  final last = at == null ? '' : ' Last reply: $at.';
  final proof = switch (records.proof(model)) {
    ModelProof.untried => 'Not tried yet. Send a message in Chat to check it.',
    ModelProof.answered => 'Replies work. It has not used an app tool yet.$last',
    ModelProof.usedTools => 'Replies and app tools work.$last',
    ModelProof.signedOut => 'Signed out. Sign in again above.$last',
    ModelProof.limited => 'Your plan limit was reached the last time you used it.$last',
    ModelProof.unavailable => 'Your plan does not include this model.$last',
    ModelProof.failing => 'The last reply failed.$last',
  };
  return '$proof\nRuns through ${google ? 'Google Antigravity' : 'OpenAI Codex'} on this PC, uses your '
      '${google ? 'Google' : 'ChatGPT'} plan, and sends your messages to $owner.';
}
