import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'accounts.dart';
import 'activity_panel.dart';
import 'agent_controller.dart';
import 'agent_timeline.dart';
import 'attachments.dart';
import 'browser_panel.dart';
import 'browser_service.dart';
import 'channel_panel.dart';
import 'chat_finish.dart';
import 'connect.dart';
import 'design.dart';
import 'appearance.dart';
import 'app_version.dart';
import 'desktop_shell.dart';
import 'device_bridge.dart';
import 'intent.dart';
import 'onboarding.dart';
import 'operations.dart';
import 'proactive.dart';
import 'publishing.dart';
import 'project_outputs.dart';
import 'openclaw_client.dart';
import 'render.dart';
import 'rich_text.dart';
import 'role_capabilities.dart';
import 'shorts_panel.dart';
import 'tools_panel.dart';
import 'component_update.dart';
import 'update_service.dart';
import 'voice_input.dart';
import 'workspace.dart';

part 'video.dart';
part 'dialogs.dart';
part 'studio.dart';
part 'manager_panel.dart';
part 'round2_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final dir = Platform.isAndroid
        ? await const MethodChannel('studio.creator/storage')
              .invokeMethod<String>('root')
        : '${Platform.environment["LOCALAPPDATA"]}/CreatorAgent';
    if (dir == null) throw StateError('Storage unavailable');
    final ws = Workspace.disk(dir);
    final ctrl = AgentController(workspace: ws, dataDir: dir);
    runApp(CreatorApp(ws, controller: ctrl, autoStart: Platform.isWindows));
  } catch (e) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          backgroundColor: night,
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Could not open local storage. Close other Creator Agent windows and restart.',
                style: TextStyle(color: ink, fontSize: 16),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CreatorApp extends StatelessWidget {
  final Workspace store;
  final AgentController? controller;
  final bool autoStart;
  final ProjectFileReader fileReader;

  const CreatorApp(
    this.store, {
    super.key,
    this.controller,
    this.autoStart = false,
    this.fileReader = readProjectFiles,
  });

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Creator Agent',
    debugShowCheckedModeBanner: false,
    theme: creatorTheme(),
    home: Desk(store, controller: controller, autoStart: autoStart, fileReader: fileReader),
  );
}

enum Scene { chat, list, activity, project }

class Desk extends StatefulWidget {
  final Workspace store;
  final AgentController? controller;
  final bool autoStart;
  final ProjectFileReader fileReader;

  const Desk(
    this.store, {
    super.key,
    this.controller,
    this.autoStart = false,
    this.fileReader = readProjectFiles,
  });

  @override
  State<Desk> createState() => _DeskState();
}

class _DeskState extends State<Desk> {
  Workspace get ws => widget.store;
  late final AgentController ctrl;
  late final bool _ownsController;

  Scene scene = Scene.chat;
  Data? project;
  int agent = 0;
  int _inspectorTab = 0;
  bool _browserOpen = false;
  bool _browserExpanded = false;
  bool _dismissedBrowser = false;
  String? _homeBrowserProject;
  BrowserLink? _browserLink;
  StreamSubscription<BrowserActivity>? _browserEvents;
  String get _browserRole => project == null ? 'creator-manager' :
    roleAgentIds[agent.clamp(0,roleAgentIds.length-1)];
  String get _browserProject => project?['id']?.toString() ?? _homeBrowserProject ?? 'home';
  String get thread => project == null ? 'home' : '${project!["id"]}/$agent';
  bool roster = false;
  bool details = true;
  bool archive = false;
  String filter = '';
  String? peek;

  final input = TextEditingController();
  final focus = FocusNode();
  final Map<String, ScrollController> _scrolls = {};
  final _mainChatSkyKey = GlobalKey();
  final _messageMarkdownCache = MainChatMarkdownCache();
  Future<List<ProjectOutputFile>>? _projectFiles;
  String? _projectFilesDir;
  Future<ProjectVisualOutputs>? _visualOutputs;
  String? _visualOutputsKey;
  int? _lastRunningCount;
  Object? _lastArtifactId;
  Timer? _projectHover;
  final LocalDictation _mic = LocalDictation();
  bool _listening = false;
  Timer? pending;
  Timer? _skyTimer;
  Timer? _updateTimer;
  LocalCut? cut;
  String _lastSkyPhase = '';
  bool _autocompleteActive = false;

  bool get compact => MediaQuery.sizeOf(context).width < 770;
  bool get wide => MediaQuery.sizeOf(context).width >= 1090;
  bool get isHome => scene == Scene.chat;
  String get recipient => project == null ? 'Creator manager' : roles[agent];

  ScrollController _scrollFor(String key) {
    return _scrolls.putIfAbsent(key, () {
      final saved = (ws.data['scroll'] as Map)[key];
      final offset = (saved is num) ? saved.toDouble() : 0.0;
      final sc = ScrollController(initialScrollOffset: offset);
      sc.addListener(() {
        if (sc.hasClients) {
          (ws.data['scroll'] as Map)[key] = sc.offset;
        }
      });
      return sc;
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      ctrl = widget.controller!;
      _ownsController = false;
    } else {
      ctrl = AgentController(
        workspace: ws,
        dataDir: Directory.systemTemp.path,
        autoStartRuntime: false,
      );
      _ownsController = true;
    }
    ctrl.addListener(_onAgentUpdate);
    _browserEvents = ctrl.bridge?.browser.activity.listen((event) {
      if (!mounted || !event.busy || event.role != _browserRole ||
          (!isHome && scene != Scene.project) ||
          (!isHome && event.project != _browserProject) ||
          event.action == 'tabs' || event.action == 'status' ||
          _dismissedBrowser || !wide) return;
      if (!_browserOpen) _showBrowser(projectId:event.project);
    });
    _lastSkyPhase = ws.resolveSkyPhase();
    _skyTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      final next = ws.resolveSkyPhase();
      if (next != _lastSkyPhase && mounted) {
        _lastSkyPhase = next;
        setState(() {});
      }
    });
    input.text = (ws.data['drafts'] as Map)['home']?.toString() ?? '';
    input.addListener(() {
      (ws.data['drafts'] as Map)[thread] = input.text;
      ws.scheduleSave();
      final t = input.text;
      final wantsSuggest = (t.startsWith('/') || t.startsWith('@')) && !t.contains(' ');
      if ((wantsSuggest || _autocompleteActive) && mounted) {
        _autocompleteActive = wantsSuggest;
        setState(() {});
      }
    });
    if(widget.autoStart||Platform.isAndroid)ctrl.startChecks();
    if (widget.autoStart) {
      unawaited(ctrl.start());
    }
    if (widget.autoStart || Platform.isAndroid) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (ws.profile.isEmpty && ws.data['interview'] == null) {
          unawaited(profile());
        } else if (ws.data['interview'] != null) {
          unawaited(profile());
        }
        ws.refreshIdeas();
        ws.save();
        unawaited(_afterLaunch());
      });
    }
  }

  @override
  void dispose() {
    pending?.cancel();
    _skyTimer?.cancel();
    _updateTimer?.cancel();
    _projectHover?.cancel();
    _mic.stop();
    cut?.cancel();
    _browserEvents?.cancel();
    ctrl.removeListener(_onAgentUpdate);
    if (_ownsController) ctrl.dispose();
    for (final sc in _scrolls.values) {
      sc.dispose();
    }
    ws.save();
    input.dispose();
    focus.dispose();
    super.dispose();
  }

  void _onAgentUpdate() {
    if (!mounted) return;
    if (!ctrl.isBusy(thread)) _dismissedBrowser=false;
    final runCount = ctrl.activeRunCount;
    final lastArtifact = ws.artifacts.firstOrNull?['id'];
    if (lastArtifact != _lastArtifactId ||
        (_lastRunningCount ?? 0) > runCount) {
      _projectFiles = null;
      _visualOutputs = null;
    }
    _lastRunningCount = runCount;
    _lastArtifactId = lastArtifact;
    setState(() {});
  }

  void refresh() {
    if (mounted) {
      setState(() {});
      ws.save();
    }
  }

  void tell(String t) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(t),
            width: compact ? null : 440,
            duration: const Duration(seconds: 4),
          ),
        );
    }
  }

  void go(Scene where, {Data? item, int role = 0, bool direct = false}) {
    focus.unfocus();
    _projectHover?.cancel();
    final sameProject = scene == Scene.project &&
        where == Scene.project && project?['id'] == item?['id'];
    setState(() {
      _browserOpen = _browserExpanded = _dismissedBrowser = false;
      _homeBrowserProject = null;
      _browserLink = null;
      scene = where;
      project = item;
      agent = role;
      roster = compact && !direct;
      if (!(sameProject && direct && wide)) details = wide;
      filter = '';
      input.text = (ws.data['drafts'] as Map)[thread]?.toString() ?? '';
    });
    ws.save();
  }

  void enter(Data p, {int? role}) {
    if (p['closed'] == true) {
      tell('Reopen this project from the archive first.');
      return;
    }
    go(Scene.project, item: p, role: role ?? 0, direct: role != null);
  }

  void back() {
    if (_browserOpen) { _hideBrowser(); return; }
    if (scene == Scene.project) {
      if (!wide && details) {
        setState(() => details = false);
      } else if (compact && !roster) {
        setState(() => roster = true);
      } else {
        go(Scene.list);
      }
    } else if (scene == Scene.list || scene == Scene.activity) {
      go(Scene.chat);
    }
  }

  void openFileDirect(String rawPath) {
    if (rawPath.trim().isEmpty) return;
    if (!File(rawPath).existsSync() && !Directory(rawPath).existsSync()) {
      tell('File not found: $rawPath');
      return;
    }
    if (Platform.isAndroid) {
      unawaited(
        const MethodChannel('studio.creator/files').invokeMethod('open', {
          'path': rawPath,
        }),
      );
      return;
    }
    if (!Platform.isWindows) return;
    unawaited(DesktopShell.openExternal(rawPath));
  }

  void _openThreadKey(String threadKey) {
    if (threadKey == 'home') {
      go(Scene.chat);
      return;
    }
    final parts = threadKey.split('/');
    final p = ws.find(parts.first);
    if (p == null) {
      tell('Project not found.');
      return;
    }
    final ri = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    enter(p, role: ri.clamp(0, roles.length - 1));
  }

  Future<void> _previewProjectFile(String filePath) async {
    final lower = filePath.toLowerCase();
    final isText = RegExp(r'\.(md|txt|json|csv|srt|html|svg|log)$').hasMatch(lower);
    if (!isText) {
      openFileDirect(filePath);
      return;
    }
    final f = File(filePath);
    if (!f.existsSync()) {
      tell('File not found: $filePath');
      return;
    }
    final raf = f.openSync();
    final String raw;
    final bool wasTruncated;
    try {
      final totalLen = raf.lengthSync();
      const maxBytes = 65536;
      final bytes = raf.readSync(totalLen < maxBytes ? totalLen : maxBytes);
      raw = utf8.decode(bytes, allowMalformed: true);
      wasTruncated = totalLen > maxBytes;
    } finally {
      raf.closeSync();
    }
    final clipped = raw.length > 18000
        ? '${raw.substring(0, 18000)}\n…(truncated)'
        : wasTruncated
        ? '$raw\n…(truncated)'
        : raw;
    final name = filePath.split(RegExp(r'[\\/]')).last;
    if (!mounted) return;
    await panel<void>(
      name,
      (c, u) => [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: studioCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: studioLine),
          ),
          child: SelectableText(
            clipped,
            style: const TextStyle(fontFamily: 'Consolas', fontSize: 12.2, color: ink),
          ),
        ),
        gap,
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => openFileDirect(filePath),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('Open externally'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: raw));
                tell('Copied file contents.');
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('Copy'),
            ),
            OutlinedButton.icon(
              onPressed: () => openOutputPath(filePath),
              icon: const Icon(Icons.folder_open_rounded, size: 16),
              label: const Text('Show in folder'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildProjectFilesList(String pid) {
    final outDir = ctrl.bridge?.toolkit.outputDirFor(pid) ??
        Directory('${ctrl.dataDir}${Platform.pathSeparator}Outputs${Platform.pathSeparator}${pid.replaceAll(RegExp(r"[^a-zA-Z0-9_-]"), "_")}');
    if (_projectFilesDir != outDir.path || _projectFiles == null) {
      _projectFilesDir = outDir.path;
      _projectFiles = widget.fileReader(outDir);
    }
    return FutureBuilder<List<ProjectOutputFile>>(
      key: ValueKey(outDir.path),
      future: _projectFiles,
      builder: (context, snapshot) => _projectFilesView(
        outDir,
        snapshot.data ?? const [],
        waiting: snapshot.connectionState == ConnectionState.waiting,
        failed: snapshot.hasError,
      ),
    );
  }

  Widget _projectFilesView(
    Directory outDir,
    List<ProjectOutputFile> files, {
    required bool waiting,
    required bool failed,
  }) {
    final rootNorm = outDir.path.replaceAll('\\', '/');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 4,
          runSpacing: 2,
          children: [
            TextButton.icon(
              onPressed: () => setState(() => _projectFiles = null),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh'),
            ),
            TextButton.icon(
              onPressed: () => openOutputPath(outDir.path),
              icon: const Icon(Icons.folder_open_rounded, size: 16),
              label: const Text('Open folder'),
            ),
          ],
        ),
        if (files.isEmpty)
          pane(
            Text(
              waiting
                  ? 'Reading project files...'
                  : failed
                  ? 'Could not read project files. Select Refresh to retry.'
                  : 'No output files yet in this project folder. Render a Short, generate a cover PNG, take a browser snapshot, or ask an agent to write a script.',
              style: small,
            ),
            color: studioRaised,
            borderColor: studioLine,
            radius: 16,
            padding: const EdgeInsets.all(14),
          ),
        for (final f in files)
          Builder(builder: (_) {
            final full = f.path;
            final rel = full.replaceAll('\\', '/').replaceFirst('$rootNorm/', '');
            final lower = rel.toLowerCase();
            final bytes = f.size;
            final sizeLabel = bytes >= 1048576
                ? '${(bytes / 1048576).toStringAsFixed(1)} MB'
                : '${(bytes / 1024).toStringAsFixed(1)} KB';
            final icon = RegExp(r'\.(mp4|mov|webm|mkv)$').hasMatch(lower)
                ? Icons.movie_outlined
                : RegExp(r'\.(mp3|wav|m4a)$').hasMatch(lower)
                ? Icons.graphic_eq_rounded
                : RegExp(r'\.(png|jpg|jpeg|webp)$').hasMatch(lower)
                ? Icons.image_outlined
                : Icons.description_outlined;
            return tile(
              clip(rel, 36),
              sizeLabel,
              icon,
              () => unawaited(_previewProjectFile(full)),
            );
          }),
      ],
    );
  }

  Widget _buildProjectStepsTrace(String pid, Data p) {
    final active = ctrl.activeRunFor(thread);
    final entries = <Data>[];
    for (final ri in (p['team'] as List).cast<int>()) {
      final tk = '$pid/$ri';
      for (final m in ws.messages(tk).reversed.take(10)) {
        final rawSteps = m['steps'];
        if (rawSteps is List) {
          for (final st in rawSteps.reversed) {
            if (st is Map) {
              entries.add({
                ...Map<String, dynamic>.from(st),
                'role': roles[ri],
                'at': m['at'],
              });
            }
          }
        }
      }
    }
    if (active != null && active.liveSteps.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AgentStepTimeline(
            steps: active.liveSteps,
            initiallyExpanded: true,
            phaseLabel: active.currentPhase,
            toolRound: active.toolRound,
            startedAt: active.startedAt,
          ),
          if (entries.isNotEmpty) const Divider(color: studioLine),
          for (final e in entries.take(20))
            _compactTraceTile(e),
        ],
      );
    }
    if (entries.isEmpty) {
      return pane(
        const Text(
          'No tool steps logged in this project yet. Ask Researcher to search trends, Producer for voiceover, Editor for HyperFrames MP4, or Designer for a cover.',
          style: small,
        ),
        color: studioRaised,
        borderColor: studioLine,
        radius: 16,
        padding: const EdgeInsets.all(14),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final e in entries.take(24)) _compactTraceTile(e)],
    );
  }

  Widget _compactTraceTile(Data e) {
    final st = e['status']?.toString() ?? 'done';
    final dur = (e['durationMs'] as num?)?.toInt();
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: pane(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  st == 'running'
                      ? Icons.sync_rounded
                      : st == 'error'
                      ? Icons.error_outline_rounded
                      : Icons.check_circle_outline,
                  size: 14,
                  color: st == 'running'
                      ? mint
                      : st == 'error'
                      ? coral
                      : iris,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    humanizeToolName(
                      e['tool']?.toString() ?? e['label']?.toString() ?? 'Step',
                      status: st,
                    ),
                    style: small.copyWith(color: ink, fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (dur != null && dur > 0)
                  Text('${(dur / 1000).toStringAsFixed(1)}s', style: caption),
              ],
            ),
            Text(
              '${e["role"] ?? ""}${e["preview"]?.toString().isNotEmpty == true ? " · ${e["preview"]}" : ""}',
              style: caption,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        color: studioCard,
        padding: const EdgeInsets.all(10),
      ),
    );
  }

  void _showBrowser({String? url, String? projectId}) {
    if (!Platform.isWindows) {
      tell('The interactive browser runs on Windows desktop.');
      return;
    }
    focus.unfocus();
    setState(() {
      if (isHome && !_browserOpen) _homeBrowserProject = projectId;
      _browserOpen = true;
      _dismissedBrowser = false;
      _browserLink = url==null ? null : BrowserLink(url);
    });
  }

  void _hideBrowser() {
    setState(() {
      _browserOpen = _browserExpanded = false;
      _dismissedBrowser = ctrl.isBusy(thread);
      _browserLink = null;
    });
  }

  void openUrl(String url) {
    final parsed = Uri.tryParse(url.trim());
    if (parsed == null || !parsed.hasAuthority || parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty || !['http','https'].contains(parsed.scheme)) {
      tell('Only public web links can open here.');
      return;
    }
    _showBrowser(url:parsed.toString());
  }

  Widget _browserSide() {
    final display = isHome && _browserProject != 'home'
      ? '${ws.find(_browserProject)?["name"] ?? "Project"} · $recipient' : recipient;
    return Material(color:studioRail,child:SafeArea(child:Container(
      decoration:const BoxDecoration(border:Border(left:BorderSide(color:studioLine))),
      child:SingleChildScrollView(primary:false,
        padding:const EdgeInsets.fromLTRB(14,14,14,18),
        child:AgentBrowserPanel(
          key:ValueKey('browser/$_browserProject/$_browserRole'),
          browser:ctrl.bridge?.browser,projectId:_browserProject,
          roleAgentId:_browserRole,roleName:display,
          accentColor:isHome?mint:Color(accents[agent.clamp(0,accents.length-1)]),
          isAgentBusy:ctrl.isBusy(thread),link:_browserLink,
          expanded:_browserExpanded,
          onExpand:compact?null:()=>setState(()=>_browserExpanded=!_browserExpanded),
          onClose:_hideBrowser,
          onDetails:isHome?null:(){
            _hideBrowser();
            setState(()=>details=true);
          },
        )),
    )));
  }

  Widget _deskBody() {
    final width=MediaQuery.sizeOf(context).width;
    final full=_browserOpen && (_browserExpanded || width<900);
    return Row(children:[
      if(!full)Expanded(child:scene==Scene.project?workspace():global()),
      if(_browserOpen)SizedBox(
        key:const ValueKey('browser-side'),
        width:full?width:(width*0.45).clamp(388.0,760.0),
        child:_browserSide()),
    ]);
  }

  Future<void> _afterLaunch() async {
    final link = await DeviceBridge.consumeLaunchLink();
    if (link != null && link.isNotEmpty && mounted) {
      await openDeepLink(link);
    }
    if (Platform.isWindows) {
      unawaited(ctrl.updates.check());
      _updateTimer?.cancel();
      _updateTimer = Timer.periodic(const Duration(hours: 24), (_) {
        unawaited(ctrl.updates.check());
      });
    }
  }

  Future<void> quickCapture() async {
    final story = TextEditingController(text: input.text.trim());
    final saved = await panel<bool>(
      'Quick capture',
      (c, u) => [
        const Text(
          'Save a private note from Windows or Android. Dictation fills this box. Nothing is published.',
          style: small,
        ),
        gap,
        TextField(
          controller: story,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(hintText: 'What happened, or what should we remember?'),
        ),
        gap,
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: () async {
                final heard = Platform.isAndroid
                    ? await DeviceBridge.dictateOnce()
                    : await _mic.listenOnce(maxSeconds: 15);
                if (heard == null || heard.isEmpty) return;
                story.text = story.text.trim().isEmpty ? heard : '${story.text.trim()} $heard';
                u(() {});
              },
              child: const Text('Dictate'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Save privately'),
            ),
          ],
        ),
      ],
    );
    final text = story.text.trim();
    if (saved != true || text.isEmpty) return;
    ws.captureStory(story: text, projectId: project?['id']?.toString());
    ws.save();
    if (input.text.trim() == text) input.clear();
    refresh();
    tell('Saved privately.');
  }

  Future<void> toggleMic() async {
    if (_listening) {
      _mic.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    if (!Platform.isWindows && !Platform.isAndroid) {
      tell('Dictation is available on Windows and Android.');
      return;
    }
    setState(() => _listening = true);
    tell('Listening… speak naturally');
    final heard = Platform.isAndroid
        ? await DeviceBridge.dictateOnce()
        : await _mic.listenOnce(maxSeconds: 15);
    if (!mounted) return;
    setState(() => _listening = false);
    if (heard == null || heard.isEmpty) {
      tell('No speech detected. Check your default microphone in Windows.');
      return;
    }
    final cur = input.text.trim();
    input.text = cur.isEmpty ? heard : '$cur $heard';
    input.selection = TextSelection.collapsed(offset: input.text.length);
    focus.requestFocus();
  }

  Future<void> startGoalPrompt([Data? targetProject,String? requested]) async {
    var chosen=targetProject??project;
    if(chosen==null&&ws.active.length>1){
      chosen=await panel<Data>('Choose the project',(c,u)=>[for(final x in ws.active)ListTile(title:Text(x['name']),subtitle:Text(kinds[x['kind']]),onTap:()=>Navigator.pop(c,x))]);
      if(!mounted||chosen==null)return;
    }
    final p=chosen??ws.active.firstOrNull;
    if (p == null) {
      tell('Create a project first to run an autonomous Goal.');
      newProject();
      return;
    }
    String objective = (requested??p['goal'] ?? '').toString().trim();
    final videoGoal=const [0,4,5].contains(p['kind']);
    final shots=ws.projectShots(p);
    if(objective.isEmpty)objective=p['name'].toString();
    final ok = await panel<bool>(
      'Run autonomous Goal',
      (c, u) => [
        Text(
          videoGoal?'Prepare a private vertical cut for “${p["name"]}”. If sources are missing, the topic goes to YouTube search. Existing scenes will be used as written. Online speech synthesis may receive the narration. Nothing is published.'
          :'Send this goal to the project manager for “${p["name"]}” using your current chat preferences.',
          style: small,
        ),
        gap,
        field(
          'Goal objective (topic / hook)',
          (v) => objective = v,
          initial: objective.isEmpty ? p['name'].toString() : objective,
          lines: 2,
        ),
        gap,
        FilledButton.icon(
          onPressed: () => Navigator.pop(c, true),
          icon: const Icon(Icons.flag_rounded, size: 17),
          label: const Text('Start Goal'),
        ),
        if(videoGoal&&shots.isNotEmpty)...[gap,Text('${shots.length} scenes · review narration before starting',style:label),for(final shot in shots)Text('${shot["order"]}. ${shot["narration"]??""}',style:small)],
      ],
    );
    if (ok == true && mounted) {
      enter(p, role: 0);
      final obj = objective.trim().isEmpty ? p['name'].toString() : objective.trim();
      if(!videoGoal){await send(obj,true);return;}
      tell('Checking sources and scenes for your cut…');
      unawaited(ctrl.runProjectGoal(project: p, objective: obj));
    }
  }

  /// Unified conversation pipeline used by Enter, Send, Ask AI, /commands, and @mentions.
  Future<void> send([String? given, bool forceAi = false]) async {
    final s = (given ?? input.text).trim();
    if (s.isEmpty) return;
    final k = thread;
    final currentProject = project;
    final currentRole = agent;

    if(!forceAi&&s.toLowerCase().startsWith('/remember ')&&ctrl.isBlockedContent(s)){tell('Use /note for private details.');return;}
    if(!forceAi&&handleManagerCommand(s)){
      if(given==null)input.clear();
      return;
    }
    // Fast slash commands for agentic workflows.
    final low = s.toLowerCase();
    if (!forceAi && s.startsWith('/')) {
      if (low == '/tools') {
        if (given == null) input.clear();
        tools();
        return;
      }
      if (low == '/models') {
        if (given == null) input.clear();
        modelSettings();
        return;
      }
      if (low == '/goal' || low.startsWith('/goal ')) {
        final goalText = s.length > 5 ? s.substring(5).trim() : '';
        if (given == null) input.clear();
        await startGoalPrompt(currentProject,goalText.isEmpty?null:goalText);
        return;
      }
      if (currentProject != null && const ['/research', '/script', '/render', '/cover'].contains(low)) {
        if (given == null) input.clear();
        final rIdx = switch (low) {
          '/research' => 1,
          '/script' => 4,
          '/render' => 5,
          _ => 6,
        };
        await _triggerQuickRoleAction(currentProject, rIdx);
        return;
      }
    }

    // Hermes-style @Role mentions: summon one or multiple specialists in parallel!
    if (!forceAi && s.startsWith('@')) {
      final mentionMap = <String, int>{
        '@manager': 0,
        '@researcher': 1,
        '@analyst': 2,
        '@social': 3,
        '@producer': 4,
        '@editor': 5,
        '@designer': 6,
      };
      final mentioned = <int>[];
      var rest = s;
      for (final entry in mentionMap.entries) {
        final rx = RegExp('(?:^|\\s)${RegExp.escape(entry.key)}(?=\\s|\$)', caseSensitive: false);
        if (rx.hasMatch(rest)) {
          mentioned.add(entry.value);
          rest = rest.replaceAll(rx, ' ').trim();
        }
      }
      final target = currentProject ?? ws.active.firstOrNull;
      if (mentioned.isNotEmpty && target != null && rest.isNotEmpty) {
        if (!ctrl.isConnected) {
          tell('OpenClaw Gateway is offline. Open Models (Ctrl+M) to reconnect.');
          return;
        }
        if (given == null) input.clear();
        ws.add(k, s, me: true, origin: 'local');
        ws.save();
        refresh();
        tell('Summoning ${mentioned.map((i) => roles[i]).join(" & ")}…');
        unawaited(
          ctrl.delegateParallel(
            fromThread: k,
            projectId: target['id'].toString(),
            tasks: [for (final ri in mentioned) (roleIndex: ri, instruction: rest)],
          ),
        );
        return;
      }
    }

    final intent = classifyMessage(
      s,
      inProject: currentProject != null,
      activeProjectNames: ws.active.map((p) => p['name'].toString()).toList(),
    );

    final goesToOpenClaw = forceAi || intent.kind == MessageKind.chat;

    if (goesToOpenClaw) {
      // Check secrets/private terms before showing review or sending.
      if (ctrl.isBlockedContent(s)) {
        tell('A private word or possible secret blocked this message. Nothing was sent.');
        return;
      }
      if (!ctrl.canConverse) {
        tell('OpenClaw Gateway is offline. Your draft is saved — open Models (Ctrl+M) to reconnect.');
        return;
      }
      if (ctrl.isBusy(k)) {
        tell('Finish or stop the current reply in this thread first.');
        return;
      }
      // Honor owner's review requirement until they opt into direct Enter sending.
      if (ws.chatMode == chatModeReview) {
        final preview=ctrl.buildScopedPrompt(s,currentProject,currentRole);
        if(ctrl.isBlockedContent(preview)){tell('A privacy rule blocked the current context.');return;}
        final approved = await _confirmSendToOpenClaw(preview);
        if (!approved || !mounted) return;
      }
    }

    if (given == null) {
      input.clear();
      final homeScroll = _scrolls['home'];
      if (k == 'home' && isHome && homeScroll != null && homeScroll.hasClients) {
        final position = homeScroll.position;
        if (position.pixels > position.minScrollExtent + 1) {
          if (MediaQuery.disableAnimationsOf(context)) {
            position.jumpTo(position.minScrollExtent);
          } else {
            unawaited(position.animateTo(
              position.minScrollExtent,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
            ));
          }
        }
      }
    }
    final res = await ctrl.sendMessage(
      rawText: s,
      threadKey: k,
      project: currentProject,
      roleIdx: currentRole,
      forceAi: forceAi,
    );

    if (!mounted) return;
    final opened = ws.matchOpenProject(s);
    if (opened != null && !forceAi) {
      enter(opened);
    }
    if (res.outcome == SendOutcome.blockedSecret ||
        res.outcome == SendOutcome.gatewayUnavailable ||
        res.outcome == SendOutcome.failed) {
      // Preserve draft when nothing was sent so user never loses work.
      if (given == null && thread == k && input.text.trim().isEmpty) {
        input.text = s;
      }
      if (res.message != null) tell(res.message!);
    } else if (res.message != null) {
      tell(res.message!);
    }
    if (thread != k || (k == 'home' && !isHome)) return;
    // A delayed reply must not drag a reader out of Main Chat history.
    if (k != 'home') {
      final sc = _scrolls[k];
      if (sc != null && sc.hasClients) {
        sc.jumpTo(0.0);
      }
    }
    if (k != 'home' || (given == null && ws.messages(k).isNotEmpty && focus.hasFocus)) {
      focus.requestFocus();
    }
  }

  Future<bool> _confirmSendToOpenClaw(String text) async {
    var switchToDirect = false;
    final routeLabel = ctrl.activeModel.isEmpty
        ? 'OpenClaw Gateway default model'
        : ctrl.activeModel;
    final yes = await panel<bool>(
      'Send to OpenClaw?',
      (c, u) => [
        Text(
          'Send the following context and message to $recipient via $routeLabel. The selected provider processes this request.',
          style: small,
        ),
        gap,
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF6F6F7),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: line),
          ),
          child: SelectableText(text),
        ),
        gap,
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          dense: true,
          value: switchToDirect,
          title: const Text('Send normal chat directly on Enter'),
          subtitle: const Text(
            'Optional one-time opt-in. Publishing, outreach, deletes, and spending still ask separately.',
            style: caption,
          ),
          onChanged: (v) => u(() => switchToDirect = v == true),
        ),
        gap,
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Send message'),
        ),
      ],
    );
    if (yes == true && switchToDirect) {
      ws.chatMode = chatModeDirect;
      ws.save();
    }
    return yes == true;
  }

  String _gatewayShortLabel() => switch (ctrl.phase) {
    GatewayPhase.connected =>
      ctrl.activeModel.isEmpty ? 'OpenClaw' : clip(ctrl.activeModel.split('/').last, 16),
    GatewayPhase.starting => 'Starting…',
    GatewayPhase.connecting || GatewayPhase.reconnecting => 'Reconnecting…',
    GatewayPhase.portConflict => 'Port conflict',
    GatewayPhase.runtimeMissing => 'Setup needed',
    GatewayPhase.authFailed => 'Auth issue',
    _ => 'Offline',
  };

  Color _gatewayColor() => switch (ctrl.phase) {
    GatewayPhase.connected => mint,
    GatewayPhase.starting || GatewayPhase.connecting || GatewayPhase.reconnecting => amber,
    GatewayPhase.portConflict || GatewayPhase.authFailed => coral,
    _ => muted,
  };

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: isHome && !_browserOpen,
      onPopInvokedWithResult: (popped, result) {
        if (!popped) back();
      },
      child: Scaffold(
        body: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyM, control: true):
                modelSettings,
            const SingleActivator(LogicalKeyboardKey.escape): back,
            if (Platform.isWindows && (isHome || scene==Scene.project))
              const SingleActivator(LogicalKeyboardKey.keyB,control:true,shift:true):
                () => _browserOpen?_hideBrowser():_showBrowser(),
            const SingleActivator(LogicalKeyboardKey.comma, control: true):
                settings,
            const SingleActivator(LogicalKeyboardKey.keyN, control: true):
                newProject,
            const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                search,
          },
          child: Focus(
            autofocus: true,
            child: _deskBody(),
          ),
        ),
      ),
    );
  }

  Widget global() {
    final listedProjects = scene == Scene.list ? matches : const <Data>[];
    final open = ws.tasks.where((t) => t['done'] != true).length;
    final approvalsCount = ws.pendingApprovals.length;
    final tab = DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xADF0F3F6),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final s in [Scene.chat, Scene.list, Scene.activity])
              TextButton(
                onPressed: () => go(s),
                style: TextButton.styleFrom(
                  minimumSize: Size(compact ? 58 : 88, compact ? 39 : 44),
                  padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 18),
                  foregroundColor: scene == s ? Colors.white : muted,
                  backgroundColor: scene == s ? ink : Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      switch (s) {
                        Scene.chat => 'Chat',
                        Scene.list => 'Projects',
                        _ => 'Activity',
                      },
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                      ),
                    ),
                    if (s == Scene.activity && ctrl.activeRunCount > 0) ...[
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: scene == s ? const Color(0xFF0A7F5A) : mint,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          '${ctrl.activeRunCount}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );

    final avatar = IconButton(
      onPressed: settings,
      tooltip: 'Settings (Ctrl+,)',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 38, height: 38),
      icon: CircleAvatar(
        radius: 16,
        backgroundColor: const Color(0xFFE9690B),
        child: Text(
          (ws.profile['name'] as String? ?? '').trim().isEmpty
              ? 'U'
              : ws.profile['name'].toString().characters.first.toUpperCase(),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
      ),
    );

    final skyPhase = ws.resolveSkyPhase();
    return RepaintBoundary(
      child: Stack(fit: StackFit.expand, children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              key: isHome ? _mainChatSkyKey : null,
              painter: isHome ? MainChatSky(skyPhase) : AmbientSky(skyPhase),
              isComplex: true,
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 20,
              vertical: compact ? 8 : 16,
            ),
            child: Row(
              children: [
                if (!compact && !_browserOpen) ...[
                  SizedBox(
                    width: (MediaQuery.sizeOf(context).width * 0.26).clamp(
                      268.0,
                      364.0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            action(
                              Icons.home_outlined,
                              'Today summary',
                              todayDialog,
                              fill: true,
                              color: ink,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Creator Agent',
                                style: label.copyWith(
                                  color: skyText(skyPhase),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        gap,
                        Expanded(
                          child: isHome || scene == Scene.activity
                              ? today()
                              : pane(
                                  projectList(listedProjects),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 22),
                ],
                Expanded(
                  child: Column(
                    children: [
                      Builder(builder: (context) {
                        final w = _browserOpen ? 820.0 : MediaQuery.sizeOf(context).width;
                        final rightControls = Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if(isHome && Platform.isWindows && !_browserOpen)
                              action(Icons.language_rounded,'Open browser',()=>_showBrowser(),fill:true,color:ink,size:36),
                            if (w >= 1090) ...[
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 168),
                                child: InkWell(
                                  onTap: modelSettings,
                                  borderRadius: BorderRadius.circular(99),
                                  child: Container(
                                    decoration: BoxDecoration(
                                            color: const Color(0xC9FFFFFF),
                                            borderRadius: BorderRadius.circular(99),
                                          ),
                                    child: statusBadge(
                                      _gatewayShortLabel(),
                                      color: _gatewayColor() == muted && ws.isDayTheme
                                          ? const Color(0xFF475569)
                                          : _gatewayColor() == mint && ws.isDayTheme
                                          ? const Color(0xFF0A7F5A)
                                          : _gatewayColor() == amber && ws.isDayTheme
                                          ? const Color(0xFF9A5A00)
                                          : _gatewayColor(),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            if (!compact) ...[
                              action(
                                switch (skyPhase) {
                                  'dawn' => Icons.wb_twilight_rounded,
                                  'morning' => Icons.wb_sunny_outlined,
                                  'afternoon' => Icons.light_mode_outlined,
                                  'dusk' => Icons.nights_stay_outlined,
                                  _ => Icons.dark_mode_outlined,
                                },
                                'Sky: ${ws.skyMode == "auto" ? "Auto ($skyPhase)" : skyPhase} — click to cycle',
                                () {
                                  const modes = ['auto', 'dawn', 'morning', 'afternoon', 'dusk', 'night'];
                                  final cur = modes.indexOf(ws.skyMode);
                                  ws.skyMode = modes[(cur + 1) % modes.length];
                                  _lastSkyPhase = ws.resolveSkyPhase();
                                  refresh();
                                  tell(ws.skyMode == 'auto'
                                      ? 'Sky set to Auto (follows local clock: $_lastSkyPhase).'
                                      : 'Sky pinned to ${ws.skyMode}.');
                                },
                                fill: true,
                                size: 36,
                                color: ink,
                              ),
                              const SizedBox(width: 2),
                              action(
                                Icons.search,
                                'Search (Ctrl+K)',
                                search,
                                fill: true,
                                size: 36,
                                color: ink,
                              ),
                            ],
                            const SizedBox(width: 2),
                            avatar,
                          ],
                        );
                        if (compact) {
                          return Row(
                            children: [
                              action(
                                Icons.search,
                                'Search',
                                search,
                                fill: true,
                                color: ink,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Center(
                                  child: FittedBox(fit: BoxFit.scaleDown, child: tab),
                                ),
                              ),
                              const SizedBox(width: 6),
                              if(isHome && Platform.isWindows)
                                action(Icons.language_rounded,'Open browser',()=>_showBrowser(),fill:true,color:ink,size:34),
                              avatar,
                            ],
                          );
                        }
                        if (w < 1090) {
                          return Row(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: FittedBox(fit: BoxFit.scaleDown, child: tab),
                                ),
                              ),
                              const SizedBox(width: 8),
                              rightControls,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(
                              child: const SizedBox.shrink(),
                            ),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 340),
                              child: FittedBox(fit: BoxFit.scaleDown, child: tab),
                            ),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: rightControls,
                                ),
                              ),
                            ),
                          ],
                        );
                      }),
                      if (isHome && compact)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Material(
                            color: glass,
                            borderRadius: BorderRadius.circular(16),
                            child: InkWell(
                              onTap: todayDialog,
                              borderRadius: BorderRadius.circular(16),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Today · ${approvalsCount > 0 ? "$approvalsCount ${approvalsCount==1?'approval':'approvals'} · " : ""}$open ${open==1?"task":"tasks"} · ${ws.active.length} ${ws.active.length==1?"project":"projects"}',
                                        style: small.copyWith(color: ink),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const Icon(Icons.expand_more, size: 18),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      Expanded(
                        child: isHome
                            ? conversation()
                            : scene == Scene.activity
                            ? ActivityPanel(
                                workspace: ws,
                                controller: ctrl,
                                onOpenThread: _openThreadKey,
                                onOpenTools: tools,
                                onOpenModels: modelSettings,
                                onOpenApprovals: approvalsDialog,
                                onChanged: refresh,
                              )
                            : compact
                            ? projectList(listedProjects)
                            : overview(listedProjects),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ]),
    );
  }

  static final _cardLink = TextButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 2),
    minimumSize: const Size(0, 38),
  );

  String get _routineSummary {
    final saved = ws.memoryItems.where((m) => m['status'] == 'active').length;
    final on = ws.routines.where((r) => r['enabled'] == true).length +
        ctrl.schedules.where((r) => r['enabled'] == true).length +
        (ws.dailyEnabled ? 1 : 0);
    return '$saved saved · $on ${on == 1 ? "routine" : "routines"}';
  }

  Widget today() {
    final open = ws.tasks.where((t) => t['done'] != true).toList()
      ..sort(
        (a, b) => (a['due'] ?? '9999').toString().compareTo(b['due'] ?? '9999'),
      );
    final pendingAppr = ws.pendingApprovals;
    return ListView(
      children: [
        if (pendingAppr.isNotEmpty) ...[
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.shield_outlined, color: amber, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${pendingAppr.length} decision${pendingAppr.length == 1 ? "" : "s"} waiting',
                        style: label.copyWith(fontSize: 14.5),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${pendingAppr.first["action"]} · ${pendingAppr.first["destination"]}',
                  style: small,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: approvalsDialog,
                  child: const Text('Review approvals  →'),
                ),
              ],
            ),
            color: const Color(0xFFFFF6E8),
            borderColor: amber.withValues(alpha: 0.35),
          ),
          gap,
        ],
        pane(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.wb_twilight_rounded, color: amber, size: 19),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(dateLabel(DateTime.now()), style: label),
                  ),
                  action(Icons.add, 'New task', () => addTask(), size: 34),
                ],
              ),
              const SizedBox(height: 6),
              if (open.isEmpty)
                const Text(
                  'No tasks due. Add a recording deadline or reminder.',
                  style: small,
                ),
              for (final t in open.take(3)) checkTask(t),
              managerCard(),
              const SizedBox(height: 4),
              Wrap(
                spacing: 18,
                runSpacing: 2,
                children: [
                  TextButton(
                    style: _cardLink,
                    onPressed: tasksDialog,
                    child: Text('Tasks (${ws.tasks.where((t) => t['done'] != true).length})'),
                  ),
                  TextButton(
                    style: _cardLink,
                    onPressed: () {
                      go(Scene.chat);
                      unawaited(send('/brief'));
                    },
                    child: const Text('My brief'),
                  ),
                ],
              ),
            ],
          ),
        ),
        gap,
        pane(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(child: Text('Projects', style: label)),
                  action(Icons.add, 'New project', newProject, size: 34),
                ],
              ),
              if (ws.active.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    'No active projects yet. Create one in Chat or here.',
                    style: small,
                  ),
                ),
              for (final p in ws.active.take(4))
                InkWell(
                  onTap: () => enter(p),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                p['name'],
                                style: label.copyWith(fontSize: 14.5),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (Workspace.progress(p) != null) ...[
                              const SizedBox(width: 8),
                              Text(
                                '${Workspace.progress(p)}%',
                                style: caption.copyWith(
                                  color: iris,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ],
                        ),
                        bar(p),
                      ],
                    ),
                  ),
                ),
              TextButton(
                style: _cardLink,
                onPressed: () => go(Scene.list),
                child: const Text('View projects  →'),
              ),
            ],
          ),
        ),
        gap,
        pane(
          Column(
            children: [
              tile(
                'Channel review',
                ws.dueChecks(DateTime.now()).isNotEmpty?'${ws.dueChecks(DateTime.now()).length} post reviews due':'${ws.releases.length} ${ws.releases.length == 1 ? "post" : "posts"} · ${ws.rows("metrics").length} daily ${ws.rows("metrics").length == 1 ? "entry" : "entries"}',
                Icons.insights_rounded,
                metrics,
              ),
              tile(
                'Private drafts',
                '${ws.rows("posts").length} ${ws.rows("posts").length == 1 ? "story" : "stories"}',
                Icons.edit_note_rounded,
                draftLibrary,
              ),
              tile(
                'Memory & routines',
                _routineSummary,
                Icons.auto_awesome_motion_outlined,
                memoryAndRoutines,
              ),
              if (Platform.isWindows)
                tile(
                  'Local video',
                  cut == null ? 'Assemble a Short' : 'Rendering…',
                  Icons.movie_creation_outlined,
                  cuts,
                ),
              if (ctrl.activeRunCount > 0)
                tile(
                  '${ctrl.activeRunCount} active reply${ctrl.activeRunCount == 1 ? "" : "s"}',
                  'Working now',
                  Icons.hourglass_top_rounded,
                  null,
                  iconColor: mint,
                ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        ),
      ],
    );
  }

  Widget checkTask(Data t, {VoidCallback? update}) => CheckboxListTile(
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    dense: true,
    title: Text(
      t['text'],
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 13.5),
    ),
    subtitle: t['due'] == null ? null : Text(t['due'], style: caption),
    value: t['done'] == true,
    onChanged: (v) {
      t['done'] = v == true;
      refresh();
      update?.call();
    },
  );

  List<Data> get matches {
    final query = filter.toLowerCase();
    return ws.projects.where((p) =>
      (p['closed'] == true) == archive &&
      p['name'].toString().toLowerCase().contains(query),
    ).toList(growable: false);
  }

  Widget projectList(List<Data> projects) {
    final controls = Column(
      children: [
      TextField(
        onChanged: (s) => setState(() => filter = s),
        decoration: const InputDecoration(
          hintText: 'Search projects',
          prefixIcon: Icon(Icons.search, size: 19),
        ),
      ),
      gap,
      Row(
        children: [
          Expanded(
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0x8CFFFFFF),
                foregroundColor: ink,
              ),
              onPressed: newProject,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('New project'),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => setState(() {
              archive = !archive;
              peek = null;
            }),
            style: compact ? TextButton.styleFrom(backgroundColor: glassStrong) : null,
            child: Text(archive ? 'Active' : 'Archive'),
          ),
        ],
      ),
      gap,
      ],
    );
    return Material(color: Colors.transparent, child: ListView.builder(
      key: const PageStorageKey('projects-list'),
      padding: const EdgeInsets.only(top: 10),
      itemCount: 1 + (projects.isEmpty ? 1 : projects.length),
      itemBuilder: (context, index) {
        if (index == 0) return controls;
        if (projects.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              archive ? 'No archived projects.' : 'No matching projects.',
              style: small.copyWith(color: compact ? skyText(ws.resolveSkyPhase()) : muted),
            ),
          );
        }
        final p = projects[index - 1];
        return MouseRegion(
          onEnter: (_) {
            _projectHover?.cancel();
            if (peek != p['id']) {
              _projectHover = Timer(const Duration(milliseconds: 70), () {
                if (mounted && scene == Scene.list && peek != p['id']) {
                  setState(() => peek = p['id']);
                }
              });
            }
          },
          onExit: (_) => _projectHover?.cancel(),
          child: ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(15),
            ),
            tileColor: peek == p['id'] ? const Color(0x91FFFFFF) : compact ? const Color(0xBEFFFFFF) : null,
            title: Text(
              p['name'],
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${kinds[p["kind"] as int]} · ${Workspace.progress(p) == null ? "Planning" : "${Workspace.progress(p)}%"}',
              style: caption,
            ),
            trailing: Icon(
              archive ? Icons.unarchive_outlined : Icons.chevron_right,
              size: 19,
            ),
            onTap: () => archive ? reopen(p) : enter(p),
          ),
        );
      },
    ));
  }

  Widget overview(List<Data> projects) {
    final p = projects.where((x) => x['id'] == peek).firstOrNull ??
        projects.firstOrNull;
    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p == null ? 'PROJECTS' : 'PROJECT OVERVIEW · ${kinds[p["kind"] as int].toUpperCase()}',
                  style: caption.copyWith(letterSpacing: 0.7, fontWeight: FontWeight.w600),
                ),
                gap,
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        p?['name'] ?? 'Organize your next piece of work.',
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.9,
                        ),
                      ),
                    ),
                    if (p != null && Workspace.progress(p) != null)
                      Text(
                        '${Workspace.progress(p)}%',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: iris,
                        ),
                      ),
                  ],
                ),
                gap,
                if (p == null) ...[
                  const Text(
                    'Start with a video, post or stream. Your brief, drafts and team conversations will stay together here.',
                    style: small,
                  ),
                  gapLg,
                  FilledButton.icon(
                    onPressed: newProject,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Create a project'),
                  ),
                ] else ...[
                  if ((p['goal'] as String? ?? '').isNotEmpty) ...[
                    Text(p['goal'], style: const TextStyle(fontSize: 15.5, height: 1.45)),
                    gap,
                  ],
                  bar(p),
                  gap,
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final int ri in p['team'])
                        Row(mainAxisSize: MainAxisSize.min, children: [symbol(ri, size: 19),const SizedBox(width: 5),Text(roles[ri],style: small.copyWith(color: ink)),const SizedBox(width: 6)]),
                    ],
                  ),
                  gapLg,
                  FilledButton.icon(
                    onPressed: () => archive ? reopen(p) : enter(p),
                    icon: Icon(archive ? Icons.unarchive_outlined : Icons.arrow_forward_rounded, size: 18),
                    label: Text(archive ? 'Reopen project' : 'Open project'),
                  ),
                ],
              ],
            ),
            padding: const EdgeInsets.all(28),
          ),
        ),
      ),
    );
  }

  /// Inside-project three-pane workspace for a project's specialist bots.
  Widget workspace() {
    final p = project!;
    final pid = p['id'].toString();
    final rail = Material(
      color: studioRail,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(right: BorderSide(color: studioLine)),
        ),
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
        child: Column(
          children: [
            Row(
              children: [
                action(Icons.chevron_left, 'Back to projects', () => go(Scene.list)),
                Expanded(
                  child: Text(
                    p['name'],
                    style: label.copyWith(fontSize: 15, letterSpacing: -0.3),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                action(Icons.tune_rounded, 'Project settings', projectSettings),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              onChanged: (v) => setState(() => filter = v),
              decoration: InputDecoration(
                hintText: 'Search agents',
                prefixIcon: const Icon(Icons.search, size: 18),
                filled: true,
                fillColor: studioRaised,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: studioLine),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: studioLine),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: ink),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                children: [
                  if (compact && filter.isEmpty) ...[
                    Wrap(
                      alignment: WrapAlignment.spaceEvenly,
                      spacing: 8,
                      children: [
                        for (final int i in (p['team'] as List).take(3))
                          InkWell(
                            onTap: () => enter(p, role: i),
                            borderRadius: BorderRadius.circular(16),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                children: [
                                  symbol(i, size: 48),
                                  const SizedBox(height: 5),
                                  Text(
                                    i == 0 ? 'Manager' : roles[i].split(' ').first,
                                    style: small,
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    const Divider(color: studioLine, height: 22),
                  ],
                  for (final int i in p['team'])
                    if (roles[i].toLowerCase().contains(filter.toLowerCase()))
                      _buildAgentRow(pid, i),
                ],
              ),
            ),
            const Divider(color: studioLine, height: 18),
            if (Platform.isWindows && (p['team'] as List).contains(5))
              tile(
                'Local video',
                cut == null ? '' : 'Rendering…',
                Icons.movie_creation_outlined,
                cuts,
              ),
            tile('Built-in tools', '', Icons.extension_outlined, tools),
            tile('Main chat', '', Icons.home_outlined, () => go(Scene.chat)),
            tile('Settings', '', Icons.settings_outlined, settings),
          ],
        ),
      ),
    );

    final talk = ColoredBox(
      color: studioBg,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
            decoration: const BoxDecoration(
              color: studioRaised,
              border: Border(bottom: BorderSide(color: studioLine)),
            ),
            child: Row(
              children: [
                if (compact) action(Icons.chevron_left, 'Agents', back),
                symbol(agent, size: 34),
                const SizedBox(width: 11),
                Expanded(
                  child: InkWell(
                    onTap: projectSettings,
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            recipient,
                            style: label.copyWith(letterSpacing: -0.3),
                          ),
                          Text(
                            '${p["name"]} · ${ctrl.isBusy(thread) ? "Working" : _gatewayShortLabel()}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: caption,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (!compact && MediaQuery.sizeOf(context).width >= 980) ...[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 184),
                    child: InkWell(
                      onTap: modelSettings,
                      borderRadius: BorderRadius.circular(99),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: studioCard,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: studioLine),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.bolt_rounded, size: 14, color: _gatewayColor()),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '${_gatewayShortLabel()} · ${switch (ws.thinkingMode) { "low" => "Fast", "high" => "Deep", _ => "Auto" }}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: caption.copyWith(color: ink, fontWeight: FontWeight.w500),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                action(
                  Icons.language_rounded,
                  '$recipient browser',
                  () => _browserOpen ? _hideBrowser() : _showBrowser(),
                  color: _browserOpen ? iris : dim,
                ),
                action(
                  Icons.desktop_windows_outlined,
                  'Work details',
                  () {
                    if (_browserOpen) {
                      _hideBrowser();
                      setState(()=>details=true);
                    } else {
                      setState(()=>details = !details);
                    }
                  },
                  color: details ? ink : dim,
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
              child: conversation(),
            ),
          ),
        ],
      ),
    );

    return ColoredBox(
      color: studioBg,
      child: SafeArea(
        child: Row(
          children: [
            if (!_browserOpen && (!compact || roster)) expandedOrSized(compact, rail),
            if (!compact || !roster)
              Expanded(child: !_browserOpen && !wide && details ? inspection() : talk),
            if (!_browserOpen && wide && details) SizedBox(width: 316, child: inspection()),
          ],
        ),
      ),
    );
  }

  Widget _buildAgentRow(String pid, int i) {
    final tk = '$pid/$i';
    final last = ws.messages(tk).lastOrNull;
    final busy = ctrl.isBusy(tk);
    final hasPendingAppr = ws.pendingApprovals
        .any((a) => a['projectId'] == pid && a['role'] == i);
    final stateLabel = busy
        ? 'Working'
        : hasPendingAppr
        ? 'Needs review'
        : (last?['state'] == 'error' ? 'Error' : null);
    final stateColor = busy
        ? mint
        : hasPendingAppr
        ? amber
        : coral;
    return AgentBadge(
      index: i,
      preview: last?['body']?.toString().isNotEmpty == true
          ? stripMarkdown(last!['body'].toString())
          : '',
      time: last != null ? clock(last['at'].toString()) : null,
      stateLabel: stateLabel,
      stateColor: stateColor,
      active: agent == i,
      tap: () => enter(project!, role: i),
    );
  }

  Widget expandedOrSized(bool flex, Widget w) =>
      flex ? Expanded(child: w) : SizedBox(width: 288, child: w);

  void openOutputPath(String rawPath) {
    if (!Platform.isWindows || rawPath.trim().isEmpty) return;
    final f = File(rawPath);
    final d = Directory(rawPath);
    if (!f.existsSync() && !d.existsSync()) {
      tell('File not found: $rawPath');
      return;
    }
    unawaited(
      Process.run(
        'explorer.exe',
        f.existsSync() ? ['/select,', rawPath] : [rawPath],
      ),
    );
  }

  Future<void> _triggerQuickRoleAction(Data p, int roleIdx) async {
    final pid = p['id'].toString();
    final tk = '$pid/$roleIdx';
    if (roleIdx == 0) {
      enter(p, role: 0);
      await send(
        'Review "${p["name"]}" status, saved sources, scenes, and tasks. Propose clear milestones and delegate concrete next actions to the right specialists using ca_delegate.',
        true,
      );
      return;
    }
    if (roleIdx == 1) {
      enter(p, role: 1);
      await send(
        'Research what formats, topics, and hooks are working right now for "${p["name"]}". Use ca_youtube_search and ca_web_search, save candidate sources for my verification with ca_add_source, and return exact URLs, channels, and view counts.',
        true,
      );
    } else if (roleIdx == 4) {
      final shots = ws.projectShots(p);
      final narration = shots
          .map((s) => (s['narration'] ?? '').toString().trim())
          .where((s) => s.isNotEmpty)
          .join(' ');
      if (narration.isEmpty) {
        enter(p, role: 4);
        await send(
          'Create a crisp 5-shot plan for "${p["name"]}" with visual framing, narration, captions, and durations, and save it using ca_set_shots.',
          true,
        );
        return;
      }
      if(ctrl.isBlockedContent(narration)){
        tell('Remove protected details before generating speech.');
        return;
      }
      final allowed=await panel<bool>('Generate voiceover?',(c,u)=>[
        const Text('The speech service may receive this narration. Review the text first.',style:small),
        gap,Text(narration,style:small),gap,
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Generate voiceover')),
      ]);
      if(!mounted||allowed!=true)return;
      tell('Generating voiceover…');
      final res = await ctrl.runDirectTool(
        threadKey: tk,
        tool: 'ca_tts_generate',
        args: {'projectId': pid, 'text': narration},
      );
      tell(res['ok'] == true
          ? 'Voiceover saved (${res["durationSec"]}s).'
          : 'Voiceover failed: ${res["error"]}');
      refresh();
    } else if (roleIdx == 5) {
      if (ws.projectShots(p).isEmpty) {
        tell('Add scenes first or ask Producer for a shot plan.');
        return;
      }
      final latestAudio = ws.artifacts
          .where((a) => a['projectId'] == pid && a['kind'] == 'audio' && a['path'] != null)
          .firstOrNull;
      tell('Rendering HyperFrames 1080×1920 MP4…');
      final res = await ctrl.runDirectTool(
        threadKey: tk,
        tool: 'ca_render_hyperframes',
        args: {
          'projectId': pid,
          'title': p['name'].toString(),
          'theme': 'twilight',
          if (latestAudio != null) 'audioPath': latestAudio['path'],
        },
      );
      tell(res['ok'] == true
          ? 'HyperFrames MP4 rendered (${res["durationSec"]}s).'
          : 'Render failed: ${res["error"]}');
      refresh();
    } else if (roleIdx == 6) {
      tell('Generating cover PNG (Pillow)…');
      final fmt = (p['kind'] as int) == 4 ? 'landscape' : 'short';
      final res = await ctrl.runDirectTool(
        threadKey: tk,
        tool: 'ca_generate_cover',
        args: {
          'projectId': pid,
          'title': p['name'].toString(),
          'subtitle': clip((p['goal'] ?? '').toString(), 80),
          'badge': kinds[p['kind'] as int],
          'format': fmt,
          'palette': 'twilight',
        },
      );
      tell(res['ok'] == true
          ? 'Cover PNG saved to Covers & Artifacts.'
          : 'Cover generation failed: ${res["error"]}');
      refresh();
    } else if (roleIdx == 3) {
      studio();
    } else if (roleIdx == 2) {
      metrics();
    }
  }

  Widget inspection() {
    final p = project!;
    final pid = p['id'].toString();
    final currentAgentId = roleAgentIds[agent.clamp(0, roleAgentIds.length - 1)];
    final roleTools = roleToolAllowlist[currentAgentId] ?? const <String>[];
    final roleRoutines = ws.routines.where((r) => r['projectId'] == pid).toList();
    final projArtifacts = ws.artifacts.where((a) => a['projectId'] == pid).toList();
    final projDelegations = ws.delegations.where((d) => d['projectId'] == pid).toList();
    final hasProduction = const [0, 4, 5].contains(p['kind'] as int);

    return Material(
      color: studioRail,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: studioLine)),
        ),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
          children: [
            Row(
              children: [
                symbol(agent, size: 28),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    recipient,
                    style: label.copyWith(letterSpacing: -0.3),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                action(
                  Icons.tune_rounded,
                  'Role settings',
                  roleSettings,
                  size: 34,
                ),
                action(
                  Icons.close,
                  'Close details',
                  () => setState(() => details = false),
                  size: 34,
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Tabbed studio right pane: Preview | Browser | Steps | Files | Plan
            Row(
              children: [
                for (final t in const [
                  (0, 'Preview'),
                  (4, 'Browser'),
                  (1, 'Steps'),
                  (2, 'Files'),
                  (3, 'Plan'),
                ])
                  Expanded(
                    child: Semantics(
                      selected: _inspectorTab == t.$1,
                      button: true,
                      child: InkWell(
                        onTap: () => t.$1 == 4 ? _showBrowser() : setState(() {
                          if (t.$1 == 2 && _inspectorTab != 2) _projectFiles = null;
                          _inspectorTab = t.$1;
                        }),
                        borderRadius: BorderRadius.circular(99),
                        child: Container(
                          height: 34,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _inspectorTab == t.$1 ? studioCard : null,
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: _inspectorTab == t.$1 ? const Color(0x24191B1F) : Colors.transparent,
                            ),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              t.$2,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _inspectorTab == t.$1 ? iris : muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            gap,
            if (_inspectorTab == 1)
              _buildProjectStepsTrace(pid, p)
            else if (_inspectorTab == 2)
              _buildProjectFilesList(pid)
            else if (_inspectorTab == 0) ...[
              Builder(builder: (ctx) {
                final key = "$pid:${projArtifacts.length}:${projArtifacts.firstOrNull?['id']}";
                if (_visualOutputsKey != key || _visualOutputs == null) {
                  _visualOutputsKey = key;
                  _visualOutputs = findProjectVisualOutputs(projArtifacts);
                }
                return FutureBuilder<ProjectVisualOutputs>(
                  key: ValueKey(pid),
                  future: _visualOutputs,
                  builder: (context, snapshot) {
                final latestImg = snapshot.data?.image;
                final latestVideo = snapshot.data?.video;
                final activeGoal = ws.goals.where((g) => g['projectId'] == pid).firstOrNull;
                final activeRun = ctrl.activeRunFor(thread);
                final savedSources = ws.projectSources(p);
                final savedShots = ws.projectShots(p);
                final savedCovers = ws.projectCovers(p);
                final hasSavedItems = savedSources.isNotEmpty || savedShots.isNotEmpty || savedCovers.isNotEmpty;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (activeRun != null) ...[
                      pane(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const SizedBox(
                                  width: 13,
                                  height: 13,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: mint),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(activeRun.currentPhase, style: label.copyWith(fontSize: 13)),
                                ),
                                TextButton(
                                  onPressed: () => unawaited(ctrl.cancelRun(thread)),
                                  child: const Text('Stop'),
                                ),
                              ],
                            ),
                            if (activeRun.liveSteps.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              AgentStepTimeline(
                                steps: activeRun.liveSteps,
                                initiallyExpanded: true,
                                phaseLabel: activeRun.currentPhase,
                                toolRound: activeRun.toolRound,
                                startedAt: activeRun.startedAt,
                              ),
                            ],
                          ],
                        ),
                        color: studioCard,
                        borderColor: mint.withValues(alpha: 0.45),
                        padding: const EdgeInsets.all(11),
                      ),
                      gap,
                    ],
                    Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: studioRaised,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: ctrl.isBusy(thread) ? mint.withValues(alpha: 0.45) : studioLine,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (latestImg != null)
                            GestureDetector(
                              onTap: () => openFileDirect(latestImg['path'].toString()),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxHeight: 200),
                                child: Image.file(File(latestImg['path'].toString()), fit: BoxFit.cover),
                              ),
                            )
                          else if (!ctrl.isBusy(thread) && latestVideo == null && hasSavedItems)
                            InkWell(
                              onTap: () => shortsPanel(
                                p,
                                initialTab: savedSources.isNotEmpty
                                    ? 1
                                    : savedShots.isNotEmpty
                                    ? 0
                                    : 2,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(14, 16, 14, 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(Icons.layers_outlined, size: 18, color: iris),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: Text(
                                            'Production library ready',
                                            style: label.copyWith(fontSize: 13.5),
                                          ),
                                        ),
                                        const Icon(Icons.chevron_right_rounded, size: 18, color: muted),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        if (savedSources.isNotEmpty)
                                          statusBadge(
                                            '${savedSources.length} source${savedSources.length == 1 ? "" : "s"}',
                                            color: iris,
                                            icon: Icons.link_rounded,
                                          ),
                                        if (savedShots.isNotEmpty)
                                          statusBadge(
                                            '${savedShots.length} scene${savedShots.length == 1 ? "" : "s"}',
                                            color: mint,
                                            icon: Icons.movie_edit,
                                          ),
                                        if (savedCovers.isNotEmpty)
                                          statusBadge(
                                            '${savedCovers.length} cover${savedCovers.length == 1 ? "" : "s"}',
                                            color: amber,
                                            icon: Icons.image_outlined,
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 28, 14, 16),
                              child: Column(
                                children: [
                                  Icon(
                                    ctrl.isBusy(thread)
                                        ? Icons.sync_rounded
                                        : latestVideo != null
                                        ? Icons.play_circle_fill_rounded
                                        : Icons.desktop_windows_outlined,
                                    size: 34,
                                    color: ctrl.isBusy(thread) ? mint : latestVideo != null ? iris : muted,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    ctrl.isBusy(thread)
                                        ? 'OpenClaw tool run active'
                                        : latestVideo != null
                                        ? latestVideo['title'].toString()
                                        : 'Local workspace active',
                                    style: label.copyWith(fontSize: 13.5),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 6, 12, 11),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    latestImg != null
                                        ? 'Latest output · ${latestImg["title"]}'
                                        : latestVideo != null
                                        ? 'Rendered locally · MP4 ready'
                                        : hasSavedItems
                                        ? 'Tap to review saved sources, scenes & covers'
                                        : 'No cloud computer · real local tools ready',
                                    style: caption,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (latestVideo != null)
                                  IconButton(
                                    tooltip: 'Play MP4',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => openFileDirect(latestVideo['path'].toString()),
                                    icon: const Icon(Icons.play_arrow_rounded, size: 18, color: mint),
                                  ),
                                if (latestImg != null)
                                  IconButton(
                                    tooltip: 'Show in folder',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => openOutputPath(latestImg['path'].toString()),
                                    icon: const Icon(Icons.folder_open_rounded, size: 16, color: muted),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (agent >= 0 && agent <= 6) ...[
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: () => unawaited(_triggerQuickRoleAction(p, agent)),
                        icon: const Icon(Icons.bolt_rounded, size: 16),
                        label: Text(switch (agent) {
                          0 => 'Plan milestones & delegate',
                          1 => 'Research live trends',
                          2 => 'Open channel review',
                          3 => 'Draft X & LinkedIn',
                          4 => ws.projectShots(p).isEmpty ? 'Plan 5-shot script' : 'Generate voiceover',
                          5 => 'Render HyperFrames MP4',
                          _ => 'Generate cover PNG',
                        }),
                      ),
                    ],
                    if (activeGoal != null) ...[
                      gap,
                      goalProgressCard(
                        goal: activeGoal,
                        onRun: () => unawaited(startGoalPrompt(p)),
                        onOpen: hasProduction ? () => shortsPanel(p) : null,
                      ),
                    ] else if (hasProduction) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: () => unawaited(startGoalPrompt(p)),
                        icon: const Icon(Icons.flag_outlined, size: 16, color: mint),
                        label: const Text('Run full Goal pipeline'),
                      ),
                    ],
                  ],
                );
                  },
                );
              }),
            ] else ...[
            pane(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text('Current work', style: label),
                      ),
                      if (Workspace.progress(p) != null)
                        Text(
                          '${Workspace.progress(p)}%',
                          style: small.copyWith(color: iris, fontWeight: FontWeight.w700),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  bar(p),
                  if (hasProduction) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => shortsPanel(p),
                      icon: const Icon(Icons.movie_edit, size: 16),
                      label: Text(
                        'Scenes (${ws.projectShots(p).length}) · Sources (${ws.projectSources(p).length})',
                      ),
                    ),
                  ],
                  if (agent >= 0 && agent <= 6) ...[
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: () => unawaited(_triggerQuickRoleAction(p, agent)),
                      icon: const Icon(Icons.bolt_rounded, size: 16),
                      label: Text(switch (agent) {
                        0 => 'Plan milestones & delegate',
                        1 => 'Research live trends',
                        2 => 'Open channel review',
                        3 => 'Draft X & LinkedIn',
                        4 => ws.projectShots(p).isEmpty ? 'Plan 5-shot script' : 'Generate voiceover',
                        5 => 'Render HyperFrames MP4',
                        _ => 'Generate cover PNG',
                      }),
                    ),
                  ],
                ],
              ),
              color: studioRaised,
              borderColor: studioLine,
            ),
            gap,
            pane(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Can use ${roleTools.length} tools',
                        style: label.copyWith(fontSize: 13.5),
                      ),
                      TextButton(
                        onPressed: tools,
                        child: const Text('View all'),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: [
                      for (final tn in roleTools.take(8))
                        statusBadge(humanizeToolName(tn), color: iris),
                      if (roleTools.length > 8)
                        statusBadge('+${roleTools.length - 8} more', color: muted),
                    ],
                  ),
                ],
              ),
              color: studioRaised,
              borderColor: studioLine,
              padding: const EdgeInsets.all(12),
            ),
            if (projDelegations.isNotEmpty) ...[
              gap,
              Text('Delegations (${projDelegations.length})', style: label),
              const SizedBox(height: 4),
              for (final d in projDelegations.take(4))
                tile(
                  '${roles[(d["role"] as int).clamp(0, roles.length - 1)]} · ${d["status"]}',
                  clip(d['instruction'].toString(), 68),
                  Icons.swap_horiz_rounded,
                  () => enter(p, role: d['role'] as int),
                  iconColor: d['status'] == 'completed'
                      ? mint
                      : d['status'] == 'running'
                      ? amber
                      : coral,
                ),
            ],
            gap,
            Text(duties[agent], style: small),
            if ((p['goal'] as String? ?? '').isNotEmpty) ...[
              gap,
              Text(p['goal'], style: const TextStyle(fontSize: 14)),
            ],
            gap,
            Row(
              children: [
                const Expanded(child: Text('Milestones', style: label)),
                action(Icons.add, 'Add milestone', addStep, size: 34),
              ],
            ),
            for (final Data s in p['steps'])
              CheckboxListTile(
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: Text(s['text'], style: const TextStyle(fontSize: 13.5)),
                value: s['done'] == true,
                onChanged: (_) {
                  ws.flip(p, s);
                  refresh();
                },
              ),
            const Divider(color: studioLine),
            tile('Add a task', 'Linked to this project', Icons.add_task, () => addTask(p)),
            for (final t in ws.tasks.where((t) => t['project'] == pid))
              checkTask(t),
            if (projArtifacts.isNotEmpty) ...[
              const Divider(color: studioLine),
              const Text('Artifacts & cuts', style: label),
              const SizedBox(height: 6),
              for (final a in projArtifacts.take(8))
                Builder(builder: (_) {
                  final kind = a['kind']?.toString() ?? 'artifact';
                  final summaryText = (a['summary'] ?? '').toString().trim();
                  final isSource = kind == 'source';
                  final matchedSourceUrl = isSource
                      ? (ws
                              .projectSources(p)
                              .where((s) => s['title'] == a['title'])
                              .firstOrNull?['url']
                              ?.toString()
                              .trim() ??
                          '')
                      : '';
                  final sourceUrl = isSource
                      ? (RegExp(r'^https?://', caseSensitive: false).hasMatch(summaryText)
                          ? summaryText
                          : RegExp(r'^https?://', caseSensitive: false).hasMatch(matchedSourceUrl)
                          ? matchedSourceUrl
                          : '')
                      : '';
                  final subtitle = a['path'] != null
                      ? '$kind · Open file'
                      : isSource
                      ? (sourceUrl.isNotEmpty
                          ? '${summaryText.isNotEmpty ? summaryText : "Saved source"} · Open link'
                          : '${summaryText.isNotEmpty ? summaryText : "Saved source"} · View sources')
                      : (summaryText.isNotEmpty ? '$kind · $summaryText' : kind);
                  final icon = kind == 'video'
                      ? Icons.movie_outlined
                      : kind == 'audio'
                      ? Icons.graphic_eq_rounded
                      : kind == 'cover' || kind == 'snapshot' || kind == 'diagram'
                      ? Icons.image_outlined
                      : isSource
                      ? Icons.link_rounded
                      : Icons.inventory_2_outlined;
                  final onTap = a['path'] != null
                      ? () => unawaited(_previewProjectFile(a['path'].toString()))
                      : a['postId'] != null
                      ? () {
                          final post = ws.rows('posts').where((x) => x['id'] == a['postId']).firstOrNull;
                          if (post != null) editPost(post);
                        }
                      : isSource
                      ? (sourceUrl.isNotEmpty
                          ? () => openUrl(sourceUrl)
                          : () => shortsPanel(p, initialTab: 1))
                      : null;
                  return tile(
                    '${a["title"]} (v${a["version"]})',
                    subtitle,
                    icon,
                    onTap,
                  );
                }),
            ],
            const Divider(color: studioLine),
            Row(
              children: [
                const Expanded(child: Text('Routines', style: label)),
                action(Icons.schedule, 'Manage routines', memoryAndRoutines, size: 34),
              ],
            ),
            if (roleRoutines.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Text('No project routines scheduled.', style: caption),
              )
            else
              for (final r in roleRoutines)
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(r['name'], style: const TextStyle(fontSize: 13.5)),
                  subtitle: Text('${r["schedule"]} · ${r["timeZone"]}', style: caption),
                  value: r['enabled'] == true,
                  onChanged: (v) => unawaited(ctrl.toggleRoutine(r, v)),
                ),
            const Divider(color: studioLine),
            tile('Built-in tools', 'Engines and roles', Icons.extension_outlined, tools),
            ],
          ],
        ),
      ),
    );
  }

  Widget conversation() {
    final k = thread;
    final m = ws.messages(k);
    final busy = ctrl.isBusy(k);
    final sc = _scrollFor(k);
    final surroundingScroll = ScrollConfiguration.of(context);
    // Hide conversation chrome without changing scroll physics or nesting.
    final history = ScrollConfiguration(
      behavior: surroundingScroll.copyWith(scrollbars: false),
      child: ListView.builder(
        key: PageStorageKey(k),
        controller: sc,
        padding: EdgeInsets.symmetric(vertical: isHome ? 13 : 16),
        reverse: true,
        itemCount: m.length,
        itemBuilder: (ctx, index) => ScrollConfiguration(
          behavior: surroundingScroll,
          child: bubble(m[m.length - 1 - index]),
        ),
      ),
    );

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: isHome ? (compact ? 620 : 520) : 800),
        child: Column(
          children: [
            Expanded(
              child: m.isEmpty
                  ? welcome()
                  : isHome
                  ? MainChatHistory(
                      controller: sc,
                      backdropKey: _mainChatSkyKey,
                      skyPhase: ws.resolveSkyPhase(),
                      child: history,
                    )
                  : history,
            ),
            if (busy && (m.isEmpty || m.last['state'] != 'sending'))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: WorkingPulseRow(
                    phase: ctrl.activeRunFor(k)?.currentPhase ?? 'Working',
                    effortLabel: ctrl.activeRunFor(k)?.effortLabel,
                    startedAt: ctrl.activeRunFor(k)?.startedAt,
                    onStop: () => unawaited(ctrl.cancelRun(k)),
                  ),
                ),
              ),
            if (!isHome)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: addStep,
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Milestone'),
                ),
              ),
            // Autocomplete strip for `/` commands & `@` specialist mentions.
            Builder(builder: (ctx) {
              final cur = input.text;
              final suggestions = <(String, String)>[];
              if (cur.startsWith('/') && !cur.contains(' ')) {
                const cmds = [
                  ('/brief', 'Daily summary'),
                  ('/goal ', 'Run full Goal pipeline'),
                  ('/research', 'YouTube + web trends'),
                  ('/script', '5-shot plan / voiceover'),
                  ('/render', 'HyperFrames 9:16 MP4'),
                  ('/cover', 'Pillow cover PNG'),
                  ('/tools', 'Tools health check'),
                  ('/models', 'Models'),
                  ('/note ', 'Save private local note'),
                ];
                suggestions.addAll(cmds.where((c) => c.$1.startsWith(cur.toLowerCase())));
              } else if (cur.startsWith('@') && !cur.contains(' ')) {
                const mentions = [
                  ('@Researcher ', 'YouTube & web sources'),
                  ('@Producer ', 'Shots & voiceover'),
                  ('@Editor ', 'HyperFrames MP4 & frames'),
                  ('@Designer ', '1080×1920 cover PNG'),
                  ('@Social ', 'X & LinkedIn drafts'),
                  ('@Analyst ', 'Metrics & experiments'),
                ];
                suggestions.addAll(mentions.where((m) => m.$1.toLowerCase().startsWith(cur.toLowerCase())));
              }
              if (suggestions.isEmpty) return const SizedBox.shrink();
              return Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                decoration: BoxDecoration(
                  color: glassStrong,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: line),
                ),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final sg in suggestions.take(6))
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('${sg.$1.trim()} · ${sg.$2}', style: const TextStyle(fontSize: 11.5)),
                        onPressed: () {
                          input.text = sg.$1;
                          input.selection = TextSelection.collapsed(offset: input.text.length);
                          focus.requestFocus();
                        },
                      ),
                  ],
                ),
              );
            }),
            _chatComposer(
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  action(Icons.add, 'Create or quick actions', quickMenu),
                  action(Icons.attach_file, 'Attach a file', () => unawaited(attachFile())),
                  Expanded(
                    child: Focus(
                      onKeyEvent: (node, event) {
                        if (event is KeyDownEvent &&
                            event.logicalKey == LogicalKeyboardKey.enter &&
                            !HardwareKeyboard.instance.isShiftPressed &&
                            Platform.isWindows) {
                          unawaited(send());
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: TextField(
                        controller: input,
                        focusNode: focus,
                        minLines: 1,
                        maxLines: 6,
                        keyboardType: TextInputType.multiline,
                        style: const TextStyle(fontSize: 15.5, color: ink),
                        decoration: InputDecoration(
                          hintText: compact ? 'Message…' : isHome
                              ? 'Message Creator Agent'
                              : 'Message $recipient',
                          hintMaxLines: 1,
                          hintStyle: small.copyWith(color: dim,fontSize:16),
                          filled: false,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 10,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                      ),
                    ),
                  ),
                  if ((Platform.isWindows || Platform.isAndroid) && !compact)
                    action(
                      Icons.edit_note_outlined,
                      'Quick capture',
                      () => unawaited(quickCapture()),
                    ),
                  if (Platform.isWindows || Platform.isAndroid)
                    action(
                      _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                      _listening ? 'Stop listening' : 'Dictate message',
                      () => unawaited(toggleMic()),
                      color: _listening ? coral : muted,
                    ),
                  action(
                    Icons.bolt_outlined,
                    'Send via OpenClaw',
                    busy ? null : () => unawaited(send(null, true)),
                    color: iris,
                  ),
                  busy
                      ? IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: coral,
                            foregroundColor: Colors.white,
                          ),
                          tooltip: 'Stop reply',
                          onPressed: () => unawaited(ctrl.cancelRun(k)),
                          icon: const Icon(Icons.stop_rounded),
                        )
                      : IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: ink,
                            foregroundColor: Colors.white,
                          ),
                          tooltip: 'Send message',
                          onPressed: () => unawaited(send()),
                          icon: const Icon(Icons.arrow_upward_rounded),
                        ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: InkWell(
                onTap: contextPanel,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: isHome
                      ? const EdgeInsets.symmetric(horizontal: 10, vertical: 3)
                      : EdgeInsets.zero,
                  decoration: isHome
                      ? BoxDecoration(
                          color: const Color(0x66FFFFFF),
                          borderRadius: BorderRadius.circular(10),
                        )
                      : null,
                  child: Text(
                    '${ws.chatMode == chatModeDirect ? "Direct send" : "Review before send"}  ·  ${ws.recallEnabled?"What I remember":"Memory settings"}  ↗',
                    textAlign: TextAlign.center,
                    style: caption.copyWith(
                      color: ink.withValues(alpha:0.78),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chatComposer(Widget child) => isHome
      ? MainChatComposer(focus: focus, child: child)
      : pane(
          child,
          radius: 26,
          color: studioRaised,
          borderColor: studioLine,
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        );

  Widget welcome() {
    final name = (ws.profile['name'] as String? ?? '').trim();
    final t = DateTime.now();
    final hello = t.hour < 12
        ? 'Good morning'
        : t.hour < 17
        ? 'Good afternoon'
        : 'Good evening';
    final lightHero = isHome;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isHome)
              const SizedBox.shrink()
            else
              symbol(agent, size: 54),
            gap,
            Text(
              isHome ? '$hello${name.isEmpty ? "" : ", $name"}.' : recipient,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: compact ? 32 : 42,
                fontWeight: FontWeight.w500,
                letterSpacing: -1.55,
                height: 1.18,
                color: isHome?skyText(ws.resolveSkyPhase()):ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isHome
                  ? 'What would you like to work on?'
                  : duties[agent],
              style: TextStyle(
                fontSize: 15.5,
                color: isHome?skyText(ws.resolveSkyPhase()).withValues(alpha:.78):muted,
              ),
              textAlign: TextAlign.center,
            ),
            if (isHome && ctrl.engineDownAfterRetries) ...[
              gap,
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  statusBadge(
                    'Local engine is offline',
                    color: lightHero ? const Color(0xFFB42336) : coral,
                  ),
                  TextButton(
                    onPressed: () => unawaited(ctrl.restartEngine()),
                    child: const Text('Fix it'),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 22),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (isHome) ...[
                  chip(Icons.wb_twilight, 'My brief', () => unawaited(send('/brief'))),
                  chip(Icons.lightbulb_outline, 'Ideas', ideasDialog),
                  chip(Icons.create_new_folder_outlined, 'New project', newProject),
                  chip(Icons.hub_outlined, 'Models', modelSettings),
                ] else
                  chip(Icons.add_task, 'Add milestone', addStep),
                chip(Icons.edit_outlined, 'Draft a post', studio),
                if (isHome && (ws.profile.isEmpty || ws.data['interview'] != null))
                  chip(
                    Icons.person_outline,
                    ws.data['interview'] == null ? 'Set up profile' : 'Resume setup',
                    profile,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget chip(IconData i, String text, VoidCallback tap) => FilledButton.tonalIcon(
    style: FilledButton.styleFrom(
      backgroundColor: const Color(0xBBFFFFFF),
      foregroundColor: ink,
      side: const BorderSide(color: Color(0x48FFFFFF)),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
    ),
    onPressed: tap,
    icon: Icon(i, size: 17),
    label: Text(text),
  );

  Widget _logLine(Data m) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 1),
          child: Icon(Icons.history_rounded, size: 15, color: dim),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(m['body']?.toString() ?? '', style: small.copyWith(fontSize: 13)),
        ),
        const SizedBox(width: 10),
        Text(clock(m['at'].toString()), style: caption.copyWith(fontSize: 12)),
      ],
    ),
  );

  Widget bubble(Data m) {
    if (!isHome && m['source'] == 'Project log') return _logLine(m);
    final me = m['me'] == true;
    final p = ws.find(m['project']);
    final post = ws.rows('posts').where((x) => x['id'] == m['post']).firstOrNull;
    final appr = m['approvalId'] != null
        ? ws.approvals.where((a) => a['id'] == m['approvalId']).firstOrNull
        : null;
    final specThread = m['specialistThread']?.toString();
    final specProject = specThread != null ? ws.find(specThread.split('/').first) : null;
    final specRole = specThread != null && specThread.contains('/')
        ? int.tryParse(specThread.split('/').last)
        : null;
    final actionSummary = m['actionSummary']?.toString();
    final state = m['state']?.toString();
    final errDetail = m['errorDetail']?.toString();
    final bodyText = m['body']?.toString() ?? '';
    final isStudioAssistant = !isHome && !me && state != 'error';
    final isPlainBubble = (isHome || me) &&
        state != 'error' &&
        p == null && post == null && appr == null && specThread == null &&
        actionSummary == null && m['steps'] == null && m['sourceCards'] == null &&
        m['artifactPath'] == null;
    final isLightBubble = isHome || !me || state == 'error';
    final textColor = isLightBubble ? ink : Colors.white;
    final metaColor = isHome ? skyText(ws.resolveSkyPhase()).withValues(alpha:.74) : dim;
    final activeRun = ctrl.activeRunFor(thread);
    final isLiveMsg = activeRun != null &&
        activeRun.assistantMessageId == m['id']?.toString();

    String? metaTag;
    if (state == 'sending') metaTag = 'Working';
    if (state == 'streaming') metaTag = 'Streaming';
    if (state == 'aborted') metaTag = 'Stopped';
    if (state == 'recovered') metaTag = 'Recovered';
    if (state == 'error') metaTag = 'Error';
    if (m['origin'] == 'local') metaTag = 'Local';

    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: isStudioAssistant
            ? (compact ? 0.99 : 0.96)
            : (isHome ? (compact ? 0.94 : 0.86) : (compact ? 0.93 : 0.84)),
        alignment: me ? Alignment.centerRight : Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: me ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(isStudioAssistant ? 2 : 6, 14, 6, 6),
              child: Row(mainAxisSize:MainAxisSize.min,children:[
                if (isStudioAssistant) ...[
                  symbol(agent, size: 20),
                  const SizedBox(width: 7),
                ],
                Flexible(child:Text(
                  '${me ? "" : "${m['source'] ?? recipient} · "}${clock(m["at"].toString())}${metaTag != null ? " · $metaTag" : ""}',
                  style: caption.copyWith(
                    color: state=='error'?coral:metaColor,
                    fontWeight: isStudioAssistant ? FontWeight.w600 : FontWeight.w400,
                  ),
                  maxLines:2,overflow:TextOverflow.ellipsis,
                )),
                if(!me && bodyText.isNotEmpty)...[
                  const SizedBox(width:7),
                  IconButton(
                    onPressed:() async {await Clipboard.setData(ClipboardData(text:bodyText));tell('Copied reply.');},
                    icon:Icon(Icons.copy_rounded,size:14,color:metaColor),tooltip:'Copy reply',
                    padding:EdgeInsets.zero,constraints:const BoxConstraints.tightFor(width:25,height:24),
                    style:IconButton.styleFrom(tapTargetSize:MaterialTapTargetSize.shrinkWrap,minimumSize:Size.zero),
                  )
                ]
              ]),
            ),
            Container(
              width: isStudioAssistant ? double.infinity : null,
              padding: isStudioAssistant
                  ? const EdgeInsets.fromLTRB(2, 2, 4, 4)
                  : EdgeInsets.symmetric(horizontal: 15, vertical: isHome ? 10 : 11),
              decoration: isStudioAssistant
                  ? null
                  : BoxDecoration(
                      color: state=='error'?const Color(0xFFFFF2F2):isHome
                          ? (me ? const Color(0xACDFEAF5) : const Color(0xFAFFFFFF))
                          : const Color(0xFF18181B),
                      borderRadius: BorderRadius.circular(isHome ? 19 : 18),
                      border: state == 'error'
                          ? Border.all(color: coral.withValues(alpha: 0.45))
                          : null,
                    ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (m['steps'] is List && (m['steps'] as List).isNotEmpty)
                    AgentStepTimeline(
                      steps: (m['steps'] as List).cast<Data>(),
                      lightSurface: isLightBubble,
                      phaseLabel: isLiveMsg ? activeRun.currentPhase : null,
                      toolRound: isLiveMsg ? activeRun.toolRound : null,
                      startedAt: isLiveMsg ? activeRun.startedAt : null,
                    ),
                  if (bodyText.isNotEmpty)
                    RichMessageBody(
                      bodyText,
                      color: textColor,
                      fontSize: compact ? 14.8 : (isHome ? 15.4 : 14.8),
                      fitParagraphWidth: isPlainBubble,
                      parseCache: state != 'streaming' && state != 'sending'
                          ? _messageMarkdownCache
                          : null,
                      onOpenUrl: openUrl,
                    )
                  else if (state == 'sending' || state == 'streaming')
                    WorkingPulseRow(
                      phase: isLiveMsg ? activeRun.currentPhase : 'Thinking',
                      effortLabel: isLiveMsg ? activeRun.effortLabel : null,
                      startedAt: isLiveMsg ? activeRun.startedAt : null,
                      onStop: isLiveMsg ? () => unawaited(ctrl.cancelRun(thread)) : null,
                    ),
                  if (errDetail != null && errDetail.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    SelectableText(
                      errDetail,
                      style: small.copyWith(color: coral),
                    ),
                  ],
                  if (!me && (state == 'error' || state == 'aborted'))
                    Builder(builder: (_) {
                      final threadList = ws.messages(thread);
                      final idx = threadList.indexWhere(
                        (x) => identical(x, m) || (m['id'] != null && x['id'] == m['id']),
                      );
                      String? prevUserBody;
                      if (idx > 0) {
                        for (var i = idx - 1; i >= 0; i--) {
                          if (threadList[i]['me'] == true &&
                              (threadList[i]['body']?.toString().trim().isNotEmpty ?? false)) {
                            prevUserBody = threadList[i]['body'].toString();
                            break;
                          }
                        }
                      }
                      return Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          if (prevUserBody != null)
                            TextButton.icon(
                              onPressed: ctrl.isBusy(thread)
                                  ? null
                                  : () => unawaited(send(prevUserBody!, true)),
                              icon: const Icon(Icons.replay_rounded, size: 16),
                              label: const Text('Retry'),
                            ),
                          if (state == 'error')
                            TextButton.icon(
                              onPressed: modelSettings,
                              icon: const Icon(Icons.refresh, size: 16),
                              label: const Text('Check Models'),
                            ),
                        ],
                      );
                    }),
                  if (appr != null && appr['status'] == 'pending') ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton(
                          onPressed: () {
                            ws.resolveApproval(appr['id'].toString(), approve: true);
                            refresh();
                          },
                          child: const Text('Approve'),
                        ),
                        OutlinedButton(
                          onPressed: () {
                            ws.resolveApproval(appr['id'].toString(), approve: false);
                            refresh();
                          },
                          child: const Text('Deny'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (actionSummary != null && actionSummary.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: statusBadge(actionSummary, color: mint, icon: Icons.check_rounded),
              ),
            if (specProject != null && specRole != null)
              inlineActionCard(
                icon: Icons.person_outline_rounded,
                title: '${specProject["name"]} · ${roles[specRole]}',
                subtitle: 'Open specialist thread',
                accent: Color(accents[specRole]),
                onTap: () => enter(specProject, role: specRole),
                lightSurface: ws.isDayTheme && isHome,
              ),
            if (p != null && specProject == null)
              inlineActionCard(
                icon: Icons.folder_outlined,
                title: p['name'].toString(),
                subtitle: Workspace.status(p),
                onTap: () => enter(p),
                lightSurface: ws.isDayTheme && isHome,
              ),
            if (post != null)
              inlineActionCard(
                icon: Icons.edit_note_rounded,
                title: 'X & LinkedIn drafts',
                subtitle: '${post["origin"]} · Private · Review versions',
                accent: amber,
                onTap: () => editPost(post),
                lightSurface: ws.isDayTheme && isHome,
              ),
            if (m['sourceCards'] is List && (m['sourceCards'] as List).isNotEmpty)
              richSourceStrip(
                cards: (m['sourceCards'] as List).cast<Data>(),
                onOpenUrl: openUrl,
                lightSurface: ws.isDayTheme && isHome,
              ),
            if (m['artifactPath'] != null && m['artifactPath'].toString().isNotEmpty)
              inlineMediaCard(
                context: context,
                filePath: m['artifactPath'].toString(),
                onPlay: () => openFileDirect(m['artifactPath'].toString()),
                onReveal: () => openOutputPath(m['artifactPath'].toString()),
                lightSurface: ws.isDayTheme && isHome,
              ),
          ],
        ),
      ),
    );
  }
}
