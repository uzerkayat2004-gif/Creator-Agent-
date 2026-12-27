import 'workspace.dart';

/// Local proactive manager: ideas, capacity, next moves, and greeting briefs.
/// Suggestions never publish. Research tools can refresh trend notes later.
extension ProactiveOps on Workspace {
  List<Data> get ideas => rows('ideas');

  /// Ideas that rest on something recorded: an audience request, a saved
  /// lesson, a comparable or a verified result. A profile goal is guidance only.
  static const evidenceKinds = {'audience', 'memory', 'comparable', 'trend', 'experiment', 'verified'};

  /// Open ideas, those with a record behind them first.
  List<Data> get openIdeas {
    final open = ideas.where((i) => i['status'] == 'open' || i['status'] == 'saved').toList();
    return [...open.where((i) => evidenceKinds.contains(i['kind'])), ...open.where((i) => !evidenceKinds.contains(i['kind']))];
  }

  int get priorityProjectCount =>
      active.where((p) => p['backlog'] != true).length;

  Data addIdea({
    required String title,
    required String reason,
    String kind = 'hypothesis',
    String channel = 'YouTube',
    String? projectId,
    String source = 'Creator manager',
  }) {
    final cleaned = clean(title);
    final existing = ideas
        .where(
          (i) =>
              i['status'] != 'dismissed' &&
              clean(i['title'].toString()).toLowerCase() ==
                  cleaned.toLowerCase(),
        )
        .firstOrNull;
    if (existing != null) return existing;
    final record = <String, dynamic>{
      'id': id(),
      'title': cleaned,
      'reason': clean(reason),
      'kind': kind,
      'channel': channel,
      'projectId': ?projectId,
      'status': 'open',
      'source': source,
      'createdAt': now(),
    };
    ideas.insert(0, record);
    recordAudit(
      actor: source,
      projectId: projectId,
      action: 'idea_suggested',
      outcome: 'ok',
      detail: clip(cleaned, 80),
    );
    return record;
  }

  Data? ideaById(String ideaId) =>
      ideas.where((i) => i['id'] == ideaId).firstOrNull;

  void setIdeaStatus(String ideaId, String status, {String? note}) {
    final idea = ideaById(ideaId);
    if (idea == null) return;
    idea['status'] = status;
    idea['updatedAt'] = now();
    if (note != null && note.trim().isNotEmpty) {
      idea['note'] = clean(note);
    }
    recordAudit(
      actor: 'creator',
      action: 'idea_$status',
      outcome: 'ok',
      detail: clip(idea['title'].toString(), 80),
    );
  }

  /// Build local idea cards from goals, memory, pending work, and stored results.
  List<Data> refreshIdeas({DateTime? at}) {
    final time = at ?? DateTime.now();
    final created = <Data>[];
    // A dismissed idea returns only when what it rests on has changed, not
    // when the same suggestion is worded another way.
    Data suggest({
      required String title,
      required String reason,
      required String kind,
      required String cause,
      String channel = 'YouTube',
      String? projectId,
    }) =>
        ideas.where((i) => i['status'] == 'dismissed' && (i['cause'] == cause || i['title'] == clean(title) && i['reason'] == clean(reason))).firstOrNull ??
        (addIdea(title: title, reason: reason, kind: kind, channel: channel, projectId: projectId)..['cause'] ??= cause);
    final founder = (profile['founder'] ?? '').toString().trim();
    final youtube = (profile['youtube'] ?? '').toString().trim();
    final voice = (profile['voice'] ?? '').toString().trim();

    if (youtube.isNotEmpty) {
      created.add(
        suggest(
          title: 'Next history Short from your YouTube goal',
          reason:
              'Your YouTube goal is “${clip(youtube, 90)}”. Pick one checked story and stop at the deliverable you chose.',
          cause: 'goal:youtube:${contentHash(youtube.toLowerCase())}',
          kind: 'goal',
          channel: 'YouTube',
        ),
      );
    }
    if (founder.isNotEmpty) {
      created.add(
        suggest(
          title: 'Founder post from a real recent decision',
          reason:
              'Your X/LinkedIn goal is “${clip(founder, 90)}”. Use one confirmed fact, then write distinct X and LinkedIn drafts.',
          cause: 'goal:founder:${contentHash(founder.toLowerCase())}',
          kind: 'goal',
          channel: 'X',
        ),
      );
    }

    for (final p in active.take(4)) {
      final st = Workspace.status(p);
      if (st == 'Planning') {
        created.add(
          suggest(
            title: 'Plan the first milestone for ${p["name"]}',
            reason:
                '${p["name"]} is still Planning. Add one milestone or ask the project manager for a plan.',
            cause: 'project:${p["id"]}:planning',
            kind: 'next_move',
            channel: kinds[p['kind'] as int],
            projectId: p['id'].toString(),
          ),
        );
      } else {
        created.add(
          suggest(
            title: 'Finish the next step in ${p["name"]}',
            reason: '${p["name"]} is $st. $pendingFocus',
            cause: 'project:${p["id"]}:$st',
            kind: 'next_move',
            projectId: p['id'].toString(),
          ),
        );
      }
    }

    final openFeedback = feedbackItems.where((f) => f['status'] == 'open');
    for (final f in openFeedback.take(2)) {
      created.add(
        suggest(
          title: 'Answer a ${f["channel"]} audience ${f["kind"]}',
          reason: clip(f['text'].toString(), 140),
          cause: 'feedback:${f["id"]}',
          kind: 'audience',
          channel: f['channel'].toString(),
        ),
      );
    }

    final lessons = searchMemory(query: '', includePrivate: false)
        .where((m) => m['category'] == 'lesson')
        .take(2);
    for (final lesson in lessons) {
      created.add(
        suggest(
          title: 'Reuse a lesson that already worked',
          reason: clip(lesson['text'].toString(), 140),
          cause: 'memory:${lesson["id"]}',
          kind: 'memory',
        ),
      );
    }

    if (voice.isNotEmpty && rows('posts').isEmpty) {
      created.add(
        suggest(
          title: 'Write the first draft in your saved voice',
          reason: 'Voice preference: ${clip(voice, 100)}',
          cause: 'voice:${contentHash(voice.toLowerCase())}',
          kind: 'preference',
        ),
      );
    }

    if (priorityProjectCount >= 3) {
      created.add(
        suggest(
          title: 'Keep a fourth idea in the quiet backlog',
          reason:
              'Three priority projects are already active. Save new work as backlog until one ships.',
          cause: 'capacity',
          kind: 'capacity',
        ),
      );
    }

    data['ideasRefreshedAt'] = time.toIso8601String();
    return created;
  }

  String capacityNote() {
    if (priorityProjectCount < 3) {
      return '$priorityProjectCount priority project${priorityProjectCount == 1 ? "" : "s"} active.';
    }
    return 'Three priority projects are active. New work stays in the quiet backlog until one finishes.';
  }

  /// Accepting twice opens the same project.
  ({Data? project, String? refused}) acceptIdea(Data idea) {
    final linked = find(idea['acceptedProject']);
    if (linked != null) return (project: linked, refused: null);
    final title = '${idea['title']}';
    final verdict = evaluateIdeaAngle(title, ideaId: '${idea['id']}');
    if (verdict['rejected'] == true) {
      save();
      return (project: null, refused: '${verdict['reason']}');
    }
    final social = idea['channel'] == 'X' || idea['channel'] == 'LinkedIn';
    final made = create(title, '${idea['reason']}', social ? 1 : 0);
    idea['acceptedProject'] = made['id'];
    setIdeaStatus('${idea['id']}', 'accepted');
    save();
    return (project: made, refused: null);
  }

  /// R32: refuse a launch angle that repeats a recent post or open idea.
  Data evaluateIdeaAngle(String title, {String reason = '', String? ideaId}) {
    final cleaned = clean(title);
    String? hit = repeated(cleaned);
    if (hit == null) {
      for (final idea in ideas.where((i) => i['status'] != 'dismissed' && i['id'] != ideaId)) {
        if (clean(idea['title'].toString()).toLowerCase() == cleaned.toLowerCase()) {
          hit = idea['title'].toString();
          break;
        }
      }
    }
    if (hit == null) {
      for (final project in active) {
        final name = project['name'].toString();
        if (cleaned.toLowerCase().contains(name.toLowerCase()) &&
            repeated('$name ${project["goal"]}') != null) {
          hit = name;
          break;
        }
      }
    }
    if (hit != null) {
      final idea = addIdea(
        title: cleaned,
        reason: reason.isEmpty ? 'Repeated launch angle.' : reason,
        kind: 'rejected',
      );
      setIdeaStatus(
        idea['id'].toString(),
        'dismissed',
        note: 'Rejected as a repetitive angle of “$hit”.',
      );
      recordAudit(
        actor: 'creator',
        action: 'idea_rejected_repetitive',
        outcome: 'rejected',
        detail: cleaned,
      );
      return {
        'ok': false,
        'rejected': true,
        'reason': 'This launch angle repeats “$hit”. Pick a distinct angle.',
        'idea': idea,
      };
    }
    return {'ok': true, 'rejected': false};
  }
}
