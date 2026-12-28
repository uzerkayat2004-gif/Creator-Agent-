import 'dart:io';

import 'package:creator_agent/data/workspace.dart';
import 'package:creator_agent/engine/production/timeline.dart';
import 'package:creator_agent/engine/production/timeline_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'private_work_support.dart';
import 'production_ops_test.dart' show reaction;

/// The real job, the real toolkit and real FFmpeg. Only the clips are synthetic.
class RealToolkit extends WorkToolkit {
  RealToolkit(super.root);
  static const real = {'timeline_render', 'timeline_check', 'media_probe'};
  final replies = <String, List<Data>>{};
  @override
  Future<Data> invoke(
    String tool,
    Data args, {
    String? projectId,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    calls.add(tool);
    if (!real.contains(tool)) throw StateError('Unexpected tool $tool');
    final result = await invokeReal(
      tool,
      args,
      projectId: projectId,
      timeout: timeout,
    );
    (replies[tool] ??= []).add(result);
    return result;
  }
}

void main() {
  test('a chat revision renders, checks and undoes with real media', () async {
    final root = (Directory(
      'build',
    )..createSync()).createTempSync('joined job ').absolute;
    final p = WorkProfile(root)..close();
    final toolkit = RealToolkit(root.path);
    p
      ..toolkit = toolkit
      ..open();
    addTearDown(() {
      p.close();
      root.deleteSync(recursive: true);
    });
    final ffmpeg = Platform.environment['CREATOR_AGENT_FFMPEG'] ?? 'ffmpeg';
    final project = p.ws.create('Private cuts', 'History', 0);
    final item = p.ws.startBrief(project, 'First cut').id;
    final store = TimelineStore(toolkit.workspaceOutputDir(project['id']));
    final base = reaction();
    final hashes = <String, String>{};
    for (final (i, asset) in base.assets.indexed) {
      final file = projectFile(store.projectDir, asset.path);
      file.parent.createSync(recursive: true);
      final made = await Process.run(ffmpeg, [
        '-nostdin', '-y', '-v', 'error',
        '-f', 'lavfi', '-i', 'testsrc2=s=640x360:r=30:d=30,hue=h=${i * 70}',
        '-f', 'lavfi', '-i',
        'sine=frequency=${220 + i * 110}:sample_rate=48000:duration=30',
        '-c:v', 'mpeg4', '-q:v', '4', '-c:a', 'aac', file.path,
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      hashes[asset.id] = '${sha256.convert(file.readAsBytesSync())}';
    }
    store.save(
      base.withChanges({
        'projectId': project['id'],
        'itemId': item,
        'assets': [
          for (final a in base.assets) {...a.data, 'sha256': hashes[a.id]},
        ],
      }),
    );
    await p.say('preview', project: project);
    await p.settle();
    expect(p.job['phase'], 'preview_ready', reason: '${p.job} ${toolkit.replies}');
    await p.say(
      'Replace 00:08-00:12 with take B, leave the rest alone',
      project: project,
    );
    await p.say('preview', project: project);
    await p.settle();
    expect(p.job['phase'], 'preview_ready', reason: '${p.job} ${toolkit.replies}');
    final renders = toolkit.replies['timeline_render']!;
    expect(renders.map((r) => r['frames']), [600, 600]);
    expect(renders[0]['path'], isNot(renders[1]['path']));
    for (final r in renders) {
      expect(projectFile(store.projectDir, r['path']).existsSync(), true);
    }
    await p.say('undo', project: project);
    expect(store.load(item)!.version, 1);
    for (final a in base.assets) {
      final bytes = projectFile(store.projectDir, a.path).readAsBytesSync();
      expect('${sha256.convert(bytes)}', hashes[a.id]);
    }
    expect(p.model.prompts, isEmpty);
    expect(p.ws.approvals, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 8)));
}
