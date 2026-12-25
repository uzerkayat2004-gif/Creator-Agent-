/// Unambiguous message intent routing.
///
/// Rule: substantive questions, creative requests, and greeting-prefixed
/// questions (e.g. "Hey, give me three hooks about Roman bridges" or
/// "Briefly explain Roman roads") MUST always reach the active OpenClaw agent
/// pipeline. Only explicit commands or unambiguous brief requests execute
/// deterministically.
enum MessageKind {
  chat,
  greetingOnly,
  brief,
  help,
  privateNote,
  createProject,
  task,
  milestone,
  status,
  openProject,
}

class ParsedIntent {
  const ParsedIntent(
    this.kind, {
    this.name,
    this.body,
    this.raw = '',
  });

  final MessageKind kind;
  final String? name;
  final String? body;
  final String raw;
}

ParsedIntent classifyMessage(
  String input, {
  required bool inProject,
  List<String> activeProjectNames = const [],
}) {
  final text = input.trim();
  if (text.isEmpty) return const ParsedIntent(MessageKind.chat);
  final low = text.toLowerCase();

  // Explicit slash commands.
  if (RegExp(r'^/brief(?:\s|$)', caseSensitive: false).hasMatch(text)) {
    return ParsedIntent(MessageKind.brief, raw: text);
  }
  if (RegExp(r'^/help(?:\s|$)', caseSensitive: false).hasMatch(text) ||
      low == 'help') {
    return ParsedIntent(MessageKind.help, raw: text);
  }
  final noteCmd = RegExp(r'^/note\s+(.+)$', caseSensitive: false, dotAll: true)
      .firstMatch(text);
  if (noteCmd != null) {
    return ParsedIntent(
      MessageKind.privateNote,
      body: noteCmd.group(1)!.trim(),
      raw: text,
    );
  }
  final taskSlash = RegExp(r'^/task\s+(.+)$', caseSensitive: false, dotAll: true)
      .firstMatch(text);
  if (taskSlash != null) {
    return ParsedIntent(
      MessageKind.task,
      body: taskSlash.group(1)!.trim(),
      raw: text,
    );
  }

  // Unambiguous project creation command.
  final make = RegExp(
    r'^(?:please\s+)?(?:create|start|make|new)\s+(?:(?:a|new|a\s+new)\s+)?project(?:\s+(?:called|named))?[:\s]+(.+?)(?:\s+to\s+(.+))?$',
    caseSensitive: false,
  ).firstMatch(text);
  if (make != null) {
    final name = make
        .group(1)!
        .replaceAll(RegExp(r'''^["“']|[.!"”']+$'''), '')
        .trim();
    if (name.isNotEmpty) {
      return ParsedIntent(
        MessageKind.createProject,
        name: name,
        body: (make.group(2) ?? '').trim(),
        raw: text,
      );
    }
  }

  // Unambiguous task command.
  final todo = RegExp(
    r'^(?:add\s+(?:a\s+)?task|task|todo|remind\s+me\s+to)[:\s]+(.+)$',
    caseSensitive: false,
  ).firstMatch(text);
  if (todo != null) {
    final body = todo.group(1)!.trim();
    if (body.isNotEmpty) {
      return ParsedIntent(MessageKind.task, body: body, raw: text);
    }
  }

  // Milestone command inside a project.
  if (inProject && RegExp(r'^milestone\s*:\s*\S', caseSensitive: false).hasMatch(text)) {
    final colon = text.indexOf(':');
    return ParsedIntent(
      MessageKind.milestone,
      body: text.substring(colon + 1).trim(),
      raw: text,
    );
  }

  // Unambiguous brief requests ONLY — never "briefly explain ...".
  final normalized = low.replaceAll(RegExp(r'[.!?]+$'), '').trim();
  if (RegExp(
    r'^(?:(?:show|open|give|get|run|check)\s+(?:me\s+)?(?:my\s+|the\s+|today.?s\s+)?)?(?:daily\s+|morning\s+|today.?s\s+)?brief$',
  ).hasMatch(normalized)) {
    return ParsedIntent(MessageKind.brief, raw: text);
  }
  if (RegExp(r'^what.?s\s+(?:in\s+)?my\s+(?:daily\s+|morning\s+)?brief$').hasMatch(normalized)) {
    return ParsedIntent(MessageKind.brief, raw: text);
  }

  // Standalone "status" or explicit "status <projectName>".
  if (normalized == 'status' || normalized == 'project status') {
    return ParsedIntent(MessageKind.status, raw: text);
  }
  final statusCmd = RegExp(
    r'^(?:status(?:\s+(?:of|for|on))?|update\s+on|progress\s+(?:of|for|on))\s+(.+)$',
    caseSensitive: false,
  ).firstMatch(normalized);
  if (statusCmd != null) {
    final target = statusCmd.group(1)!.trim();
    final matchesProject = activeProjectNames.any(
      (n) => target.contains(n.toLowerCase()) || n.toLowerCase() == target,
    );
    if (matchesProject || (inProject && (target == 'this' || target == 'this project'))) {
      return ParsedIntent(MessageKind.status, name: target, raw: text);
    }
  }

  final openCmd = RegExp(
    r'^(?:please\s+)?(?:open|show|go to|switch to)\s+(?:the\s+)?(.+?)(?:\s+project)?$',
    caseSensitive: false,
  ).firstMatch(normalized);
  if (openCmd != null) {
    final target = openCmd.group(1)!.trim();
    final hits = activeProjectNames
        .where((n) => n.toLowerCase().contains(target.toLowerCase()))
        .toList();
    if (hits.length == 1) {
      return ParsedIntent(MessageKind.openProject, name: hits.single, raw: text);
    }
  }

  // Pure greetings with NO substantive request attached.
  final greeting = normalized.replaceAll(',', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (RegExp(
    r'^(?:hey|hi|hello|yo|good\s+(?:morning|afternoon|evening)|what.?s\s+up|sup)(?:\s+(?:there|manager|team|creator\s+agent|what.?s\s+up))?$',
  ).hasMatch(greeting)) {
    return ParsedIntent(MessageKind.greetingOnly, raw: text);
  }

  return ParsedIntent(MessageKind.chat, body: text, raw: text);
}
