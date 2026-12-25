part of 'main.dart';

extension _Video on _DeskState {
  Future<void> showFolder() async {
    await Directory(LocalCut.folder).create(recursive: true);
    await Process.start('${Platform.environment["SystemRoot"]}\\explorer.exe', [
      Directory(LocalCut.folder).absolute.path.replaceAll('/', '\\'),
    ]);
  }

  Future<void> video() async {
    if (cut != null) {
      cuts();
      return;
    }
    if (!LocalCut.available) {
      tell('FFmpeg and FFprobe are required for local rendering on Windows.');
      return;
    }
    try {
      final files = await LocalCut.choose();
      if (files.isEmpty || !mounted) return;
      if (files.length > 8) {
        tell('Choose up to eight clips.');
        return;
      }
      int seconds = 45;
      final ok = await panel<bool>(
        'Assemble a Short',
        (c, u) => [
          const Text(
            'Assembles approved local clips into a vertical 720×1280 MP4. Each clip contributes its opening section up to an equal share of the duration.',
            style: small,
          ),
          gap,
          for (int i = 0; i < files.length; i++)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${i + 1}. ${files[i].split(Platform.pathSeparator).last}',
                  ),
                ),
                action(
                  Icons.arrow_upward,
                  'Earlier',
                  i == 0
                      ? null
                      : () => u(() {
                          files.insert(i - 1, files.removeAt(i));
                        }),
                ),
                action(
                  Icons.arrow_downward,
                  'Later',
                  i == files.length - 1
                      ? null
                      : () => u(() {
                          files.insert(i + 1, files.removeAt(i));
                        }),
                ),
              ],
            ),
          gap,
          Text('Maximum length · $seconds seconds'),
          Slider(
            min: 5,
            max: 60,
            divisions: 11,
            value: seconds.toDouble(),
            onChanged: (v) => u(() => seconds = v.toInt()),
          ),
          const Text(
            'Originals stay untouched. Keep Creator Agent open during export.',
            style: caption,
          ),
          gap,
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Export locally'),
          ),
        ],
      );
      if (ok != true || !mounted || cut != null) return;
      final key = thread;
      final activeProj = project;
      final job = LocalCut();
      cut = job;
      ws.add(
        key,
        'Rendering ${files.length} clip${files.length == 1 ? "" : "s"} locally with FFmpeg…',
        source: 'Video export',
        origin: 'local',
      );
      refresh();
      try {
        final out = await job.render(
          files,
          Directory(LocalCut.folder),
          seconds: seconds,
        );
        if (!mounted) return;
        final fname = File(out).uri.pathSegments.last;
        Data? art;
        if (activeProj != null) {
          art = ws.addArtifact(
            projectId: activeProj['id'].toString(),
            role: 5,
            kind: 'video',
            title: fname,
            path: out,
            summary: 'Rendered vertical Short (${seconds}s max)',
          );
        }
        ws.add(
          key,
          'Rendered playable MP4 · $fname',
          source: 'Video export',
          origin: 'local',
          artifactId: art?['id']?.toString(),
        );
        tell('Export ready in Local video → Open exports.');
      } catch (e) {
        if (mounted) {
          ws.add(
            key,
            e is StateError
                ? e.message
                : 'Export failed. Check clip formats and disk space.',
            source: 'Video export',
            origin: 'local',
            state: 'error',
          );
        }
      } finally {
        cut = null;
        if (mounted) refresh();
      }
    } catch (_) {
      tell('Could not open the Windows file picker.');
    }
  }

  void cuts() {
    panel<void>(
      'Local video',
      (c, u) => [
        if (cut == null)
          choose(
            c,
            'Assemble a Short',
            'Choose 1–8 local clips. No uploads.',
            Icons.movie_creation_outlined,
            video,
          )
        else
          choose(
            c,
            'Cancel export',
            'A local FFmpeg render is running.',
            Icons.stop_circle_outlined,
            () => cut?.cancel(),
          ),
        choose(
          c,
          'Open exports',
          'Show output folder in Windows Explorer',
          Icons.folder_open,
          showFolder,
        ),
      ],
    );
  }
}
