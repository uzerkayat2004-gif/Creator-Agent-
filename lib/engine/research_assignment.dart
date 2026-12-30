import '../data/workspace.dart';
import 'public_links.dart';

enum ResearchState {
  queued,
  running,
  completed,
  paused,
  budgetStopped,
  interrupted,
  archived,
  obsolete,
  revoked,
  cancelled,
  failed,
}

class ResearchAssignment {
  ResearchAssignment({
    required this.assignmentId,
    required this.workspaceId,
    required this.itemId,
    required this.baseVersion,
    required this.question,
    required List<Uri> allowedSources,
    Map<String, String> sourceAttributions = const {},
    required this.deadline,
    required this.maxToolCalls,
    required this.requiredEvidence,
    required this.revocationGeneration,
    this.state = ResearchState.queued,
  }) : allowedSources = List.unmodifiable(allowedSources),
       sourceAttributions = Map.unmodifiable(sourceAttributions);

  final String assignmentId, workspaceId, itemId, question;
  final String? baseVersion;
  final List<Uri> allowedSources;
  final Map<String, String> sourceAttributions;
  final DateTime deadline;
  final int maxToolCalls, requiredEvidence, revocationGeneration;
  final ResearchState state;
  List<String> get privacyLimits => const [
    'public_exact_urls',
    'no_accounts',
    'no_chat_history',
  ];

  bool shouldDelegate({
    required bool policyAllows,
    required bool independent,
    required bool alreadyAnswered,
    required String justification,
    required DateTime now,
  }) {
    final canonicalSources = {
      for (final url in allowedSources)
        if (normalizePublicLink(url.toString())?.canonicalUrl
            case final canonical?)
          canonical,
    };
    return policyAllows &&
        independent &&
        !alreadyAnswered &&
        justification.trim().isNotEmpty &&
        question.trim().isNotEmpty &&
        deadline.isAfter(now) &&
        maxToolCalls >= requiredEvidence &&
        maxToolCalls <= 8 &&
        requiredEvidence >= 2 &&
        canonicalSources.length >= requiredEvidence &&
        allowedSources.length <= 8 &&
        allowedSources.every(
          (url) => normalizePublicLink(url.toString())?.eligible == true,
        );
  }

  Data toJson() => {
    'assignmentId': assignmentId,
    'workspaceId': workspaceId,
    'itemId': itemId,
    'baseVersion': baseVersion,
    'question': question,
    'allowedSources': allowedSources.map((u) => u.toString()).toList(),
    'sourceAttributions': sourceAttributions,
    'deadline': deadline.toIso8601String(),
    'maxToolCalls': maxToolCalls,
    'privacyLimits': privacyLimits,
    'requiredEvidence': requiredEvidence,
    'revocationGeneration': revocationGeneration,
    'state': state.name,
  };
}

class ResearchEvidenceHandoff {
  const ResearchEvidenceHandoff({
    required this.assignmentId,
    required this.sourceLinks,
    required this.publicationDates,
    required this.observationDates,
    required this.observations,
    required this.uncertainty,
    required this.conflictingEvidence,
    required this.recommendation,
    required this.stopReason,
    this.sourcesIndependent = false,
    this.independenceReason = 'Source independence is not established.',
  });

  final String assignmentId, uncertainty, recommendation, stopReason;
  final List<String> sourceLinks,
      observationDates,
      observations,
      conflictingEvidence;
  final List<String?> publicationDates;
  final bool sourcesIndependent;
  final String independenceReason;

  Data toJson() => {
    'assignmentId': assignmentId,
    'sourceLinks': sourceLinks,
    'publicationDates': publicationDates,
    'observationDates': observationDates,
    'observations': observations,
    'uncertainty': uncertainty,
    'conflictingEvidence': conflictingEvidence,
    'sourcesIndependent': sourcesIndependent,
    'independenceReason': independenceReason,
    'recommendation': recommendation,
    'stopReason': stopReason,
  };
}
