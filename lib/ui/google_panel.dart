import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../engine/accounts.dart';
import 'design.dart';

class GooglePanel extends StatefulWidget {
  const GooglePanel({
    super.key,
    required this.backend,
    required this.active,
    required this.select,
    required this.locked,
    this.accountChanged,
    this.showModels = true,
  });
  final AccountBackend backend;
  final String active;
  final bool locked;
  final ValueChanged<String> select;
  final bool showModels;

  /// Called after a sign-in or sign-out, so other screens list the new models.
  final VoidCallback? accountChanged;
  @override
  State<GooglePanel> createState() => _GooglePanelState();
}

class _GooglePanelState extends State<GooglePanel> {
  static const google = Account.google;
  Connection status = Connection.checking;
  final code = TextEditingController();
  SignInSession? task;
  List<String> options = [];
  bool loading = false;
  String? note;
  int tick = 0;
  bool get selected => widget.active.startsWith(googlePrefix);

  @override
  void initState() {
    super.initState();
    unawaited(refresh());
  }

  @override
  void dispose() {
    ++tick;
    widget.backend.cancelPending();
    task?.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    final t = ++tick;
    setState(() {
      status = Connection.checking;
      options = [];
      loading = false;
    });
    final value = await widget.backend.status(google);
    if (!mounted || tick != t) return;
    setState(() {
      status = value;
      loading = value == Connection.signedIn && widget.showModels;
    });
    if (loading) {
      final list = await widget.backend.googleModels();
      if (!mounted || tick != t) return;
      setState(() {
        options = list;
        loading = false;
      });
    }
  }

  void closeLogin({bool success = false}) {
    task?.dispose();
    code.clear();
    setState(() {
      task = null;
      note = success
          ? widget.showModels
                ? 'Google confirmed. Choose a model below.'
                : 'Google sign-in confirmed.'
          : null;
    });
    unawaited(refresh());
    widget.accountChanged?.call();
  }

  Future<void> signIn() async {
    if (status == Connection.signedIn) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Change Google account?'),
          content: const Text(
            'This changes the official Antigravity CLI sign-in on this Windows account. To keep the current account, cancel and select a model instead.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    ++tick;
    task?.dispose();
    final s = SignInSession(google, widget.backend);
    code.clear();
    setState(() {
      task = s;
      note = null;
    });
    s.addListener(() {
      if (!mounted || task != s) return;
      if (s.phase == SignPhase.connected) {
        scheduleMicrotask(() {
          if (mounted && task == s) closeLogin(success: true);
        });
      } else {
        setState(() {
          note = null;
        });
      }
    });
    unawaited(s.start());
  }

  void submit() {
    final value = code.text;
    code.clear();
    unawaited(task!.submit(value));
  }

  @override
  Widget build(BuildContext context) {
    final s = task;
    final signed = status == Connection.signedIn;
    final waiting = s?.phase == SignPhase.waiting;
    final current = selected
        ? widget.active.substring(googlePrefix.length)
        : null;
    return pane(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: iris, size: 19),
              const SizedBox(width: 9),
              Expanded(child: Text('Google Antigravity', style: label)),
              if (s == null)
                IconButton(
                  onPressed: refresh,
                  tooltip: 'Refresh Google models',
                  icon: const Icon(Icons.refresh, size: 18),
                ),
            ],
          ),
          Text(
            s != null
                ? 'Google sign-in'
                : switch (status) {
                    Connection.checking => 'Checking Google sign-in…',
                    Connection.signedIn =>
                      selected
                          ? 'Signed in  ·  Active'
                          : 'Signed in on this PC',
                    Connection.signedOut => 'Sign-in needed',
                    Connection.missing => 'Antigravity CLI required',
                    Connection.failed => 'Could not verify the Google session',
                  },
            style: small.copyWith(color: signed ? mint : muted),
          ),
          const SizedBox(height: 8),
          if (s != null) ...[
            if (s.phase == SignPhase.starting ||
                s.phase == SignPhase.verifying) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(
                s.phase == SignPhase.verifying
                    ? 'Verifying your code…'
                    : 'Requesting a fresh link…',
                style: small,
              ),
            ],
            if (waiting) ...[
              Text(
                '1. Open Google and choose your account.',
                style: small,
              ),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('open-google'),
                    onPressed: () {
                      try {
                        if (openProviderPage(google, s.url!)) return;
                      } catch (_) {}
                      setState(
                        () => note = 'Use Copy link to open the sign-in page in your browser.',
                      );
                    },
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('Open sign-in page'),
                  ),
                  TextButton(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: s.url.toString()),
                      );
                      if (mounted && task == s) {
                        setState(() => note = 'Link copied. Keep it private.');
                      }
                    },
                    child: const Text('Copy link'),
                  ),
                ],
              ),
              gap,
              Text(
                '2. Paste the code or callback URL from that page here. Keep it out of chat.',
                style: small,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: code,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => submit(),
                decoration: const InputDecoration(
                  labelText: 'Authorization code or URL',
                ),
              ),
              gap,
              FilledButton(
                onPressed: code.text.trim().isEmpty ? null : submit,
                child: const Text('Connect'),
              ),
            ],
            if (s.issue != null)
              Text(s.issue!, style: small.copyWith(color: amber)),
            if (s.finished)
              FilledButton(onPressed: signIn, child: const Text('Try again')),
            TextButton(
              onPressed: () => closeLogin(),
              child: const Text('Cancel sign-in'),
            ),
          ] else if (status == Connection.missing) ...[
            OutlinedButton(
              onPressed: () => openProviderPage(google, google.setup),
              child: const Text('Get Antigravity CLI'),
            ),
          ] else if (status != Connection.checking) ...[
            if (signed && widget.showModels) ...[
              Text(
                'Uses the official Google program with Creator Agent tools. Choose a Low model for the fastest everyday replies. Google plan limits apply.',
                style: caption,
              ),
              gap,
              if (loading)
                const LinearProgressIndicator()
              else if (options.isEmpty)
                Text(
                  'No models returned. Check connectivity and refresh.',
                  style: small,
                )
              else
                DropdownButtonFormField<String>(
                  key: ValueKey(widget.active),
                  initialValue: options.contains(current) ? current : null,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Antigravity model',
                  ),
                  hint: const Text(
                    'Use current sign-in · select a model',
                    overflow: TextOverflow.ellipsis,
                  ),
                  items: [
                    for (final id in options)
                      DropdownMenuItem(
                        value: id,
                        child: Text(id, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: widget.locked
                      ? null
                      : (v) {
                          if (v != null) {
                            widget.select('$googlePrefix$v');
                            setState(
                              () => note = 'Selected $v for new messages.',
                            );
                          }
                        },
                ),
              if (current != null && !loading && !options.contains(current))
                Text(
                  'Selected model unavailable. Choose another before sending.',
                  style: small,
                ),
            ],
            Wrap(
              spacing: 10,
              children: [
                if (signed)
                  TextButton(
                    onPressed: widget.locked ? null : signIn,
                    child: const Text('Sign in again'),
                  )
                else
                  FilledButton(
                    onPressed: widget.locked ? null : signIn,
                    child: const Text('Connect Antigravity'),
                  ),
                if (selected && widget.showModels)
                  TextButton(
                    onPressed: widget.locked
                        ? null
                        : () {
                            widget.select('');
                            setState(
                              () => note =
                                  'Google deselected. The CLI stays signed in.',
                            );
                          },
                    child: const Text('Stop using Google'),
                  ),
              ],
            ),
          ],
          if (note != null) Text(note!, style: small.copyWith(color: iris)),
        ],
      ),
      color: studioCard,
    );
  }
}
