import 'memory_meaning.dart';
import 'proactive.dart';
import 'workspace.dart';

/// The optional founder check-in: one short question or grounded idea at the
/// time the creator chose. Off until they turn it on. It never makes up an
/// event and never publishes.
extension FounderCheckIn on Workspace {
  static const _wait = Duration(hours: 2);

  void setCheckIn({bool? on, int? time, int? every, bool? draftWhenQuiet}) {
    if (on != null) data['ideaPrompt'] = on;
    if (time != null) founderCheckIn['time'] = time.clamp(0, 24 * 60 - 1);
    if (every != null) founderCheckIn['every'] = every.clamp(1, 30);
    if (draftWhenQuiet != null) data['privateDraftRule'] = draftWhenQuiet;
    save();
  }

  /// The topic the creator allowed the check-in to look up when they do not
  /// answer. Null when they did not allow it.
  Data? get checkInResearch => rows('creatorSchedules').where((r) => r['kind'] == 'monitor' && r['cadence'] == 'check_in' && r['enabled'] == true).firstOrNull;

  void skipCheckIn(DateTime time) {
    // After today's check-in, "skip" means the next one.
    founderCheckIn['skip'] = data['ideaPromptShownDate'] == day(time) ? day(time.add(Duration(days: checkInEvery))) : day(time);
    founderCheckIn.remove('waiting');
    save();
  }

  void pauseCheckIn({DateTime? until}) {
    founderCheckIn.remove('waiting');
    pauseAutomation('evening', until: until);
    save();
  }

  void resumeCheckIn() {
    resumeAutomation('evening');
    founderCheckIn.remove('skip');
    save();
  }

  /// Decisions already waiting for the creator. A full desk gets no new ask.
  int get waitingOnCreator => approvals.where((a) => a['status'] == 'pending').length +
      rows('goals').where((g) => g['status'] == 'waiting_for_owner' || g['status'] == 'needs_input').length;

  /// Marks the time as passed for a day that began after it.
  void passCheckIn(DateTime time) {
    if (time.hour * 60 + time.minute >= checkInTime) data['ideaPromptShownDate'] = day(time);
  }

  bool checkInIfDue(DateTime time) {
    if (time.hour * 60 + time.minute < checkInTime) return false;
    final today = day(time);
    final shown = '${data['ideaPromptShownDate'] ?? ''}';
    if (shown == today) return false;
    final last = DateTime.tryParse('${founderCheckIn['last'] ?? ''}');
    if (last != null && DateTime(time.year, time.month, time.day).difference(DateTime(last.year, last.month, last.day)).inHours < checkInEvery * 24 - 2) return false;
    if (founderCheckIn['skip'] == today) {
      data['ideaPromptShownDate'] = today;
      founderCheckIn.remove('skip');
      logAutomation('evening', occurrence: today, at: time, trigger: 'You asked to skip this one.', checked: 'Nothing.', changed: 'Nothing.', outcome: 'skipped');
      save();
      return false;
    }
    if (waitingOnCreator >= 5) {
      data['ideaPromptShownDate'] = today;
      logAutomation('evening', occurrence: today, at: time, trigger: 'The time you chose.', checked: '$waitingOnCreator decisions already wait for you.', changed: 'Nothing. No new question was added.', outcome: 'skipped');
      save();
      return false;
    }
    refreshIdeas(at: time);
    final told = (founderCheckIn['told'] ??= <String, dynamic>{}) as Map;
    told.removeWhere((_, at) => time.difference(DateTime.tryParse('$at') ?? time).inDays >= 14);
    String mark(Data i) => contentHash(clean('${i['title']}').toLowerCase());
    final idea = openIdeas.where((i) => ProactiveOps.evidenceKinds.contains(i['kind']) && !told.containsKey(mark(i))).firstOrNull;
    // The same open question is not asked again while it has no answer.
    final asked = DateTime.tryParse('${founderCheckIn['asked'] ?? ''}');
    final answered = asked == null || messages('home').any((m) => m['me'] == true && DateTime.tryParse('${m['at']}')?.isAfter(asked) == true);
    if (idea == null && !answered && time.difference(asked).inHours < 71) {
      data['ideaPromptShownDate'] = today;
      logAutomation('evening', occurrence: today, at: time, trigger: 'The time you chose.', checked: 'No new idea, and the last question has no answer yet.', changed: 'Nothing.', outcome: 'skipped');
      save();
      return false;
    }
    data['ideaPromptShownDate'] = today;
    founderCheckIn['last'] = time.toIso8601String();
    if (idea != null) {
      told[mark(idea)] = time.toIso8601String();
    } else {
      founderCheckIn['asked'] = time.toIso8601String();
    }
    add(
      'home',
      idea != null
          ? '**Idea for today:** ${idea["title"]}\n\n${idea["reason"]}\n\nNothing was drafted or posted. Say skip or pause to stop these ideas.'
          : 'What is one real thing from today worth sharing? Tell me in a line and I will draft privately from it. '
                'Nothing was drafted or posted. Say skip or pause to stop this prompt.',
      source: 'Creator manager',
      origin: 'local',
      state: 'local',
    )['at'] = time.toIso8601String();
    if (privateDraftRule || checkInResearch != null) founderCheckIn['waiting'] = time.toIso8601String();
    logAutomation(
      'evening',
      occurrence: today,
      at: time,
      trigger: 'The first check after ${clockLabel(checkInTime)} today.',
      checked: idea != null
          ? 'Open ideas that rest on a record: ${idea["kind"]}.'
          : 'No idea with a record behind it. Profile goals were not used as an event.',
      changed: 'Added one message to Main chat. Nothing was drafted or posted.',
      owner: idea != null ? 'Only you can say whether the idea is worth doing.' : 'Only you know what happened today.',
    );
    save();
    return true;
  }

  /// Nobody answered and the creator allowed it: one private draft from work
  /// that is on record, in the creator's own words. Nothing otherwise.
  bool draftAfterSilence(DateTime time) {
    final since = DateTime.tryParse('${founderCheckIn['waiting'] ?? ''}');
    if (since == null || !privateDraftRule && checkInResearch == null || time.difference(since) < _wait) return false;
    founderCheckIn.remove('waiting');
    if (time.difference(since) > const Duration(hours: 12) ||
        messages('home').any((m) => m['me'] == true && DateTime.tryParse('${m['at']}')?.isAfter(since) == true)) {
      save();
      return false;
    }
    if (checkInResearch != null) founderCheckIn['lookUp'] = true;
    if (!privateDraftRule) {
      save();
      return false;
    }
    // Only details the creator cleared for sharing. A private capture stays one.
    String cleared(Data c) {
      final details = (c['approvedDetails'] as List? ?? const []).join('. ').trim();
      return details.isNotEmpty ? details : c['privacy'] == 'private' ? '' : '${c['story'] ?? ''}'.trim();
    }

    final fact = captures.where((c) {
      final text = cleared(c), at = DateTime.tryParse('${c['createdAt']}');
      return text.isNotEmpty &&
          at != null &&
          time.difference(at).inDays <= 30 &&
          !keepPrivateCue.hasMatch(text) &&
          !containsProtectedContent(text) &&
          !carriesForgotten(text) &&
          knownStory(text, projectId: c['projectId']?.toString()) == null;
    }).firstOrNull;
    if (fact == null) {
      logAutomation('evening', occurrence: '${day(time)} draft', at: time, trigger: 'You did not answer the check-in.', checked: 'Stories from the last month that you cleared for sharing.', changed: 'Nothing. No unused story is on record.', outcome: 'skipped');
      save();
      return false;
    }
    final story = cleared(fact);
    saveDrafts(source: story, drafts: {'X': clip(story, 280)}, origin: 'Founder check-in', key: 'home', projectId: fact['projectId']?.toString());
    logAutomation('evening', occurrence: '${day(time)} draft', at: time, trigger: 'You did not answer the check-in.', checked: 'One story you saved earlier.', changed: 'Saved one private draft in your own words. Nothing was posted.', owner: 'Only you can decide to use it.');
    save();
    return true;
  }
}
