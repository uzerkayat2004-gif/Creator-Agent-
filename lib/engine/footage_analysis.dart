import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import '../platform/footage_runtime.dart';
import '../platform/runtime_paths.dart';

typedef FootageJson = Map<String, dynamic>;

double _seconds(Object? value) => (value as num).toDouble();
double? _optionalSeconds(Object? value) =>
    value == null ? null : _seconds(value);
List<T> _rows<T>(Object? value, T Function(FootageJson) read) => [
  for (final row in (value as List? ?? const [])) read(row as FootageJson),
];
List<String> _strings(Object? value) =>
    List<String>.from(value as List? ?? const []);

class Timebase {
  const Timebase(this.numerator, this.denominator);

  factory Timebase.parse(String value) {
    final parts = value.split('/');
    if (parts.length != 2) throw const FormatException('Expected num/den.');
    return Timebase(int.parse(parts[0]), int.parse(parts[1]));
  }

  static Timebase? tryParse(String? value) {
    try {
      final result = value == null ? null : Timebase.parse(value);
      return result?.isValid == true ? result : null;
    } on FormatException {
      return null;
    }
  }

  final int numerator;
  final int denominator;

  bool get isValid => numerator > 0 && denominator > 0 && rate.isFinite;
  double get rate => numerator / denominator;
  bool matches(Timebase other) =>
      numerator * other.denominator == other.numerator * denominator;

  @override
  String toString() => '$numerator/$denominator';
}

class TechnicalIssue {
  const TechnicalIssue(this.kind, this.startSec, this.endSec, this.detail);

  factory TechnicalIssue.fromJson(FootageJson json) => TechnicalIssue(
    json['kind'] as String,
    _seconds(json['startSec']),
    _seconds(json['endSec']),
    json['detail'] as String,
  );

  final String kind;
  final double startSec;
  final double endSec;
  final String detail;

  bool get blocksSelect =>
      const {'silence', 'overLoud', 'blackFrames'}.contains(kind);

  FootageJson toJson() => {
    'kind': kind,
    'startSec': startSec,
    'endSec': endSec,
    'detail': detail,
  };
}

class UncertainObservation {
  const UncertainObservation(this.kind, this.detail);

  factory UncertainObservation.fromJson(FootageJson json) =>
      UncertainObservation(json['kind'] as String, json['detail'] as String);

  final String kind;
  final String detail;

  FootageJson toJson() => {'kind': kind, 'detail': detail};
}

class FrameSample {
  const FrameSample(this.timestampSec, this.sceneScore);

  factory FrameSample.fromJson(FootageJson json) => FrameSample(
    _seconds(json['timestampSec']),
    _seconds(json['sceneScore'] ?? json['score']),
  );

  final double timestampSec;
  final double sceneScore;

  FootageJson toJson() => {
    'timestampSec': timestampSec,
    'sceneScore': sceneScore,
  };
}

class CaptionCue {
  const CaptionCue(this.cue, this.startSec, this.endSec, this.text);

  factory CaptionCue.fromJson(FootageJson json) => CaptionCue(
    json['cue'] as int,
    _seconds(json['startSec']),
    _seconds(json['endSec']),
    json['text'] as String,
  );

  final int cue;
  final double startSec;
  final double endSec;
  final String text;

  FootageJson toJson() => {
    'cue': cue,
    'startSec': startSec,
    'endSec': endSec,
    'text': text,
  };
}

enum RightsStatus {
  creatorOwned,
  ccLicensed,
  publicDomain,
  permittedReference,
  unknownReviewRequired,
  restrictedDoNotCopy;

  bool get eligibleForEdit =>
      this == creatorOwned || this == ccLicensed || this == publicDomain;
}

class VisualRightsEntry {
  const VisualRightsEntry({
    required this.sourceLink,
    required this.sceneSupported,
    required this.status,
    required this.suggestedUse,
    this.attribution,
    this.license,
    this.rightsEvidence,
    this.evidenceRef,
    this.restrictions = const [],
    this.alternatives = const [],
  });

  factory VisualRightsEntry.fromJson(FootageJson json) => VisualRightsEntry(
    sourceLink: json['sourceLink'] as String,
    sceneSupported: json['sceneSupported'] as String,
    status: RightsStatus.values.byName(json['rightsStatus'] as String),
    suggestedUse: json['suggestedUse'] as String,
    attribution: json['attribution'] as String?,
    license: json['license'] as String?,
    rightsEvidence: json['rightsEvidence'] as String?,
    evidenceRef: json['evidenceRef'] as String?,
    restrictions: _strings(json['restrictions']),
    alternatives: _strings(json['alternatives']),
  );

  final String sourceLink;
  final String sceneSupported;
  final RightsStatus status;
  final String suggestedUse;
  final String? attribution;
  final String? license;
  final String? rightsEvidence;
  final String? evidenceRef;
  final List<String> restrictions;
  final List<String> alternatives;

  FootageJson toJson() => {
    'sourceLink': sourceLink,
    'sceneSupported': sceneSupported,
    'rightsStatus': status.name,
    'suggestedUse': suggestedUse,
    'attribution': attribution,
    'license': license,
    'rightsEvidence': rightsEvidence,
    'evidenceRef': evidenceRef,
    'restrictions': restrictions,
    'alternatives': alternatives,
  };
}

class VisualRightsManifest {
  const VisualRightsManifest(this.entries);

  factory VisualRightsManifest.fromJson(FootageJson json) =>
      VisualRightsManifest(_rows(json['entries'], VisualRightsEntry.fromJson));

  final List<VisualRightsEntry> entries;

  FootageJson toJson() => {
    'entries': entries.map((entry) => entry.toJson()).toList(),
  };
}

class ClipAssetAnalysis {
  ClipAssetAnalysis.fromJson(FootageJson json)
    : assetId = json['assetId'] as String,
      relativePath = json['relativePath'] as String,
      relativeTranscriptPath = json['relativeTranscriptPath'] as String?,
      shotRole = json['shotRole'] as String,
      contentHash = json['contentHash'] as String,
      transcriptHash = json['transcriptHash'] as String?,
      rightsStatus = RightsStatus.values.byName(json['rightsStatus'] as String),
      durationSec = _seconds(json['durationSec']),
      width = json['width'] as int?,
      height = json['height'] as int?,
      orientation = json['orientation'] as String?,
      rotationDegrees = json['rotationDegrees'] as int? ?? 0,
      fps = Timebase.tryParse(json['fps'] as String?),
      averageFps = Timebase.tryParse(json['averageFps'] as String?),
      streamTimebase = Timebase.tryParse(json['streamTimebase'] as String?),
      videoCodec = json['videoCodec'] as String?,
      audioCodec = json['audioCodec'] as String?,
      sampleRate = json['sampleRate'] as int?,
      channels = json['channels'] as int?,
      hasAudio = json['hasAudio'] as bool,
      videoStreamCount = json['videoStreamCount'] as int? ?? 0,
      audioStreamCount = json['audioStreamCount'] as int? ?? 0,
      videoStartSec = _optionalSeconds(json['videoStartSec']),
      audioStartSec = _optionalSeconds(json['audioStartSec']),
      maxVolumeDb = _optionalSeconds(json['maxVolumeDb']),
      meanVolumeDb = _optionalSeconds(json['meanVolumeDb']),
      technicalIssues = _rows(json['technicalIssues'], TechnicalIssue.fromJson),
      uncertainObservations = _rows(
        json['uncertainObservations'],
        UncertainObservation.fromJson,
      ),
      sceneChanges = _rows(json['sceneChanges'], FrameSample.fromJson),
      frameSamples = _rows(json['frameSamples'], FrameSample.fromJson),
      captionCues = _rows(json['captionCues'], CaptionCue.fromJson),
      transcriptionAvailable = json['transcriptionAvailable'] as bool,
      visionAvailable = json['visionAvailable'] as bool;

  final String assetId;
  final String relativePath;
  final String? relativeTranscriptPath;
  final String shotRole;
  final String contentHash;
  final String? transcriptHash;
  final RightsStatus rightsStatus;
  final double durationSec;
  final int? width;
  final int? height;
  final String? orientation;
  final int rotationDegrees;
  final Timebase? fps;
  final Timebase? averageFps;
  final Timebase? streamTimebase;
  final String? videoCodec;
  final String? audioCodec;
  final int? sampleRate;
  final int? channels;
  final bool hasAudio;
  final int videoStreamCount;
  final int audioStreamCount;
  final double? videoStartSec;
  final double? audioStartSec;
  final double? maxVolumeDb;
  final double? meanVolumeDb;
  final List<TechnicalIssue> technicalIssues;
  final List<UncertainObservation> uncertainObservations;
  final List<FrameSample> sceneChanges;
  final List<FrameSample> frameSamples;
  final List<CaptionCue> captionCues;
  final bool transcriptionAvailable;
  final bool visionAvailable;

  String get sourceVersion => contentHash;
  String get evidenceRef =>
      'inventory.json#asset=${Uri.encodeComponent(assetId)}&sha256=$contentHash'
      '${transcriptHash == null ? '' : '&transcript=$transcriptHash'}';

  FootageJson toJson() => {
    'assetId': assetId,
    'relativePath': relativePath,
    'relativeTranscriptPath': relativeTranscriptPath,
    'shotRole': shotRole,
    'contentHash': contentHash,
    'transcriptHash': transcriptHash,
    'rightsStatus': rightsStatus.name,
    'durationSec': durationSec,
    'width': width,
    'height': height,
    'orientation': orientation,
    'rotationDegrees': rotationDegrees,
    'fps': fps?.toString(),
    'averageFps': averageFps?.toString(),
    'streamTimebase': streamTimebase?.toString(),
    'videoCodec': videoCodec,
    'audioCodec': audioCodec,
    'sampleRate': sampleRate,
    'channels': channels,
    'hasAudio': hasAudio,
    'videoStreamCount': videoStreamCount,
    'audioStreamCount': audioStreamCount,
    'videoStartSec': videoStartSec,
    'audioStartSec': audioStartSec,
    'maxVolumeDb': maxVolumeDb,
    'meanVolumeDb': meanVolumeDb,
    'technicalIssues': technicalIssues.map((i) => i.toJson()).toList(),
    'uncertainObservations': uncertainObservations
        .map((i) => i.toJson())
        .toList(),
    'sceneChanges': sceneChanges.map((i) => i.toJson()).toList(),
    'frameSamples': frameSamples.map((i) => i.toJson()).toList(),
    'captionCues': captionCues.map((i) => i.toJson()).toList(),
    'transcriptionAvailable': transcriptionAvailable,
    'visionAvailable': visionAvailable,
  };
}

class TakeSelect {
  const TakeSelect({
    required this.assetId,
    required this.shotRole,
    required this.sourceInSec,
    required this.sourceOutSec,
    required this.evidenceRef,
    required this.reason,
  });

  final String assetId;
  final String shotRole;
  final double sourceInSec;
  final double sourceOutSec;
  final String evidenceRef;
  final String reason;

  double get durationSec => sourceOutSec - sourceInSec;

  FootageJson toJson() => {
    'assetId': assetId,
    'shotRole': shotRole,
    'sourceInSec': sourceInSec,
    'sourceOutSec': sourceOutSec,
    'evidenceRef': evidenceRef,
    'reason': reason,
  };
}

class FootageInventory {
  FootageInventory(
    this.projectId,
    this.itemId,
    Iterable<ClipAssetAnalysis> assets,
  ) : assets = List.unmodifiable(assets);

  factory FootageInventory.fromJson(FootageJson json) => FootageInventory(
    json['projectId'] as String,
    json['itemId'] as String,
    _rows(json['assets'], ClipAssetAnalysis.fromJson),
  );

  final String projectId;
  final String itemId;
  final List<ClipAssetAnalysis> assets;

  List<ClipAssetAnalysis> search(String query) {
    final value = query.trim().toLowerCase();
    return assets
        .where(
          (asset) =>
              [
                asset.assetId,
                asset.shotRole,
                asset.orientation,
                ...asset.technicalIssues.map((issue) => issue.kind),
                ...asset.captionCues.map((cue) => cue.text),
              ].whereType<String>().any(
                (text) => text.toLowerCase().contains(value),
              ),
        )
        .toList();
  }

  List<TakeSelect> suggestedSelects(String shotRole) {
    final takes = <({TakeSelect select, int issues})>[];
    for (final asset in assets) {
      if (asset.shotRole != shotRole || !asset.rightsStatus.eligibleForEdit) {
        continue;
      }
      final issues =
          asset.technicalIssues.where((issue) => issue.blocksSelect).toList()
            ..sort((a, b) => a.startSec.compareTo(b.startSec));
      var cursor = 0.0;
      void add(double end) {
        if (end <= cursor) return;
        takes.add((
          select: TakeSelect(
            assetId: asset.assetId,
            shotRole: shotRole,
            sourceInSec: cursor,
            sourceOutSec: end,
            evidenceRef: asset.evidenceRef,
            reason: issues.isEmpty
                ? 'No blocking technical interval detected.'
                : 'Select bounded away from measured silence, over-loud audio or black frames.',
          ),
          issues: issues.length,
        ));
      }

      for (final issue in issues) {
        add(math.min(asset.durationSec, issue.startSec));
        cursor = math.max(cursor, issue.endSec);
      }
      add(asset.durationSec);
    }
    takes.sort((a, b) {
      final defects = a.issues.compareTo(b.issues);
      if (defects != 0) return defects;
      final duration = b.select.durationSec.compareTo(a.select.durationSec);
      if (duration != 0) return duration;
      final id = a.select.assetId.compareTo(b.select.assetId);
      return id != 0
          ? id
          : a.select.sourceInSec.compareTo(b.select.sourceInSec);
    });
    return [for (final take in takes) take.select];
  }

  FootageJson toJson() => {
    'projectId': projectId,
    'itemId': itemId,
    'assets': assets.map((asset) => asset.toJson()).toList(),
    'suggestedSelects': {
      for (final role in assets.map((asset) => asset.shotRole).toSet())
        role: suggestedSelects(role).map((take) => take.toJson()).toList(),
    },
  };
}

class DirectorShotItem {
  const DirectorShotItem({
    required this.shotRole,
    required this.purpose,
    required this.framing,
    required this.action,
    required this.durationSec,
    required this.lighting,
    required this.microphone,
    this.separateScreenAndFaceTracks = false,
    this.reuseAssetId,
  });

  factory DirectorShotItem.fromJson(FootageJson json) => DirectorShotItem(
    shotRole: json['shotRole'] as String,
    purpose: json['purpose'] as String,
    framing: json['framing'] as String,
    action: json['action'] as String,
    durationSec: _seconds(json['durationSec']),
    lighting: json['lighting'] as String,
    microphone: json['microphone'] as String,
    separateScreenAndFaceTracks:
        json['separateScreenAndFaceTracks'] as bool? ?? false,
    reuseAssetId: json['reuseAssetId'] as String?,
  );

  final String shotRole;
  final String purpose;
  final String framing;
  final String action;
  final double durationSec;
  final String lighting;
  final String microphone;
  final bool separateScreenAndFaceTracks;
  final String? reuseAssetId;

  DirectorShotItem _withReuse(String? assetId) => DirectorShotItem(
    shotRole: shotRole,
    purpose: purpose,
    framing: framing,
    action: action,
    durationSec: durationSec,
    lighting: lighting,
    microphone: microphone,
    separateScreenAndFaceTracks: separateScreenAndFaceTracks,
    reuseAssetId: assetId,
  );

  FootageJson toJson() => {
    'shotRole': shotRole,
    'purpose': purpose,
    'framing': framing,
    'action': action,
    'durationSec': durationSec,
    'lighting': lighting,
    'microphone': microphone,
    'separateScreenAndFaceTracks': separateScreenAndFaceTracks,
    'reuseAssetId': reuseAssetId,
  };
}

class DirectorShotList {
  const DirectorShotList({
    required this.projectId,
    required this.itemId,
    required this.shots,
    required this.permittedReferences,
    this.fullScript,
  });

  factory DirectorShotList.fromJson(FootageJson json) => DirectorShotList(
    projectId: json['projectId'] as String,
    itemId: json['itemId'] as String,
    shots: _rows(json['shots'], DirectorShotItem.fromJson),
    permittedReferences: _rows(
      json['permittedReferences'],
      VisualRightsEntry.fromJson,
    ),
    fullScript: json['fullScript'] as String?,
  );

  final String projectId;
  final String itemId;
  final List<DirectorShotItem> shots;
  final List<VisualRightsEntry> permittedReferences;
  final String? fullScript;

  List<DirectorShotItem> get missingShots =>
      shots.where((shot) => shot.reuseAssetId == null).toList();

  FootageJson toJson() => {
    'projectId': projectId,
    'itemId': itemId,
    'shots': shots.map((shot) => shot.toJson()).toList(),
    'missingShots': missingShots.map((shot) => shot.toJson()).toList(),
    'permittedReferences': permittedReferences
        .map((entry) => entry.toJson())
        .toList(),
    if (fullScript != null) 'fullScript': fullScript,
  };
}

class EditDecision {
  const EditDecision({
    required this.projectId,
    required this.itemId,
    required this.sourceAssetId,
    required this.sourceVersion,
    required this.sourceInSec,
    required this.sourceOutSec,
    required this.timelineInSec,
    required this.timelineOutSec,
    required this.shotRole,
    required this.confidence,
    required this.evidenceRef,
    required this.rightsStatus,
  });

  factory EditDecision.fromJson(FootageJson json) => EditDecision(
    projectId: json['projectId'] as String,
    itemId: json['itemId'] as String,
    sourceAssetId: json['sourceAssetId'] as String,
    sourceVersion: json['sourceVersion'] as String,
    sourceInSec: _seconds(json['sourceInSec']),
    sourceOutSec: _seconds(json['sourceOutSec']),
    timelineInSec: _seconds(json['timelineInSec']),
    timelineOutSec: _seconds(json['timelineOutSec']),
    shotRole: json['shotRole'] as String,
    confidence: _seconds(json['confidence']),
    evidenceRef: json['evidenceRef'] as String,
    rightsStatus: RightsStatus.values.byName(json['rightsStatus'] as String),
  );

  final String projectId;
  final String itemId;
  final String sourceAssetId;
  final String sourceVersion;
  final double sourceInSec;
  final double sourceOutSec;
  final double timelineInSec;
  final double timelineOutSec;
  final String shotRole;
  final double confidence;
  final String evidenceRef;
  final RightsStatus rightsStatus;

  FootageJson toJson() => {
    'projectId': projectId,
    'itemId': itemId,
    'sourceAssetId': sourceAssetId,
    'sourceVersion': sourceVersion,
    'sourceInSec': sourceInSec,
    'sourceOutSec': sourceOutSec,
    'timelineInSec': timelineInSec,
    'timelineOutSec': timelineOutSec,
    'shotRole': shotRole,
    'confidence': confidence,
    'evidenceRef': evidenceRef,
    'rightsStatus': rightsStatus.name,
  };
}

class RoughEditPlan {
  const RoughEditPlan({
    required this.projectId,
    required this.itemId,
    required this.planVersion,
    required this.analyzeOnly,
    required this.timebase,
    required this.shotRoles,
    required this.decisions,
    required this.missingInputRequests,
    required this.qualityFlags,
    required this.suggestions,
    required this.validationErrors,
  });

  factory RoughEditPlan.fromJson(FootageJson json) {
    if (json['artifactKind'] != 'edit_plan') {
      throw const FormatException('Expected an edit plan.');
    }
    return RoughEditPlan(
      projectId: json['projectId'] as String,
      itemId: json['itemId'] as String,
      planVersion: json['planVersion'] as int,
      analyzeOnly: json['analyzeOnly'] as bool,
      timebase: Timebase.parse(json['timebase'] as String),
      shotRoles: _strings(json['shotRoles']),
      decisions: _rows(json['decisions'], EditDecision.fromJson),
      missingInputRequests: _strings(json['missingInputRequests']),
      qualityFlags: _strings(json['qualityFlags']),
      suggestions: _strings(json['suggestions']),
      validationErrors: _strings(json['validationErrors']),
    );
  }

  final String projectId;
  final String itemId;
  final int planVersion;
  final bool analyzeOnly;
  final Timebase timebase;
  final List<String> shotRoles;
  final List<EditDecision> decisions;
  final List<String> missingInputRequests;
  final List<String> qualityFlags;
  final List<String> suggestions;
  final List<String> validationErrors;

  String get artifactKind => 'edit_plan';

  FootageJson toJson() => {
    'projectId': projectId,
    'itemId': itemId,
    'planVersion': planVersion,
    'artifactKind': artifactKind,
    'analyzeOnly': analyzeOnly,
    'timebase': timebase.toString(),
    'shotRoles': shotRoles,
    'decisions': decisions.map((decision) => decision.toJson()).toList(),
    'missingInputRequests': missingInputRequests,
    'qualityFlags': qualityFlags,
    'suggestions': suggestions,
    'validationErrors': validationErrors,
  };

  String toShotSheetMarkdown() {
    String cell(String text) =>
        text.replaceAll('|', r'\|').replaceAll(RegExp(r'[\r\n]+'), ' ');
    String range(double start, double end) =>
        '${start.toStringAsFixed(3)}–${end.toStringAsFixed(3)} s';
    final out = StringBuffer()
      ..writeln('# Shot sheet — edit plan v$planVersion')
      ..writeln()
      ..writeln(
        'Project: ${cell(projectId)} · Item: ${cell(itemId)} · Timebase: $timebase fps',
      )
      ..writeln('Planning artifact only; no video rendered.')
      ..writeln()
      ..writeln('| Shot | Asset | Source | Timeline | Rights | Evidence |')
      ..writeln('| --- | --- | --- | --- | --- | --- |');
    for (final decision in decisions) {
      out.writeln(
        '| ${cell(decision.shotRole)} | ${cell(decision.sourceAssetId)} | '
        '${range(decision.sourceInSec, decision.sourceOutSec)} | '
        '${range(decision.timelineInSec, decision.timelineOutSec)} | '
        '${decision.rightsStatus.name} | ${cell(decision.evidenceRef)} |',
      );
    }
    void list(String title, List<String> entries) {
      out
        ..writeln()
        ..writeln('## $title');
      if (entries.isEmpty) out.writeln('None.');
      for (final entry in entries) {
        out.writeln('- ${cell(entry)}');
      }
    }

    list('Missing inputs', missingInputRequests);
    list('Quality flags', qualityFlags);
    list('Suggestions', suggestions);
    list('Validation errors', validationErrors);
    return out.toString();
  }
}

class FootageAnalysisStopped implements Exception {
  const FootageAnalysisStopped();

  @override
  String toString() => 'Footage analysis stopped.';
}

class CancelToken {
  final _listeners = <void Function()>{};
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in _listeners.toList()) {
      listener();
    }
    _listeners.clear();
  }

  void throwIfCancelled() {
    if (_cancelled) throw const FootageAnalysisStopped();
  }

  void Function() _listen(void Function() listener) {
    if (_cancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
    return () => _listeners.remove(listener);
  }
}

typedef FootageAnalyzerRunner = Future<Map<String, dynamic>> Function(
  File media,
  File? transcript,
  CancelToken cancelToken,
);

typedef _Scope = ({String projectId, String itemId});
typedef _InputKey = ({
  String projectId,
  String assetId,
  String hash,
  String? transcriptHash,
});

class _InFlight {
  final cancelToken = CancelToken();
  late Future<FootageJson> result;
  int waiters = 0;

  Future<FootageJson> join(CancelToken scopeToken, CancelToken? token) async {
    waiters++;
    final stopped = Completer<FootageJson>();
    void stop() {
      if (!stopped.isCompleted) {
        stopped.completeError(const FootageAnalysisStopped());
      }
    }

    final unregisterShared = cancelToken._listen(stop);
    final unregisterScope = scopeToken._listen(stop);
    final unregisterCaller = token?._listen(stop);
    try {
      return await Future.any([result, stopped.future]);
    } finally {
      unregisterShared();
      unregisterScope();
      unregisterCaller?.call();
      if (--waiters == 0) cancelToken.cancel();
    }
  }
}

class FootageAnalysisService {
  FootageAnalysisService({
    required this.projectsRoot,
    this.runtime,
    this.runner,
    this.scriptPath,
    this.pythonExecutable,
    this.ffmpegExecutable,
    this.ffprobeExecutable,
  });

  final Directory projectsRoot;
  final FootageRuntime? runtime;
  final FootageAnalyzerRunner? runner;
  final String? scriptPath;
  final String? pythonExecutable;
  final String? ffmpegExecutable;
  final String? ffprobeExecutable;
  final _inFlight = <_InputKey, _InFlight>{};
  final _scopeTokens = <_Scope, CancelToken>{};
  final _latestInputs = <(_Scope, String), _InputKey>{};

  static String _join(String left, String right) =>
      RuntimePaths.join(left, right);

  static String _safeId(String value, String name) {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,128}$').hasMatch(value)) {
      throw ArgumentError('Invalid $name.');
    }
    return value;
  }

  static String _pathKey(String path) =>
      Platform.isWindows ? path.toLowerCase() : path;

  static bool _inside(String path, String directory) {
    final start = directory.endsWith(Platform.pathSeparator)
        ? directory
        : '$directory${Platform.pathSeparator}';
    return _pathKey(path).startsWith(_pathKey(start));
  }

  Directory _projectDir(String projectId) {
    _safeId(projectId, 'projectId');
    final root = projectsRoot.resolveSymbolicLinksSync();
    final expected = _join(root, projectId);
    final actual = Directory(expected).resolveSymbolicLinksSync();
    if (_pathKey(actual) != _pathKey(expected)) {
      throw ArgumentError(
        'Project directory must not redirect to another scope.',
      );
    }
    return Directory(actual);
  }

  static File _authorizedFile(Directory project, String path) {
    final file = File(path);
    final requested = file.isAbsolute ? file.path : _join(project.path, path);
    final actual = File(requested).resolveSymbolicLinksSync();
    if (!_inside(actual, project.path) ||
        _inside(actual, _join(project.path, 'footage_analysis')) ||
        FileSystemEntity.typeSync(actual) != FileSystemEntityType.file) {
      throw ArgumentError(
        'Input must be a local file inside the active project scope.',
      );
    }
    return File(actual);
  }

  static Directory _recordDir(Directory parent, String name) {
    final path = _join(parent.path, name);
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        (type != FileSystemEntityType.directory ||
            _pathKey(Directory(path).resolveSymbolicLinksSync()) !=
                _pathKey(path))) {
      throw StateError(
        'Footage records must not redirect outside their directory.',
      );
    }
    return Directory(path);
  }

  Directory _itemDir(Directory project, String itemId) => _recordDir(
    _recordDir(project, 'footage_analysis'),
    'item-${sha256.convert(utf8.encode(itemId))}',
  );

  static File _recordFile(Directory dir, String name) {
    final file = File(_join(dir.path, name));
    final type = FileSystemEntity.typeSync(file.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        (type != FileSystemEntityType.file ||
            _pathKey(file.resolveSymbolicLinksSync()) != _pathKey(file.path))) {
      throw StateError('Invalid footage record file.');
    }
    return file;
  }

  static FootageJson? _readRecord(Directory dir, String name) {
    final file = _recordFile(dir, name);
    return file.existsSync()
        ? jsonDecode(file.readAsStringSync()) as FootageJson
        : null;
  }

  static void _writeRecord(Directory dir, String name, String contents) {
    dir.createSync(recursive: true);
    final file = _recordFile(dir, name);
    final temp = dir.createTempSync('.writing-');
    try {
      File(_join(temp.path, 'record'))
        ..writeAsStringSync(contents, flush: true)
        ..renameSync(file.path);
    } finally {
      temp.deleteSync(recursive: true);
    }
  }

  static String _pretty(Object? value) =>
      const JsonEncoder.withIndent('  ').convert(value);

  FootageInventory _inventory(Directory dir, _Scope scope) {
    final data = _readRecord(dir, 'inventory.json');
    if (data == null) {
      return FootageInventory(scope.projectId, scope.itemId, []);
    }
    final inventory = FootageInventory.fromJson(data);
    if (inventory.projectId != scope.projectId ||
        inventory.itemId != scope.itemId) {
      throw StateError('Footage inventory scope does not match.');
    }
    return inventory;
  }

  ClipAssetAnalysis? _cachedAnalysis(
    Directory project,
    Directory activeItem,
    FootageInventory inventory,
    _InputKey key,
  ) {
    ClipAssetAnalysis? find(FootageInventory inventory) => inventory.assets
        .where(
          (asset) =>
              asset.assetId == key.assetId &&
              asset.contentHash == key.hash &&
              asset.transcriptHash == key.transcriptHash,
        )
        .firstOrNull;
    final cached = find(inventory);
    if (cached != null) return cached;
    final records = _recordDir(project, 'footage_analysis');
    if (!records.existsSync()) return null;
    for (final dir
        in records.listSync(followLinks: false).whereType<Directory>()) {
      final name = dir.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .last;
      if (dir.path == activeItem.path ||
          !RegExp(r'^item-[a-f0-9]{64}$').hasMatch(name)) {
        continue;
      }
      final row = _readRecord(_recordDir(records, name), 'inventory.json');
      if (row == null || row['projectId'] != key.projectId) continue;
      final hit = find(FootageInventory.fromJson(row));
      if (hit != null) return hit;
    }
    return null;
  }

  FootageInventory inventory({
    required String projectId,
    required String itemId,
  }) {
    final scope = (projectId: projectId, itemId: _safeId(itemId, 'itemId'));
    return _inventory(_itemDir(_projectDir(projectId), itemId), scope);
  }

  RoughEditPlan? _loadPlan(Directory dir, _Scope scope) {
    final index = _readRecord(dir, 'latest_plan.json');
    if (index == null) return null;
    final version = index['planVersion'] as int;
    final data = _readRecord(dir, 'edit_plan_v$version.json');
    if (data == null) {
      throw StateError('Latest edit plan record was not found.');
    }
    final plan = RoughEditPlan.fromJson(data);
    if (plan.projectId != scope.projectId ||
        plan.itemId != scope.itemId ||
        plan.planVersion != version) {
      throw StateError('Edit plan scope or version does not match.');
    }
    return plan;
  }

  RoughEditPlan? loadPlan({required String projectId, required String itemId}) {
    final scope = (projectId: projectId, itemId: _safeId(itemId, 'itemId'));
    return _loadPlan(_itemDir(_projectDir(projectId), itemId), scope);
  }

  void saveGuidance(RoughEditPlan plan, DirectorShotList director, VisualRightsManifest rights) {
    final dir = _itemDir(_projectDir(plan.projectId), _safeId(plan.itemId, 'itemId'));
    _writeRecord(dir, 'guidance_v${plan.planVersion}.json', _pretty({
      'directorShotList': director.toJson(),
      'visualRightsManifest': rights.toJson(),
    }));
  }

  FootageJson? guidance(RoughEditPlan plan) => _readRecord(
    _itemDir(_projectDir(plan.projectId), _safeId(plan.itemId, 'itemId')),
    'guidance_v${plan.planVersion}.json',
  );

  Future<String> _hash(
    File file,
    CancelToken scopeToken,
    CancelToken? caller,
  ) async {
    final stream = file.openRead().map((bytes) {
      scopeToken.throwIfCancelled();
      caller?.throwIfCancelled();
      return bytes;
    });
    return (await sha256.bind(stream).single).toString();
  }

  Future<FootageJson> _runAnalyzer(
    File media,
    File? transcript,
    CancelToken token,
  ) async {
    final bundled = runtime ?? FootageRuntime.installed();
    final script =
        bundled?.analyzer ??
        scriptPath ??
        RuntimePaths.firstExisting([
          for (final root in RuntimePaths.searchRoots) ...[
            _join(_join(_join(root, 'data'), 'toolkit'), 'footage_analyzer.py'),
            _join(_join(root, 'toolkit'), 'footage_analyzer.py'),
          ],
        ]);
    if (script == null) {
      throw StateError('Local footage analyzer was not found.');
    }
    token.throwIfCancelled();
    final ffmpeg =
        bundled?.ffmpeg ?? ffmpegExecutable ?? RuntimePaths.engine('ffmpeg');
    final ffprobe =
        bundled?.ffprobe ?? ffprobeExecutable ?? RuntimePaths.engine('ffprobe');
    final process = await Process.start(
      bundled?.python ?? pythonExecutable ?? RuntimePaths.pythonExe() ?? 'python',
      [
        '-I',
        '-X',
        'utf8',
        File(script).absolute.path,
        '--stop-on-eof',
        if (ffmpeg != null) ...['--ffmpeg', ffmpeg],
        if (ffprobe != null) ...['--ffprobe', ffprobe],
      ],
      environment: bundled?.environment,
      includeParentEnvironment: bundled == null,
      runInShell: false,
    );
    final output = process.stdout.transform(utf8.decoder).join();
    final diagnostics = process.stderr.drain<void>();
    var inputClosed = false;
    Future<void> closeInput() async {
      if (inputClosed) return;
      inputClosed = true;
      try {
        await process.stdin.close();
      } on IOException {
        // The child may have already exited.
      }
    }

    process.stdin.writeln(
      jsonEncode({
        'path': media.path,
        if (transcript != null) 'transcriptPath': transcript.path,
      }),
    );
    final unregister = token._listen(() => unawaited(closeInput()));
    try {
      if (!inputClosed) await process.stdin.flush();
      final exitCode = await process.exitCode.timeout(
        const Duration(minutes: 16),
        onTimeout: () {
          unawaited(closeInput());
          process.kill();
          return -1;
        },
      );
      final text = await output;
      await diagnostics;
      token.throwIfCancelled();
      if (text.isEmpty) {
        throw StateError('Local footage analyzer did not return a result.');
      }
      final data = jsonDecode(text) as FootageJson;
      if (exitCode != 0 || data['ok'] != true) {
        throw StateError(
          data['error'] as String? ?? 'Local media analysis failed.',
        );
      }
      return data;
    } finally {
      unregister();
      await closeInput();
    }
  }

  Future<ClipAssetAnalysis> analyzeAsset({
    required String projectId,
    required String itemId,
    required String assetId,
    required String path,
    required String shotRole,
    String? transcriptPath,
    RightsStatus rightsStatus = RightsStatus.unknownReviewRequired,
    CancelToken? cancelToken,
    void Function()? checkScope,
  }) async {
    final scope = (projectId: projectId, itemId: _safeId(itemId, 'itemId'));
    _safeId(assetId, 'assetId');
    if (shotRole.trim().isEmpty) throw ArgumentError('Shot role is required.');
    cancelToken?.throwIfCancelled();
    checkScope?.call();
    final scopeToken = _scopeTokens.putIfAbsent(scope, CancelToken.new);
    final project = _projectDir(projectId);
    final dir = _itemDir(project, itemId);
    final media = _authorizedFile(project, path);
    final transcript = transcriptPath == null
        ? null
        : _authorizedFile(project, transcriptPath);
    final hash = await _hash(media, scopeToken, cancelToken);
    final transcriptHash = transcript == null
        ? null
        : await _hash(transcript, scopeToken, cancelToken);
    scopeToken.throwIfCancelled();
    cancelToken?.throwIfCancelled();
    final key = (
      projectId: projectId,
      assetId: assetId,
      hash: hash,
      transcriptHash: transcriptHash,
    );
    _latestInputs[(scope, assetId)] = key;
    final before = _inventory(dir, scope);
    final cached = _cachedAnalysis(project, dir, before, key);
    final FootageJson measured;
    if (cached != null) {
      measured = cached.toJson();
    } else {
      final previous = _inFlight[key];
      final _InFlight job;
      if (previous == null || previous.cancelToken.isCancelled) {
        job = _InFlight();
        _inFlight[key] = job;
        job.result =
            Future.sync(
              () =>
                  (runner ?? _runAnalyzer)(media, transcript, job.cancelToken),
            ).whenComplete(() {
              if (identical(_inFlight[key], job)) _inFlight.remove(key);
            });
      } else {
        job = previous;
      }
      measured = await job.join(scopeToken, cancelToken);
    }
    scopeToken.throwIfCancelled();
    cancelToken?.throwIfCancelled();
    if (_latestInputs[(scope, assetId)] != key ||
        measured['contentHash'] != hash ||
        measured['transcriptHash'] != transcriptHash ||
        (cached == null &&
            hash != await _hash(media, scopeToken, cancelToken)) ||
        (cached == null &&
            transcript != null &&
            transcriptHash !=
                await _hash(transcript, scopeToken, cancelToken))) {
      throw StateError(
        'Footage changed during analysis; retry with the current input.',
      );
    }
    scopeToken.throwIfCancelled();
    cancelToken?.throwIfCancelled();
    if (_latestInputs[(scope, assetId)] != key) {
      throw StateError(
        'Footage changed during analysis; retry with the current input.',
      );
    }
    checkScope?.call();
    final liveDir = _itemDir(_projectDir(projectId), itemId);
    final current = _inventory(liveDir, scope);
    final old = current.assets
        .where((asset) => asset.assetId == assetId)
        .firstOrNull;
    String relative(File file) => file.path.substring(project.path.length + 1);
    final relativePath = relative(media);
    final relativeTranscriptPath = transcript == null
        ? null
        : relative(transcript);
    if (old != null &&
        old.contentHash == hash &&
        old.transcriptHash == transcriptHash &&
        old.relativePath == relativePath &&
        old.relativeTranscriptPath == relativeTranscriptPath &&
        old.shotRole == shotRole &&
        old.rightsStatus == rightsStatus) {
      return old;
    }
    final result = ClipAssetAnalysis.fromJson({
      ...measured,
      'assetId': assetId,
      'relativePath': relativePath,
      'relativeTranscriptPath': relativeTranscriptPath,
      'shotRole': shotRole,
      'rightsStatus': rightsStatus.name,
    });
    final updated = FootageInventory(projectId, itemId, [
      ...current.assets.where((asset) => asset.assetId != assetId),
      result,
    ]);
    _writeRecord(liveDir, 'inventory.json', _pretty(updated.toJson()));
    final plan = _loadPlan(liveDir, scope);
    if (plan != null &&
        (plan.shotRoles.contains(shotRole) ||
            plan.shotRoles.contains(old?.shotRole))) {
      _savePlan(
        liveDir,
        updated,
        plan.shotRoles,
        plan.timebase,
        plan.analyzeOnly,
        plan.planVersion + 1,
      );
    }
    return result;
  }

  Future<RoughEditPlan> acceptReplacementShot({
    required String projectId,
    required String itemId,
    required String assetId,
    required String path,
    required String shotRole,
    String? transcriptPath,
    RightsStatus rightsStatus = RightsStatus.unknownReviewRequired,
    CancelToken? cancelToken,
  }) async {
    final prior = loadPlan(projectId: projectId, itemId: itemId);
    if (prior == null || !prior.shotRoles.contains(shotRole)) {
      throw ArgumentError(
        'Replacement must address a shot in the existing edit plan.',
      );
    }
    await analyzeAsset(
      projectId: projectId,
      itemId: itemId,
      assetId: assetId,
      path: path,
      shotRole: shotRole,
      transcriptPath: transcriptPath,
      rightsStatus: rightsStatus,
      cancelToken: cancelToken,
    );
    return loadPlan(projectId: projectId, itemId: itemId)!;
  }

  DirectorShotList buildDirectorShotList({
    required String projectId,
    required String itemId,
    required Iterable<DirectorShotItem> workingBrief,
    VisualRightsManifest? visualRights,
    bool includeFullScript = false,
    String? fullScript,
  }) {
    final clips = inventory(projectId: projectId, itemId: itemId);
    return DirectorShotList(
      projectId: projectId,
      itemId: itemId,
      shots: [
        for (final shot in workingBrief)
          shot._withReuse(
            clips.suggestedSelects(shot.shotRole).firstOrNull?.assetId,
          ),
      ],
      permittedReferences: [
        for (final entry
            in visualRights?.entries ?? const <VisualRightsEntry>[])
          if (entry.status == RightsStatus.permittedReference ||
              entry.status.eligibleForEdit)
            entry,
      ],
      fullScript: includeFullScript ? fullScript : null,
    );
  }

  VisualRightsEntry assessVisualRights({
    required String sourceLink,
    required String sceneSupported,
    required String suggestedUse,
    String? attribution,
    String? license,
    String? primaryRightsEvidence,
    String? evidenceRef,
    RightsStatus? documentedStatus,
    bool competitorClip = false,
    List<String> restrictions = const [],
    List<String> alternatives = const [],
  }) {
    final verifiedEvidence = primaryRightsEvidence?.trim().isNotEmpty == true;
    final hasLicense = license?.trim().isNotEmpty == true;
    final status =
        competitorClip || documentedStatus == RightsStatus.restrictedDoNotCopy
        ? RightsStatus.restrictedDoNotCopy
        : !verifiedEvidence ||
              (documentedStatus == RightsStatus.ccLicensed && !hasLicense)
        ? RightsStatus.unknownReviewRequired
        : documentedStatus ?? RightsStatus.unknownReviewRequired;
    return VisualRightsEntry(
      sourceLink: sourceLink,
      sceneSupported: sceneSupported,
      status: status,
      suggestedUse: switch (status) {
        RightsStatus.restrictedDoNotCopy =>
          'Do not copy. Use original footage or a rights-cleared alternative.',
        RightsStatus.unknownReviewRequired =>
          'Review primary rights information before use.',
        RightsStatus.permittedReference =>
          'Reference only; do not include in the edit.',
        _ => suggestedUse,
      },
      attribution: attribution,
      license: license,
      rightsEvidence: primaryRightsEvidence,
      evidenceRef: evidenceRef,
      restrictions: restrictions,
      alternatives: alternatives,
    );
  }

  RoughEditPlan buildRoughEditPlan({
    required String projectId,
    required String itemId,
    required Iterable<String> requiredShotRoles,
    Timebase timebase = const Timebase(30, 1),
    bool analyzeOnly = true,
    bool reuseUnchanged = false,
  }) {
    final scope = (projectId: projectId, itemId: _safeId(itemId, 'itemId'));
    final dir = _itemDir(_projectDir(projectId), itemId);
    final current = _inventory(dir, scope);
    final roles = requiredShotRoles
        .map((role) => role.trim())
        .where((role) => role.isNotEmpty)
        .toSet()
        .toList();
    final prior = _loadPlan(dir, scope);
    if (reuseUnchanged &&
        prior != null &&
        prior.timebase.toString() == timebase.toString() &&
        prior.analyzeOnly == analyzeOnly &&
        _pretty(prior.shotRoles) == _pretty(roles)) {
      return prior;
    }
    if (!_recordFile(dir, 'inventory.json').existsSync()) {
      _writeRecord(dir, 'inventory.json', _pretty(current.toJson()));
    }
    return _savePlan(
      dir,
      current,
      roles,
      timebase,
      analyzeOnly,
      (prior?.planVersion ?? 0) + 1,
    );
  }

  FootageJson artifactPaths(RoughEditPlan plan) {
    final scope = (
      projectId: plan.projectId,
      itemId: _safeId(plan.itemId, 'itemId'),
    );
    final dir = _itemDir(_projectDir(scope.projectId), scope.itemId);
    final version = plan.planVersion;
    String path(String filename) {
      final file = _recordFile(dir, filename);
      if (!file.existsSync()) {
        throw StateError('A footage artifact was not saved.');
      }
      return file.path;
    }

    return {
      'inventoryPath': path('inventory.json'),
      'path': path('edit_plan_v$version.json'),
      'shotSheetPath': path('shot_sheet_v$version.md'),
    };
  }

  RoughEditPlan _savePlan(
    Directory dir,
    FootageInventory inventory,
    List<String> roles,
    Timebase timebase,
    bool analyzeOnly,
    int version,
  ) {
    final decisions = <EditDecision>[],
        missing = <String>[],
        flags = <String>[],
        suggestions = <String>[];
    final byId = {for (final asset in inventory.assets) asset.assetId: asset};
    var frames = 0;
    for (final role in roles) {
      TakeSelect? chosen;
      var length = 0;
      if (timebase.isValid) {
        for (final take in inventory.suggestedSelects(role)) {
          length = (take.durationSec * timebase.rate + 1e-8).floor();
          if (length > 0) {
            chosen = take;
            break;
          }
        }
      }
      if (chosen == null) {
        missing.add('Supply a usable, rights-cleared shot for $role.');
        continue;
      }
      final asset = byId[chosen.assetId]!;
      decisions.add(
        EditDecision(
          projectId: inventory.projectId,
          itemId: inventory.itemId,
          sourceAssetId: asset.assetId,
          sourceVersion: asset.sourceVersion,
          sourceInSec: chosen.sourceInSec,
          sourceOutSec: math.min(
            chosen.sourceOutSec,
            chosen.sourceInSec + length / timebase.rate,
          ),
          timelineInSec: frames / timebase.rate,
          timelineOutSec: (frames + length) / timebase.rate,
          shotRole: role,
          confidence: 0.65,
          evidenceRef: chosen.evidenceRef,
          rightsStatus: asset.rightsStatus,
        ),
      );
      frames += length;
      suggestions.add(
        '$role → ${asset.assetId}: ${chosen.reason} Review story and delivery manually.',
      );
      if (asset.uncertainObservations.any(
        (observation) => observation.kind == 'sync',
      )) {
        flags.add(
          '${asset.assetId}: uncertain sync. Verify picture and audio before editing.',
        );
      }
      if (asset.videoCodec != null &&
          (asset.fps == null ||
              !timebase.matches(asset.fps!) ||
              (asset.averageFps != null &&
                  !asset.fps!.matches(asset.averageFps!)))) {
        flags.add(
          '${asset.assetId}: review frame-rate conversion to $timebase (source ${asset.fps ?? 'unknown'}).',
        );
      }
    }
    for (final asset in inventory.assets) {
      if (!roles.contains(asset.shotRole)) continue;
      for (final issue in asset.technicalIssues.where(
        (issue) => issue.kind == 'captionConflict',
      )) {
        flags.add('${asset.assetId}: caption conflict — ${issue.detail}');
      }
    }
    if (roles.isEmpty) suggestions.add('Specify the shot roles to plan.');
    final plan = RoughEditPlan(
      projectId: inventory.projectId,
      itemId: inventory.itemId,
      planVersion: version,
      analyzeOnly: analyzeOnly,
      timebase: timebase,
      shotRoles: roles,
      decisions: decisions,
      missingInputRequests: missing,
      qualityFlags: flags,
      suggestions: suggestions,
      validationErrors: validateDecisions(inventory, timebase, decisions),
    );
    _writeRecord(dir, 'edit_plan_v$version.json', _pretty(plan.toJson()));
    _writeRecord(dir, 'shot_sheet_v$version.md', plan.toShotSheetMarkdown());
    _writeRecord(dir, 'latest_plan.json', _pretty({'planVersion': version}));
    return plan;
  }

  List<String> validateDecisions(
    FootageInventory inventory,
    Timebase timebase,
    Iterable<EditDecision> decisions,
  ) {
    final errors = <String>[];
    if (!timebase.isValid) {
      errors.add('Timebase must be a positive rational frame rate.');
    }
    final assets = {for (final asset in inventory.assets) asset.assetId: asset};
    const tolerance = 0.000001;
    var cursor = 0.0;
    for (final decision in decisions) {
      final id = decision.sourceAssetId;
      final asset = assets[id];
      if (decision.projectId != inventory.projectId ||
          decision.itemId != inventory.itemId) {
        errors.add('$id: decision scope does not match the plan.');
      }
      if (asset == null ||
          asset.sourceVersion != decision.sourceVersion ||
          asset.evidenceRef != decision.evidenceRef ||
          asset.shotRole != decision.shotRole) {
        errors.add(
          '$id: source version, shot role or evidence is missing or stale.',
        );
      }
      if (asset == null ||
          !asset.rightsStatus.eligibleForEdit ||
          asset.rightsStatus != decision.rightsStatus) {
        errors.add('$id: rights do not permit edit use.');
      }
      final start = decision.sourceInSec, end = decision.sourceOutSec;
      if (!start.isFinite ||
          !end.isFinite ||
          start < 0 ||
          start >= end ||
          (asset != null && end > asset.durationSec)) {
        errors.add('$id: source bounds exceed the available duration.');
      }
      final timelineStart = decision.timelineInSec,
          timelineEnd = decision.timelineOutSec;
      if (!timelineStart.isFinite ||
          !timelineEnd.isFinite ||
          timelineStart < 0 ||
          timelineStart >= timelineEnd) {
        errors.add('$id: invalid timeline bounds.');
        continue;
      }
      if (timelineStart > cursor + tolerance) errors.add('$id: timeline gap.');
      if (timelineStart < cursor - tolerance) {
        errors.add('$id: timeline overlap.');
      }
      if (timebase.isValid) {
        bool aligned(double value) {
          final frame = value * timebase.rate;
          return frame.isFinite && (frame - frame.round()).abs() <= tolerance;
        }

        if (!aligned(timelineStart) || !aligned(timelineEnd)) {
          errors.add(
            '$id: timeline bounds do not align to the declared timebase.',
          );
        }
      }
      if (((timelineEnd - timelineStart) - (end - start)).abs() > tolerance) {
        errors.add(
          '$id: unexplained change in duration between source and timeline.',
        );
      }
      cursor = math.max(cursor, timelineEnd);
    }
    return errors;
  }

  void _forgetScope(_Scope scope) {
    _scopeTokens.remove(scope)?.cancel();
    _latestInputs.removeWhere((key, value) => key.$1 == scope);
  }

  void removeItemScope({required String projectId, required String itemId}) {
    final scope = (projectId: projectId, itemId: _safeId(itemId, 'itemId'));
    final dir = _itemDir(_projectDir(projectId), itemId);
    _forgetScope(scope);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }

  void removeProjectScope(String projectId) {
    final dir = _recordDir(_projectDir(projectId), 'footage_analysis');
    for (final scope
        in _scopeTokens.keys
            .where((scope) => scope.projectId == projectId)
            .toList()) {
      _forgetScope(scope);
    }
    for (final entry
        in _inFlight.entries
            .where((entry) => entry.key.projectId == projectId)
            .toList()) {
      _inFlight.remove(entry.key);
      entry.value.cancelToken.cancel();
    }
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}
