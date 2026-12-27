// Manual integration probe. Never logs a URL, token, device code or account.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:creator_agent/engine/accounts.dart';

void main() {
  for (final account in Account.values) {
    test('real ${account.name} status and fresh login challenge', () async {
      final root = Directory.systemTemp.createTempSync('creator-login-test-');
      addTearDown(() => root.deleteSync(recursive: true));
      final backend = AccountBackend(testHome: root.path);
      final before = await backend.status(account);
      if (account == Account.google && before == Connection.signedIn) {
        expect((await backend.googleModels()).isNotEmpty, true);
        return;
      }
      expect(before, Connection.signedOut);

      final session = SignInSession(account, backend);
      final event = Completer<void>();
      session.addListener(() {
        if (!event.isCompleted) event.complete();
      });
      final running = session.start();
      try {
        await event.future.timeout(const Duration(seconds: 36));
        expect(session.phase, SignPhase.waiting);
        expect(session.ready, true);
      } finally {
        session.dispose();
        await running.timeout(const Duration(seconds: 5));
      }
      expect(await backend.status(account), before);
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
