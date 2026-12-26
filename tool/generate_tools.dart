// Generates lib/tools/tool_catalog.g.dart from contracts/tools/tools.json.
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

void main(List<String> args) {
  final text = generate(File('contracts/tools/tools.json').readAsStringSync());
  final file = File('lib/tools/tool_catalog.g.dart');
  if (!args.contains('--check')) return file.writeAsStringSync(text);
  if (!file.existsSync() || file.readAsStringSync().replaceAll('\r\n', '\n') != text) {
    stderr.writeln('lib/tools/tool_catalog.g.dart is out of date. Run: dart run tool/generate_tools.dart');
    exitCode = 1;
  }
}
