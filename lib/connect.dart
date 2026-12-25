import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'accounts.dart';
import 'google_panel.dart';
import 'agent_controller.dart';
import 'design.dart';
import 'openclaw_client.dart';
import 'openclaw_secrets.dart';
import 'workspace.dart';

/// Models & OpenClaw Gateway control panel.
///
/// Clearly separates:
/// 1. OpenClaw Gateway health (app-owned isolated loopback process)
/// 2. Provider auth inside Creator Agent's isolated OpenClaw profile
/// 3. Model selection & availability (never conflated with sign-in)
/// 4. Last successful inference timestamp & route
///
/// Google Antigravity CLI is preserved cleanly as an unmodified local tool and
/// is never proxied or fed into OpenClaw OAuth.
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
  bool openAiLoginActive = false;
  int _loginEpoch = 0;
  Process? _openAiProc;
  Uri? _loginUrl;
  String? _deviceCode;
  String? _loginNotice;
  late TextEditingController _modelField;

  @override
  void initState() {
    super.initState();
    _modelField = TextEditingController(text: ctrl.activeModel);
    ctrl.addListener(_onCtrlUpdate);
    unawaited(_refreshAll());
  }

  @override
  void dispose() {
    ctrl.removeListener(_onCtrlUpdate);
    ++_loginEpoch;
    _openAiProc?.kill();
    ctrl.runtime.loginJob.close();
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

  String _phaseLabel(GatewayPhase p) => switch (p) {
    GatewayPhase.connected => 'Connected',
    GatewayPhase.starting => 'Starting…',
    GatewayPhase.connecting => 'Connecting…',
    GatewayPhase.reconnecting => 'Reconnecting…',
    GatewayPhase.portConflict => 'Port conflict',
    GatewayPhase.runtimeMissing => 'Runtime missing',
    GatewayPhase.authFailed => 'Auth mismatch',
    GatewayPhase.offline => 'Offline',
    GatewayPhase.stopped => 'Stopped',
  };

  Color _phaseColor(GatewayPhase p) => switch (p) {
    GatewayPhase.connected => mint,
    GatewayPhase.starting ||
    GatewayPhase.connecting ||
    GatewayPhase.reconnecting => amber,
    GatewayPhase.portConflict || GatewayPhase.authFailed => coral,
    _ => muted,
  };

  Future<void> _startOpenAiDeviceLogin() async {
    ++_loginEpoch;
    _openAiProc?.kill();
    ctrl.runtime.loginJob.close();
    final epoch = _loginEpoch;
    setState(() {
      openAiLoginActive = true;
      _loginUrl = null;
      _deviceCode = null;
      _loginNotice = 'Starting official OpenClaw ChatGPT/Codex device sign-in (isolated profile)…';
    });
    try {
      final p = await ctrl.runtime.startIsolatedOpenAiDeviceLogin();
      if (!mounted || epoch != _loginEpoch) {
        p.kill();
        return;
      }
      _openAiProc = p;
      var buf = '';
      void parseChunk(String chunk) {
        if (!mounted || epoch != _loginEpoch) return;
        buf += chunk;
        if (buf.length > 16384) buf = buf.substring(buf.length - 16384);
        final cleanText = buf.replaceAll(
          RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]'),
          '',
        );
        for (final hit in RegExp(
          r'https://auth\.openai\.com[^\s]+',
        ).allMatches(cleanText)) {
          final u = Uri.tryParse(hit.group(0)!.trim());
          if (u != null && u.scheme == 'https' && u.host == 'auth.openai.com') {
            _loginUrl = u;
            break;
          }
        }
        final codeHit = RegExp(r'\b([A-Z0-9]{4}-[A-Z0-9]{4,6})\b')
            .firstMatch(cleanText);
        if (codeHit != null) _deviceCode = codeHit.group(1);
        setState(() {});
      }

      final outs = Future.wait([
        p.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .forEach(parseChunk),
        p.stderr
            .transform(const Utf8Decoder(allowMalformed: true))
            .forEach(parseChunk),
      ]);
      final exit = await p.exitCode;
      await outs;
      if (!mounted || epoch != _loginEpoch) return;
      _openAiProc = null;
      ctrl.runtime.loginJob.close();
      _loginUrl = null;
      _deviceCode = null;
      setState(() {
        openAiLoginActive = false;
        _loginNotice = exit == 0
            ? 'Login finished. Check the verified account and select an OpenAI model below.'
            : 'Device sign-in did not complete (exit $exit). Your regular Codex CLI was not modified.';
      });
      await _refreshAll();
    } catch (e) {
      if (!mounted || epoch != _loginEpoch) return;
      setState(() {
        openAiLoginActive = false;
        _loginNotice = SecretVault.redact('Could not start device login: $e');
      });
    }
  }

  void _cancelOpenAiLogin() {
    ++_loginEpoch;
    _openAiProc?.kill();
    ctrl.runtime.loginJob.close();
    _openAiProc = null;
    setState(() {
      openAiLoginActive = false;
      _loginUrl = null;
      _deviceCode = null;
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
    final models = ctrl.availableModels;
    final openAiDefault = auth?.defaultModel ?? '';
    final openAiRef =
        openAiDefault.startsWith('openai/') ||
            openAiDefault.startsWith('openai-codex/')
        ? openAiDefault
        : models
              .where(
                (m) => m.provider == 'openai' || m.provider == 'openai-codex',
              )
              .firstOrNull
              ?.ref;
    final lastOk = ws.data['lastSuccessfulModelAt'] as String?;
    final lastRoute = ws.data['lastSuccessfulRoute'] as String?;
    final hasAnyAuth = auth?.hasOpenAi == true;
    final googleActive = ctrl.activeModel.startsWith(googlePrefix);
    final verified =
        lastOk != null &&
        lastRoute ==
            (ctrl.activeModel.isEmpty ? 'OpenClaw default' : ctrl.activeModel);

    return Dialog(
      backgroundColor: shade,
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: line),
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
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Models & OpenClaw Gateway',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.5,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Local engine · approved messages go to your provider',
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
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 1. OpenClaw Gateway health
                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    '1 · OpenClaw Gateway',
                                    style: label,
                                  ),
                                ),
                                statusBadge(
                                  _phaseLabel(p),
                                  color: _phaseColor(p),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Loopback 127.0.0.1:${ctrl.runtime.port}'
                              '${ctrl.client.serverVersion != null ? ' · OpenClaw ${ctrl.client.serverVersion}' : ''}'
                              '${ctrl.client.negotiatedProtocol != null ? ' · Protocol v${ctrl.client.negotiatedProtocol}' : ''}',
                              style: small,
                            ),
                            if (ctrl.client.lastError != null &&
                                p != GatewayPhase.connected) ...[
                              const SizedBox(height: 6),
                              Text(
                                ctrl.client.lastError!,
                                style: small.copyWith(color: amber),
                              ),
                            ],
                            if (ctrl.runtimeDiagnostic != null) ...[
                              const SizedBox(height: 4),
                              Text(ctrl.runtimeDiagnostic!, style: caption),
                            ],
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                if (p != GatewayPhase.connected)
                                  FilledButton.icon(
                                    onPressed: ctrl.bootstrapping
                                        ? null
                                        : () => ctrl.start(),
                                    icon: const Icon(
                                      Icons.play_arrow_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('Start / Connect'),
                                  )
                                else ...[
                                  OutlinedButton.icon(
                                    onPressed: () => ctrl.reconnect(),
                                    icon: const Icon(
                                      Icons.sync_rounded,
                                      size: 17,
                                    ),
                                    label: const Text('Reconnect'),
                                  ),
                                  TextButton.icon(
                                    onPressed: () => ctrl.stopOwnedGateway(),
                                    icon: const Icon(
                                      Icons.stop_circle_outlined,
                                      size: 17,
                                    ),
                                    label: const Text('Stop owned'),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                        color: const Color(0xFFF5F5F6),
                      ),
                      gap,

                      // 2. Provider auth (separate from Gateway health!)
                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    '2 · ChatGPT / Codex',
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
                              hasAnyAuth
                                  ? 'OpenAI account connected to this workspace.'
                                  : auth?.rawSummary ?? 'Checking Creator Agent’s isolated OpenClaw profile…',
                              style: small,
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Uses an isolated OpenClaw profile — never modifies your regular ~/.openclaw or terminal Codex login.',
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
                              if (_deviceCode != null)
                                Wrap(
                                  spacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    SelectableText(
                                      _deviceCode!,
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 2,
                                      ),
                                    ),
                                    TextButton.icon(
                                      onPressed: () => _copyText(
                                        _deviceCode!,
                                        'Device code',
                                      ),
                                      icon: const Icon(Icons.copy, size: 15),
                                      label: const Text('Copy code'),
                                    ),
                                  ],
                                ),
                              if (_loginUrl != null)
                                TextButton.icon(
                                  onPressed: () {
                                    if (!openProviderPage(
                                      Account.codex,
                                      _loginUrl!,
                                    )) {
                                      unawaited(
                                        _copyText(
                                          _loginUrl.toString(),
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
                                  if (hasAnyAuth && openAiRef != null)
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
                                        : _startOpenAiDeviceLogin,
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
                        color: const Color(0xFFF5F5F6),
                      ),
                      gap,

                      if (Platform.isWindows) ...[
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
                            const Text('Thinking speed', style: label),
                            const SizedBox(height: 4),
                            const Text(
                              'Auto matches reasoning effort to your message: Fast for quick replies and greetings, Balanced for scripts/drafts, Deep for research and strategy.',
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
                        color: const Color(0xFFF5F5F6),
                      ),
                      gap,
                      // 3. Model availability & selection
                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    '3 · Model Selection',
                                    style: label,
                                  ),
                                ),
                                statusBadge(
                                  !ctrl.isConnected
                                      ? 'Gateway offline'
                                      : models.isEmpty
                                      ? (googleActive
                                            ? 'Antigravity'
                                            : 'No Gateway models listed')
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
                              const Text(
                                'Using the Google model selected above. Choose a different route to switch away from Antigravity.',
                                style: small,
                              )
                            else if (hasAnyAuth &&
                                ctrl.isConnected &&
                                models.isEmpty)
                              Text(
                                'Signed in, but no models are currently advertised by the Gateway. Check plan quota or model access.',
                                style: small.copyWith(color: amber),
                              )
                            else
                              const Text(
                                'Leave blank for the Gateway default model, or pick an exact provider/model ID. No silent paid fallback.',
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
                                labelText: 'Model ref (optional)',
                                hintText:
                                    auth?.defaultModel ?? 'Gateway default',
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
                                            child: Text('Gateway default'),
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
                        color: const Color(0xFFF5F5F6),
                      ),
                      gap,

                      // 4. Last successful request (distinct from sign-in!)
                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    '4 · Last Successful Request',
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
                              lastOk != null
                                  ? '${lastRoute ?? 'OpenClaw'} · ${lastOk.substring(0, lastOk.length > 19 ? 19 : lastOk.length).replaceFirst('T', ' ')}'
                                  : 'Send a prompt in Chat to verify end-to-end OpenClaw inference.',
                              style: small,
                            ),
                          ],
                        ),
                        color: const Color(0xFFF5F5F6),
                      ),
                      gap,

                      // Chat sending consent mode
                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Chat sending preference', style: label),
                            const SizedBox(height: 4),
                            const Text(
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
                        color: const Color(0xFFF5F5F6),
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
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
