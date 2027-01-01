import '../data/workspace.dart';
import '../engine/turn_evidence.dart';

/// The detailed run remains available in Activity. Never render an interim
/// model draft before privacy checks, research and claim checks finish.
bool visibleChatMessage(Data m) {
  if (m['briefPending'] == true || m['briefEmpty'] == true) return false;
  if (m['origin'] == 'system' && m['source'] == 'Project log') return false;
  if (m['me'] == true ||
      m['approvalId'] != null ||
      (m['signIns'] is List && (m['signIns'] as List).isNotEmpty)) {
    return true;
  }
  return m['state'] != 'sending' && m['state'] != 'streaming';
}

bool needsFreshAnswer(Data m) =>
    m['me'] != true &&
    m['state'] == 'complete' &&
    m['researchRepair'] != true &&
    m['researchRequest'] != null &&
    m['withheld'] is num &&
    (m['withheld'] as num) > 0 &&
    damagedResearchReply('${m['body'] ?? ''}');

String chatAnswer(Data m) {
  final text = '${m['body'] ?? ''}';
  if (m['me'] == true) return text;
  if (needsFreshAnswer(m)) {
    return 'This earlier reply was cut off during verification. Run a fresh search for a complete answer.';
  }
  if (m['state'] == 'streaming' || m['state'] == 'sending') return '';
  if (m['showReferences'] == true ||
      (m['researchRequest'] == null &&
          m['source'] != 'Morning brief' &&
          m['sourceCards'] == null)) {
    return text;
  }
  return text
      .replaceFirst(
        RegExp(
          r'^\s*#{1,5}\s+(?:sources|references|citations)\s*:?\s*$[\s\S]*',
          caseSensitive: false,
          multiLine: true,
        ),
        '',
      )
      .replaceAllMapped(
        RegExp(r'\[([^\]\n]+)\]\(https?://[^\s)]+\)'),
        (m) => m[1]!,
      )
      .trimRight();
}
