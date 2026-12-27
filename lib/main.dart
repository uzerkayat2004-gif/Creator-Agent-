import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'engine/upgrade_backup.dart';
import 'engine/accounts.dart';
import 'ui/activity_panel.dart';
import 'engine/agent_controller.dart';
import 'engine/research_assignment.dart';
import 'data/workspace_contracts.dart'
    show
        ContentItem,
        ContentRevision,
        ResearchRecord,
        WorkspaceContractCompat,
        WorkspacePolicy;
import 'ui/agent_timeline.dart';
import 'data/attachments.dart';
import 'ui/browser_live.dart';
import 'ui/model_picker.dart';
import 'ui/sign_in_card.dart';
import 'ui/browser_panel.dart';
import 'tools/browser_service.dart';
import 'ui/call_screen.dart';
import 'ui/channel_panel.dart';
import 'ui/chat_finish.dart';
import 'ui/connect.dart';
import 'ui/design.dart';
import 'ui/appearance.dart';
import 'platform/app_version.dart';
import 'platform/desktop_shell.dart';
import 'platform/device_bridge.dart';
import 'engine/intent.dart';
import 'ui/live_sky.dart';
import 'platform/local_weather.dart';
import 'ui/onboarding.dart';
import 'data/operations.dart';
import 'data/proactive.dart';
import 'data/publishing.dart';
import 'data/project_outputs.dart';
import 'engine/engine_events.dart';
import 'platform/frame_log.dart';
import 'tools/render.dart';
import 'ui/reply_layout.dart';
import 'ui/rich_text.dart';
import 'data/secret_vault.dart';
import 'data/shared_folder.dart';
import 'engine/role_capabilities.dart';
import 'ui/shorts_panel.dart';
import 'ui/tools_panel.dart';
import 'platform/component_update.dart';
import 'platform/update_service.dart';
import 'ui/video_view.dart';
import 'ui/viewer.dart';
import 'platform/voice_call.dart';
import 'platform/eleven_call.dart';
import 'platform/call_audio.dart';
import 'engine/elevenlabs.dart';
import 'platform/voice_input.dart';
import 'data/workspace.dart';
import 'ui/smooth_scroll.dart';

part 'ui/video.dart';
part 'ui/dialogs.dart';
part 'ui/posting_ui.dart';
part 'ui/studio.dart';
part 'ui/manager_panel.dart';
part 'ui/round2_ui.dart';
part 'ui/home_look.dart';
part 'ui/workspace_history.dart';
part 'ui/workspace_views.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  startFrameLog();
  markStart('app code running');
  String? dir;
  try {
    dir = Platform.isAndroid
        ? await const MethodChannel('studio.creator/storage')
              .invokeMethod<String>('root')
        : '${Platform.environment["LOCALAPPDATA"]}/CreatorAgent';
    if (dir == null) throw StateError('Storage unavailable');
    await SecretVault.unlock(['$dir/vault', '$dir/openclaw']);
    markStart('sign-ins ready');
    final ws = Workspace.disk(dir);
    try {
      WorkspaceMigrator(ws).run();
    } catch (_) {
      ws.dispose();
      rethrow;
    }
    markStart('data open');
    final ctrl = AgentController(workspace: ws, dataDir: dir);
    markStart('controller ready');
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => markStart('first frame built'),
    );
    unawaited(
      WidgetsBinding.instance.waitUntilFirstFrameRasterized.then(
        (_) => markStart('first frame drawn'),
      ),
    );
    runApp(CreatorApp(ws, controller: ctrl, autoStart: Platform.isWindows));
  } catch (e) {
    runApp(
      StorageProblem(
        e is UpgradeException ? e.message : 'Could not open local storage. Close other Creator Agent windows and restart.',
        dataDir: dir,
        onRestored: main,
      ),
    );
  }
}

/// Shown instead of the app when saved data cannot be opened.
class StorageProblem extends StatefulWidget {
  const StorageProblem(
    this.message, {
    super.key,
    this.dataDir,
    required this.onRestored,
  });
  final String message;
  final String? dataDir;
  final VoidCallback onRestored;

  @override
  State<StorageProblem> createState() => _StorageProblemState();
}

class _StorageProblemState extends State<StorageProblem> {
  late var message = widget.message;
  late final points = widget.dataDir == null
      ? const <File>[]
      : restorePoints(widget.dataDir!);

  void restore(File backup) {
    try {
      restoreBackup(widget.dataDir!, backup);
      widget.onRestored();
    } on UpgradeException catch (e) {
      setState(() => message = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      backgroundColor: night,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  message,
                  style: TextStyle(color: ink, fontSize: 16),
                  textAlign: TextAlign.center,
                ),
                if (points.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => restore(points.first),
                    child: Text('Restore: ${restoreLabel(points.first)}'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'The data that could not be opened is kept beside the backups.',
                    style: TextStyle(color: muted, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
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
  Widget build(BuildContext context) {
    darkMode = store.darkSky();
    return MaterialApp(
      title: 'Creator Agent',
      debugShowCheckedModeBanner: false,
      theme: creatorTheme(),
      home: Desk(
        store,
        controller: controller,
        autoStart: autoStart,
        fileReader: fileReader,
      ),
    );
  }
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
  final _liveBrowsers = <String, BrowserLive>{};
  String? _homeBrowserProject;
  BrowserLink? _browserLink;
  StreamSubscription<BrowserActivity>? _browserEvents;
  AppLifecycleListener? _resume;
  String get _browserRole => project == null
      ? 'creator-manager'
      : roleAgentIds[agent.clamp(0, roleAgentIds.length - 1)];
  String get _browserProject =>
      project?['id']?.toString() ?? _homeBrowserProject ?? 'home';
  String get thread => project == null ? 'home' : '${project!["id"]}/$agent';
  final _workspaceItemIds = <String, String>{};
  bool details = true;
  bool archive = false;
  String filter = '';
  String? peek;

  final input = TextEditingController();
  final focus = FocusNode();
  final Map<String, ScrollController> _scrolls = {};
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
  Timer? _cloudTimer;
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
      final sc = SmoothScrollController(initialScrollOffset: offset);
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
        autoStart: false,
      );
      _ownsController = true;
    }
    ctrl.addListener(_onAgentUpdate);
    if (Platform.isAndroid) {
      _resume = AppLifecycleListener(
        onResume: () {
          unawaited(_openTappedLink());
          unawaited(ctrl.syncPhone());
        },
      );
    }
    _browserEvents = ctrl.bridge?.browser.activity.listen((event) {
      if (mounted &&
          event.busy &&
          event.action != 'tabs' &&
          event.action != 'status')
        _watchBrowser(event);
    });
    ws.aimSky();
    _lastSkyPhase = ws.resolveSkyPhase();
    _skyTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;
      if (ws.resolveSkyPhase() != _lastSkyPhase || ws.darkSky() != darkMode) {
        applySky();
      } else {
        ws.aimSky();
      }
      if ((widget.autoStart || Platform.isAndroid) && ws.weatherDue)
        _loadWeather();
    });
    if (widget.autoStart || Platform.isAndroid) {
      _cloudTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
        final life = WidgetsBinding.instance.lifecycleState;
        if (!mounted) return;
        if (life != null && life != AppLifecycleState.resumed) return;
        if (!DesktopShell.inFront) return;
        if (MediaQuery.disableAnimationsOf(context)) return;
        liveSky.advance(.033);
      });
      if (ws.weatherDue) _loadWeather();
    }
    input.text = (ws.data['drafts'] as Map)['home']?.toString() ?? '';
    input.addListener(() {
      (ws.data['drafts'] as Map)[thread] = input.text;
      ws.scheduleSave();
      final t = input.text;
      // The provider is opened while the creator types, not after they send.
      if (t.isNotEmpty) unawaited(ctrl.warmThread(thread));
      final wantsSuggest =
          (t.startsWith('/') || t.startsWith('@')) && !t.contains(' ');
      if ((wantsSuggest || _autocompleteActive) && mounted) {
        _autocompleteActive = wantsSuggest;
        setState(() {});
      }
    });
    if (widget.autoStart || Platform.isAndroid) ctrl.startChecks();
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

  void _loadWeather() => unawaited(
    ws.refreshWeather().then((_) {
      if (mounted) applySky();
    }),
  );

  @override
  void dispose() {
    pending?.cancel();
    _resume?.dispose();
    _cloudTimer?.cancel();
    _skyTimer?.cancel();
    _updateTimer?.cancel();
    _projectHover?.cancel();
    _mic.stop();
    cut?.cancel();
    _browserEvents?.cancel();
    for (final live in _liveBrowsers.values) {
      live.dispose();
    }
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
    final sameProject =
        scene == Scene.project &&
        where == Scene.project &&
        project?['id'] == item?['id'];
    _pauseLive(false);
    setState(() {
      _browserOpen = _browserExpanded = false;
      _homeBrowserProject = null;
      _browserLink = null;
      scene = where;
      project = item;
      agent = role;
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

  void _selectWorkspaceItem(String workspaceId, String? itemId) {
    setState(() {
      if (itemId == null) {
        _workspaceItemIds.remove(workspaceId);
      } else {
        _workspaceItemIds[workspaceId] = itemId;
        details = false;
      }
    });
  }

  void back() {
    if (_browserOpen) {
      _hideBrowser();
      return;
    }
    if (scene == Scene.project) {
      if (!wide && details) {
        setState(() => details = false);
      } else {
        go(Scene.list);
      }
    } else if (scene == Scene.list || scene == Scene.activity) {
      go(Scene.chat);
    }
  }

  /// Opens a video or picture inside the app, and anything else in its own app.
  void openMedia(String path) {
    if (!File(path).existsSync()) {
      openFileDirect(path);
    } else if (isImageFile(path)) {
      unawaited(
        openImage(
          context,
          path,
          onReveal: Platform.isWindows ? () => openOutputPath(path) : null,
        ),
      );
    } else if (isVideoFile(path) && Platform.isWindows) {
      unawaited(
        openVideo(
          context,
          path,
          onExternal: () => openFileDirect(path),
          onReveal: () => openOutputPath(path),
        ),
      );
    } else {
      openFileDirect(path);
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
        const MethodChannel('studio.creator/files')
            .invokeMethod('open', {'path': rawPath}),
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
    final ri = parts.length == 1
        ? 0
        : parts.length == 2
        ? int.tryParse(parts[1])
        : null;
    if (ri == null || ri < 0 || ri >= roles.length) {
      tell('This saved thread could not be identified.');
      return;
    }
    if (isHistoricalSpecialistThread(ws, threadKey)) {
      unawaited(showHistoricalThread(p, threadKey));
      return;
    }
    enter(p, role: ri);
  }

  Future<void> _previewProjectFile(String filePath) async {
    final lower = filePath.toLowerCase();
    final isText = RegExp(r'\.(md|txt|json|csv|srt|html|svg|log)$')
        .hasMatch(lower);
    if (!isText) {
      openMedia(filePath);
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
            style: TextStyle(
              fontFamily: 'Consolas',
              fontSize: 12.2,
              color: ink,
            ),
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
    final outDir =
        ctrl.bridge?.toolkit.outputDirFor(pid) ??
        Directory(
          '${ctrl.dataDir}${Platform.pathSeparator}Outputs${Platform.pathSeparator}${pid.replaceAll(RegExp(r"[^a-zA-Z0-9_-]"), "_")}',
        );
    if (_projectFilesDir != outDir.path || _projectFiles == null) {
      _projectFilesDir = outDir.path;
      _projectFiles = widget.fileReader(outDir);
    }
    return FutureBuilder<List<ProjectOutputFile>>(
      key: ValueKey(outDir.path),
      future: _projectFiles,
      builder: (context, snapshot) => _projectFilesView(
        pid,
        outDir,
        snapshot.data ?? const [],
        waiting: snapshot.connectionState == ConnectionState.waiting,
        failed: snapshot.hasError,
      ),
    );
  }

  Widget _sharedFolderCard(String pid) {
    final project = ws.find(pid);
    if (project == null) return const SizedBox.shrink();
    final shared = SharedFolder(ws, dataDir: ctrl.dataDir);
    final path = shared.of(project);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: pane(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              path == null ? 'Share a folder' : 'Shared folder',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              path ?? 'Agents in this project can then read that folder and copy files from it. Your originals are never changed.',
              style: small,
            ),
            const SizedBox(height: 6),
            path == null
                ? TextButton(
                    onPressed: () async {
                      final picked = await AttachmentService(
                        dataDir: ctrl.dataDir,
                      ).pickFolder();
                      if (picked == null || !mounted) return;
                      final problem = shared.share(project, picked);
                      setState(() {});
                      if (problem != null) tell(problem);
                    },
                    child: const Text('Choose folder'),
                  )
                : TextButton(
                    onPressed: () {
                      setState(() => shared.stop(project));
                      tell(
                        'Agents can no longer read this folder. Copies already in the project stay.',
                      );
                    },
                    child: const Text('Stop sharing'),
                  ),
          ],
        ),
        color: studioRaised,
        borderColor: studioLine,
        radius: 16,
        padding: const EdgeInsets.all(14),
      ),
    );
  }

  Widget _projectFilesView(
    String pid,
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
        if (Platform.isWindows || ws.find(pid)?['sharedFolder'] != null)
          _sharedFolderCard(pid),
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
          Builder(
            builder: (_) {
              final full = f.path;
              final rel = full
                  .replaceAll('\\', '/')
                  .replaceFirst('$rootNorm/', '');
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
            },
          ),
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
          if (entries.isNotEmpty) Divider(color: studioLine),
          for (final e in entries.take(20)) _compactTraceTile(e),
        ],
      );
    }
    if (entries.isEmpty) {
      return pane(
        Text(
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
                    style: small.copyWith(
                      color: ink,
                      fontWeight: FontWeight.w600,
                    ),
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

  /// Shows an agent's browser inside the reply that is using it.
  void _watchBrowser(BrowserActivity event) {
    final client = ctrl.bridge?.browser;
    final role = roleAgentIds.indexOf(event.role);
    final key = event.role == 'creator-manager'
        ? 'home'
        : '${event.project}/$role';
    final id = ctrl.activeRunFor(key)?.assistantMessageId;
    if (client == null || id == null) return;
    final known = _liveBrowsers[id];
    if (known != null && known.project == event.project) return;
    known?.dispose();
    _liveBrowsers[id] = BrowserLive(
      client: client,
      project: event.project,
      role: event.role,
      anonymous: event.anonymous,
      running: () => ctrl.activeRunFor(key)?.assistantMessageId == id,
    )..paused = _browserOpen;
    if (_liveBrowsers.length > 10) {
      _liveBrowsers.remove(_liveBrowsers.keys.first)?.dispose();
    }
    if (key == thread) setState(() {});
  }

  /// Shared sign-ins are one store for every agent; otherwise each agent has its own.
  String _signInKey(BrowserServiceClient client, Map ask) =>
      '${client.shared ? 'shared' : '${ask['projectId']}/${ask['role']}'}/${ask['site']}';

  bool _signInSaved(BrowserServiceClient client, Map ask) =>
      (ws.data['signIns'] as Map?)?[_signInKey(client, ask)] == true;

  void _pauseLive(bool paused) {
    for (final live in _liveBrowsers.values) {
      live.paused = paused;
    }
  }

  void _showBrowser({String? url, String? projectId}) {
    if (defaultTargetPlatform != TargetPlatform.windows) {
      tell('The interactive browser runs on Windows desktop.');
      return;
    }
    focus.unfocus();
    _pauseLive(true);
    setState(() {
      if (isHome && (!_browserOpen || projectId != null))
        _homeBrowserProject = projectId;
      _browserOpen = true;
      _browserLink = url == null ? null : BrowserLink(url);
    });
  }

  void _hideBrowser() {
    _pauseLive(false);
    setState(() {
      _browserOpen = _browserExpanded = false;
      _browserLink = null;
    });
  }

  void openUrl(String url) {
    final parsed = Uri.tryParse(url.trim());
    if (parsed == null ||
        !parsed.hasAuthority ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty ||
        !['http', 'https'].contains(parsed.scheme)) {
      tell('Only public web links can open here.');
      return;
    }
    _showBrowser(url: parsed.toString());
  }

  Widget _browserSide() {
    final display = isHome && _browserProject != 'home'
        ? '${ws.find(_browserProject)?["name"] ?? "Project"} · $recipient'
        : recipient;
    return Material(
      color: studioRail,
      child: SafeArea(
        child: Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: studioLine)),
          ),
          child: AgentBrowserPanel(
            key: ValueKey('browser/$_browserProject/$_browserRole'),
            browser: ctrl.bridge?.browser,
            projectId: _browserProject,
            roleAgentId: _browserRole,
            roleName: display,
            accentColor: isHome
                ? mint
                : Color(accents[agent.clamp(0, accents.length - 1)]),
            isAgentBusy: ctrl.isBusy(thread),
            link: _browserLink,
            expanded: _browserExpanded,
            onExpand: compact
                ? null
                : () => setState(() => _browserExpanded = !_browserExpanded),
            onClose: _hideBrowser,
            onDetails: isHome
                ? null
                : () {
                    _hideBrowser();
                    setState(() => details = true);
                  },
          ),
        ),
      ),
    );
  }

  Widget _deskBody() {
    final width = MediaQuery.sizeOf(context).width;
    final full = _browserOpen && (_browserExpanded || width < 900);
    return Row(
      children: [
        if (!full)
          Expanded(child: scene == Scene.project ? workspace() : global()),
        if (_browserOpen)
          SizedBox(
            key: const ValueKey('browser-side'),
            width: full ? width : (width * 0.45).clamp(388.0, 760.0),
            child: _browserSide(),
          ),
      ],
    );
  }

  Future<void> _openTappedLink() async {
    final link = await DeviceBridge.consumeLaunchLink();
    if (link != null && link.isNotEmpty && mounted) await openDeepLink(link);
  }

  Future<void> _afterLaunch() async {
    await _openTappedLink();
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
        Text(
          'Save a private note from Windows or Android. Dictation fills this box. Nothing is published.',
          style: small,
        ),
        gap,
        TextField(
          controller: story,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(
            hintText: 'What happened, or what should we remember?',
          ),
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
                story.text = story.text.trim().isEmpty
                    ? heard
                    : '${story.text.trim()} $heard';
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

  Future<void> startCall() async {
    if (_listening) await toggleMic();
    if (!mounted) return;
    // A call has no review step, so the creator agrees to that once per call.
    if (ws.chatMode == chatModeReview &&
        !await confirm(
          'Start a call without review?',
          'In a call, what you say goes to $recipient as soon as you stop speaking. '
              'You will not see each message first. Private words are still blocked.',
          'Start call',
        )) {
      return;
    }
    if (!mounted) return;
    final eleven = ElevenLabs(ctrl.vault, workspaceData: ws.data);
    final CallSession call = eleven.configured
        ? ElevenCall(
            ctrl: ctrl,
            thread: thread,
            project: project,
            role: project == null ? 0 : agent,
            api: eleven,
            audio: CallAudio.device(),
          )
        : VoiceCall(
            ctrl: ctrl,
            thread: thread,
            io: VoiceIO.device(),
            project: project,
            role: project == null ? 0 : agent,
          );
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CallScreen(call: call, onApprovals: approvalsDialog),
    );
    refresh();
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

  Future<void> startGoalPrompt([Data? targetProject, String? requested]) async {
    var chosen = targetProject ?? project;
    if (chosen == null && ws.active.length > 1) {
      chosen = await panel<Data>(
        'Choose the project',
        (c, u) => [
          for (final x in ws.active)
            ListTile(
              title: Text(x['name']),
              subtitle: Text(kinds[x['kind']]),
              onTap: () => Navigator.pop(c, x),
            ),
        ],
      );
      if (!mounted || chosen == null) return;
    }
    final p = chosen ?? ws.active.firstOrNull;
    if (p == null) {
      tell('Create a project first to run an autonomous Goal.');
      newProject();
      return;
    }
    String objective = (requested ?? p['goal'] ?? '').toString().trim();
    final videoGoal = const [0, 4, 5].contains(p['kind']);
    final items = ws
        .itemsForWorkspace(p['id'] as String)
        .where((item) => item.id != p['legacyGoalItemId'])
        .toList();
    String? goalItemId = items
        .where((item) => item.id == _activeWorkspaceItem(p)?.id)
        .firstOrNull
        ?.id;
    var compareSources = false;
    var researchJustification = '';
    final policy = WorkspacePolicy.fromLegacyProject(p);
    List<Uri> approvedResearchSources() => {
      for (final source
          in ws.contentItem(goalItemId ?? '')?.sourceRefs ?? const <Data>[])
        if (Uri.tryParse('${source['url'] ?? ''}') case final url?)
          if (url.scheme == 'https' &&
              url.host.isNotEmpty &&
              url.userInfo.isEmpty &&
              !url.hasQuery &&
              !url.hasFragment)
            url,
    }.take(8).toList();
    if (objective.isEmpty) objective = p['name'].toString();
    final ok = await panel<bool>(
      'Run autonomous Goal',
      (c, u) => [
        Text(
          videoGoal
              ? 'Prepare a private vertical cut for “${p["name"]}”. If sources are missing, the topic goes to YouTube search. Existing scenes will be used as written. Online speech synthesis may receive the narration. Nothing is published.'
              : 'Send this goal to the project manager for “${p["name"]}” using your current chat preferences.',
          style: small,
        ),
        if (videoGoal && items.isNotEmpty)
          DropdownButton<String>(
            isExpanded: true,
            value: goalItemId ?? '',
            items: [
              const DropdownMenuItem(
                value: '',
                child: Text('Workspace scenes (legacy)'),
              ),
              for (final item in items)
                DropdownMenuItem(
                  value: item.id,
                  child: Text(item.title, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) => u(() {
              goalItemId = value == '' ? null : value;
              compareSources = false;
            }),
          ),
        if (videoGoal &&
            policy.optionalResearchEnabled &&
            approvedResearchSources().length >= 2)
          CheckboxListTile(
            title: const Text(
              'Independently compare this item’s public sources',
            ),
            subtitle: const Text(
              'Fetches only the listed public source links. Does not send chat history.',
            ),
            value: compareSources,
            onChanged: (value) => u(() => compareSources = value == true),
          ),
        if (compareSources)
          field(
            'Why is an independent comparison needed?',
            (value) => researchJustification = value,
            initial: researchJustification,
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
        if (videoGoal) ...[
          for (final shot
              in goalItemId == null
                  ? ws.projectShots(p)
                  : ws.contentItem(goalItemId!)?.shots ?? const <Data>[])
            Text(
              '${shot["order"] ?? ""} ${shot["narration"] ?? ""}',
              style: small,
            ),
        ],
      ],
    );
    if (ok == true && mounted) {
      enter(p, role: 0);
      final obj = objective.trim().isEmpty
          ? p['name'].toString()
          : objective.trim();
      if (!videoGoal) {
        await send(obj, true);
        return;
      }
      tell('Checking sources and scenes for your cut…');
      final selected = ws.contentItem(goalItemId ?? '');
      final sources = approvedResearchSources();
      final research = compareSources && selected != null && sources.length >= 2
          ? ResearchAssignment(
              assignmentId: id(),
              workspaceId: selected.workspaceId,
              itemId: selected.id,
              baseVersion: selected.currentRevisionId,
              question: obj,
              allowedSources: sources,
              deadline: ctrl.clock().add(const Duration(minutes: 2)),
              maxToolCalls: sources.length,
              requiredEvidence: 2,
              revocationGeneration: policy.policyVersion,
            )
          : null;
      final job = await ctrl.runProjectGoal(
        project: p,
        objective: obj,
        itemId: goalItemId,
        independentResearch: research,
        researchJustification: researchJustification,
      );
      if (mounted && job['id'] == null && job['reason'] is String) {
        tell(job['reason'] as String);
      }
    }
  }

  /// Unified conversation pipeline used by Enter, Send, Ask AI, /commands, and @mentions.
  Future<void> send([
    String? given,
    bool forceAi = false,
    String? retryId,
    String? model,
  ]) async {
    final s = (given ?? input.text).trim();
    if (s.isEmpty) return;
    final k = thread;
    final currentProject = project;
    final currentRole = agent;

    if (isHistoricalSpecialistThread(ws, k) &&
        (ws.data['migrationState'] as Map?)?['status'] == 'completed') {
      tell('This thread is read-only. Continue with manager to work here.');
      return;
    }
    final legacySkill = resolveLegacyCommandOrMention(s);
    if (legacySkill != null && retryId == null) {
      if (legacySkill.clarification case final String clarification) {
        tell(clarification);
        return;
      }
      if (currentProject == null) {
        tell('Open the workspace whose item you want the manager to work on.');
        return;
      }
      if (currentRole != 0) {
        enter(currentProject, role: 0);
        await send(s, forceAi, null, model);
        if (given == null) input.clear();
        return;
      }
    }

    if (!forceAi &&
        s.toLowerCase().startsWith('/remember ') &&
        ctrl.isBlockedContent(s)) {
      tell('Use /note for private details.');
      return;
    }
    if (!forceAi && handleManagerCommand(s)) {
      if (given == null) input.clear();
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
        await startGoalPrompt(
          currentProject,
          goalText.isEmpty ? null : goalText,
        );
        return;
      }
    }

    // Hermes-style @Role mentions: summon one or multiple specialists in parallel!
    if (!forceAi && legacySkill == null && s.startsWith('@')) {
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
        final rx = RegExp(
          '(?:^|\\s)${RegExp.escape(entry.key)}(?=\\s|\$)',
          caseSensitive: false,
        );
        if (rx.hasMatch(rest)) {
          mentioned.add(entry.value);
          rest = rest.replaceAll(rx, ' ').trim();
        }
      }
      final target = currentProject ?? ws.active.firstOrNull;
      if (mentioned.isNotEmpty && target != null && rest.isNotEmpty) {
        final pid = target['id'].toString();
        if (mentioned.any(
          (role) =>
              !(target['team'] as List).contains(role) ||
              ((ws.data['migrationState'] as Map?)?['status'] == 'completed' &&
                  isHistoricalSpecialistThread(ws, '$pid/$role')),
        )) {
          tell(
            'That role is not assigned to this workspace. Ask the workspace manager instead.',
          );
          return;
        }
        if (!ctrl.isConnected) {
          tell('No AI is connected. Open Models (Ctrl+M) to connect one.');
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
            projectId: pid,
            tasks: [
              for (final ri in mentioned) (roleIndex: ri, instruction: rest),
            ],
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

    // Offline-only requests and a "which one?" question never reach an AI.
    final goesToAi =
        (forceAi ||
            intent.kind == MessageKind.chat ||
            intent.kind == MessageKind.greetingOnly) &&
        ctrl.localRoute(s, k, currentProject) == null;

    if (goesToAi) {
      // Check secrets/private terms before showing review or sending.
      if (ctrl.isBlockedContent(s)) {
        tell(
          'A private word or possible secret blocked this message. Nothing was sent.',
        );
        return;
      }
      if (!ctrl.canConverse) {
        tell(
          'No AI is connected. Your draft is saved. Open Models (Ctrl+M) to connect one.',
        );
        return;
      }
      if (ctrl.isBusy(k)) {
        tell('Finish or stop the current reply in this thread first.');
        return;
      }
      // Honor owner's review requirement until they opt into direct Enter sending.
      if (ws.chatMode == chatModeReview) {
        final preview = ctrl.buildScopedPrompt(s, currentProject, currentRole);
        if (ctrl.isBlockedContent(preview)) {
          tell('A privacy rule blocked the current context.');
          return;
        }
        final approved = await _confirmSend(preview, model);
        if (!approved || !mounted) return;
      }
    }

    if (given == null) {
      input.clear();
      final homeScroll = _scrolls['home'];
      if (k == 'home' &&
          isHome &&
          homeScroll != null &&
          homeScroll.hasClients) {
        final position = homeScroll.position;
        if (position.pixels > position.minScrollExtent + 1) {
          if (MediaQuery.disableAnimationsOf(context)) {
            position.jumpTo(position.minScrollExtent);
          } else {
            unawaited(
              position.animateTo(
                position.minScrollExtent,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
              ),
            );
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
      retryUserMessageId: retryId,
      model: model,
    );

    if (!mounted) return;
    final matches = forceAi ? const <Data>[] : ws.openProjectMatches(s);
    final opened = matches.length > 1
        ? await showDialog<Data>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: const Text('Which project?'),
              children: [
                for (final p in matches)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, p),
                    child: Text('${p["name"]}'),
                  ),
              ],
            ),
          )
        : matches.firstOrNull;
    if (!mounted) return;
    if (opened != null) enter(opened);
    if (res.outcome == SendOutcome.blockedSecret ||
        res.outcome == SendOutcome.engineUnavailable ||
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
    if (k != 'home' ||
        (given == null && ws.messages(k).isNotEmpty && focus.hasFocus)) {
      focus.requestFocus();
    }
  }

  Future<bool> _confirmSend(String text, [String? model]) async {
    var switchToDirect = false;
    final routeLabel =
        model ??
        (ctrl.activeModel.isEmpty
            ? 'the ChatGPT default model'
            : ctrl.activeModel);
    final yes = await panel<bool>(
      'Send to your AI?',
      (c, u) => [
        Text(
          'Send the following context and message to $recipient via $routeLabel. The selected provider processes this request.',
          style: small,
        ),
        gap,
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: night,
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
          subtitle: Text(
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

  String _engineLabel() => switch (ctrl.phase) {
    EnginePhase.ready =>
      ctrl.activeModel.isEmpty
          ? 'ChatGPT'
          : clip(ctrl.activeModel.split('/').last, 16),
    EnginePhase.starting => 'Starting…',
    EnginePhase.missing => 'Setup needed',
    _ => 'Offline',
  };

  Color _engineColor() => switch (ctrl.phase) {
    EnginePhase.ready => mint,
    EnginePhase.starting || EnginePhase.missing => amber,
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
            if (Platform.isWindows && (isHome || scene == Scene.project))
              const SingleActivator(
                LogicalKeyboardKey.keyB,
                control: true,
                shift: true,
              ): () =>
                  _browserOpen ? _hideBrowser() : _showBrowser(),
            const SingleActivator(LogicalKeyboardKey.comma, control: true):
                settings,
            const SingleActivator(LogicalKeyboardKey.keyN, control: true):
                newProject,
            const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                search,
          },
          child: Focus(autofocus: true, child: _deskBody()),
        ),
      ),
    );
  }

  double get _headerSpace => compact ? 118 : 78;

  Widget _switcher() => Frosted(
    radius: 32,
    color: glassStrong,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final s in [Scene.chat, Scene.list, Scene.activity])
          TextButton(
            onPressed: () => go(s),
            style: TextButton.styleFrom(
              minimumSize: Size(compact ? 62 : 86, compact ? 42 : 46),
              padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 22),
              foregroundColor: scene == s
                  ? tone(0xFFFFFFFF, 0xFF1A1A1C)
                  : muted,
              backgroundColor: scene == s
                  ? tone(0xFF1A1A1C, 0xFFF6F6F8)
                  : Colors.transparent,
              shape: const StadiumBorder(),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
                    fontWeight: FontWeight.w500,
                    fontSize: 15.5,
                    letterSpacing: -.3,
                  ),
                ),
                if (s == Scene.activity && ctrl.activeRunCount > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0A7F5A),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      '${ctrl.activeRunCount}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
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
  );

  Widget _avatar() => IconButton(
    onPressed: settings,
    tooltip: 'Settings (Ctrl+,)',
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 44, height: 44),
    icon: CircleAvatar(
      radius: 21,
      backgroundColor: const Color(0xFFE9690B),
      child: Text(
        (ws.profile['name'] as String? ?? '').trim().isEmpty
            ? 'U'
            : ws.profile['name'].toString().characters.first.toUpperCase(),
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w500,
          fontSize: 18,
        ),
      ),
    ),
  );

  Widget _header() {
    if (compact) {
      final open = ws.tasks.where((t) => t['done'] != true).length;
      final waiting = ws.pendingApprovals.length;
      return Column(
        children: [
          Row(
            children: [
              roundButton(Icons.search_rounded, 'Search', search, size: 42),
              const SizedBox(width: 6),
              Expanded(
                child: Center(
                  child: FittedBox(fit: BoxFit.scaleDown, child: _switcher()),
                ),
              ),
              const SizedBox(width: 6),
              if (isHome && Platform.isWindows)
                roundButton(
                  Icons.language_rounded,
                  'Open browser',
                  () => _showBrowser(),
                  size: 38,
                ),
              _avatar(),
            ],
          ),
          if (isHome) ...[
            const SizedBox(height: 8),
            Frosted(
              radius: 18,
              color: glassStrong,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: todayDialog,
                  borderRadius: BorderRadius.circular(18),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Today · ${waiting > 0 ? "$waiting ${waiting == 1 ? 'approval' : 'approvals'} · " : ""}$open ${open == 1 ? "task" : "tasks"} · ${ws.active.length} ${ws.active.length == 1 ? "project" : "projects"}',
                            style: small.copyWith(color: ink),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Icon(Icons.expand_more_rounded, size: 20, color: ink),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    }
    final w = _browserOpen ? 820.0 : MediaQuery.sizeOf(context).width;
    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (w >= 1090 && w < 1280 && isHome && !ctrl.isConnected) ...[
          roundButton(
            Icons.sync_problem_rounded,
            _engineLabel(),
            modelSettings,
          ),
          const SizedBox(width: 8),
        ] else if (w >= 1090 && !ctrl.isConnected) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 168),
            child: InkWell(
              onTap: modelSettings,
              borderRadius: BorderRadius.circular(99),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: glassStrong,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: statusBadge(_engineLabel(), color: _engineColor()),
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        if (isHome && Platform.isWindows && !_browserOpen) ...[
          roundButton(
            Icons.language_rounded,
            'Open browser',
            () => _showBrowser(),
          ),
          const SizedBox(width: 8),
        ],
        roundButton(
          switch (_lastSkyPhase) {
            'dawn' || 'dusk' => Icons.wb_twilight_rounded,
            'night' => Icons.dark_mode_outlined,
            _ => Icons.light_mode_outlined,
          },
          'Sky: ${ws.skyMode == "auto" ? "Auto ($_lastSkyPhase)" : _lastSkyPhase} — click to change',
          cycleSky,
        ),
        const SizedBox(width: 8),
        roundButton(Icons.search_rounded, 'Search (Ctrl+K)', search),
        const SizedBox(width: 8),
        _avatar(),
      ],
    );
    if (w < 1090) {
      return Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(fit: BoxFit.scaleDown, child: _switcher()),
            ),
          ),
          const SizedBox(width: 8),
          controls,
        ],
      );
    }
    return Row(
      children: [
        const Expanded(child: SizedBox.shrink()),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: FittedBox(fit: BoxFit.scaleDown, child: _switcher()),
        ),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: controls,
            ),
          ),
        ),
      ],
    );
  }

  Widget global() {
    final listedProjects = scene == Scene.list ? matches : const <Data>[];
    final railWidth = (MediaQuery.sizeOf(context).width * 0.27).clamp(
      300.0,
      420.0,
    );
    final page = isHome
        ? conversation()
        : Padding(
            padding: EdgeInsets.only(top: compact ? 58 : 66),
            child: scene == Scene.activity
                ? EdgeFade(
                    top: 16,
                    child: ActivityPanel(
                      workspace: ws,
                      controller: ctrl,
                      onOpenThread: _openThreadKey,
                      onOpenItem: _openWorkspaceItem,
                      onOpenLink: openDeepLink,
                      onOpenTools: tools,
                      onOpenModels: modelSettings,
                      onOpenApprovals: approvalsDialog,
                      onChanged: refresh,
                    ),
                  )
                : compact
                ? projectList(listedProjects)
                : overview(listedProjects),
          );
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(painter: LiveSkyPainter(), isComplex: true),
            ),
          ),
          SafeArea(
            child: Row(
              children: [
                if (!compact && !_browserOpen)
                  Container(
                    width: railWidth,
                    color: tone(0x14304050, 0x2E05080E),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: isHome || scene == Scene.activity
                              ? EdgeFade(
                                  top: 58,
                                  topInset: 18,
                                  bottom: 26,
                                  child: today(),
                                )
                              : Padding(
                                  padding: const EdgeInsets.only(
                                    top: 78,
                                    bottom: 16,
                                  ),
                                  child: pane(
                                    projectList(listedProjects),
                                    radius: 28,
                                    padding: const EdgeInsets.fromLTRB(
                                      14,
                                      6,
                                      14,
                                      14,
                                    ),
                                  ),
                                ),
                        ),
                        Positioned(
                          left: 16,
                          top: 16,
                          child: roundButton(
                            Icons.home_outlined,
                            'Today summary',
                            todayDialog,
                            solid: true,
                            size: 46,
                          ),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 10 : 20,
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        page,
                        Positioned(
                          top: compact ? 8 : 16,
                          left: 0,
                          right: 0,
                          child: _header(),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String get _routineSummary {
    final saved = ws.memoryItems.where((m) => m['status'] == 'active').length;
    final on =
        ws.routines.where((r) => r['enabled'] == true).length +
        ctrl.schedules.where((r) => r['enabled'] == true).length +
        (ws.dailyEnabled ? 1 : 0);
    return '$saved saved · $on ${on == 1 ? "routine" : "routines"}';
  }

  Widget today() {
    final open = ws.tasks.where((t) => t['done'] != true).toList()
      ..sort(
        (a, b) => (a['due'] ?? '9999').toString().compareTo(b['due'] ?? '9999'),
      );
    final waiting = ws.pendingApprovals;
    final reviews = ws.dueChecks(DateTime.now()).length;
    final posts = ws.releases.length;
    final entries = ws.rows('metrics').length;
    final stories = ws.rows('posts').length;
    return SmoothScroll(
      builder: (scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.only(top: 78, bottom: 22),
        children: [
          if (waiting.isNotEmpty) ...[
            railCard([
              cardTitle(
                Icons.shield_outlined,
                '${waiting.length} decision${waiting.length == 1 ? "" : "s"} waiting',
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Text(
                  '${waiting.first["action"]} · ${waiting.first["destination"]}',
                  style: small,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              _wideButton('Review approvals', approvalsDialog),
            ]),
            gap,
          ],
          weatherCard(),
          gap,
          railCard([
            cardTitle(
              Icons.wb_twilight_rounded,
              dateLabel(DateTime.now()),
              trailing: action(
                Icons.add_rounded,
                'New task',
                () => addTask(),
                size: 32,
              ),
            ),
            if (open.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                child: Text(
                  'No tasks due. Add a recording deadline or reminder.',
                  style: small,
                ),
              ),
            for (final t in open.take(3))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: innerTile(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: checkTask(t),
                ),
              ),
            managerCard(),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _wideButton('Tasks (${open.length})', tasksDialog),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _wideButton('My brief', () {
                    go(Scene.chat);
                    unawaited(send('/brief'));
                  }),
                ),
              ],
            ),
          ]),
          gap,
          railCard([
            cardTitle(
              Icons.folder_outlined,
              'Projects',
              trailing: action(
                Icons.add_rounded,
                'New project',
                newProject,
                size: 32,
              ),
            ),
            if (ws.active.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text(
                  'No active projects yet. Create one in Chat or here.',
                  style: small,
                ),
              ),
            for (final p in ws.active.take(4))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: innerTile(
                  onTap: () => enter(p),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              p['name'],
                              style: label.copyWith(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (Workspace.progress(p) != null) ...[
                            const SizedBox(width: 8),
                            Text('${Workspace.progress(p)}%', style: caption),
                          ],
                        ],
                      ),
                      bar(p),
                    ],
                  ),
                ),
              ),
            _wideButton('View projects', () => go(Scene.list)),
          ]),
          gap,
          railCard([
            cardTitle(Icons.auto_awesome_outlined, 'Your work'),
            linkTile(
              'Channel review',
              reviews > 0
                  ? '$reviews post ${reviews == 1 ? "review" : "reviews"} due'
                  : '$posts ${posts == 1 ? "post" : "posts"} · $entries daily ${entries == 1 ? "entry" : "entries"}',
              Icons.insights_rounded,
              metrics,
            ),
            linkTile(
              'Private drafts',
              '$stories ${stories == 1 ? "story" : "stories"}',
              Icons.edit_note_rounded,
              draftLibrary,
            ),
            linkTile(
              'Memory & routines',
              _routineSummary,
              Icons.auto_awesome_motion_outlined,
              memoryAndRoutines,
            ),
            if (Platform.isWindows)
              linkTile(
                'Local video',
                cut == null ? 'Assemble a Short' : 'Rendering…',
                Icons.movie_creation_outlined,
                cuts,
              ),
            if (ctrl.activeRunCount > 0)
              linkTile(
                '${ctrl.activeRunCount} active ${ctrl.activeRunCount == 1 ? "reply" : "replies"}',
                'Working now',
                Icons.hourglass_top_rounded,
                null,
              ),
          ]),
        ],
      ),
    );
  }

  Widget checkTask(Data t, {VoidCallback? update}) {
    void toggle(bool? v) {
      t['done'] = v == true;
      refresh();
      update?.call();
    }

    return InkWell(
      onTap: () => toggle(t['done'] != true),
      borderRadius: BorderRadius.circular(12),
      child: Row(
        children: [
          Checkbox(
            value: t['done'] == true,
            onChanged: toggle,
            shape: const CircleBorder(),
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t['text'],
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      letterSpacing: -.2,
                      color: ink,
                    ),
                  ),
                  if (t['due'] != null) Text(t['due'], style: caption),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Data> get matches {
    final query = filter.toLowerCase();
    return ws.projects
        .where(
          (p) =>
              (p['closed'] == true) == archive &&
              p['name'].toString().toLowerCase().contains(query),
        )
        .toList(growable: false);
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
                  backgroundColor: glassTile,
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
              style: compact
                  ? TextButton.styleFrom(backgroundColor: glassStrong)
                  : null,
              child: Text(archive ? 'Active' : 'Archive'),
            ),
          ],
        ),
        gap,
      ],
    );
    return Material(
      color: Colors.transparent,
      child: SmoothScroll(
        builder: (scroll) => ListView.builder(
          controller: scroll,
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
                  style: small.copyWith(color: compact ? ink : muted),
                ),
              );
            }
            final p = projects[index - 1];
            return MouseRegion(
              onEnter: (_) {
                _projectHover?.cancel();
                if (peek != p['id']) {
                  _projectHover = Timer(const Duration(milliseconds: 33), () {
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
                tileColor: peek == p['id']
                    ? glassTile
                    : compact
                    ? glass
                    : null,
                title: Text(
                  p['name'],
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w600,
                  ),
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
        ),
      ),
    );
  }

  Widget overview(List<Data> projects) {
    final p =
        projects.where((x) => x['id'] == peek).firstOrNull ??
        projects.firstOrNull;
    return Center(
      child: SmoothScroll(
        builder: (scroll) => SingleChildScrollView(
          controller: scroll,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: pane(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p == null
                        ? 'PROJECTS'
                        : 'PROJECT OVERVIEW · ${kinds[p["kind"] as int].toUpperCase()}',
                    style: caption.copyWith(
                      letterSpacing: 0.7,
                      fontWeight: FontWeight.w600,
                    ),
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
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: iris,
                          ),
                        ),
                    ],
                  ),
                  gap,
                  if (p == null) ...[
                    Text(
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
                      Text(
                        p['goal'],
                        style: const TextStyle(fontSize: 15.5, height: 1.45),
                      ),
                      gap,
                    ],
                    bar(p),
                    gap,
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final int ri in p['team'])
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              symbol(ri, size: 19),
                              const SizedBox(width: 5),
                              Text(
                                roles[ri],
                                style: small.copyWith(color: ink),
                              ),
                              const SizedBox(width: 6),
                            ],
                          ),
                      ],
                    ),
                    gapLg,
                    FilledButton.icon(
                      onPressed: () => archive ? reopen(p) : enter(p),
                      icon: Icon(
                        archive
                            ? Icons.unarchive_outlined
                            : Icons.arrow_forward_rounded,
                        size: 18,
                      ),
                      label: Text(archive ? 'Reopen project' : 'Open project'),
                    ),
                  ],
                ],
              ),
              padding: const EdgeInsets.all(28),
            ),
          ),
        ),
      ),
    );
  }

  Widget workspace() {
    final p = project!;
    final talk = ColoredBox(
      color: studioBg,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
            decoration: BoxDecoration(
              color: studioRaised,
              border: Border(bottom: BorderSide(color: studioLine)),
            ),
            child: Row(
              children: [
                action(Icons.chevron_left, 'Back to projects', back),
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
                          Tooltip(
                            message: ctrl.isBusy(thread)
                                ? 'Working'
                                : _engineLabel(),
                            child: Text(
                              p['name'] as String,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: caption,
                            ),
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
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: studioCard,
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: studioLine),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.bolt_rounded,
                              size: 14,
                              color: _engineColor(),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                _engineLabel(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: caption.copyWith(
                                  color: ink,
                                  fontWeight: FontWeight.w500,
                                ),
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
                action(Icons.desktop_windows_outlined, 'Work details', () {
                  if (_browserOpen) {
                    _hideBrowser();
                    setState(() => details = true);
                  } else {
                    setState(() => details = !details);
                  }
                }, color: details ? ink : dim),
              ],
            ),
          ),
          _workspaceNavigation(p),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    painter: LiveSkyPainter(),
                    isComplex: true,
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 20),
                  child: conversation(),
                ),
              ],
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
            Expanded(
              child: !_browserOpen && !wide && details ? inspection() : talk,
            ),
            if (!_browserOpen && wide && details)
              SizedBox(width: 316, child: inspection()),
          ],
        ),
      ),
    );
  }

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
    if ((ws.data['migrationState'] as Map?)?['status'] == 'completed' &&
        isHistoricalSpecialistThread(ws, tk)) {
      await showHistoricalThread(p, tk);
      return;
    }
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
      if (ctrl.isBlockedContent(narration)) {
        tell('Remove protected details before generating speech.');
        return;
      }
      final allowed = await panel<bool>(
        'Generate voiceover?',
        (c, u) => [
          Text(
            'The speech service may receive this narration. Review the text first.',
            style: small,
          ),
          gap,
          Text(narration, style: small),
          gap,
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Generate voiceover'),
          ),
        ],
      );
      if (!mounted || allowed != true) return;
      tell('Generating voiceover…');
      final res = await ctrl.runDirectTool(
        threadKey: tk,
        tool: 'ca_tts_generate',
        args: {'projectId': pid, 'text': narration},
      );
      tell(
        res['ok'] == true
            ? 'Voiceover saved (${res["durationSec"]}s).'
            : 'Voiceover failed: ${res["error"]}',
      );
      refresh();
    } else if (roleIdx == 5) {
      if (ws.projectShots(p).isEmpty) {
        tell('Add scenes first or ask Producer for a shot plan.');
        return;
      }
      final latestAudio = ws.artifacts
          .where(
            (a) =>
                a['projectId'] == pid &&
                a['kind'] == 'audio' &&
                a['path'] != null,
          )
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
      tell(
        res['ok'] == true
            ? 'HyperFrames MP4 rendered (${res["durationSec"]}s).'
            : 'Render failed: ${res["error"]}',
      );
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
      tell(
        res['ok'] == true
            ? 'Cover PNG saved to Covers & Artifacts.'
            : 'Cover generation failed: ${res["error"]}',
      );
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
    final currentAgentId =
        roleAgentIds[agent.clamp(0, roleAgentIds.length - 1)];
    final roleTools = roleToolAllowlist[currentAgentId] ?? const <String>[];
    final roleRoutines = ws.routines
        .where((r) => r['projectId'] == pid)
        .toList();
    final projArtifacts = ws.artifacts
        .where((a) => a['projectId'] == pid)
        .toList();
    final projDelegations = ws.delegations
        .where((d) => d['projectId'] == pid)
        .toList();
    final hasProduction = const [0, 4, 5].contains(p['kind'] as int);

    return Material(
      color: studioRail,
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: studioLine)),
        ),
        child: SmoothScroll(
          builder: (scroll) => ListView(
            controller: scroll,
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
                          onTap: () => t.$1 == 4
                              ? _showBrowser()
                              : setState(() {
                                  if (t.$1 == 2 && _inspectorTab != 2)
                                    _projectFiles = null;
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
                                color: _inspectorTab == t.$1
                                    ? const Color(0x24191B1F)
                                    : Colors.transparent,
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
                Builder(
                  builder: (ctx) {
                    final key =
                        "$pid:${projArtifacts.length}:${projArtifacts.firstOrNull?['id']}";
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
                        final activeGoal = ws.goals
                            .where((g) => g['projectId'] == pid)
                            .firstOrNull;
                        final activeRun = ctrl.activeRunFor(thread);
                        final savedSources = ws.projectSources(p);
                        final savedShots = ws.projectShots(p);
                        final savedCovers = ws.projectCovers(p);
                        final hasSavedItems =
                            savedSources.isNotEmpty ||
                            savedShots.isNotEmpty ||
                            savedCovers.isNotEmpty;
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
                                        SizedBox(
                                          width: 13,
                                          height: 13,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: mint,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            activeRun.currentPhase,
                                            style: label.copyWith(fontSize: 13),
                                          ),
                                        ),
                                        TextButton(
                                          onPressed: () =>
                                              unawaited(ctrl.cancelRun(thread)),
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
                                  color: ctrl.isBusy(thread)
                                      ? mint.withValues(alpha: 0.45)
                                      : studioLine,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (latestImg != null)
                                    GestureDetector(
                                      onTap: () => openMedia(
                                        latestImg['path'].toString(),
                                      ),
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxHeight: 200,
                                        ),
                                        child: Image.file(
                                          File(latestImg['path'].toString()),
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                    )
                                  else if (!ctrl.isBusy(thread) &&
                                      latestVideo == null &&
                                      hasSavedItems)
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
                                        padding: const EdgeInsets.fromLTRB(
                                          14,
                                          16,
                                          14,
                                          10,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Icon(
                                                  Icons.layers_outlined,
                                                  size: 18,
                                                  color: iris,
                                                ),
                                                const SizedBox(width: 7),
                                                Expanded(
                                                  child: Text(
                                                    'Production library ready',
                                                    style: label.copyWith(
                                                      fontSize: 13.5,
                                                    ),
                                                  ),
                                                ),
                                                Icon(
                                                  Icons.chevron_right_rounded,
                                                  size: 18,
                                                  color: muted,
                                                ),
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
                                      padding: const EdgeInsets.fromLTRB(
                                        14,
                                        28,
                                        14,
                                        16,
                                      ),
                                      child: Column(
                                        children: [
                                          Icon(
                                            ctrl.isBusy(thread)
                                                ? Icons.sync_rounded
                                                : latestVideo != null
                                                ? Icons.play_circle_fill_rounded
                                                : Icons
                                                      .desktop_windows_outlined,
                                            size: 34,
                                            color: ctrl.isBusy(thread)
                                                ? mint
                                                : latestVideo != null
                                                ? iris
                                                : muted,
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            ctrl.isBusy(thread)
                                                ? 'Working in this chat'
                                                : latestVideo != null
                                                ? latestVideo['title']
                                                      .toString()
                                                : 'Local workspace active',
                                            style: label.copyWith(
                                              fontSize: 13.5,
                                            ),
                                            textAlign: TextAlign.center,
                                          ),
                                        ],
                                      ),
                                    ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      6,
                                      12,
                                      11,
                                    ),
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
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: () => openMedia(
                                              latestVideo['path'].toString(),
                                            ),
                                            icon: Icon(
                                              Icons.play_arrow_rounded,
                                              size: 18,
                                              color: mint,
                                            ),
                                          ),
                                        if (latestImg != null)
                                          IconButton(
                                            tooltip: 'Show in folder',
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: () => openOutputPath(
                                              latestImg['path'].toString(),
                                            ),
                                            icon: Icon(
                                              Icons.folder_open_rounded,
                                              size: 16,
                                              color: muted,
                                            ),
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
                                onPressed: () => unawaited(
                                  _triggerQuickRoleAction(p, agent),
                                ),
                                icon: const Icon(Icons.bolt_rounded, size: 16),
                                label: Text(switch (agent) {
                                  0 => 'Plan milestones & delegate',
                                  1 => 'Research live trends',
                                  2 => 'Open channel review',
                                  3 => 'Draft X & LinkedIn',
                                  4 =>
                                    ws.projectShots(p).isEmpty
                                        ? 'Plan 5-shot script'
                                        : 'Generate voiceover',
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
                                onOpen: hasProduction
                                    ? () => shortsPanel(p)
                                    : null,
                              ),
                            ] else if (hasProduction) ...[
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: () => unawaited(startGoalPrompt(p)),
                                icon: Icon(
                                  Icons.flag_outlined,
                                  size: 16,
                                  color: mint,
                                ),
                                label: const Text('Run full Goal pipeline'),
                              ),
                            ],
                          ],
                        );
                      },
                    );
                  },
                ),
              ] else ...[
                pane(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('Current work', style: label)),
                          if (Workspace.progress(p) != null)
                            Text(
                              '${Workspace.progress(p)}%',
                              style: small.copyWith(
                                color: iris,
                                fontWeight: FontWeight.w700,
                              ),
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
                          onPressed: () =>
                              unawaited(_triggerQuickRoleAction(p, agent)),
                          icon: const Icon(Icons.bolt_rounded, size: 16),
                          label: Text(switch (agent) {
                            0 => 'Plan milestones & delegate',
                            1 => 'Research live trends',
                            2 => 'Open channel review',
                            3 => 'Draft X & LinkedIn',
                            4 =>
                              ws.projectShots(p).isEmpty
                                  ? 'Plan 5-shot script'
                                  : 'Generate voiceover',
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
                            statusBadge(
                              '+${roleTools.length - 8} more',
                              color: muted,
                            ),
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
                    Expanded(child: Text('Milestones', style: label)),
                    action(Icons.add, 'Add milestone', addStep, size: 34),
                  ],
                ),
                for (final Data s in p['steps'])
                  CheckboxListTile(
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      s['text'],
                      style: const TextStyle(fontSize: 13.5),
                    ),
                    value: s['done'] == true,
                    onChanged: (_) {
                      ws.flip(p, s);
                      refresh();
                    },
                  ),
                Divider(color: studioLine),
                tile(
                  'Add a task',
                  'Linked to this project',
                  Icons.add_task,
                  () => addTask(p),
                ),
                for (final t in ws.tasks.where((t) => t['project'] == pid))
                  checkTask(t),
                if (projArtifacts.isNotEmpty) ...[
                  Divider(color: studioLine),
                  Text('Artifacts & cuts', style: label),
                  const SizedBox(height: 6),
                  for (final a in projArtifacts.take(8))
                    Builder(
                      builder: (_) {
                        final kind = a['kind']?.toString() ?? 'artifact';
                        final summaryText = (a['summary'] ?? '')
                            .toString()
                            .trim();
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
                            ? (RegExp(
                                    r'^https?://',
                                    caseSensitive: false,
                                  ).hasMatch(summaryText)
                                  ? summaryText
                                  : RegExp(
                                      r'^https?://',
                                      caseSensitive: false,
                                    ).hasMatch(matchedSourceUrl)
                                  ? matchedSourceUrl
                                  : '')
                            : '';
                        final subtitle = a['path'] != null
                            ? '$kind · Open file'
                            : isSource
                            ? (sourceUrl.isNotEmpty
                                  ? '${summaryText.isNotEmpty ? summaryText : "Saved source"} · Open link'
                                  : '${summaryText.isNotEmpty ? summaryText : "Saved source"} · View sources')
                            : (summaryText.isNotEmpty
                                  ? '$kind · $summaryText'
                                  : kind);
                        final icon = kind == 'video'
                            ? Icons.movie_outlined
                            : kind == 'audio'
                            ? Icons.graphic_eq_rounded
                            : kind == 'cover' ||
                                  kind == 'snapshot' ||
                                  kind == 'diagram'
                            ? Icons.image_outlined
                            : isSource
                            ? Icons.link_rounded
                            : Icons.inventory_2_outlined;
                        final onTap = a['path'] != null
                            ? () => unawaited(
                                _previewProjectFile(a['path'].toString()),
                              )
                            : a['postId'] != null
                            ? () {
                                final post = ws
                                    .rows('posts')
                                    .where((x) => x['id'] == a['postId'])
                                    .firstOrNull;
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
                      },
                    ),
                ],
                Divider(color: studioLine),
                Row(
                  children: [
                    Expanded(child: Text('Routines', style: label)),
                    action(
                      Icons.schedule,
                      'Manage routines',
                      memoryAndRoutines,
                      size: 34,
                    ),
                  ],
                ),
                if (roleRoutines.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      'No project routines scheduled.',
                      style: caption,
                    ),
                  )
                else
                  for (final r in roleRoutines)
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        r['name'],
                        style: const TextStyle(fontSize: 13.5),
                      ),
                      subtitle: Text(
                        '${r["schedule"]} · ${r["timeZone"]}',
                        style: caption,
                      ),
                      value: r['enabled'] == true,
                      onChanged: (v) => unawaited(ctrl.toggleRoutine(r, v)),
                    ),
                Divider(color: studioLine),
                tile(
                  'Built-in tools',
                  'Engines and roles',
                  Icons.extension_outlined,
                  tools,
                ),
              ],
            ],
          ),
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
        padding: EdgeInsets.only(top: isHome ? _headerSpace : 12, bottom: 14),
        reverse: true,
        itemCount: m.length,
        itemBuilder: (ctx, index) {
          final i = m.length - 1 - index;
          final before = i == 0 ? null : m[i - 1];
          final at = DateTime.tryParse(m[i]['at'].toString());
          final last = DateTime.tryParse(before?['at']?.toString() ?? '');
          final newDay = at != null && (last == null || day(at) != day(last));
          final row = bubble(m[i], before: newDay ? null : before);
          return ScrollConfiguration(
            key: ValueKey(m[i]['id'] ?? i),
            behavior: surroundingScroll,
            child: newDay
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DayLine(longDate(at), first: before == null),
                      row,
                    ],
                  )
                : row,
          );
        },
      ),
    );

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          children: [
            Expanded(
              child: m.isEmpty
                  ? Padding(
                      padding: EdgeInsets.only(top: isHome ? _headerSpace : 0),
                      child: welcome(),
                    )
                  : MainChatHistory(
                      key: ValueKey('history/$k'),
                      controller: sc,
                      topInset: isHome ? _headerSpace : 0,
                      child: history,
                    ),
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
            // Autocomplete strip for `/` commands & `@` specialist mentions.
            Builder(
              builder: (ctx) {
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
                  suggestions.addAll(
                    cmds.where((c) => c.$1.startsWith(cur.toLowerCase())),
                  );
                } else if (cur.startsWith('@') && !cur.contains(' ')) {
                  const mentions = [
                    ('@Researcher ', 'YouTube & web sources'),
                    ('@Producer ', 'Shots & voiceover'),
                    ('@Editor ', 'HyperFrames MP4 & frames'),
                    ('@Designer ', '1080×1920 cover PNG'),
                    ('@Social ', 'X & LinkedIn drafts'),
                    ('@Analyst ', 'Metrics & experiments'),
                  ];
                  suggestions.addAll(
                    mentions.where(
                      (m) => m.$1.toLowerCase().startsWith(cur.toLowerCase()),
                    ),
                  );
                }
                if (suggestions.isEmpty) return const SizedBox.shrink();
                return Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 5,
                  ),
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
                          label: Text(
                            '${sg.$1.trim()} · ${sg.$2}',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          onPressed: () {
                            input.text = sg.$1;
                            input.selection = TextSelection.collapsed(
                              offset: input.text.length,
                            );
                            focus.requestFocus();
                          },
                        ),
                    ],
                  ),
                );
              },
            ),
            _chatComposer(
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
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
                        cursorColor: ink,
                        style: TextStyle(
                          fontSize: 16,
                          letterSpacing: -.3,
                          color: ink,
                        ),
                        decoration: InputDecoration(
                          hintText: compact
                              ? 'Message…'
                              : isHome
                              ? 'Message Creator Agent'
                              : 'Message $recipient',
                          hintMaxLines: 1,
                          hintStyle: small.copyWith(color: muted, fontSize: 16),
                          filled: false,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 11,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (!Platform.isAndroid)
                    ModelChip(
                      ctrl: ctrl,
                      onManage: modelSettings,
                      compact: compact,
                    ),
                  action(
                    Icons.add_rounded,
                    'Create or quick actions',
                    quickMenu,
                    color: muted,
                  ),
                  if (Platform.isWindows || Platform.isAndroid)
                    action(
                      _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                      _listening ? 'Stop listening' : 'Dictate message',
                      () => unawaited(toggleMic()),
                      color: _listening ? coral : muted,
                    ),
                  if (Platform.isWindows || Platform.isAndroid)
                    action(
                      Icons.call_outlined,
                      'Start a voice call',
                      () => unawaited(startCall()),
                      color: muted,
                    ),
                  const SizedBox(width: 2),
                  busy
                      ? IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: coral,
                            foregroundColor: onInk,
                          ),
                          tooltip: 'Stop reply',
                          onPressed: () => unawaited(ctrl.cancelRun(k)),
                          icon: const Icon(Icons.stop_rounded),
                        )
                      : ValueListenableBuilder(
                          valueListenable: input,
                          builder: (context, value, _) {
                            final ready = value.text.trim().isNotEmpty;
                            return IconButton.filled(
                              style: IconButton.styleFrom(
                                backgroundColor: ready
                                    ? ink
                                    : ink.withValues(alpha: .12),
                                foregroundColor: ready ? onInk : muted,
                              ),
                              tooltip: 'Send message',
                              onPressed: () => unawaited(send()),
                              icon: const Icon(Icons.arrow_upward_rounded),
                            );
                          },
                        ),
                ],
              ),
            ),
            SizedBox(height: compact ? 10 : 18),
          ],
        ),
      ),
    );
  }

  Widget _chatComposer(Widget child) =>
      MainChatComposer(focus: focus, child: child);

  Widget welcome() {
    final name = (ws.profile['name'] as String? ?? '').trim();
    final t = DateTime.now();
    final hello = t.hour < 12
        ? 'Good morning'
        : t.hour < 17
        ? 'Good afternoon'
        : 'Good evening';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isHome) const SizedBox.shrink() else symbol(agent, size: 54),
            gap,
            Text(
              isHome ? '$hello${name.isEmpty ? "" : ", $name"}.' : recipient,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: compact ? 32 : 40,
                fontWeight: FontWeight.w400,
                letterSpacing: -1.55,
                height: 1.18,
                color: ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isHome ? 'What would you like to work on?' : duties[agent],
              style: TextStyle(
                fontSize: 15.5,
                color: ink.withValues(alpha: .78),
              ),
              textAlign: TextAlign.center,
            ),
            if (isHome && ctrl.phase == EnginePhase.missing) ...[
              gap,
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  statusBadge('No AI connected yet', color: coral),
                  TextButton(
                    onPressed: modelSettings,
                    child: const Text('Connect one'),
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
                  chip(
                    Icons.wb_twilight,
                    'My brief',
                    () => unawaited(send('/brief')),
                  ),
                  chip(Icons.lightbulb_outline, 'Ideas', ideasDialog),
                  chip(
                    Icons.create_new_folder_outlined,
                    'New project',
                    newProject,
                  ),
                  chip(Icons.hub_outlined, 'Models', modelSettings),
                ] else
                  chip(Icons.add_task, 'Add milestone', addStep),
                chip(Icons.edit_outlined, 'Draft a post', studio),
                if (isHome &&
                    (ws.profile.isEmpty || ws.data['interview'] != null))
                  chip(
                    Icons.person_outline,
                    ws.data['interview'] == null
                        ? 'Set up profile'
                        : 'Resume setup',
                    profile,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget chip(IconData i, String text, VoidCallback tap) =>
      FilledButton.tonalIcon(
        style: FilledButton.styleFrom(
          backgroundColor: glassStrong,
          foregroundColor: ink,
          side: BorderSide(color: glassEdge),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
        ),
        onPressed: tap,
        icon: Icon(i, size: 17),
        label: Text(text),
      );

  Widget _logLine(Data m) => Padding(
    padding: const EdgeInsets.fromLTRB(5, 7, 4, 7),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: 1),
          child: Icon(Icons.history_rounded, size: 15, color: dim),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Text(
            m['body']?.toString() ?? '',
            style: small.copyWith(fontSize: 13),
          ),
        ),
        const SizedBox(width: 10),
        Text(clock(m['at'].toString()), style: caption.copyWith(fontSize: 12)),
      ],
    ),
  );

  String _draftText(Data post) =>
      '### X\n\n${(post["X"] as List).last}\n\n### LinkedIn\n\n${(post["LinkedIn"] as List).last}';

  Widget bubble(Data m, {Data? before}) {
    if (!isHome && m['source'] == 'Project log') return _logLine(m);
    final me = m['me'] == true;
    final p = ws.find(m['project']);
    final post = ws
        .rows('posts')
        .where((x) => x['id'] == m['post'])
        .firstOrNull;
    final appr = m['approvalId'] != null
        ? ws.approvals.where((a) => a['id'] == m['approvalId']).firstOrNull
        : null;
    final specThread = m['specialistThread']?.toString();
    final specProject = specThread != null
        ? ws.find(specThread.split('/').first)
        : null;
    final specRole = specThread != null && specThread.contains('/')
        ? int.tryParse(specThread.split('/').last)
        : null;
    final actionSummary = m['actionSummary']?.toString();
    final state = m['state']?.toString();
    final errDetail = m['errorDetail']?.toString();
    final bodyText = m['body']?.toString() ?? '';
    final isPlainBubble = state != 'error' && appr == null;
    final steps = m['steps'] is List
        ? (m['steps'] as List).cast<Data>()
        : const <Data>[];
    final live = _liveBrowsers[m['id']?.toString()];
    final longMine = me && isLongMessage(bodyText);
    final textColor = ink;
    final laidOut =
        !me &&
        bodyText.isNotEmpty &&
        !const ['error', 'streaming', 'sending'].contains(state);
    final splitBubbles = (laidOut && isPlainBubble) || longMine;
    final sender = me ? null : (m['source'] ?? recipient).toString();
    final sameSender =
        before != null &&
        (before['me'] == true) == me &&
        (before['source'] ?? recipient).toString() ==
            (m['source'] ?? recipient).toString();
    final sentAt = DateTime.tryParse(m['at'].toString());
    final activeRun = ctrl.activeRunFor(thread);
    final isLiveMsg =
        activeRun != null &&
        activeRun.assistantMessageId == m['id']?.toString();

    String? metaTag;
    if (state == 'sending') metaTag = 'Working';
    if (state == 'waiting') metaTag = 'Waiting for your PC';
    if (m['ask'] == true && state == 'sent')
      metaTag = 'Your PC is working on it';
    if (state == 'streaming') metaTag = 'Streaming';
    if (state == 'aborted') metaTag = 'Stopped';
    if (state == 'recovered') metaTag = 'Recovered';
    if (state == 'error') metaTag = 'Error';

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: me
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        if (!isHome && !me && state != 'error' && !sameSender)
          Padding(
            padding: const EdgeInsets.only(bottom: 8, left: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                symbol(agent, size: 24),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    sender!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: label.copyWith(fontSize: 14),
                  ),
                ),
              ],
            ),
          )
        else if (isHome && sender != null && sender != recipient && !sameSender)
          Padding(
            padding: const EdgeInsets.only(bottom: 8, left: 10),
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 7, 13, 7),
              decoration: BoxDecoration(
                color: tone(0xF01A1A1C, 0xF007080A),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    sender == 'Scheduled brief'
                        ? Icons.schedule_rounded
                        : Icons.auto_awesome_rounded,
                    size: 14,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      sender,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (steps.isNotEmpty)
          AgentStepTimeline(
            steps: steps,
            lightSurface: true,
            phaseLabel: isLiveMsg ? activeRun.currentPhase : null,
            toolRound: isLiveMsg ? activeRun.toolRound : null,
            startedAt: isLiveMsg ? activeRun.startedAt : null,
          ),
        if (live != null)
          BrowserLiveCard(
            live,
            onControl: () => _showBrowser(projectId: live.project),
          ),
        if (ctrl.bridge?.browser case final client?)
          for (final ask
              in (m['signIns'] as List? ?? const []).whereType<Map>())
            SignInCard(
              key: ValueKey('sign-in-${m['id']}-${ask['site']}'),
              client: client,
              site: ask['site'].toString(),
              project: ask['projectId']?.toString() ?? 'home',
              role: ask['role']?.toString() ?? 'creator-manager',
              saved: _signInSaved(client, ask),
              onSaved: (ok) => setState(() {
                final all = Map<String, dynamic>.from(
                  ws.data['signIns'] as Map? ?? const {},
                );
                ok
                    ? all[_signInKey(client, ask)] = true
                    : all.remove(_signInKey(client, ask));
                ws.data['signIns'] = all;
                ws.save();
              }),
            ),
        Container(
          padding: splitBubbles
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          decoration: splitBubbles
              ? null
              : BoxDecoration(
                  color: state == 'error'
                      ? tone(0xFFFFF2F2, 0xFF3A2025)
                      : me
                      ? tone(0xA6CBD8E6, 0x2EFFFFFF)
                      : tone(0xFCFFFFFF, 0xF02A2F3A),
                  borderRadius: BorderRadius.circular(24),
                  border: state == 'error'
                      ? Border.all(color: coral.withValues(alpha: 0.45))
                      : null,
                  boxShadow: !me
                      ? [
                          BoxShadow(
                            color: tone(0x0F16283C, 0x33000000),
                            blurRadius: 18,
                            offset: const Offset(0, 5),
                          ),
                        ]
                      : null,
                ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (longMine)
                PeekCard(
                  label: 'Your message',
                  text: bodyText,
                  height: 170,
                  onOpenUrl: openUrl,
                  child: RichMessageBody(
                    bodyText,
                    color: textColor,
                    fontSize: compact ? 15.5 : 16,
                    parseCache: _messageMarkdownCache,
                  ),
                )
              else if (laidOut)
                ReplyBody(
                  bodyText,
                  fontSize: compact ? 15.5 : 16,
                  cache: _messageMarkdownCache,
                  onOpenUrl: openUrl,
                )
              else if (bodyText.isNotEmpty)
                RichMessageBody(
                  bodyText,
                  color: textColor,
                  fontSize: compact ? 15.5 : 16,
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
                  onStop: isLiveMsg
                      ? () => unawaited(ctrl.cancelRun(thread))
                      : null,
                ),
              if (errDetail != null && errDetail.isNotEmpty) ...[
                const SizedBox(height: 6),
                SelectableText(errDetail, style: small.copyWith(color: coral)),
              ],
              // What became of the last change, apart from how the reply ended.
              if (m['changeNote'] case final String note
                  when note.isNotEmpty) ...[
                const SizedBox(height: 6),
                SelectableText(
                  note,
                  style: small.copyWith(
                    color:
                        m['changeState'] == 'done' ||
                            m['changeState'] == 'notDone'
                        ? muted
                        : coral,
                  ),
                ),
              ],
              if (!me && (state == 'error' || state == 'aborted'))
                Builder(
                  builder: (_) {
                    final threadList = ws.messages(thread);
                    final idx = threadList.indexWhere(
                      (x) =>
                          identical(x, m) ||
                          (m['id'] != null && x['id'] == m['id']),
                    );
                    String? prevUserBody, prevUserId;
                    if (idx > 0) {
                      for (var i = idx - 1; i >= 0; i--) {
                        if (threadList[i]['me'] == true &&
                            (threadList[i]['body']
                                    ?.toString()
                                    .trim()
                                    .isNotEmpty ??
                                false)) {
                          prevUserBody = threadList[i]['body'].toString();
                          prevUserId = threadList[i]['id']?.toString();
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
                                : () => unawaited(
                                    send(prevUserBody!, true, prevUserId),
                                  ),
                            icon: const Icon(Icons.replay_rounded, size: 16),
                            label: const Text('Retry'),
                          ),
                        if (state == 'error')
                          TextButton.icon(
                            onPressed: modelSettings,
                            icon: const Icon(Icons.refresh, size: 16),
                            label: const Text('Check Models'),
                          ),
                        if (state == 'error' &&
                            prevUserId != null &&
                            !ctrl.isBusy(thread) &&
                            idx == threadList.length - 1) ...[
                          if (ctrl.retryTime(thread, prevUserId)
                              case final at?) ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 12,
                                horizontal: 6,
                              ),
                              child: Text(
                                'Tries again at ${clockLabel(at.hour * 60 + at.minute)} while the app is open',
                                style: caption,
                              ),
                            ),
                            TextButton(
                              onPressed: () => ctrl.cancelRetry(thread),
                              child: const Text('Cancel'),
                            ),
                          ] else
                            TextButton.icon(
                              onPressed: () =>
                                  ctrl.retryLater(thread, prevUserId!),
                              icon: const Icon(
                                Icons.schedule_rounded,
                                size: 16,
                              ),
                              label: const Text('Try again in 15 minutes'),
                            ),
                          if (ctrl.otherModel case final other?)
                            Tooltip(
                              message:
                                  'Recent messages in this chat are sent to ${other.name}. Your usual model stays the same for the next one.',
                              child: TextButton.icon(
                                onPressed: () {
                                  ctrl.cancelRetry(thread);
                                  unawaited(
                                    send(
                                      prevUserBody!,
                                      true,
                                      prevUserId,
                                      other.model,
                                    ),
                                  );
                                },
                                icon: const Icon(
                                  Icons.swap_horiz_rounded,
                                  size: 16,
                                ),
                                label: Text('Use ${other.name} instead'),
                              ),
                            ),
                        ],
                      ],
                    );
                  },
                ),
              if (appr != null && appr['status'] == 'pending') ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: () {
                        ws.resolveApproval(
                          appr['id'].toString(),
                          approve: true,
                        );
                        refresh();
                      },
                      child: const Text('Approve'),
                    ),
                    OutlinedButton(
                      onPressed: () {
                        ws.resolveApproval(
                          appr['id'].toString(),
                          approve: false,
                        );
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
        if (metaTag != null && bodyText.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 8, 0),
            child: Text(
              metaTag,
              style: caption.copyWith(color: state == 'error' ? coral : muted),
            ),
          ),
        if (actionSummary != null && actionSummary.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: statusBadge(
              actionSummary,
              color: mint,
              icon: Icons.check_rounded,
            ),
          ),
        if (m['skills'] case final List used when used.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 8, 0),
            child: Text('Playbook: ${used.join(', ')}', style: caption),
          ),
        if (specProject != null && specRole != null)
          inlineActionCard(
            icon: Icons.person_outline_rounded,
            title: '${specProject["name"]} · ${roles[specRole]}',
            subtitle: 'Open specialist thread',
            accent: Color(accents[specRole]),
            onTap: () => enter(specProject, role: specRole),
            lightSurface: true,
          ),
        if (p != null && specProject == null)
          inlineActionCard(
            icon: Icons.folder_outlined,
            title: p['name'].toString(),
            subtitle: Workspace.status(p),
            onTap: () => enter(p),
            lightSurface: true,
          ),
        if (post != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: PeekCard(
              label: 'Draft',
              title: 'X & LinkedIn drafts',
              subtitle: '${post["origin"]} · Private',
              text: _draftText(post),
              height: 168,
              onEdit: () => editPost(post),
              child: RichMessageBody(
                _draftText(post),
                color: ink,
                fontSize: 15,
              ),
            ),
          ),
        if (m['sourceCards'] is List && (m['sourceCards'] as List).isNotEmpty)
          richSourceStrip(
            cards: (m['sourceCards'] as List).cast<Data>(),
            onOpenUrl: openUrl,
            lightSurface: true,
          ),
        if (isVideoFile(m['artifactPath']?.toString() ?? '') &&
            File(m['artifactPath'].toString()).existsSync())
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: VideoTile(
              m['artifactPath'].toString(),
              onPlay: () => openMedia(m['artifactPath'].toString()),
            ),
          )
        else if (m['artifactPath'] != null &&
            m['artifactPath'].toString().isNotEmpty)
          inlineMediaCard(
            context: context,
            filePath: m['artifactPath'].toString(),
            onPlay: () => openMedia(m['artifactPath'].toString()),
            onReveal: () => openOutputPath(m['artifactPath'].toString()),
            lightSurface: true,
          ),
      ],
    );
    return Padding(
      padding: EdgeInsets.only(top: sameSender ? 5 : 14),
      child: MessageRow(
        me: me,
        width: compact ? .9 : .84,
        time: clock(m['at'].toString()),
        showTime: compact && !sameSender,
        enter:
            sentAt != null && DateTime.now().difference(sentAt).inSeconds < 2,
        onCopy: me || bodyText.isEmpty
            ? null
            : () async {
                await Clipboard.setData(ClipboardData(text: bodyText));
                tell('Copied reply.');
              },
        reviewTip:
            'Ask ${ctrl.otherModel?.name} to check this reply. Only this text is sent.',
        onReview:
            me ||
                m['id'] == null ||
                state != 'complete' ||
                m['reviewOf'] != null ||
                ctrl.otherModel == null ||
                ctrl.isReviewing('${m["id"]}')
            ? null
            : () async {
                tell('Asking for a second opinion.');
                final problem = await ctrl.secondOpinion(thread, '${m["id"]}');
                if (problem != null && mounted) tell(problem);
              },
        child: body,
      ),
    );
  }
}
