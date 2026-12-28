import 'dart:convert';
import 'dart:io';

import 'package:creator_agent/engine/role_capabilities.dart';
import 'package:creator_agent/tools/skill.dart';
import 'package:creator_agent/tools/skill_catalog.g.dart';
import 'package:creator_agent/tools/tool_catalog.g.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/generate_tools.dart' as generator;

void main() {
  final manifest =
      (jsonDecode(
                File('assets/skills/manifest.json').readAsStringSync(),
              )['skills']
              as List)
          .cast<Map<String, dynamic>>();

  test('The generated playbooks match the reviewed files', () {
    expect(
      File('lib/tools/skill_catalog.g.dart')
          .readAsStringSync()
          .replaceAll('\r\n', '\n'),
      generator.generateSkills('assets/skills'),
      reason: 'Run: dart run tool/generate_tools.dart',
    );
    final folders = Directory('assets/skills')
        .listSync()
        .whereType<Directory>()
        .length;
    expect(folders, skillCatalog.length);
    expect(skillCatalog.map((s) => s.id).toSet(), hasLength(19));
  });

  test('Playbooks name only real tools that one of their roles may use', () {
    for (final s in skillCatalog) {
      expect(
        s.roles.toSet().difference({'creator-manager', ...roleAgentIds}),
        isEmpty,
        reason: s.id,
      );
      expect(
        s.blocks.toSet().difference(toolCatalog.keys.toSet()),
        isEmpty,
        reason: s.id,
      );
      final named = {
        ...s.tools,
        for (final m in RegExp(r'ca_\w+').allMatches(s.instructions)) m[0]!,
      };
      expect(
        named.difference(s.tools.toSet()),
        isEmpty,
        reason: '${s.id} names a tool it does not list',
      );
      for (final tool in named) {
        expect(
          s.roles.any((role) => canRoleUseTool(role, tool)),
          isTrue,
          reason: '${s.id} $tool',
        );
      }
    }
  });

  test('Each playbook answers its examples and ignores the near misses', () {
    for (final m in manifest) {
      final id = m['id'], role = (m['roles'] as List).first as String;
      bool picks(Object? text) =>
          skillsFor(role, '$text').any((s) => s.id == id);
      for (final text in m['examples'] as List) {
        expect(picks(text), isTrue, reason: '$id: $text');
      }
      for (final text in m['counterExamples'] as List) {
        expect(picks(text), isFalse, reason: '$id: $text');
      }
    }
  });

  test(
    'A playbook reaches only its own roles, and only a few apply at once',
    () {
      expect(
        skillsFor('designer', 'Render the Short from the approved shots'),
        isEmpty,
      );
      final proof = skillsFor(
        'creator-manager',
        'Keep the client private. Draft X and LinkedIn.',
      ).map((s) => s.id);
      expect(proof, ['privacy-filtering', 'promotion-novelty']);
      expect(
        skillsFor(
          'creator-manager',
          skillCatalog
              .map(
                (s) =>
                    manifest.firstWhere((m) => m['id'] == s.id)['examples'][0],
              )
              .join('. '),
        ),
        hasLength(maxActiveSkills),
      );
    },
  );

  test('The Researcher cannot render, even when asked', () {
    expect(canRoleUseTool('researcher', 'ca_render_hyperframes'), isFalse);
    expect(
      skillsFor(
        'researcher',
        'Research trending Shorts about elevators, then render the Short',
      ),
      isNotEmpty,
    );
    final unsure = skillsFor('creator-manager', 'Did the post go out?');
    expect(
      blockedBy(unsure),
      containsAll(['ca_browser_act', 'ca_request_approval']),
    );
  });
}
