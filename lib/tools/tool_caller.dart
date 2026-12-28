import '../data/workspace.dart';

/// Who is asking for a tool, worked out from saved chats and projects only.
class ToolCaller {
  const ToolCaller._(this.thread, this.agentId, this.role, this.projectId);

  final String thread;
  final String agentId;

  /// Index into [roles]. Main Chat uses 0 but is identified by [isManager].
  final int role;
  final String? projectId;

  bool get isManager => projectId == null;

  ToolCaller inWorkspace(String id) => ToolCaller._(thread, agentId, role, id);

  /// Null when the chat, project or role is unknown, or when the claimed role
  /// does not match the chat. Nothing is assumed: no match means no access.
  static ToolCaller? resolve(
    Workspace workspace,
    Map caller, {
    bool scoped = false,
  }) {
    final session = caller['sessionKey'];
    if (session is! String || session.isEmpty) return null;
    final thread = workspace.threadKeyForSession(session);
    if (thread == null) return null;
    final ToolCaller found;
    if (thread == 'home') {
      found = const ToolCaller._('home', 'creator-manager', 0, null);
    } else {
      final parts = thread.split('/');
      if (parts.length != 2) return null;
      final role = int.tryParse(parts.last);
      if (role == null || role < 0 || role >= roleAgentIds.length) return null;
      final project = workspace.find(parts.first);
      if (project == null) return null;
      if (scoped &&
          role == 1 &&
          (project['policy'] ?? project['workspacePolicy']) != null) {
        try {
          if (!researcherEnabledForProject(project)) return null;
        } on FormatException {
          return null;
        } on TypeError {
          return null;
        }
      } else if (!(project['team'] as List).contains(role)) {
        return null;
      }
      found = ToolCaller._(thread, roleAgentIds[role], role, parts.first);
    }
    final claimed = caller['agentId'];
    return claimed == null || claimed == found.agentId ? found : null;
  }
}
