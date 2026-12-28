import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../tools/browser_service.dart';
import '../tools/sign_in_sites.dart';
import 'design.dart';

/// A "Sign in to X" button inside a chat. The creator signs in by hand in an
/// ordinary browser window; the app only learns afterwards whether it worked.
class SignInCard extends StatefulWidget {
  const SignInCard({
    super.key,
    required this.client,
    required this.site,
    required this.project,
    required this.role,
    required this.saved,
    required this.onSaved,
  });

  final BrowserServiceClient client;
  final String site, project, role;

  /// Whether an earlier check found this sign-in.
  final bool saved;
  final ValueChanged<bool> onSaved;

  @override
  State<SignInCard> createState() => _SignInCardState();
}

class _SignInCardState extends State<SignInCard> {
  Timer? _timer;
  BrowserCancellation? _watchRequest;
  bool _open = false, _busy = false, _tried = false;
  String _error = '';

  String get _name => signInSites[widget.site] ?? widget.site;
  Map<String, dynamic> get _who => {
    'projectId': widget.project,
    'role': widget.role,
    'fromAgent': false,
  };

  Future<void> _start() async {
    if (_busy || _open) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    final res = await widget.client.call({
      ..._who,
      'action': 'sign_in',
      'site': widget.site,
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      _open = res['ok'] == true && res['signInOpen'] == true;
      if (!_open)
        _error =
            res['error']?.toString() ?? 'The sign-in window could not open.';
    });
    if (_open)
      _timer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(_watch()),
      );
  }

  Future<void> _watch() async {
    if (_busy || !_open) return;
    _busy = true;
    final cancellation = _watchRequest = BrowserCancellation();
    try {
      final status = await widget.client.callCancellable({
        ..._who,
        'action': 'status',
      }, cancellation: cancellation);
      if (!mounted || cancellation.isCancelled) return;
      if (status['ok'] != true || status['signInOpen'] == true) return;
      _timer?.cancel();
      final check = await widget.client.call({
        ..._who,
        'action': 'signed_in',
        'site': widget.site,
      });
      if (!mounted) return;
      widget.onSaved(check['signedIn'] == true);
      setState(() {
        _open = false;
        _tried = true;
      });
    } finally {
      _watchRequest = null;
      _busy = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _watchRequest?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final saved = widget.saved && !_open;
    final text = _error.isNotEmpty
        ? _error
        : _open
        ? 'Sign in to the account you want in the window that opened, then close it.'
        : saved
        ? 'Saved on this PC for your browser. You will not be asked again while this sign-in is saved. To resume browser work, choose Release control in the Browser pane.'
        : _tried
        ? 'No $_name sign-in was found. Try again and close the window after you are signed in.'
        : 'Opens a normal browser window. You type your password there, not in this chat.';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 460),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          color: tone(0xFCFFFFFF, 0xF02A2F3A),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  saved ? Icons.check_circle_rounded : Icons.login_rounded,
                  size: 17,
                  color: saved ? mint : ink,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    saved ? 'Signed in to $_name' : 'Sign in to $_name',
                    style: label.copyWith(fontSize: 14),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              text,
              style: small.copyWith(color: _error.isNotEmpty ? coral : muted),
            ),
            const SizedBox(height: 10),
            if (saved)
              TextButton(
                onPressed: _busy ? null : _start,
                child: const Text('Use another account'),
              )
            else
              FilledButton.icon(
                onPressed: _busy || _open ? null : _start,
                icon: _open || _busy
                    ? const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    : const Icon(Icons.open_in_new_rounded, size: 15),
                label: Text(_open ? 'Waiting for you' : 'Sign in to $_name'),
              ),
          ],
        ),
      ),
    );
  }
}
