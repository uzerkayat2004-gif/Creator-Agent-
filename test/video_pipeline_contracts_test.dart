import 'dart:io';

import 'package:creator_agent/engine/role_capabilities.dart';
import 'package:creator_agent/engine/tool_routing.dart';
import 'package:creator_agent/tools/tool_catalog.g.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/generate_tools.dart' as generator;

void main() {
  const productionToolsForMainChat = [
    'ca_tts_generate',
    'ca_transcribe_audio',
    'ca_video_edit',
    'ca_timeline',
    'ca_assemble_timeline',
    'ca_render_hyperframes',
    'ca_scaffold_remotion',
    'ca_generate_cover',
    'ca_render_diagram',
    'ca_media_search',
    'ca_download_asset',
    'ca_analyze_footage',
    'ca_extract_frames',
    'ca_media_probe',
    'ca_get_shots',
    'ca_set_shots',
    'ca_add_source',
  ];

  const retiredRoleIds = [
    'analyst',
    'social-manager',
    'producer',
    'editor',
    'designer',
  ];

  const legacyRoleNames = [
    'Project manager',
    'Researcher',
    'Analyst',
    'Social manager',
    'Producer',
    'Editor',
    'Designer',
  ];

  test('tool_catalog.g.dart stays in sync with contracts/tools/tools.json', () {
    expect(
      File('lib/tools/tool_catalog.g.dart').readAsStringSync().replaceAll('\r\n', '\n'),
      generator.generate(File('contracts/tools/tools.json').readAsStringSync()),
    );
    expect(toolCatalog, hasLength(70));
    expect(toolSummaries.keys.toSet(), toolCatalog.keys.toSet());
  });

  test('creator-manager has all 17 local non-publishing production tools without widening researcher or proposal walls', () {
    for (final tool in productionToolsForMainChat) {
      expect(canRoleUseTool('creator-manager', tool), isTrue, reason: 'creator-manager $tool');
      expect(canRoleUseTool('project-manager', tool), isTrue, reason: 'project-manager $tool');
      expect(roleToolAllowlist['creator-manager'], contains(tool));
    }
    expect(toolCatalog['ca_scaffold_remotion']!.roles, containsAll(['creator-manager', 'project-manager', 'editor']));

    expect(toolCatalog['ca_propose_sources']!.roles, ['researcher']);
    for (final forbidden in [
      'ca_add_source',
      'ca_tts_generate',
      'ca_video_edit',
      'ca_timeline',
      'ca_assemble_timeline',
      'ca_render_hyperframes',
      'ca_scaffold_remotion',
      'ca_generate_cover',
      'ca_analyze_footage',
      'ca_set_shots',
    ]) {
      expect(canRoleUseTool('researcher', forbidden), isFalse, reason: 'researcher $forbidden');
    }
  });

  test('retired roles remain enum-compatible but are flagged legacy in contracts and role prompts', () {
    for (final toolId in ['ca_delegate_to_role', 'ca_read_project_thread']) {
      final spec = toolCatalog[toolId]!;
      final roleProp = (spec.input['properties'] as Map)['role'] as Map;
      expect(roleProp['enum'], legacyRoleNames, reason: toolId);
      expect(spec.description.toLowerCase(), contains('retired'), reason: toolId);
      expect(spec.description, contains('Producer'), reason: toolId);
      expect(spec.description, contains('Editor'), reason: toolId);
      expect(spec.description, contains('Designer'), reason: toolId);
      expect((roleProp['description'] as String).toLowerCase(), contains('retired'), reason: toolId);
    }

    expect(roleRuleContracts['project-manager']!, contains('retired legacy roles'));
    expect(roleRuleContracts['project-manager']!, contains('Producer'));
    expect(roleRuleContracts['creator-manager']!, contains('retired legacy roles'));
    expect(roleBriefing('project-manager'), contains('retired legacy roles'));
    expect(roleBriefing('creator-manager'), contains('retired legacy roles'));

    for (final retired in retiredRoleIds) {
      expect(roleRuleContracts[retired]!, contains('RETIRED / LEGACY ROLE'), reason: retired);
      expect(roleBriefing(retired), contains('Retired legacy role'), reason: retired);
    }
  });

  test('compound video production prompts surface all matching tool families', () {
    const prompt = 'Create a vertical MP4 Short with voiceover, captions, and cover image';
    final pm = routeCreatorTurn(prompt, 'project-manager');
    expect(
      pm.tools,
      containsAll([
        'ca_tts_generate',
        'ca_media_probe',
        'ca_transcribe_audio',
        'ca_video_edit',
        'ca_get_shots',
        'ca_set_shots',
        'ca_media_search',
        'ca_render_hyperframes',
        'ca_assemble_timeline',
        'ca_extract_frames',
        'ca_visuals',
        'ca_generate_cover',
      ]),
    );

    final main = routeCreatorTurn(prompt, 'creator-manager');
    expect(main.tools, containsAll(pm.tools));
    expect(main.tools, contains('ca_delegate_to_role'));

    const fullPrompt = 'voiceover, captions, vertical MP4, cover image, diagram, and Remotion scaffold';
    final full = routeCreatorTurn(fullPrompt, 'project-manager');
    expect(
      full.tools,
      containsAll([
        'ca_tts_generate',
        'ca_transcribe_audio',
        'ca_video_edit',
        'ca_render_hyperframes',
        'ca_render_diagram',
        'ca_visuals',
        'ca_generate_cover',
        'ca_scaffold_remotion',
      ]),
    );

    final researcher = routeCreatorTurn(prompt, 'researcher');
    expect(researcher.tools.every((t) => canRoleUseTool('researcher', t)), isTrue);
  });

  test('single-intent cover, voiceover, and diagram prompts stay focused', () {
    expect(routeCreatorTurn('make a cover', 'creator-manager').tools, [
      'ca_visuals',
      'ca_delegate_to_role',
    ]);
    expect(routeCreatorTurn('make a cover', 'project-manager').tools, [
      'ca_visuals',
      'ca_generate_cover',
    ]);
    expect(routeCreatorTurn('render a cover', 'project-manager').tools, [
      'ca_visuals',
      'ca_generate_cover',
    ]);
    expect(routeCreatorTurn('generate a voiceover', 'project-manager').tools, [
      'ca_tts_generate',
    ]);
    expect(routeCreatorTurn('make a diagram', 'project-manager').tools, [
      'ca_render_diagram',
    ]);
  });
}
