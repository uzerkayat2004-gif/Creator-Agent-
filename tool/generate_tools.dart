// Generates lib/tools/*.g.dart from contracts/tools/tools.json and assets/skills.
// Run: dart run tool/generate_tools.dart   (add --check to fail on drift)
import 'dart:convert';
import 'dart:io';

String literal(Object? v) => switch (v) {
  final String s =>
    "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'").replaceAll(r'$', r'\$').replaceAll('\n', r'\n')}'",
  final List l => '[${l.map(literal).join(', ')}]',
  final Map m => '{${m.entries.map((e) => '${literal(e.key)}: ${literal(e.value)}').join(', ')}}',
  _ => '$v',
};

String generate(String json) {
  final contract = jsonDecode(json) as Map<String, dynamic>;
  final tools = (contract['tools'] as List).cast<Map<String, dynamic>>();
  final names = <String>{};
  for (final t in tools) {
    if (!names.add(t['id'] as String)) throw StateError('Duplicate tool ${t['id']}');
  }
  final out = StringBuffer()
    ..writeln('// Generated from contracts/tools/tools.json by tool/generate_tools.dart. Do not edit.')
    ..writeln("import 'tool_spec.dart';")
    ..writeln()
    ..writeln('const toolContractVersion = ${literal(contract['contract'])};')
    ..writeln()
    ..writeln('const toolCatalog = <String, ToolSpec>{');
  for (final t in tools) {
    out
      ..writeln('  ${literal(t['id'])}: ToolSpec(')
      ..writeln('    id: ${literal(t['id'])},')
      ..writeln('    label: ${literal(t['label'])},')
      ..writeln('    description: ${literal(t['description'])},')
      ..writeln('    effect: ToolEffect.${t['effect']},')
      ..writeln('    roles: ${literal(t['roles'])},')
      ..writeln('    input: ${literal(t['input'])},')
      ..writeln('  ),');
  }
  out.writeln('};');
  return '$out';
}

String generateSkills(String root) {
  final skills = (jsonDecode(File('$root/manifest.json').readAsStringSync())['skills'] as List)
      .cast<Map<String, dynamic>>();
  final out = StringBuffer()
    ..writeln('// Generated from assets/skills by tool/generate_tools.dart. Do not edit.')
    ..writeln("import 'skill.dart';")
    ..writeln()
    ..writeln('const skillCatalog = <Skill>[');
  for (final s in skills) {
    final file = File('$root/${s['id']}/SKILL.md').readAsStringSync().replaceAll('\r\n', '\n');
    final parts = RegExp(r'^---\nname: (.+)\ndescription: (.+)\n---\n\n([^]+)$').firstMatch(file);
    if (parts == null || parts[1] != s['id']) throw StateError('Skill ${s['id']} has a bad header');
    out
      ..writeln('  Skill(')
      ..writeln('    id: ${literal(s['id'])},')
      ..writeln('    version: ${s['version']},')
      ..writeln('    description: ${literal(parts[2])},')
      ..writeln('    roles: ${literal(s['roles'])},')
      ..writeln('    tools: ${literal(s['tools'])},')
      ..writeln('    blocks: ${literal(s['blocks'])},')
      ..writeln('    mandatory: ${s['mandatory'] == true},')
      ..writeln('    trigger: ${literal(s['trigger'])},')
      ..writeln('    instructions: ${literal(parts[3]!.trim())},')
      ..writeln('  ),');
  }
  out.writeln('];');
  return '$out';
}

void main(List<String> args) {
  final files = {
    'lib/tools/tool_catalog.g.dart': generate(File('contracts/tools/tools.json').readAsStringSync()),
    'lib/tools/skill_catalog.g.dart': generateSkills('assets/skills'),
  };
  for (final MapEntry(key: path, value: text) in files.entries) {
    final file = File(path);
    if (!args.contains('--check')) {
      file.writeAsStringSync(text);
    } else if (!file.existsSync() || file.readAsStringSync().replaceAll('\r\n', '\n') != text) {
      stderr.writeln('$path is out of date. Run: dart run tool/generate_tools.dart');
      exitCode = 1;
    }
  }
}
