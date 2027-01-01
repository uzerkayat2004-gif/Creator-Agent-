/// Where the built-in engine stands. It has no server to wait for, so on a PC
/// with a provider installed it is [ready] as soon as the app opens.
enum EnginePhase { stopped, starting, ready, missing, offline }

class EngineChatEvent {
  const EngineChatEvent({
    required this.runId,
    required this.sessionKey,
    required this.seq,
    required this.state,
    this.deltaText,
    this.replace = false,
    this.messageText,
    this.errorMessage,
    this.toolName,
    this.toolStatus,
    this.activityLabel,
    this.isNativeTool = false,
    this.durationMs,
  });

  final String runId;
  final String sessionKey;
  final int seq;
  final String state; // delta | tool | final | aborted | error
  final String? deltaText;
  final bool replace;
  final String? messageText;
  final String? errorMessage;
  final String? toolName;
  final String? toolStatus; // active | done | error
  final String? activityLabel;
  final bool isNativeTool;
  final int? durationMs;
}

class EngineModel {
  const EngineModel({
    required this.id,
    required this.provider,
    this.label,
    this.levels = const [],
    this.defaultLevel,
    this.confirmed = true,
  });

  /// False when the model is only known from the list ChatGPT's program keeps
  /// for this PC, not from the account signed in inside the app. Such an entry
  /// is shown so it can be chosen. It proves nothing about the account.
  final bool confirmed;

  final String id;
  final String provider;
  final String? label;

  /// Thinking levels the provider lists for this model.
  final List<String> levels;
  final String? defaultLevel;

  String get ref => id.contains('/') ? id : '$provider/$id';
}

class ChatSendAck {
  const ChatSendAck({required this.runId, required this.status, this.model, this.effort});
  final String runId;
  final String status; // started | ok

  /// The model and thinking level the reply really runs at, when the engine
  /// on this PC started it. `auto` is the model's own usual level.
  final String? model;
  final String? effort;
}

class EngineException implements Exception {
  const EngineException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Removes internal reasoning, leaked tool-call XML and control tokens.
String sanitizeAssistantText(String raw) {
  var s = raw;
  s = s.replaceAll(
    RegExp(r'<(?:think|thinking|thought|reasoning)\b[^>]*>[\s\S]*?</(?:think|thinking|thought|reasoning)>', caseSensitive: false),
    '',
  );
  // A reasoning block still being streamed has no closing tag yet.
  s = s.replaceAll(
    RegExp(r'<(?:think|thinking|thought|reasoning)\b[^>]*>[\s\S]*$', caseSensitive: false),
    '',
  );
  s = s.replaceAll(
    RegExp(r'<(?:tool_call|tool_calls|function_call|function_calls|relevant-memories)\b[^>]*>[\s\S]*?</(?:tool_call|tool_calls|function_call|function_calls|relevant-memories)>', caseSensitive: false),
    '',
  );
  s = s.replaceAll(
    RegExp(r'<(?:tool_call|tool_calls|function_call|function_calls)\b[^>]*>[\s\S]*$', caseSensitive: false),
    '',
  );
  s = s.replaceAll(RegExp(r'\[\[[a-zA-Z0-9_:= -]+\]\]'), '');
  final trimmed = s.trim();
  if (trimmed == 'NO_REPLY' || trimmed == 'no_reply' || trimmed == 'HEARTBEAT_OK') {
    return '';
  }
  return s;
}

/// Applies a chat event to the text shown so far.
String applyChatEventBuffer(String current, EngineChatEvent event) {
  final snapshot = event.messageText;
  if (event.state == 'delta') {
    final delta = event.deltaText;
    if (event.replace && delta != null) return sanitizeAssistantText(delta);
    if (delta != null && delta.isNotEmpty) {
      if (snapshot != null && snapshot.isNotEmpty) return snapshot;
      return sanitizeAssistantText(current + delta);
    }
    return snapshot ?? current;
  }
  if (event.state == 'final' || event.state == 'aborted') {
    if (snapshot != null && snapshot.isNotEmpty) return sanitizeAssistantText(snapshot);
  }
  return current;
}
