import 'dart:convert';
import 'dart:io';

/// Offline vertical cut. Input files come only from an explicit Windows picker.
class LocalCut {
  Process? _running;
  bool cancelled = false;
  static String? binary(String name) {
    if (!Platform.isWindows) return null;
    final env = Platform.environment;
    for (final dir in [
      '${env["ProgramData"]}\\chocolatey\\lib\\ffmpeg\\tools\\ffmpeg\\bin',
      ...(env['PATH'] ?? '').split(';'),
    ]) {
      if (!RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(dir)) continue;
      final file = File('$dir\\$name.exe');
      if (file.existsSync()) return file.path;
    }
    return null;
  }

  static bool get available =>
      binary('ffmpeg') != null && binary('ffprobe') != null;
  static String get folder =>
      '${Platform.environment["LOCALAPPDATA"]}/CreatorAgent/Exports';
  static Future<List<String>> choose() async {
    const script = r'''
Add-Type -AssemblyName System.Windows.Forms
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$picker = [System.Windows.Forms.OpenFileDialog]::new()
$picker.Title='Choose up to eight video clips for Creator Agent'
$picker.Filter='Video files|*.mp4;*.mov;*.m4v;*.mkv;*.webm'
$picker.Multiselect=$true
if ($picker.ShowDialog() -eq 'OK') {foreach($f in $picker.FileNames){[Console]::WriteLine($f)}}
$picker.Dispose()
''';
    final sys = Platform.environment['SystemRoot'];
    final r = await Process.run(
      '$sys\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-STA',
        '-WindowStyle',
        'Hidden',
        '-Command',
        script,
      ],
      stdoutEncoding: utf8,
    );
    if (r.exitCode != 0) throw StateError('File picker unavailable.');
    return const LineSplitter()
        .convert(r.stdout)
        .where((p) => p.isNotEmpty)
        .toList();
  }

  void cancel() {
    cancelled = true;
    _running?.kill();
  }

  Future<String> run(String name, List<String> args) async {
    if (cancelled) throw StateError('Export cancelled.');
    final proc = _running = await Process.start(binary(name)!, args);
    final out = proc.stdout.transform(utf8.decoder).join();
    final err = proc.stderr.drain<void>();
    if (cancelled) proc.kill();
    final code = await proc.exitCode.timeout(
      const Duration(minutes: 6),
      onTimeout: () {
        proc.kill();
        return -1;
      },
    );
    await err;
    final result = await out;
    _running = null;
    if (cancelled) throw StateError('Export cancelled.');
    if (code != 0) {
      throw StateError(
        'Could not read or render the selected video. Check its format and free space.',
      );
    }
    return result;
  }

  Future<String> render(
    List<String> files,
    Directory destination, {
    int seconds = 45,
  }) async {
    if (!available ||
        files.isEmpty ||
        files.length > 8 ||
        seconds < 1 ||
        seconds > 60) {
      throw StateError(
        'Choose one to eight clips and a length of 1–60 seconds.',
      );
    }
    final inputs = <String>[], filters = <String>[];
    for (int i = 0; i < files.length; i++) {
      final path = files[i];
      if (!RegExp(
            r'^[A-Za-z]:[\\/].+\.(mov|mp4|m4v|webm|mkv)$',
            caseSensitive: false,
          ).hasMatch(path) ||
          !File(path).existsSync()) {
        throw StateError('Choose only local video files.');
      }
      final info = jsonDecode(
        await run('ffprobe', [
          '-v',
          'error',
          '-protocol_whitelist',
          'file',
          '-show_entries',
          'format=duration:stream=codec_type',
          '-of',
          'json',
          path,
        ]),
      );
      final duration = double.tryParse(info['format']?['duration'] ?? '') ?? 0;
      if (!duration.isFinite || duration <= 0) {
        throw StateError('Could not determine clip length.');
      }
      final length = duration
          .clamp(0.0, seconds / files.length)
          .toStringAsFixed(3);
      final sound = (info['streams'] as List).any(
        (s) => s['codec_type'] == 'audio',
      );
      inputs.addAll(['-protocol_whitelist', 'file', '-t', length, '-i', path]);
      filters.add(
        '[$i:v:0]scale=720:1280:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=720:1280:(ow-iw)/2:(oh-ih)/2:color=0x15171f,setsar=1,fps=30,format=yuv420p,setpts=PTS-STARTPTS[v$i]',
      );
      final audio = sound
          ? '[$i:a:0]aresample=48000,aformat=channel_layouts=stereo,apad'
          : 'anullsrc=r=48000:cl=stereo';
      filters.add('$audio,atrim=duration=$length,asetpts=PTS-STARTPTS[a$i]');
    }
    filters.add(
      '${List.generate(files.length, (i) => "[v$i][a$i]").join()}concat=n=${files.length}:v=1:a=1[v][a]',
    );
    await destination.create(recursive: true);
    final output = File(
      '${destination.path}/Short-${DateTime.now().microsecondsSinceEpoch}.mp4',
    );
    try {
      await run('ffmpeg', [
        '-v',
        'error',
        '-nostdin',
        '-n',
        ...inputs,
        '-filter_complex',
        filters.join(';'),
        '-map',
        '[v]',
        '-map',
        '[a]',
        '-t',
        '$seconds',
        '-c:v',
        'libx264',
        '-threads',
        '3',
        '-preset',
        'veryfast',
        '-crf',
        '20',
        '-c:a',
        'aac',
        '-movflags',
        '+faststart',
        output.path,
      ]);
      return output.path;
    } catch (_) {
      if (await output.exists()) await output.delete();
      rethrow;
    }
  }
}
