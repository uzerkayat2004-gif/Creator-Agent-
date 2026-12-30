import 'package:material_ui/material_ui.dart';

import '../engine/research/treg_client.dart';

/// Treg Free's connection in Research sources. The token is typed into a masked
/// field, kept in the secret vault and never shown again.
class TregSettingsCard extends StatefulWidget {
  const TregSettingsCard({super.key, required this.client});

  final TregClient client;

  @override
  State<TregSettingsCard> createState() => _TregSettingsCardState();
}

class _TregSettingsCardState extends State<TregSettingsCard> {
  final _token = TextEditingController();
  bool _editing = false;
  bool _testing = false;
  String? _message;

  TregClient get client => widget.client;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  void _save() {
    final problem = client.connect(_token.text);
    setState(() {
      _message = problem ?? 'Token saved. Test it to verify the connection.';
      if (problem == null) {
        _editing = false;
        _token.clear();
      }
    });
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _message = null;
    });
    final result = await client.test();
    if (!mounted) return;
    setState(() {
      _testing = false;
      _message = result.status.answered
          ? 'Treg connection checked.'
          : result.reason ?? 'Treg could not be checked.';
    });
  }

  static String _time(DateTime value) {
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final connected = client.connected;
    final status = !connected
        ? 'Not connected'
        : client.paused != null
        ? 'Paused'
        : client.lastVerified != null
        ? 'Connected'
        : 'Saved, not verified';
    final usage = client.quota.status();
    final problem = client.paused ?? client.lastError;
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 28),
        Text(
          'Treg Free · $status',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 6),
        const Text(
          'Public Instagram, X, LinkedIn, Facebook and Threads lookups, using free endpoints only.',
        ),
        if (connected) ...[
          const SizedBox(height: 8),
          Text(
            client.lastVerified == null
                ? 'Last verified read: never'
                : 'Last verified read: ${_time(client.lastVerified!)}',
            style: small,
          ),
          Text(
            'Left today (estimated): ${usage.remaining} lookups, ${usage.socialRemaining} social, ${usage.hourRemaining} this hour. Resets ${_time(usage.resetsAt)}.',
            style: small,
          ),
          Text(
            'Counted on this device. Treg’s shared free capacity can run out sooner.',
            style: small,
          ),
        ],
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              problem,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_message!),
          ),
        const SizedBox(height: 10),
        if (_editing) ...[
          TextField(
            key: const ValueKey('treg-token-input'),
            controller: _token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Treg token'),
            onChanged: (_) => setState(() {}),
          ),
          FilledButton(
            onPressed: _token.text.trim().isEmpty ? null : _save,
            child: const Text('Save Treg token'),
          ),
          TextButton(
            onPressed: () => setState(() {
              _editing = false;
              _token.clear();
            }),
            child: const Text('Cancel'),
          ),
        ] else if (!connected)
          FilledButton.icon(
            onPressed: () => setState(() => _editing = true),
            icon: const Icon(Icons.key_outlined),
            label: const Text('Add Treg token'),
          )
        else ...[
          FilledButton.icon(
            onPressed: _testing ? null : _test,
            icon: const Icon(Icons.sync),
            label: const Text('Test Treg (uses one lookup)'),
          ),
          OutlinedButton.icon(
            onPressed: () => setState(() => _editing = true),
            icon: const Icon(Icons.key_outlined),
            label: const Text('Replace Treg token'),
          ),
          OutlinedButton.icon(
            onPressed: () => setState(() {
              client.remove();
              _message = 'Treg disconnected.';
            }),
            icon: const Icon(Icons.link_off_outlined),
            label: const Text('Remove Treg token'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Allow scheduled checks to use Treg'),
            subtitle: const Text('Off means manual research only'),
            value: client.scheduledEnabled,
            onChanged: (value) =>
                setState(() => client.setScheduledEnabled(value)),
          ),
          TextFormField(
            key: const ValueKey('treg-daily-limit'),
            initialValue: client.quota.userDailyCap?.toString() ?? '',
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'My daily limit (optional)',
            ),
            onChanged: (value) => setState(
              () => client.quota.userDailyCap = int.tryParse(value.trim()),
            ),
          ),
        ],
      ],
    );
  }
}
