import 'skill_catalog.g.dart';

/// A reviewed playbook. It can only narrow what a reply may do: [blocks] takes
/// tools away, and nothing in a skill can grant one.
class Skill {
  const Skill({
    required this.id,
    required this.version,
    required this.description,
    required this.roles,
    required this.tools,
    required this.blocks,
    required this.trigger,
    required this.instructions,
  });

  final String id;
  final int version;
  final String description;
  final List<String> roles;
  final List<String> tools;
  final List<String> blocks;
  final String trigger;
  final String instructions;

  String get title => id.replaceAll('-', ' ');
}

const maxActiveSkills = 3;

/// The playbooks that fit this message and role. Only these reach the model.
List<Skill> skillsFor(String agentId, String text) => skillCatalog
    .where((s) => s.roles.contains(agentId) && RegExp(s.trigger, caseSensitive: false).hasMatch(text))
    .take(maxActiveSkills)
    .toList();

/// Tools these playbooks rule out, unless another active one needs the tool.
Set<String> blockedBy(List<Skill> skills) => {
  for (final s in skills)
    for (final t in s.blocks)
      if (!skills.any((other) => other.tools.contains(t))) t,
};
