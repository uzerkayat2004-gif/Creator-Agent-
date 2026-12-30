import 'dart:io';

import 'package:creator_agent/tools/creator_toolkit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Stopping the job terminates media descendants before they write',
    () async {
      final root = (Directory('build')..createSync()).createTempSync('cancel ');
      addTearDown(() => root.deleteSync(recursive: true));
      final script = File('${root.path}/worker.py')
        ..writeAsStringSync("""
import pathlib, subprocess, sys
sys.stdin.read()
p = subprocess.Popen([sys.executable, '-c',
    "import pathlib,time; pathlib.Path('started').touch(); time.sleep(2); pathlib.Path('late').touch()"],
    cwd=pathlib.Path(__file__).parent)
p.wait()
""");
      final toolkit = CreatorToolkit(
        dataDir: root.absolute.path,
        scriptOverride: script.absolute.path,
      );
      var current = true;
      final task = toolkit.withWorkPriority(
        false,
        () => toolkit.invoke(
          'timeline_render',
          const {},
          timeout: const Duration(seconds: 8),
        ),
        isCurrent: () => current,
      );
      for (
        var i = 0;
        i < 100 && !File('${root.path}/started').existsSync();
        ++i
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(File('${root.path}/started').existsSync(), isTrue);
      current = false;
      expect((await task)['code'], 'cancelled');
      await Future<void>.delayed(const Duration(milliseconds: 2200));
      expect(File('${root.path}/late').existsSync(), isFalse);
    },
  );
}
