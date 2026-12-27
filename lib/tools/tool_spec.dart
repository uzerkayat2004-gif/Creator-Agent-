/// What a tool can touch. Used to decide which checks and retries apply.
enum ToolEffect { read, write, network, media, browser, desktop, delegate }

class ToolSpec {
  const ToolSpec({
    required this.id,
    required this.label,
    required this.description,
    required this.effect,
    required this.roles,
    required this.input,
  });

  final String id;
  final String label;
  final String description;
  final ToolEffect effect;
  final List<String> roles;

  /// JSON Schema for the arguments.
  final Map<String, Object?> input;

  /// Repeating it could duplicate or undo something, so it runs at most once.
  bool get changes => switch (effect) {
    ToolEffect.write || ToolEffect.delegate => true,
    ToolEffect.browser => id == 'ca_browser_act',
    ToolEffect.desktop => id == 'ca_computer_act',
    _ => false,
  };

  /// Saves or produces something in a project, so an archived project refuses it.
  bool get writes => changes || effect == ToolEffect.media || id == 'ca_download_asset';

  String get signature {
    final required = (input['required'] as List? ?? const []).toSet();
    final props = input['properties'] as Map? ?? const {};
    return [
      for (final MapEntry(:key, :value) in props.entries)
        '$key${required.contains(key) ? '' : '?'}:'
            '${((value as Map)['enum'] as List?)?.join('|') ?? value['type']}',
    ].join(', ');
  }

  /// The first problem with [args], or null when they match the contract.
  String? problem(Map args) => _check(input, args, '');
}

String? _check(Map schema, Object? value, String at) {
  final where = at.isEmpty ? 'arguments' : at;
  final types = schema['type'];
  final allowed = types is List ? types : [if (types != null) types];
  if (allowed.isNotEmpty && !allowed.any((t) => _is(t, value))) {
    return 'Expected $where of type ${allowed.join(' or ')}.';
  }
  final options = schema['enum'] as List?;
  if (options != null && !options.contains(value)) {
    return 'Expected $where of type ${options.join('|')}.';
  }
  if (value is String) {
    if (value.trim().length < (schema['minLength'] as num? ?? 0)) return '$where is too short.';
    if (value.length > (schema['maxLength'] as num? ?? double.infinity)) return '$where is too long.';
    final pattern = schema['pattern'] as String?;
    if (pattern != null && !RegExp(pattern).hasMatch(value)) return '$where has the wrong format.';
  } else if (value is num) {
    final low = schema['minimum'] as num?, high = schema['maximum'] as num?;
    if (!value.isFinite || (low != null && value < low) || (high != null && value > high)) {
      return '$where must be between ${low ?? 'any'} and ${high ?? 'any'}.';
    }
  } else if (value is List) {
    if (value.length > (schema['maxItems'] as num? ?? double.infinity)) return '$where has too many items.';
    final items = schema['items'];
    if (items is Map) {
      for (final (i, item) in value.indexed) {
        final found = _check(items, item, '$at[$i]');
        if (found != null) return found;
      }
    }
  } else if (value is Map) {
    final props = schema['properties'] as Map? ?? const {};
    for (final name in schema['required'] as List? ?? const []) {
      if (!value.containsKey(name)) return 'Missing ${at.isEmpty ? name : '$at.$name'}.';
    }
    for (final MapEntry(:key, value: item) in value.entries) {
      final field = at.isEmpty ? '$key' : '$at.$key';
      final spec = props[key];
      if (spec is Map) {
        final found = _check(spec, item, field);
        if (found != null) return found;
      } else if (schema['additionalProperties'] == false) {
        return 'Unknown argument $field.';
      }
    }
  }
  return null;
}

bool _is(Object? type, Object? value) => switch (type) {
  'string' => value is String,
  'integer' => value is int,
  'number' => value is num,
  'boolean' => value is bool,
  'array' => value is List,
  'object' => value is Map,
  _ => false,
};
