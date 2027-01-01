import 'package:creator_agent/engine/agent_controller.dart';
import 'package:creator_agent/engine/turn_policy.dart';
import 'package:creator_agent/ui/agent_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/p1_bench.dart';

void main() {
  test('Project Manager prompt names retired roles and local video workflow', () async {
    final b = await bench();
    final p = b.ws.create('YouTube Shorts', 'Weekly educational Shorts', 0);

    final fullPrompt = b.ctrl.buildScopedPrompt(
      'Make a 45-second YouTube Short about Roman aqueducts',
      p,
      0,
      isFollowUp: false,
    );
    expect(fullPrompt, contains('Retired roles on this project:'));
    expect(fullPrompt, contains('Producer'));
    expect(fullPrompt, contains('Editor'));
    expect(fullPrompt, contains('Designer'));
    expect(fullPrompt, contains('Do NOT tell the creator to add Producer, Editor, Designer'));
    expect(fullPrompt, contains('Project Manager executes local video production directly'));
    expect(fullPrompt, contains('Local video production:'));
    expect(fullPrompt, contains('ca_tts_generate'));
    expect(fullPrompt, contains('ca_render_hyperframes'));
    expect(fullPrompt, contains('ca_generate_cover'));
    expect(fullPrompt, contains('ca_media_probe'));
    expect(fullPrompt, contains('ca_extract_frames'));
    expect(fullPrompt, contains('Stop before publishing'));

    final slimFollowUp = b.ctrl.buildScopedPrompt(
      'Make it tighter',
      p,
      0,
      isFollowUp: true,
    );
    expect(slimFollowUp, isNot(contains('Retired roles on this project:')));
    expect(slimFollowUp, isNot(contains('Local video production:')));

    final pairPrompt = b.ctrl.buildScopedPrompt(
      'Draft X and LinkedIn posts',
      p,
      0,
      forcePair: true,
    );
    expect(pairPrompt, isNot(contains('Local video production:')));

    final mainPrompt = b.ctrl.buildScopedPrompt(
      'What projects are active?',
      null,
      0,
    );
    expect(
      mainPrompt,
      contains('retired roles (Producer, Editor, Designer, etc.) are consolidated into Project manager'),
    );
  });

  test('multi-artifact helpers keep MP4 first and include extracted frames', () {
    expect(
      extractToolArtifactPaths({
        'ok': true,
        'frames': [
          {'path': r'C:\out\frame_1.jpg', 'time': 0.5},
          {'path': r'C:\out\frame_2.jpg', 'time': 1.5},
          r'C:\out\frame_3.jpg',
          {'path': r'C:\out\frame_1.jpg'},
        ],
      }),
      [
        r'C:\out\frame_1.jpg',
        r'C:\out\frame_2.jpg',
        r'C:\out\frame_3.jpg',
      ],
    );

    final merged1 = mergeMessageArtifactPaths(
      existing: null,
      legacyPath: null,
      added: extractToolArtifactPaths({'path': r'C:\out\vo.mp3'}),
    );
    final merged2 = mergeMessageArtifactPaths(
      existing: merged1,
      legacyPath: pickPrimaryArtifactPath(merged1),
      added: extractToolArtifactPaths({'path': r'C:\out\short.mp4'}),
    );
    final merged3 = mergeMessageArtifactPaths(
      existing: merged2,
      legacyPath: pickPrimaryArtifactPath(merged2),
      added: extractToolArtifactPaths({'path': r'C:\out\cover.png'}),
    );
    final merged4 = mergeMessageArtifactPaths(
      existing: merged3,
      legacyPath: pickPrimaryArtifactPath(merged3),
      added: extractToolArtifactPaths({
        'frames': [
          {'path': r'C:\out\frame_1.jpg'},
          {'path': r'C:\out\cover.png'},
        ],
      }),
    );

    expect(merged4, [
      r'C:\out\vo.mp3',
      r'C:\out\short.mp4',
      r'C:\out\cover.png',
      r'C:\out\frame_1.jpg',
    ]);
    expect(pickPrimaryArtifactPath(merged4), r'C:\out\short.mp4');
    expect(orderArtifactsForDisplay(merged4), [
      r'C:\out\short.mp4',
      r'C:\out\vo.mp3',
      r'C:\out\cover.png',
      r'C:\out\frame_1.jpg',
    ]);
    expect(
      pickPrimaryArtifactPath([r'C:\out\v1.mp4', r'C:\out\v2.mp4', r'C:\out\cover.png']),
      r'C:\out\v2.mp4',
    );
  });

  test('humanizeToolName covers visual, timeline, footage, source proposal and remotion tools', () {
    expect(humanizeToolName('ca_visuals', status: 'running'), 'Preparing visuals');
    expect(humanizeToolName('ca_visuals', status: 'done'), 'Prepared visuals');
    expect(humanizeToolName('ca_visuals', status: 'error'), 'Visuals failed');
    expect(humanizeToolName('ca_timeline', status: 'running'), 'Updating timeline');
    expect(humanizeToolName('ca_timeline', status: 'done'), 'Updated timeline');
    expect(humanizeToolName('ca_timeline', status: 'error'), 'Timeline failed');
    expect(humanizeToolName('ca_assemble_timeline', status: 'running'), 'Assembling timeline');
    expect(humanizeToolName('ca_assemble_timeline', status: 'done'), 'Assembled timeline');
    expect(humanizeToolName('ca_assemble_timeline', status: 'error'), 'Timeline assembly failed');
    expect(humanizeToolName('ca_analyze_footage', status: 'running'), 'Reviewing footage');
    expect(humanizeToolName('ca_analyze_footage', status: 'done'), 'Reviewed footage');
    expect(humanizeToolName('ca_analyze_footage', status: 'error'), 'Footage review failed');
    expect(humanizeToolName('ca_propose_sources', status: 'running'), 'Proposing sources');
    expect(humanizeToolName('ca_propose_sources', status: 'done'), 'Proposed sources');
    expect(humanizeToolName('ca_propose_sources', status: 'error'), 'Source proposals failed');
    expect(humanizeToolName('ca_scaffold_remotion', status: 'running'), 'Scaffolding Remotion');
    expect(humanizeToolName('ca_scaffold_remotion', status: 'done'), 'Scaffolded Remotion');
    expect(humanizeToolName('ca_scaffold_remotion', status: 'error'), 'Remotion scaffold failed');
  });

  test('unprovenClaims ignores explicit negations of publishing while keeping real claims', () {
    for (final text in [
      'Nothing has been rendered or published yet.',
      'Blocked for rendering: nothing has been rendered or published yet.',
      'Nothing was published.',
      'None of the videos were uploaded.',
      'No post has been published yet.',
      'The Short is yet to be published.',
      'I have published nothing.',
      'Not published yet.',
    ]) {
      expect(unprovenClaims(text, const {}), isEmpty, reason: text);
    }

    expect(
      unprovenClaims('I rendered launch.mp4, nothing has been published yet.', const {}),
      ['a video, voice-over or image was made'],
    );
    expect(
      unprovenClaims('I published the post, nothing else.', const {}),
      ['something was published or sent'],
    );
    expect(
      unprovenClaims('Nothing worked, I published the post.', const {}),
      ['something was published or sent'],
    );
    expect(
      unprovenClaims('Your post was published on LinkedIn.', const {}),
      ['something was published or sent'],
    );
  });
}
