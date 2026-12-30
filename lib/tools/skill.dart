import '../data/workspace.dart' show resolveLegacyCommandOrMention;
import '../engine/turn_policy.dart' show unquoted;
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
    this.mandatory = false,
    required this.trigger,
    required this.instructions,
  });

  final String id;
  final int version;
  final String description;
  final List<String> roles;
  final List<String> tools;
  final List<String> blocks;

  /// A safety playbook: its [blocks] hold whatever else the message asks for.
  final bool mandatory;
  final String trigger;
  final String instructions;

  String get title => id.replaceAll('-', ' ');
}

const maxActiveSkills = 3;

/// The playbooks that fit this message and role. Only these reach the model.
List<Skill> _matchingSkills(String agentId, String text) {
  final legacy = agentId == 'project-manager' ? resolveLegacyCommandOrMention(text) : null;
  final explicit = legacy?.clarification == null ? legacy?.skillId : null;
  bool matches(Skill s) => s.roles.contains(agentId) &&
      RegExp(s.trigger, caseSensitive: false).hasMatch(text);
  return [
    ...skillCatalog.where((s) => s.mandatory && matches(s)),
    ...skillCatalog.where((s) => s.id == explicit && !s.mandatory && s.roles.contains(agentId)),
    ...skillCatalog.where((s) => s.id != explicit && !s.mandatory && matches(s)),
  ];
}

List<Skill> skillsFor(String agentId, String text) =>
    _matchingSkills(agentId, text).take(maxActiveSkills).toList();

bool matchesFootageSkill(String agentId, String text) =>
    _matchingSkills(agentId, text).any(
      (skill) => skill.id == 'footage-analysis' || skill.id == 'visual-rights-director',
    );

/// Tools these playbooks rule out. A mandatory playbook's blocks always hold.
/// Any other block is lifted only when another matching playbook needs that
/// tool, because the creator asked for that work too.
Set<String> blockedBy(List<Skill> skills) {
  final hard = {for (final s in skills) if (s.mandatory) ...s.blocks};
  return {
    ...hard,
    for (final s in skills)
      for (final t in s.blocks)
        if (!skills.any((other) => other.tools.contains(t))) t,
  };
}

/// Every restriction that applies to this message, from all matching
/// playbooks, including those beyond the [maxActiveSkills] shown to the model.
Set<String> skillBlocks(String agentId, String text) {
  final own = unquoted(text);
  final matching = _matchingSkills(agentId, own);
  final blocks = blockedBy(matching);
  if (RegExp(
    r"\b(analy[sz]e only|for analysis only|no render(?:ing)?|without rendering|(?:don.t|do not|never) render)\b",
    caseSensitive: false,
  ).hasMatch(own)) {
    blocks.add('ca_visuals');
    for (final skill in skillCatalog) {
      if (skill.id == 'footage-analysis' && skill.roles.contains(agentId)) {
        blocks.addAll(skill.blocks);
      }
    }
  }
  return blocks;
}
