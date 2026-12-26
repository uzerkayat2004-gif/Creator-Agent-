import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'browser_service.dart';
import 'computer_use.dart';
import 'creator_toolkit.dart';
import 'openclaw_secrets.dart';
import 'role_capabilities.dart';
import 'workspace.dart';

typedef DelegateHandler = Future<Map<String, dynamic>> Function({
  required String fromThread,
  required String projectId,
  required int roleIndex,
  required String instruction,
  required bool waitForReply,
});

/// Single-writer authenticated loopback bridge server used by the OpenClaw
/// `creator-agent` tool plugin AND by AgentController's validated `creator-tool`
/// loop (so Google Antigravity and native OpenClaw models share the EXACT same
/// permissions, tools, and safety invariants).
class CreatorBridgeServer {
  CreatorBridgeServer({
    required this.workspace,
    required this.token,
    required this.portFile,
    CreatorToolkit? toolkit,
    BrowserServiceClient? browser,
    ComputerUse? computer,
    this.allowDesktop,
    this.allowTools,
    String? dataDir,
    this.onSave,
    this.onDelegate,
  }) : computer = computer ?? ComputerUse(),
       toolkit = toolkit ??
            CreatorToolkit(
              dataDir: dataDir ?? portFile.parent.parent.path,
            ),
       browser = browser ??
           BrowserServiceClient(
             dataDir: dataDir ?? portFile.parent.parent.path,
             toolkit: toolkit ??
                 CreatorToolkit(
                   dataDir: dataDir ?? portFile.parent.parent.path,
                 ),
           );

  final Workspace workspace;
  final String token;
  final File portFile;
  final CreatorToolkit toolkit;
  final BrowserServiceClient browser;
  final ComputerUse computer;
  final bool Function(String thread)? allowDesktop;
  final bool Function(String thread)? allowTools;
  final void Function()? onSave;
  final DelegateHandler? onDelegate;

  HttpServer? _server;
  int? get port => _server?.port;

  Future<void> start() async {
    if (_server != null) return;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    portFile.parent.createSync(recursive: true);
    portFile.writeAsStringSync('${server.port}', flush: true);
    server.listen(_handleRequest, onError: (_) {}, cancelOnError: false);
  }

  Future<void> stop() async {
    computer.stop();
    final s = _server;
    _server = null;
    try {
      if (portFile.existsSync()) portFile.deleteSync();
    } catch (_) {}
    if (s != null) await s.close(force: true);
    await browser.stop();
  }

  Future<void> _handleRequest(HttpRequest req) async {
    try {
      if (req.headers.value('origin') != null) {
        await _json(req, 403, {'ok': false, 'error': 'Browser requests rejected.'});
        return;
      }
      if (req.method != 'POST' || req.uri.path != '/v1/tool') {
        await _json(req, 404, {'ok': false, 'error': 'Not found.'});
        return;
      }
      final auth = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
      if (!auth.startsWith('Bearer ')) {
        await _json(req, 401, {'ok': false, 'error': 'Unauthorized.'});
        return;
      }
      final provided = auth.substring(7).trim();
      if (!SecretVault.constantTimeEquals(provided, token)) {
        await _json(req, 401, {'ok': false, 'error': 'Unauthorized.'});
        return;
      }
      final bytes = await req.fold<List<int>>([], (acc, chunk) {
        if (acc.length + chunk.length > 262144) {
          throw const FormatException('Payload too large');
        }
        acc.addAll(chunk);
        return acc;
      });
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) {
        await _json(req, 400, {'ok': false, 'error': 'Invalid JSON payload.'});
        return;
      }
      final tool = decoded['tool']?.toString() ?? '';
      final args = decoded['args'] is Map
          ? Map<String, dynamic>.from(decoded['args'] as Map)
          : <String, dynamic>{};
      final caller = decoded['caller'] is Map
          ? Map<String, dynamic>.from(decoded['caller'] as Map)
          : <String, dynamic>{};

      final result = await dispatch(tool, args, caller);
      onSave?.call();
      await _json(req, result['ok'] == false ? 400 : 200, result);
    } on FormatException catch (e) {
      await _json(req, 400, {'ok': false, 'error': e.message});
    } catch (_) {
      await _json(req, 500, {'ok': false, 'error': 'Internal tool error.'});
    }
  }

  /// Validate local media paths before passing to FFmpeg/Whisper.
  bool _isAllowedMediaPath(String raw) {
    if (raw.trim().isEmpty) return false;
    final f = File(raw);
    if (!f.existsSync()) return false;
    final lower = raw.toLowerCase();
    return RegExp(r'\.(mp4|mov|m4v|mkv|webm|mp3|wav|m4a|png|jpg|jpeg|webp|srt)$')
        .hasMatch(lower);
  }

  Future<Map<String, dynamic>> dispatch(
    String tool,
    Map<String, dynamic> args,
    Map<String, dynamic> caller,
  ) async {
    final sessionKey = caller['sessionKey']?.toString() ?? '';
    final callerThread = sessionKey.isEmpty
        ? null
        : workspace.threadKeyForSession(sessionKey);
    final callerRoleIdx = (callerThread != null && callerThread.contains('/'))
        ? int.tryParse(callerThread.split('/').last) ?? 0
        : 0;
    final inferredAgentId = callerThread == 'home'
        ? 'creator-manager'
        : (callerThread != null && callerThread.contains('/'))
            ? roleAgentIds[callerRoleIdx.clamp(0, roleAgentIds.length - 1)]
            : (caller['agentId']?.toString() ?? 'creator-manager');
    final isGlobalManager =
        callerThread == 'home' || inferredAgentId == 'creator-manager';
    final scopedProjectId = (callerThread != null && callerThread.contains('/'))
        ? callerThread.split('/').first
        : null;

    if (callerThread != null && allowTools?.call(callerThread) == false) {
      return ComputerUse.blocked('Tools are disabled for this turn.');
    }
    if (!canRoleUseTool(inferredAgentId, tool)) {
      workspace.recordAudit(
        actor: inferredAgentId,
        projectId: scopedProjectId,
        action: 'tool_denied',
        outcome: 'denied',
        detail: '$inferredAgentId cannot invoke $tool',
      );
      return {
        'ok': false,
        'error': 'Role "$inferredAgentId" does not have permission for "$tool".',
      };
    }

    bool canAccessProject(String projectId) =>
        isGlobalManager || scopedProjectId == projectId;

    // Apply the same project boundary before every tool, including media and files.
    final requestedId = args['projectId']?.toString().trim() ?? '';
    if (requestedId.isNotEmpty && !canAccessProject(requestedId)) {
      workspace.recordAudit(actor: inferredAgentId, projectId: scopedProjectId,
        action: 'tool_denied', outcome: 'denied', detail: 'Project scope mismatch for $tool');
      return {'ok': false, 'error': 'Access denied outside project scope.'};
    }

    // Local inputs for a project specialist must resolve within its own folder.
    if (!isGlobalManager && scopedProjectId != null) {
      for (final key in ['path', 'srtPath', 'audioPath', 'backgroundImage']) {
        final raw = args[key]?.toString() ?? '';
        if (raw.isEmpty) continue;
        const error = {'ok': false, 'error': 'Add this file to the current project folder in Files first.'};
        try {
          if (raw.startsWith(r'\\') || raw.startsWith('//')) return error;
          String normalized(String value) => Platform.isWindows ? value.toLowerCase() : value;
          final root = normalized(toolkit.outputDirFor(scopedProjectId).resolveSymbolicLinksSync()) + Platform.pathSeparator;
          final path = normalized(File(raw).resolveSymbolicLinksSync());
          if (!path.startsWith(root)) return error;
        } on FileSystemException {
          return error;
        }
      }
    }

    Data? resolveProjectArg() {
      final pid = args['projectId']?.toString().trim() ?? scopedProjectId ?? '';
      if (pid.isNotEmpty) {
        final byId = workspace.find(pid);
        if (byId != null) return byId;
      }
      final name = args['projectName']?.toString().trim().toLowerCase() ??
          args['name']?.toString().trim().toLowerCase() ??
          '';
      if (name.isNotEmpty) {
        return workspace.projects
            .where((x) => canAccessProject(x['id'].toString()) && x['name'].toString().toLowerCase() == name)
            .firstOrNull;
      }
      return null;
    }

    switch (tool) {
      case 'ca_list_tools':
        final probe = await toolkit.probeCapabilities();
        final allowed = roleToolAllowlist[inferredAgentId] ?? const <String>[];
        return {
          'ok': true,
          'agentId': inferredAgentId,
          'allowedTools': allowed,
          'capabilities': {...probe, 'windowsComputer':computer.available},
        };

      case 'ca_list_projects':
        final includeArchived = args['includeArchived'] == true;
        final query = (args['query']?.toString() ?? '').toLowerCase();
        final list = workspace.projects.where((p) {
          if (!includeArchived && p['closed'] == true) return false;
          if (!canAccessProject(p['id'].toString())) return false;
          if (query.isNotEmpty &&
              !p['name'].toString().toLowerCase().contains(query)) {
            return false;
          }
          return true;
        }).map(_projectSummary).toList();
        return {'ok': true, 'projects': list};

      case 'ca_find_project':
        final p = resolveProjectArg();
        if (p == null) return {'ok': false, 'error': 'Project not found.'};
        if (!canAccessProject(p['id'].toString())) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        return {
          'ok': true,
          'project': {
            ..._projectSummary(p),
            'goal': p['goal'],
            'steps': p['steps'],
            'sources': workspace.projectSources(p),
            'shots': workspace.projectShots(p),
            'covers': workspace.projectCovers(p),
            'team': (p['team'] as List).map((i) => roles[i as int]).toList(),
            'artifacts': workspace.artifacts
                .where((a) => a['projectId'] == p['id'])
                .take(12)
                .toList(),
          },
        };

      case 'ca_read_project_thread':
        final p = resolveProjectArg();
        if (p == null) return {'ok': false, 'error': 'Project not found.'};
        if (!canAccessProject(p['id'].toString())) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final roleName = args['role']?.toString() ?? '';
        final roleIdx = roles.indexOf(roleName);
        if (roleIdx < 0) {
          return {'ok': false, 'error': 'Unknown role: $roleName'};
        }
        final limit = (args['limit'] is num)
            ? (args['limit'] as num).toInt().clamp(1, 20)
            : 10;
        final tk = '${p["id"]}/$roleIdx';
        final msgs = workspace.messages(tk).where((m)=>workspace.canRecall(m)||
          (workspace.recallEnabled && m['me']==false && m['origin']==null && m['source']==roleName &&
            m['noRecall']!=true && m['state']==null && !workspace.containsProtectedContent(m['body']))).toList();
        final slice = msgs.length <= limit ? msgs : msgs.sublist(msgs.length - limit);
        return {
          'ok': true,
          'project': p['name'],
          'role': roleName,
          'threadKey': tk,
          'messages': slice
              .map((m) => {
                    'from': m['me'] == true ? 'Owner/Caller' : (m['source'] ?? roleName),
                    'state': m['state'],
                    'at': m['at'],
                    'body': clip(m['body'].toString(), 600),
                  })
              .toList(),
        };

      case 'ca_create_project':
        final name = clean(args['name']?.toString() ?? '');
        if (name.isEmpty) return {'ok': false, 'error': 'Project name is required.'};
        final goal = (args['goal']?.toString() ?? '').trim();
        final kindStr = args['kind']?.toString();
        final kindIdx = kindStr != null && kinds.contains(kindStr)
            ? kinds.indexOf(kindStr)
            : Workspace.infer('$name $goal');
        final p = workspace.create(name, goal, kindIdx);
        workspace.save();
        return {'ok': true, 'project': _projectSummary(p)};

      case 'ca_add_milestone':
        final p = resolveProjectArg();
        final title = args['title']?.toString() ?? '';
        if (p == null) return {'ok': false, 'error': 'Project not found.'};
        if (!canAccessProject(p['id'].toString())) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final step = workspace.step(p, title);
        if (step == null) return {'ok': false, 'error': 'Milestone title required.'};
        workspace.save();
        return {'ok': true, 'milestone': step, 'status': Workspace.status(p)};

      case 'ca_toggle_milestone':
        final p = resolveProjectArg();
        final mid = args['milestoneId']?.toString() ?? '';
        if (p == null) return {'ok': false, 'error': 'Project not found.'};
        if (!canAccessProject(p['id'].toString())) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final m = (p['steps'] as List)
            .cast<Data>()
            .where((s) => s['id'] == mid)
            .firstOrNull;
        if (m == null) return {'ok': false, 'error': 'Milestone not found.'};
        workspace.flip(p, m, value: args['done'] is bool ? args['done'] as bool : null);
        workspace.save();
        return {'ok': true, 'milestone': m, 'progress': Workspace.progress(p)};

      case 'ca_list_tasks':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        final includeDone = args['includeDone'] == true;
        final list = workspace.tasks.where((t) {
          if (!includeDone && t['done'] == true) return false;
          if (!isGlobalManager && t['project'] != scopedProjectId) return false;
          if (pid != null && pid.isNotEmpty && t['project'] != pid) return false;
          return true;
        }).toList();
        return {'ok': true, 'tasks': list};

      case 'ca_add_task':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        DateTime? due;
        final dueRaw = args['due']?.toString();
        if (dueRaw != null && dueRaw.isNotEmpty) due = DateTime.tryParse(dueRaw);
        final t = workspace.task(args['text']?.toString() ?? '', project: pid, due: due);
        if (t == null) return {'ok': false, 'error': 'Task text required.'};
        workspace.save();
        return {'ok': true, 'task': t};

      case 'ca_complete_task':
        final tid = args['taskId']?.toString() ?? '';
        final t = workspace.tasks.where((x) => x['id'] == tid).firstOrNull;
        if (t == null) return {'ok': false, 'error': 'Task not found.'};
        if (t['project'] != null && !canAccessProject(t['project'].toString())) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        t['done'] = args['done'] is bool ? args['done'] as bool : true;
        workspace.save();
        return {'ok': true, 'task': t};

      case 'ca_get_brief':
        final dateStr = args['date']?.toString();
        final when = dateStr != null ? DateTime.tryParse(dateStr) : null;
        return {'ok': true, 'brief': workspace.brief(when)};

      case 'ca_get_metrics':
        final ch = args['channel']?.toString();
        final days = (args['days'] is num) ? (args['days'] as num).toInt().clamp(1, 90) : 7;
        return {
          'ok': true,
          'review': workspace.channelReview(channel: ch, windowDays: days),
          if (isGlobalManager) 'manualPostObservations': workspace.evidenceSummary(
            channel: ch, from: DateTime.now().subtract(Duration(days: days))),
        };

      case 'ca_record_draft':
        final source = (args['source']?.toString() ?? '').trim();
        final xText = (args['xText']?.toString() ?? '').trim();
        final linkedInText = (args['linkedInText']?.toString() ?? '').trim();
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        if (source.isEmpty || xText.isEmpty || linkedInText.isEmpty) {
          return {'ok': false, 'error': 'source, xText, and linkedInText are required.'};
        }
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final repeat = workspace.repeated(source);
        final key = callerThread ?? 'home';
        final post = workspace.post(
          source,
          xText,
          linkedInText,
          inferredAgentId,
          key,
          projectId: pid,
          angle: args['angle']?.toString(),
        );
        workspace.save();
        return {
          'ok': true,
          'postId': post['id'],
          'similarRecentAngle': repeat,
          'publishing': 'off_private_draft_only',
        };

      case 'ca_list_recent_drafts':
        final limit = (args['limit'] is num) ? (args['limit'] as num).toInt().clamp(1, 30) : 10;
        final posts = workspace.rows('posts').where((p) {
          if (isGlobalManager) return true;
          return p['projectId'] == scopedProjectId;
        }).take(limit).map((p) => {
              'id': p['id'],
              'at': p['at'],
              'source': clip(p['source'].toString(), 200),
              'origin': p['origin'],
              'angle': p['angle'],
              'xVersions': (p['X'] as List).length,
              'linkedInVersions': (p['LinkedIn'] as List).length,
            }).toList();
        return {'ok': true, 'drafts': posts};

      case 'ca_memory_search':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final items = workspace.searchMemory(
          query: args['query']?.toString() ?? '',
          projectId: isGlobalManager ? pid : scopedProjectId,
          includeHistorical: args['includeHistorical'] == true,
          includePrivate: false,
        );
        final query=args['query']?.toString().trim()??'';
        final searchKey=pid==null?'home':'$pid/0';
        return {'ok': true, 'items': items.where((m)=>!workspace.containsProtectedContent(m['text'])).take(20).toList(),
          if(query.isNotEmpty && (isGlobalManager||scopedProjectId!=null))'conversationMatches':workspace.recall(searchKey,query,searchOnly:true,limit:6)};

      case 'ca_memory_save':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final oldId=args['supersedesId']?.toString();
        if(oldId!=null&&oldId.isNotEmpty&&!workspace.memoryItems.any((m)=>m['id']==oldId&&m['projectId']==pid&&m['status']=='active'&&m['private']!=true&&m['source']==inferredAgentId)){
          return {'ok':false,'error':'Ask the creator to correct this memory.'};
        }
        final rec = workspace.saveMemory(
          category: args['category']?.toString() ?? 'decision',
          text: args['text']?.toString() ?? '',
          source: inferredAgentId,
          projectId: isGlobalManager ? pid : scopedProjectId,
          isPrivate: args['isPrivate'] == true,
          supersedesId: args['supersedesId']?.toString(),
          expiresAt: args['expiresAt']?.toString(),
          reason: args['reason']?.toString(),
        );
        workspace.save();
        return {'ok': true, 'memory': rec};

      case 'ca_list_approvals':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        final onlyPending = args['onlyPending'] == true;
        final list = workspace.approvals.where((a) {
          if (onlyPending && a['status'] != 'pending') return false;
          if (!isGlobalManager && a['projectId'] != scopedProjectId) return false;
          if (pid != null && pid.isNotEmpty && a['projectId'] != pid) return false;
          return true;
        }).toList();
        return {'ok': true, 'approvals': list};

      case 'ca_request_approval':
        final pid = args['projectId']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final rec = workspace.createApproval(
          action: args['action']?.toString() ?? 'publish',
          destination: args['destination']?.toString() ?? '',
          contentVersion: args['contentVersion']?.toString() ?? 'v1',
          preview: args['preview']?.toString() ?? '',
          projectId: pid,
          actor: inferredAgentId,
        );
        workspace.save();
        return {
          'ok': true,
          'approval': rec,
          'note': 'Stopped for human approval. Do NOT claim this action succeeded.',
        };

      case 'ca_delegate_to_role':
        if (!isGlobalManager && callerRoleIdx != 0) {
          return {
            'ok': false,
            'error': 'Only the Creator manager or Project manager may delegate to specialists (loop prevention).',
          };
        }
        final p = resolveProjectArg();
        if (p == null) return {'ok': false, 'error': 'Project not found.'};
        final pid = p['id'].toString();
        if (!canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final roleName = args['role']?.toString() ?? '';
        final roleIdx = roles.indexOf(roleName);
        if (roleIdx < 0) {
          return {'ok': false, 'error': 'Unknown role: $roleName'};
        }
        if (!(p['team'] as List).contains(roleIdx)) {
          (p['team'] as List).add(roleIdx);
          workspace.sessionKeyFor('$pid/$roleIdx');
        }
        final instruction = (args['instruction']?.toString() ?? '').trim();
        if (instruction.isEmpty) {
          return {'ok': false, 'error': 'Delegation instruction is required.'};
        }
        if (onDelegate == null) {
          return {'ok': false, 'error': 'Delegation runner is unavailable.'};
        }
        return onDelegate!(
          fromThread: callerThread ?? 'home',
          projectId: pid,
          roleIndex: roleIdx,
          instruction: instruction,
          waitForReply: args['waitForReply'] != false,
        );

      // --- Real Research, Scraping & Social Intelligence Tools ---
      case 'ca_web_search':
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, await toolkit.invoke('web_search', args, projectId: scopedProjectId, timeout: const Duration(seconds: 30)));
      case 'ca_web_fetch':
        final result = await toolkit.invoke('web_fetch', args, projectId:scopedProjectId, timeout:const Duration(seconds:40));
        final text = result['text']?.toString().trim() ?? '';
        // A successfully fetched JavaScript shell has no useful answer. Use
        // the existing isolated profile once. Never retry a denied request.
        if (result['ok']==true && result['engine']=='urllib' &&
            result['status']==200 && (text.isEmpty || (text.length<600 &&
            RegExp(r'enable javascript|requires javascript|javascript is disabled',caseSensitive:false).hasMatch(text))) &&
            canRoleUseTool(inferredAgentId,'ca_browser_open') && callerThread != null) {
          final rendered = await dispatch('ca_browser_open', {
            'url':args['url'], if(requestedId.isNotEmpty)'projectId':requestedId,
          },caller);
          return _auditAndReturn(inferredAgentId,scopedProjectId,tool,
            {...rendered, 'fallback':'ca_browser_open', 'reason':'Static page required rendering.'});
        }
        return _auditAndReturn(inferredAgentId,scopedProjectId,tool,result);
      case 'ca_youtube_search':
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, await toolkit.invoke('youtube_search', args, projectId: scopedProjectId, timeout: const Duration(seconds: 45)));
      case 'ca_youtube_channel':
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, await toolkit.invoke('youtube_channel', args, projectId: scopedProjectId, timeout: const Duration(seconds: 50)));
      case 'ca_youtube_transcript':
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, await toolkit.invoke('youtube_transcript', args, projectId: scopedProjectId, timeout: const Duration(seconds: 55)));
      case 'ca_x_search':
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, await toolkit.invoke('x_search', args, projectId: scopedProjectId, timeout: const Duration(seconds: 30)));
      case 'ca_reddit_search':
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, await toolkit.invoke('reddit_search', args, projectId: scopedProjectId, timeout: const Duration(seconds: 30)));
      case 'ca_feed_fetch':
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool, await toolkit.invoke('feed_fetch', args, projectId: scopedProjectId, timeout: const Duration(seconds: 30)));

      // --- Project Sources, Shots & Experiments ---
      case 'ca_add_source':
        final p = resolveProjectArg();
        final title = clean(args['title']?.toString() ?? '');
        if (p == null || !canAccessProject(p['id'].toString()) || title.isEmpty) {
          return {'ok': false, 'error': 'Project and source title are required.'};
        }
        final src = workspace.addProjectSource(
          p,
          title: title,
          url: args['url']?.toString() ?? '',
          claim: args['claim']?.toString() ?? '',
          status: args['status']=='disputed'?'disputed':'unverified',
          note: args['note']?.toString() ?? '',
        );
        workspace.save();
        return {'ok': true, 'source': src};

      case 'ca_get_shots':
        final p = resolveProjectArg();
        if (p == null || !canAccessProject(p['id'].toString())) {
          return {'ok': false, 'error': 'Project not found or outside scope.'};
        }
        return {'ok': true, 'project': p['name'], 'shots': workspace.projectShots(p)};

      case 'ca_set_shots':
        final p = resolveProjectArg();
        final rawShots = args['shots'];
        if (p == null || !canAccessProject(p['id'].toString()) || rawShots is! List) {
          return {'ok': false, 'error': 'Project and shots[] are required.'};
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
        if (parsed.isEmpty) {
          return {'ok': false, 'error': 'At least one valid shot is required.'};
        }
        workspace.replaceProjectShots(p, parsed);
        workspace.save();
        return {'ok': true, 'shotsCount': parsed.length, 'shots': parsed};

      case 'ca_add_experiment':
        final ch = args['channel']?.toString() ?? 'YouTube';
        final exp = clean(args['experiment']?.toString() ?? '');
        if (!channels.contains(ch) || exp.isEmpty) {
          return {'ok': false, 'error': 'Valid channel and experiment text required.'};
        }
        final rec = workspace.addExperiment(
          channel: ch,
          observation: clean(args['observation']?.toString() ?? ''),
          hypothesis: clean(args['hypothesis']?.toString() ?? ''),
          experiment: exp,
          successSignal: args['successSignal']?.toString() ?? '',
        );
        workspace.save();
        return {'ok': true, 'experiment': rec};

      // --- Producer, Editor & Designer Media Tools ---
      case 'ca_tts_generate':
        if (workspace.containsProtectedContent(args['text']?.toString() ?? '')) {
          return {'ok': false, 'error': 'Remove private details before generating speech.'};
        }
        final p = resolveProjectArg();
        final res = await toolkit.invoke(
          'tts_generate',
          args,
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 75),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 4,
            kind: 'audio',
            title: 'Voiceover (${res["durationSec"] ?? "?"}s)',
            path: res['path'].toString(),
            summary: '${res["engine"]??"Speech"} · ${res["voice"]??"default voice"}',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, p?['id']?.toString() ?? scopedProjectId, tool, res);

      case 'ca_transcribe_audio':
        final path = args['path']?.toString() ?? '';
        if (!_isAllowedMediaPath(path)) {
          return {'ok': false, 'error': 'Provide an existing local audio/video file.'};
        }
        final p = resolveProjectArg();
        final res = await toolkit.invoke(
          'transcribe_audio',
          args,
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 150),
        );
        if (res['ok'] == true && p != null && res['srtPath'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'captions',
            title: 'SRT Captions (${res["language"] ?? "auto"})',
            path: res['srtPath'].toString(),
            summary: 'faster-whisper local transcription',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, p?['id']?.toString() ?? scopedProjectId, tool, res);

      case 'ca_media_probe':
        final path = args['path']?.toString() ?? '';
        if (!_isAllowedMediaPath(path)) {
          return {'ok': false, 'error': 'Provide an existing local media file.'};
        }
        return await toolkit.invoke('media_probe', args, projectId: scopedProjectId, timeout: const Duration(seconds: 30));

      case 'ca_extract_frames':
        final path = args['path']?.toString() ?? '';
        if (!_isAllowedMediaPath(path)) {
          return {'ok': false, 'error': 'Provide an existing local video file.'};
        }
        final p = resolveProjectArg();
        final res = await toolkit.invoke(
          'extract_frames',
          args,
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 60),
        );
        if (res['ok'] == true && p != null && res['frames'] is List && (res['frames'] as List).isNotEmpty) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'frames',
            title: '${(res["frames"] as List).length} review keyframes',
            path: ((res['frames'] as List).first as Map)['path']?.toString(),
            summary: 'FFmpeg extracted frames',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, p?['id']?.toString() ?? scopedProjectId, tool, res);

      case 'ca_generate_cover':
        final p = resolveProjectArg();
        final res = await toolkit.invoke(
          'generate_cover',
          args,
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 40),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addProjectCover(
            p,
            title: args['title']?.toString() ?? 'Cover',
            hook: args['subtitle']?.toString() ?? '${args["palette"] ?? "twilight"} cover',
            path: res['path'].toString(),
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, p?['id']?.toString() ?? scopedProjectId, tool, res);

      case 'ca_render_hyperframes':
        final p = resolveProjectArg();
        final shots = (args['shots'] is List && (args['shots'] as List).isNotEmpty)
            ? args['shots']
            : (p != null ? workspace.projectShots(p) : const []);
        if ((shots as List).isEmpty) {
          return {'ok': false, 'error': 'No shots found. Add scenes or ask Producer for a shot plan first.'};
        }
        final renderArgs = {
          ...args,
          'title': args['title'] ?? p?['name'] ?? 'Creator Short',
          'shots': shots,
        };
        final res = await toolkit.invoke(
          'render_hyperframes',
          renderArgs,
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 180),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'video',
            title: 'HyperFrames 9:16 (${res["durationSec"]}s)',
            path: res['path'].toString(),
            summary: res['hasAudio'] == true ? 'With voiceover audio' : 'Visual cut (no narration audio attached)',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, p?['id']?.toString() ?? scopedProjectId, tool, res);

      case 'ca_scaffold_remotion':
        final p = resolveProjectArg();
        final shots = p != null ? workspace.projectShots(p) : const [];
        final res = await toolkit.invoke(
          'scaffold_remotion',
          {'title': args['title'] ?? p?['name'] ?? 'Creator Short', 'shots': shots},
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 30),
        );
        if (res['ok'] == true && p != null && res['projectDir'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'remotion',
            title: 'Remotion React project',
            path: res['projectDir'].toString(),
            summary: 'Editable React/Remotion source (${res["totalSeconds"]}s)',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, p?['id']?.toString() ?? scopedProjectId, tool, res);

      case 'ca_assemble_timeline':
        final p = resolveProjectArg();
        final shots = p != null ? workspace.projectShots(p) : const [];
        final scenes = (args['scenes'] as List?) ??
            [
              for (final s in shots)
                {
                  'path': s['assetPath'] ?? s['path'],
                  'durationSec': s['durationSec'] ?? 4,
                },
            ];
        final res = await toolkit.invoke(
          'assemble_timeline',
          {
            'scenes': scenes,
            'audioPath': args['audioPath'],
            'srtPath': args['srtPath'],
          },
          projectId: p?['id']?.toString() ?? scopedProjectId,
          timeout: const Duration(seconds: 180),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'video',
            title: 'Assembled vertical cut',
            path: res['path'].toString(),
            summary: res['ready'] == true
                ? '1080x1920 with audio and captions'
                : 'Timeline assembled; quality gate still open',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, p?['id']?.toString() ?? scopedProjectId, tool, res);

      // --- 0.13.0 Per-Project, Per-Agent Persistent Native Browser Tools ---
      case 'ca_computer_observe':
      case 'ca_computer_act':
        if (callerThread == null || caller['agentId'] != inferredAgentId ||
            allowDesktop?.call(callerThread) != true || requestedId.isNotEmpty) {
          return _auditAndReturn(inferredAgentId, scopedProjectId, tool,
            ComputerUse.blocked('Computer use needs a direct owner request in the current thread.'));
        }
        final owner = scopedProjectId == null ? 'Main Chat' : '$inferredAgentId · project $scopedProjectId';
        final res = await computer.execute(callerThread,owner,tool,args,
            privateText: workspace.containsProtectedContent);
        return _auditAndReturn(inferredAgentId, scopedProjectId, tool,res);

      case 'ca_browser_open':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId ?? 'home';
        final outDir = toolkit.outputDirFor(pid).path;
        final res = await browser.call({
          'action': 'open',
          'projectId': pid,
          'role': inferredAgentId,
          'url': args['url']?.toString() ?? '',
          'newTab': args['newTab'] == true,
          'fromAgent': true,
          'outputDir': outDir,
        });
        return _auditAndReturn(inferredAgentId, pid == 'home' ? null : pid, tool, res);

      case 'ca_browser_snapshot':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId ?? 'home';
        final outDir = toolkit.outputDirFor(pid).path;
        final res = await browser.call({
          'action': 'snapshot',
          'projectId': pid,
          'role': inferredAgentId,
          if ((args['url']?.toString() ?? '').trim().isNotEmpty) 'url': args['url'].toString().trim(),
          'screenshot': args['screenshot'] != false,
          'includeBase64': false,
          'fromAgent': true,
          'outputDir': outDir,
        });
        if (res['ok'] == true && p != null && res['path'] != null && args['saveArtifact'] != false) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: callerRoleIdx,
            kind: 'snapshot',
            title: 'Snapshot · ${clip(res["title"]?.toString() ?? res["url"]?.toString() ?? "Page", 42)}',
            path: res['path'].toString(),
            summary: res['url']?.toString() ?? 'Isolated agent browser snapshot',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, pid == 'home' ? null : pid, tool, res);

      case 'ca_browser_act':
        const allowedAgentActions = {
          'click',
          'type',
          'press',
          'select',
          'hover',
          'scroll',
          'back',
          'forward',
          'reload',
          'wait',
          'new_tab',
          'switch_tab',
          'close_tab',
        };
        final requestedAction = (args['action']?.toString() ?? '').trim().toLowerCase();
        if (!allowedAgentActions.contains(requestedAction)) {
          return _auditAndReturn(inferredAgentId, scopedProjectId, tool, {
            'ok': false,
            'error': 'Browser action "$requestedAction" is not allowed for agents.',
          });
        }
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId ?? 'home';
        final outDir = toolkit.outputDirFor(pid).path;
        final res = await browser.call({
          ...args,
          'action': requestedAction,
          'projectId': pid,
          'role': inferredAgentId,
          'fromAgent': true,
          'outputDir': outDir,
        });
        return _auditAndReturn(inferredAgentId, pid == 'home' ? null : pid, tool, res);

      case 'ca_browser_tabs':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId ?? 'home';
        final res = await browser.call(
          {
            'action': 'tabs',
            'projectId': pid,
            'role': inferredAgentId,
            'fromAgent': true,
          },
          allowLazyStart: false,
        );
        return _auditAndReturn(inferredAgentId, pid == 'home' ? null : pid, tool, res);

      case 'ca_media_search':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await toolkit.invoke(
            'media_search',
            args,
            projectId: scopedProjectId,
            timeout: const Duration(seconds: 30),
          ),
        );

      case 'ca_download_asset':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        final res = await toolkit.invoke(
          'download_asset',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 45),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: callerRoleIdx,
            kind: 'asset',
            title: clip(args['fileName']?.toString() ?? 'Downloaded asset', 42),
            path: res['path'].toString(),
            summary: res['sourceUrl']?.toString() ?? 'Public asset download',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, pid, tool, res);

      case 'ca_list_project_files':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        return await toolkit.invoke(
          'list_project_files',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 35),
        );

      case 'ca_read_project_file':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        return await toolkit.invoke(
          'read_project_file',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 35),
        );

      case 'ca_write_project_file':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        if (pid != null && !canAccessProject(pid)) {
          return {'ok': false, 'error': 'Access denied outside project scope.'};
        }
        final res = await toolkit.invoke(
          'write_project_file',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 35),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: callerRoleIdx,
            kind: 'file',
            title: clip(args['relativePath']?.toString() ?? 'Project file', 48),
            path: res['path'].toString(),
            summary: 'Saved inside project output folder (${res["bytes"] ?? 0} bytes)',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, pid, tool, res);

      case 'ca_read_pdf':
        final pdfPath = args['path']?.toString() ?? '';
        if (pdfPath.trim().isEmpty || !pdfPath.toLowerCase().endsWith('.pdf') || !File(pdfPath).existsSync()) {
          return {'ok': false, 'error': 'Provide an existing local .pdf file.'};
        }
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await toolkit.invoke(
            'read_pdf',
            args,
            projectId: scopedProjectId,
            timeout: const Duration(seconds: 40),
          ),
        );

      case 'ca_video_edit':
        final mediaPath = args['path']?.toString() ?? '';
        if (!_isAllowedMediaPath(mediaPath)) {
          return {'ok': false, 'error': 'Provide an existing local video/audio file.'};
        }
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        final res = await toolkit.invoke(
          'video_edit',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 180),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: 5,
            kind: 'video',
            title: 'FFmpeg ${args["operation"] ?? "edit"}',
            path: res['path'].toString(),
            summary: 'Edited video (${res["bytes"] ?? 0} bytes)',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, pid, tool, res);

      case 'ca_render_diagram':
        final p = resolveProjectArg();
        final pid = p?['id']?.toString() ?? scopedProjectId;
        final res = await toolkit.invoke(
          'render_diagram',
          args,
          projectId: pid,
          timeout: const Duration(seconds: 45),
        );
        if (res['ok'] == true && p != null && res['path'] != null) {
          workspace.addArtifact(
            projectId: p['id'].toString(),
            role: callerRoleIdx,
            kind: 'diagram',
            title: clip(args['title']?.toString() ?? 'Diagram', 46),
            path: res['path'].toString(),
            summary: '${res["width"] ?? 1280}x${res["height"] ?? 720} visual PNG',
          );
          workspace.save();
        }
        return _auditAndReturn(inferredAgentId, pid, tool, res);

      case 'ca_github_activity':
        return _auditAndReturn(
          inferredAgentId,
          scopedProjectId,
          tool,
          await toolkit.invoke(
            'github_activity',
            args,
            projectId: scopedProjectId,
            timeout: const Duration(seconds: 30),
          ),
        );

      default:
        return {'ok': false, 'error': 'Unknown tool: $tool'};
    }
  }

  Map<String, dynamic> _auditAndReturn(
    String actor,
    String? projectId,
    String tool,
    Map<String, dynamic> res,
  ) {
    workspace.recordAudit(
      actor: actor,
      projectId: projectId,
      action: tool,
      outcome: res['ok'] == true ? 'ok' : 'error',
      detail: res['ok'] == true ? null : clip(res['error']?.toString() ?? 'failed', 180),
    );
    return res;
  }

  Map<String, dynamic> _projectSummary(Data p) => {
        'id': p['id'],
        'name': p['name'],
        'kind': kinds[p['kind'] as int],
        'closed': p['closed'] == true,
        'progress': Workspace.progress(p),
        'status': Workspace.status(p),
      };

  Future<void> _json(HttpRequest req, int status, Map<String, dynamic> body) async {
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..headers.set('Cache-Control', 'no-store')
      ..write(jsonEncode(body));
    await req.response.close();
  }
}
