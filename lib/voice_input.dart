import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Offline Windows microphone dictation powered by built-in
/// `System.Speech.Recognition` (zero API keys, zero extra installs).
class LocalDictation {
  Process? _proc;
  bool get isListening => _proc != null;

  /// Listen for a single spoken phrase (up to [maxSeconds]) and return the
  /// recognized text, or `null` if cancelled/silent/unavailable.
  Future<String?> listenOnce({int maxSeconds = 15}) async {
    if (!Platform.isWindows || _proc != null) return null;
    final script = '''
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(\$false)
try {
  Add-Type -AssemblyName System.Speech
  \$rec = New-Object System.Speech.Recognition.SpeechRecognitionEngine
  \$rec.LoadGrammar((New-Object System.Speech.Recognition.DictationGrammar))
  \$rec.SetInputToDefaultAudioDevice()
  \$rec.EndSilenceTimeout = [TimeSpan]::FromMilliseconds(1200)
  \$rec.InitialSilenceTimeout = [TimeSpan]::FromSeconds(8)
  \$res = \$rec.Recognize([TimeSpan]::FromSeconds($maxSeconds))
  if (\$res -and \$res.Text) { [Console]::Out.Write(\$res.Text) }
  \$rec.Dispose()
} catch {
  [Console]::Error.Write(\$_.Exception.Message)
  exit 2
}
''';
    final sys = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    try {
      final proc = await Process.start(
        '$sys\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
        ['-NoProfile', '-NonInteractive', '-STA', '-Command', script],
      );
      _proc = proc;
      final outFuture = proc.stdout.transform(utf8.decoder).join();
      final errFuture = proc.stderr.transform(utf8.decoder).join();
      final exit = await proc.exitCode.timeout(
        Duration(seconds: maxSeconds + 4),
        onTimeout: () {
          proc.kill();
          return -1;
        },
      );
      final out = (await outFuture).trim();
      await errFuture;
      _proc = null;
      if (exit != 0 || out.isEmpty) return null;
      return out;
    } catch (_) {
      _proc = null;
      return null;
    }
  }

  void stop() {
    _proc?.kill();
    _proc = null;
  }
}
