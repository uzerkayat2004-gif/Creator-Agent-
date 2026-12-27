import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../engine/accounts.dart';
import 'google_panel.dart';
import '../engine/agent_controller.dart';
import 'design.dart';
import '../engine/model_record.dart';
import '../data/workspace.dart';
import 'smooth_scroll.dart';

/// Models control panel.
///
/// Keeps provider sign-in and the last successful reply separate.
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

  @override
  void initState() {
    super.initState();
    ctrl.addListener(_onCtrlUpdate);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refreshAll());
    });
  }

  @override
  void dispose() {
    ctrl.removeListener(_onCtrlUpdate);
    _login?.dispose();
    // The Google panel below has already stopped any check it was running,
    // so ask again for the message box's model list.
    unawaited(ctrl.refreshStatus());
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

  void _startOpenAiLogin() {
    _login?.dispose();
    final session = SignInSession(Account.codex, widget.backend);
    session.addListener(() {
      if (!mounted || _login != session) return;
      setState(() {
        if (session.finished) {
          _loginNotice = session.phase == SignPhase.connected
              ? 'Signed in. ChatGPT is available for sending.'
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
    final auth = ctrl.authStatus;
    final hasAnyAuth = auth?.hasOpenAi == true || auth?.hasGoogle == true;
    final login = _login;
    final openAiLoginActive = login != null && !login.finished;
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
                          'AI accounts',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.5,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text('Connect and check ChatGPT and Google', style: small),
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
                      // Provider sign-in and status.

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
                          accountChanged: () => unawaited(_refreshAll()),
                          active: ctrl.activeModel,
                          locked: ctrl.activeRunCount > 0 || openAiLoginActive,
                          showModels: false,
                          select: (_) {},
                        ),
                        gap,
                      ],
                      // Last successful request (distinct from sign-in).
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

                      Row(
                        children: [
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
