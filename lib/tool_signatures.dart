import 'tools/tool_catalog.g.dart';

/// Argument names and types of each creator tool, as shown to the model.
final toolSignatures = {for (final t in toolCatalog.values) t.id: t.signature};
