import 'dart:convert';

import 'workspace.dart';

/// Strict, app-validated action envelope emitted inside an optional
/// ```creator-action ... ``` fenced block by an OpenClaw or Antigravity turn.
///
/// Safety invariants:
/// - Never executes shell commands, arbitrary file writes, payments, or posts.
/// - All external/destructive actions ALWAYS land in pending Approvals.
/// - Project scope is enforced by the app before touching [Workspace].
/// - Raw `creator-action` blocks are stripped from displayed chat text so the
///   user only sees clean prose plus real clickable result cards.
class ActionParseResult {
  const ActionParseResult({
    required this.visibleText,
    required this.actions,
  });

  final String visibleText;
  final List<Map<String, dynamic>> actions;
}

class ActionExecutionSummary {
  const ActionExecutionSummary({
    required this.appliedLabels,
    required this.rejectedLabels,
    this.linkedProjectId,
    this.linkedPostId,
    this.linkedApprovalId,
    this.pendingDelegations = const [],
  });

  final List<String> appliedLabels;
  final List<String> rejectedLabels;
  final String? linkedProjectId;
  final String? linkedPostId;
  final String? linkedApprovalId;
  final List<({String projectId, int roleIndex, String instruction})>
      pendingDelegations;
}

/// Parsed ```creator-tool ... ``` request emitted by a CLI-only model route
/// (such as Google Antigravity) so Creator Agent executes real local/web tools
/// and feeds verified JSON results back into OpenClaw on the next turn.
class ToolParseResult {
  const ToolParseResult({
    required this.visibleText,
    required this.calls,
  });

  final String visibleText;
  final List<({String tool, Map<String, dynamic> args})> calls;
}

ToolParseResult parseCreatorTools(String raw) {
  final regex = RegExp(
    r'```creator-tool\s*([\s\S]*?)```',
    caseSensitive: false,
  );
  final calls = <({String tool, Map<String, dynamic> args})>[];
  final visible = raw.replaceAll(regex, '').trim();
  // Refuse partial batches. A malformed first item must never cause the
  // dependent second item to run in isolation.
  final invalid = ToolParseResult(visibleText: visible, calls: const []);
  for (final m in regex.allMatches(raw)) {
    try {
      final decoded = jsonDecode(m.group(1)!.trim());
      final items = decoded is List ? decoded : [decoded];
      if (items.isEmpty || items.length + calls.length > 4) return invalid;
      for (final item in items) {
        if (item is! Map) return invalid;
        final name = item['tool'] ?? item['name'];
        final args = item['args'] ?? item['arguments'] ?? const {};
        if (name is! String || !RegExp(r'^ca_[a-z0-9_]+$').hasMatch(name) || args is! Map) return invalid;
        calls.add((tool: name, args: Map<String, dynamic>.from(args)));
      }
    } on FormatException {
      // An independent search block before a broken trailing block remains
      // valid. Never salvage writes or run anything after the broken block.
      const searches = {'ca_web_search', 'ca_youtube_search', 'ca_x_search',
        'ca_reddit_search', 'ca_media_search'};
      if (calls.isNotEmpty && calls.every((call) => searches.contains(call.tool))) {
        break;
      }
      return invalid;
    }
  }
  if (RegExp(r'```creator-tool', caseSensitive: false).hasMatch(visible)) return invalid;
  return ToolParseResult(visibleText: visible, calls: calls);
}

ActionParseResult parseCreatorActions(String raw) {
  final regex = RegExp(
    r'```creator-action\s*([\s\S]*?)```',
    caseSensitive: false,
  );
  final actions = <Map<String, dynamic>>[];
  for (final m in regex.allMatches(raw)) {
    final jsonText = m.group(1)?.trim() ?? '';
    if (jsonText.isEmpty) continue;
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is Map) {
        actions.add(Map<String, dynamic>.from(decoded));
      } else if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) actions.add(Map<String, dynamic>.from(item));
        }
      }
    } on FormatException {
      // Ignore malformed action blocks safely without crashing chat display.
    }
  }
  final visible = raw.replaceAll(regex, '').trim();
  return ActionParseResult(visibleText: visible, actions: actions);
}

/// Apply up to 6 validated actions per turn with strict project-scope checks.
ActionExecutionSummary executeCreatorActions({
  required Workspace workspace,
  required List<Map<String, dynamic>> actions,
  required String threadKey,
  required bool isGlobalManager,
  required String? scopedProjectId,
  required bool Function(String text) isBlocked,
  String actor = 'openclaw',
}) {
  final applied = <String>[];
  final rejected = <String>[];
  String? linkedProjectId;
  String? linkedPostId;
  String? linkedApprovalId;
  final delegations =
      <({String projectId, int roleIndex, String instruction})>[];

  bool canTouch(String pid) => isGlobalManager || scopedProjectId == pid;

  Data? resolveProject(Map<String, dynamic> a) {
    final pid = a['projectId']?.toString().trim();
    if (pid != null && pid.isNotEmpty) return workspace.find(pid);
    final name = a['projectName']?.toString().trim().toLowerCase();
    if (name != null && name.isNotEmpty) {
      return workspace.projects
          .where((p) => p['name'].toString().toLowerCase() == name)
          .firstOrNull;
    }
    return scopedProjectId == null ? null : workspace.find(scopedProjectId);
  }

  for (final action in actions.take(6)) {
    final type = action['type']?.toString().trim() ?? '';
    switch (type) {
      case 'create_project':
        if (!isGlobalManager) {
          rejected.add('create_project denied outside main manager');
          continue;
        }
        final name = clean(action['name']?.toString() ?? '');
        final goal = (action['goal']?.toString() ?? '').trim();
        if (name.isEmpty || isBlocked('$name $goal')) {
          rejected.add('create_project rejected (empty or private content)');
          continue;
        }
        final kindStr = action['kind']?.toString();
        final kindIdx = kindStr != null && kinds.contains(kindStr)
            ? kinds.indexOf(kindStr)
            : Workspace.infer('$name $goal');
        final p = workspace.create(name, goal, kindIdx);
        linkedProjectId ??= p['id'].toString();
        applied.add('Project ready · ${p["name"]}');
        break;

      case 'add_task':
        final text = clean(action['text']?.toString() ?? '');
        if (text.isEmpty || isBlocked(text)) {
          rejected.add('add_task rejected');
          continue;
        }
        final p = resolveProject(action);
        if (p != null && !canTouch(p['id'].toString())) {
          rejected.add('add_task denied outside project scope');
          continue;
        }
        final due = action['due'] is String
            ? DateTime.tryParse(action['due'] as String)
            : null;
        workspace.task(text, project: p?['id']?.toString(), due: due);
        applied.add('Task added · ${clip(text, 48)}');
        break;

      case 'complete_task':
        final tid = action['taskId']?.toString() ?? '';
        final t = workspace.tasks.where((x) => x['id'] == tid).firstOrNull;
        if (t == null) {
          rejected.add('complete_task not found');
          continue;
        }
        if (t['project'] != null && !canTouch(t['project'].toString())) {
          rejected.add('complete_task denied outside scope');
          continue;
        }
        t['done'] = action['done'] is bool ? action['done'] as bool : true;
        applied.add('Task updated · ${clip(t["text"].toString(), 42)}');
        break;

      case 'add_milestone':
        final p = resolveProject(action);
        final title = clean(action['title']?.toString() ?? '');
        if (p == null || !canTouch(p['id'].toString()) || title.isEmpty) {
          rejected.add('add_milestone denied or missing project');
          continue;
        }
        workspace.step(p, title);
        linkedProjectId ??= p['id'].toString();
        applied.add('Milestone added · ${clip(title, 44)}');
        break;

      case 'toggle_milestone':
        final p = resolveProject(action);
        final mid = action['milestoneId']?.toString() ?? '';
        if (p == null || !canTouch(p['id'].toString())) {
          rejected.add('toggle_milestone denied');
          continue;
        }
        final s = (p['steps'] as List)
            .cast<Data>()
            .where((x) => x['id'] == mid)
            .firstOrNull;
        if (s == null) {
          rejected.add('toggle_milestone not found');
          continue;
        }
        workspace.flip(
          p,
          s,
          value: action['done'] is bool ? action['done'] as bool : null,
        );
        linkedProjectId ??= p['id'].toString();
        applied.add('Milestone updated · ${clip(s["text"].toString(), 40)}');
        break;

      case 'save_draft_pair':
        final source = (action['source']?.toString() ?? '').trim();
        final xText = (action['xText']?.toString() ?? '').trim();
        final liText = (action['linkedInText']?.toString() ?? '').trim();
        if (source.isEmpty ||
            xText.isEmpty ||
            liText.isEmpty ||
            isBlocked('$source $xText $liText')) {
          rejected.add('save_draft_pair rejected');
          continue;
        }
        final p = resolveProject(action);
        if (p != null && !canTouch(p['id'].toString())) {
          rejected.add('save_draft_pair denied');
          continue;
        }
        final post = workspace.post(
          source,
          xText,
          liText,
          actor,
          threadKey,
          projectId: p?['id']?.toString(),
          angle: action['angle']?.toString(),
          emitBubble: false,
        );
        linkedPostId ??= post['id'].toString();
        applied.add('Private draft pair saved (X & LinkedIn)');
        break;

      case 'save_memory':
        final cat = action['category']?.toString() ?? 'decision';
        final text = clean(action['text']?.toString() ?? '');
        if (!const ['preference', 'decision', 'lesson', 'fact'].contains(cat) ||
            text.isEmpty) {
          rejected.add('save_memory invalid');
          continue;
        }
        final p = action['scope'] == 'global' ? null : resolveProject(action);
        if ((!isGlobalManager && p == null) || (p != null && !canTouch(p['id'].toString())) || isBlocked(text) ||
            action['supersedesId']!=null && !workspace.memoryItems.any((m)=>m['id']==action['supersedesId'] && m['source']==actor && m['private']!=true && m['projectId']==p?['id']&&m['status']=='active')) {
          rejected.add('save_memory denied outside scope');
          continue;
        }
        workspace.saveMemory(
          category: cat,
          text: text,
          source: actor,
          projectId: p?['id']?.toString(),
          isPrivate: action['isPrivate'] == true,
          supersedesId: action['supersedesId']?.toString(),
          reason: action['reason']?.toString(),
        );
        applied.add('Remembered ($cat) · ${clip(text, 44)}');
        break;

      case 'request_approval':
        final act = action['action']?.toString() ?? 'publish';
        final dest = clean(action['destination']?.toString() ?? '');
        final ver = clean(action['contentVersion']?.toString() ?? 'v1');
        final preview = (action['preview']?.toString() ?? '').trim();
        if (dest.isEmpty || preview.isEmpty) {
          rejected.add('request_approval incomplete');
          continue;
        }
        final p = resolveProject(action);
        if (p != null && !canTouch(p['id'].toString())) {
          rejected.add('request_approval denied outside scope');
          continue;
        }
        final appr = workspace.createApproval(
          action: act,
          destination: dest,
          contentVersion: ver,
          preview: preview,
          projectId: p?['id']?.toString(),
          actor: actor,
        );
        linkedApprovalId ??= appr['id'].toString();
        applied.add('Queued approval · $act on $dest');
        break;

      case 'add_source':
        final p = resolveProject(action);
        final title = clean(action['title']?.toString() ?? '');
        if (p == null || !canTouch(p['id'].toString()) || title.isEmpty) {
          rejected.add('add_source missing project or title');
          continue;
        }
        workspace.addProjectSource(
          p,
          title: title,
          url: action['url']?.toString() ?? '',
          claim: action['claim']?.toString() ?? '',
          status: action['status']=='disputed'?'disputed':'unverified',
          note: action['note']?.toString() ?? '',
        );
        linkedProjectId ??= p['id'].toString();
        applied.add('Source saved · ${clip(title, 40)}');
        break;

      case 'set_shots':
        final p = resolveProject(action);
        final rawShots = action['shots'];
        if (p == null || !canTouch(p['id'].toString()) || rawShots is! List) {
          rejected.add('set_shots missing project or shot list');
          continue;
        }
        final parsed = <Data>[];
        for (int i = 0; i < rawShots.length && i < 25; i++) {
          final item = rawShots[i];
          if (item is! Map) continue;
          parsed.add({
            'id': id(),
            'order': i + 1,
            'durationSec': (item['durationSec'] is num)
                ? (item['durationSec'] as num).toInt().clamp(1, 60)
                : 5,
            'visual': clean(item['visual']?.toString() ?? ''),
            'narration': clean(item['narration']?.toString() ?? ''),
            'caption': clean(item['caption']?.toString() ?? ''),
            'assetStatus': const ['ready', 'needed', 'optional']
                    .contains(item['assetStatus']?.toString())
                ? item['assetStatus'].toString()
                : 'needed',
          });
        }
        if (parsed.isNotEmpty) {
          workspace.replaceProjectShots(p, parsed);
          linkedProjectId ??= p['id'].toString();
          applied.add('Shot list updated (${parsed.length} scenes)');
        }
        break;

      case 'add_experiment':
        final ch = action['channel']?.toString() ?? 'YouTube';
        final obs = clean(action['observation']?.toString() ?? '');
        final hyp = clean(action['hypothesis']?.toString() ?? '');
        final exp = clean(action['experiment']?.toString() ?? '');
        if (!channels.contains(ch) || exp.isEmpty) {
          rejected.add('add_experiment invalid');
          continue;
        }
        workspace.addExperiment(
          channel: ch,
          observation: obs,
          hypothesis: hyp,
          experiment: exp,
          successSignal: action['successSignal']?.toString() ?? '',
        );
        applied.add('Experiment logged · $ch');
        break;

      case 'delegate_to_role':
        final callerRole = (threadKey.contains('/'))
            ? int.tryParse(threadKey.split('/').last) ?? 0
            : 0;
        if (!isGlobalManager && callerRole != 0) {
          rejected.add('delegate_to_role denied (loop prevention)');
          continue;
        }
        final p = resolveProject(action);
        final roleName = action['role']?.toString() ?? '';
        final roleIdx = roles.indexOf(roleName);
        final instruction = (action['instruction']?.toString() ?? '').trim();
        if (p == null ||
            !canTouch(p['id'].toString()) ||
            roleIdx < 0 ||
            instruction.isEmpty) {
          rejected.add('delegate_to_role invalid target');
          continue;
        }
        delegations.add((
          projectId: p['id'].toString(),
          roleIndex: roleIdx,
          instruction: instruction,
        ));
        linkedProjectId ??= p['id'].toString();
        applied.add('Delegated to ${p["name"]} · ${roles[roleIdx]}');
        break;

      default:
        rejected.add('Unsupported action: $type');
    }
  }

  if (applied.isNotEmpty || rejected.isNotEmpty) {
    workspace.recordAudit(
      actor: actor,
      projectId: linkedProjectId ?? scopedProjectId,
      action: 'chat_actions',
      outcome: rejected.isEmpty ? 'ok' : 'partial',
      detail: 'applied=${applied.length}, rejected=${rejected.length}',
    );
  }

  return ActionExecutionSummary(
    appliedLabels: applied,
    rejectedLabels: rejected,
    linkedProjectId: linkedProjectId,
    linkedPostId: linkedPostId,
    linkedApprovalId: linkedApprovalId,
    pendingDelegations: delegations,
  );
}

/// Concise instructions injected only when the active route lacks native MCP tools
/// (e.g. Google Antigravity CLI). Still safe when OpenClaw native tools are present.
const String creatorActionGuide = '''
When (and ONLY when) the creator clearly asks you to create/update records, save drafts, remember a rule, log a source/shot list, queue an approval, or delegate to a project specialist, append a fenced block at the end of your reply:
```creator-action
{"type":"create_project","name":"Bridge Short","goal":"Explain Roman bridges","kind":"YouTube Short"}
```
Supported types (one JSON object or array):
- {"type":"create_project","name":"...","goal":"...","kind":"YouTube Short|Founder story|Channel review|General|Live stream|Daily content"}
- {"type":"add_task","text":"...","projectName":"optional","due":"YYYY-MM-DD"}
- {"type":"add_milestone","projectName":"...","title":"..."}
- {"type":"save_draft_pair","source":"...","xText":"...","linkedInText":"...","angle":"...","projectName":"optional"}
- {"type":"save_memory","category":"preference|decision|lesson|fact","text":"...","reason":"...","scope":"global|project"}
- {"type":"add_source","projectName":"...","title":"...","url":"...","claim":"...","status":"disputed|unverified"}
- {"type":"set_shots","projectName":"...","shots":[{"durationSec":6,"visual":"...","narration":"...","caption":"...","assetStatus":"needed|ready|optional"}]}
- {"type":"add_experiment","channel":"X|LinkedIn|YouTube","observation":"...","hypothesis":"...","experiment":"...","successSignal":"..."}
- {"type":"request_approval","action":"publish|reply|outreach|delete|edit_sensitive|spend","destination":"...","contentVersion":"v1","preview":"..."}
- {"type":"delegate_to_role","projectName":"...","role":"Researcher|Analyst|Social manager|Producer|Editor|Designer","instruction":"..."}
Rules: Never emit a creator-action block for normal Q&A or brainstorming. Never claim a post was published or money was spent. Never invent personal experiences, metrics, quotes, or sources.''';
