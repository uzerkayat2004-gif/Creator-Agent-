import 'dart:convert';
import 'dart:io';

import '../platform/runtime_paths.dart';

typedef FoundNumber = ({int value, bool rounded, String line});

/// Reads the text in a picture with the reader built into Windows. The picture
/// stays on this PC and no AI is used.
class ScreenshotNumbers {
  static Future<String> readText(String path) async {
    if (!Platform.isWindows) throw StateError('Reading a screenshot works on the PC app only.');
    const script = r'''
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Add-Type -AssemblyName System.Runtime.WindowsRuntime
[void][Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
[void][Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
[void][Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics, ContentType = WindowsRuntime]
$task = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
  $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
function Wait($op, $type) { $t = $task.MakeGenericMethod($type).Invoke($null, @($op)); [void]$t.Wait(20000); $t.Result }
$file = Wait ([Windows.Storage.StorageFile]::GetFileFromPathAsync($env:CA_PICTURE)) ([Windows.Storage.StorageFile])
$stream = Wait ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
$decoder = Wait ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
$bitmap = Wait ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
if (-not $engine) { throw 'No reader language is installed.' }
$result = Wait ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
$result.Lines | ForEach-Object { $_.Text }
''';
    final res = await Process.run(
      RuntimePaths.windowsPowerShell,
      ['-NoProfile', '-NonInteractive', '-Command', script],
      environment: {'CA_PICTURE': path.replaceAll('/', r'\')},
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(const Duration(seconds: 45));
    if (res.exitCode != 0) throw StateError('Windows could not read this picture.');
    return '${res.stdout}'.trim();
  }

  /// Every whole number that could be a count, in reading order. Dates, times,
  /// years and percentages are left out. The creator picks the right one.
  static List<FoundNumber> find(String text) {
    final found = <FoundNumber>[];
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      final number = RegExp(
        r'(?<![\w.,:/+\-])(\d{1,3}(?:[,\u00A0 ]\d{3})+|\d+(?:[.,]\d{1,2})?)\s?([KkMm](?![\w]))?(?![\w%:/]|[.,\-]\d|\s?%)',
      );
      for (final m in number.allMatches(line)) {
        final unit = m[2]?.toLowerCase();
        final grouped = RegExp(r'^\d{1,3}(?:[,\u00A0 ]\d{3})+$').hasMatch(m[1]!);
        if (unit == null && !grouped && m[1]!.contains(RegExp('[.,]'))) continue;
        final digits = grouped ? m[1]!.replaceAll(RegExp(r'[,\u00A0 ]'), '') : m[1]!.replaceAll(',', '.');
        final amount = double.tryParse(digits);
        if (amount == null) continue;
        final value = (amount * (unit == 'k' ? 1000 : unit == 'm' ? 1000000 : 1)).round();
        if (unit == null && !grouped && value >= 1990 && value <= 2100 && _dated.hasMatch(line)) continue;
        if (found.any((f) => f.value == value)) continue;
        found.add((value: value, rounded: unit != null, line: line));
      }
    }
    return found;
  }

  static final _dated = RegExp(
    r'\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b|©|copyright',
    caseSensitive: false,
  );
}
