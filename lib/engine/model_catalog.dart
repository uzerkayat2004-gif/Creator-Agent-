import 'accounts.dart' show googlePrefix;
import 'engine.dart' show openAiDefaultModel, openAiPrefix;
import 'engine_events.dart';

/// One model the creator can pick, with the thinking levels it offers.
class ModelChoice {
  const ModelChoice({
    required this.ref,
    required this.provider,
    required this.label,
    this.levels = const [],
    this.defaultLevel,
    this.variants = const {},
    this.confirmed = true,
  });

  /// False while the model is not yet confirmed for the signed-in account.
  final bool confirmed;

  /// What is saved as the model when no level is chosen.
  final String ref;
  final String provider; // openai | google
  final String label;
  final List<String> levels;
  final String? defaultLevel;

  /// Google names a model once per level. Level to full name.
  final Map<String, String> variants;

  bool owns(String model) =>
      model == ref ||
      variants.containsValue(model) ||
      (ref == openAiDefaultModel && model.isEmpty);

  /// The level [model] runs at, or the creator's ChatGPT [thinking] setting.
  String? levelOf(String model, String thinking) {
    for (final v in variants.entries) {
      if (v.value == model) return v.key;
    }
    return provider == 'openai' && levels.contains(thinking) ? thinking : null;
  }
}

const _levelOrder = [
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
  'ultra',
  'persistent',
];
final _levelEnd = RegExp(r'-(minimal|low|medium|high|xhigh|max)$');
final _levelName = RegExp(
  r'\s*\((Minimal|Low|Medium|High|Extra High|XHigh|Max)\)$',
  caseSensitive: false,
);

String thinkingLabel(String level) => switch (level) {
  'auto' => 'Auto',
  'xhigh' => 'Extra high',
  _ => level.isEmpty ? level : '${level[0].toUpperCase()}${level.substring(1)}',
};

int _rank(String level) {
  final i = _levelOrder.indexOf(level);
  return i < 0 ? _levelOrder.length : i;
}

/// One list of both providers' models. Google's per-level names fold into one
/// entry each, so every model appears once with its levels beside it.
List<ModelChoice> buildModelCatalog(List<EngineModel> models) {
  final out = <ModelChoice>[];
  final google = <String, List<EngineModel>>{};
  for (final m in models) {
    if (m.provider != 'google') {
      out.add(
        ModelChoice(
          ref: '$openAiPrefix${m.id}',
          provider: 'openai',
          label: m.label ?? m.id,
          levels: [...m.levels]..sort((a, b) => _rank(a).compareTo(_rank(b))),
          defaultLevel: m.defaultLevel,
          confirmed: m.confirmed,
        ),
      );
      continue;
    }
    google.putIfAbsent(m.id.replaceFirst(_levelEnd, ''), () => []).add(m);
  }
  for (final e in google.entries) {
    final variants = <String, String>{
      for (final m in e.value)
        if (_levelEnd.firstMatch(m.id)?.group(1) case final level?)
          level: '$googlePrefix${m.id}',
    };
    final levels = variants.keys.toList()
      ..sort((a, b) => _rank(a).compareTo(_rank(b)));
    // The top level uses the plan fastest, so a model starts one below it.
    final usual = levels.isEmpty
        ? null
        : (levels.contains('high') ? 'high' : levels.last);
    final first = e.value.first;
    out.add(
      ModelChoice(
        ref: variants.isEmpty ? '$googlePrefix${first.id}' : variants[usual]!,
        provider: 'google',
        label: variants.isEmpty
            ? first.label ?? first.id
            : (first.label ?? e.key).replaceFirst(_levelName, ''),
        levels: levels,
        defaultLevel: usual,
        variants: variants,
      ),
    );
  }
  return out;
}
