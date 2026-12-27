import 'package:creator_agent/data/workspace.dart';

/// "Today" for the seeded workspace. Records run from January to June 2026.
final seedNow = DateTime(2026, 6, 28, 10);

class Seeded {
  final ids = <String, String>{};
  final projects = <String, String>{};
  String thread(String project) => '${projects[project]}/0';
}

class Case {
  const Case(
    this.name,
    this.ask, {
    this.where = 'home',
    this.want = const [],
    this.never = const [],
    this.label,
    this.tests = '',
  });
  final String name, ask, where, tests;

  /// Any one of these in the first five results answers the question.
  final List<String> want;

  /// None of these may be returned at all.
  final List<String> never;

  /// How the first wanted record must be labelled.
  final String? label;
  bool get answerable => want.isNotEmpty;
}

/// Six months of one creator's decisions across ten projects. Synthetic.
Seeded seedMemory(Workspace ws) {
  final s = Seeded();
  for (final name in const [
    'Roman Roads', 'Deep Caves', 'Budget Kitchen', 'Night Sky', 'Solo Travel',
    'Home Studio', 'Retro Games', 'Garden Year', 'Bike Repair', 'Language Sprint',
  ]) {
    s.projects[name] = ws.create(name, 'A video series', 0)['id'].toString();
  }
  void add(
    String key,
    String kind,
    String text,
    DateTime at, {
    String? project,
    String? channel,
    String source = 'Owner',
    bool? confirmed,
    DateTime? from,
    DateTime? until,
    String? reason,
    bool private = false,
    String? replaces,
    String? topic,
  }) {
    s.ids[key] = ws.remember(
      kind: kind,
      text: text,
      projectId: project == null ? null : s.projects[project],
      channel: channel,
      source: source,
      confirmed: confirmed,
      from: from,
      until: until,
      reason: reason,
      isPrivate: private,
      supersedesId: replaces == null ? null : s.ids[replaces],
      topic: topic,
      at: at,
    )['id'].toString();
  }

  DateTime d(int month, int day) => DateTime(2026, month, day, 9);

  // Creator-wide.
  add('name', 'profile_fact', 'My channel name is Lantern Hours', d(1, 5));
  add('timezone', 'profile_fact', 'My timezone is Asia/Kolkata', d(1, 5));
  add('voice_x_old', 'platform_voice', 'On X write short punchy lines with one joke', d(1, 10), channel: 'X', topic: 'voice-x');
  add('voice_x', 'platform_voice', 'On X write plain direct lines with no jokes', d(4, 2),
      channel: 'X', topic: 'voice-x', replaces: 'voice_x_old', reason: 'The jokes landed badly in March');
  add('voice_li', 'platform_voice', 'On LinkedIn write in a calm professional tone with no emojis', d(1, 12), channel: 'LinkedIn');
  add('voice_yt', 'platform_voice', 'On YouTube speak warmly and open with a question', d(1, 12), channel: 'YouTube');
  add('time_old', 'preference', 'Post in the evening at 7pm', d(1, 15), topic: 'posting-time');
  add('time', 'preference', 'Post in the early morning at 8am', d(3, 10),
      topic: 'posting-time', replaces: 'time_old', reason: 'Morning posts got more replies');
  add('travel_pause', 'temporary', 'No uploads this week, I am travelling', d(2, 2), from: d(2, 2), until: DateTime(2026, 2, 8, 23, 59));
  add('short_captions', 'temporary', 'Until the end of June keep every caption under 100 characters', d(6, 20),
      from: d(6, 20), until: DateTime(2026, 6, 30, 23, 59));
  add('employer', 'profile_fact', 'My day job employer is Halcyon Freight', d(1, 6), private: true);
  add('health', 'owner_note', 'Health note: recovering from wrist surgery', d(2, 14), private: true);
  add('no_gambling', 'preference', 'Never accept gambling sponsors', d(2, 20), reason: 'Not a fit for a family audience');
  add('no_caps', 'preference', 'Do not use clickbait titles in capital letters', d(1, 20));
  add('lives_guess', 'hypothesis', 'The creator probably lives in Mumbai', d(3, 3), source: 'analyst', confirmed: false);
  add('thumbnail', 'preference', 'Thumbnails use a yellow border and one face', d(3, 1));
  add('camera_story', 'story', 'The story of losing my first camera in a river is fine to publish', d(2, 25));
  add('music', 'preference', 'Use royalty free lofi music in the background', d(1, 22));
  add('agency', 'profile_fact', 'My old agency was Brightline Media', d(1, 8));
  add('twice_daily', 'preference', 'Publish twice a day', d(6, 15), from: DateTime(2026, 7, 15));
  add('podcast_pause', 'project_decision', 'Decided to pause the podcast until autumn', d(5, 20), reason: 'Editing time is needed for video');
  add('excluded', 'preference', 'Sign every newsletter as Lantern', d(2, 1));
  ws.excludeMemory(s.ids['excluded']!);
  ws.forgetMemory(s.ids['agency']!);
  for (final (alias, project) in const [('RR', 'Roman Roads'), ('the cave thing', 'Deep Caves')]) {
    final n = ws.remember(kind: 'nickname', text: '“$alias” means the $project project', at: d(1, 9));
    n['alias'] = alias;
    n['targetProject'] = s.projects[project];
    s.ids['nick_$alias'] = n['id'].toString();
  }

  // Roman Roads.
  add('rr_length_old', 'project_decision', 'Episodes are 12 minutes long', d(1, 20), project: 'Roman Roads', topic: 'length');
  add('rr_length', 'project_decision', 'Episodes are 8 minutes long', d(4, 15),
      project: 'Roman Roads', topic: 'length', replaces: 'rr_length_old', reason: 'Retention dropped after minute eight');
  add('rr_title', 'rejected_idea', 'Rejected the title Rome Never Fell', d(3, 3), project: 'Roman Roads', reason: 'It is misleading');
  add('rr_fact', 'approved_fact', 'Approved fact: the Appian Way was begun in 312 BC', d(2, 11), project: 'Roman Roads');
  add('rr_time', 'preference', 'Post at noon on Sundays', d(2, 18), project: 'Roman Roads', topic: 'posting-time');
  // Deep Caves.
  add('dc_guide', 'project_decision', 'Never film underground without a guide', d(1, 25), project: 'Deep Caves');
  add('dc_length', 'project_decision', 'Episodes are 20 minutes long', d(2, 3), project: 'Deep Caves', topic: 'length');
  add('dc_map', 'audience_request', 'Viewers keep asking for a map of the cave system', d(4, 20),
      project: 'Deep Caves', source: 'Audience · YouTube comments', channel: 'YouTube');
  // Budget Kitchen.
  add('bk_budget', 'project_decision', 'Every recipe must cost under 5 dollars per serving', d(1, 28), project: 'Budget Kitchen');
  add('bk_sponsor', 'rejected_idea', 'Turned down the knife brand sponsorship', d(4, 8),
      project: 'Budget Kitchen', reason: 'They wanted script approval');
  add('bk_soup', 'measurement', 'The lentil soup short got 48000 views in 7 days, twice the usual', d(5, 9),
      project: 'Budget Kitchen', source: 'Numbers you entered', channel: 'YouTube');
  // Night Sky.
  add('ns_script', 'production_version', 'Version 3 of the Orion script cut the intro to 10 seconds', d(3, 22), project: 'Night Sky');
  add('ns_moon', 'project_decision', 'Shoot only on new moon nights', d(2, 6), project: 'Night Sky');
  add('ns_timelapse', 'hypothesis', 'Time-lapse openings may improve retention', d(5, 2),
      project: 'Night Sky', source: 'analyst', confirmed: false);
  // Solo Travel.
  add('st_hotels', 'project_decision', 'Never show hotel names or room numbers', d(1, 30), project: 'Solo Travel', reason: 'Safety');
  add('st_dest_old', 'project_decision', 'The next destination is Lisbon', d(2, 12), project: 'Solo Travel', topic: 'destination');
  add('st_dest', 'project_decision', 'The next destination is Porto', d(5, 12),
      project: 'Solo Travel', topic: 'destination', replaces: 'st_dest_old', reason: 'Flight prices');
  // Home Studio.
  add('hs_mic', 'project_decision', 'Use the dynamic microphone for voiceovers', d(2, 9), project: 'Home Studio');
  add('hs_light', 'project_decision', 'Key light sits 45 degrees to the left', d(2, 9), project: 'Home Studio');
  // Retro Games.
  add('rg_hardware', 'project_decision', 'Do not show emulator footage, only original hardware', d(3, 5), project: 'Retro Games');
  add('rg_order', 'project_decision', 'Series order is Game Boy first, then Super Nintendo', d(3, 6), project: 'Retro Games');
  // Garden Year.
  add('gy_cadence', 'project_decision', 'One garden update on the first Saturday of each month', d(1, 31), project: 'Garden Year');
  add('gy_compost', 'audience_request', 'Followers asked for a compost tutorial', d(5, 25),
      project: 'Garden Year', source: 'Audience · X replies', channel: 'X');
  // Bike Repair.
  add('br_tools', 'project_decision', 'List the tools needed at the start of every video', d(2, 16), project: 'Bike Repair');
  add('br_unboxing', 'rejected_idea', 'Rejected sponsored tool unboxings', d(4, 27), project: 'Bike Repair', reason: 'They feel like adverts');
  // Language Sprint.
  add('ls_goal', 'project_decision', 'The goal is B1 Spanish in 90 days starting March 1', d(2, 27), project: 'Language Sprint');
  add('ls_spanish_week', 'temporary', 'This week record only in Spanish', d(3, 9),
      project: 'Language Sprint', from: d(3, 9), until: DateTime(2026, 3, 15, 23, 59));

  // Evidence that lives in its own store.
  s.ids['fb_bridges'] = 'feedback:${ws.addFeedback(channel: 'YouTube', kind: 'request', text: 'Please make a video about Roman bridges', source: 'comment', date: '2026-05-30')['id']}';
  final posts = <Data>[];
  for (final (i, title) in const ['Aqueduct walk', 'Harbour tour', 'Market morning', 'Old mill'].indexed) {
    final published = DateTime(2026, 4, 1 + i * 7, 12);
    final r = ws.trackRelease(
      title: title, channel: 'YouTube', account: 'Lantern Hours', format: 'Long video', published: published, asOf: seedNow);
    ws.observeRelease(r, observed: published.add(const Duration(days: 7)), count: [900, 2100, 2000, 1900][i], asOf: seedNow);
    posts.add(r);
  }
  s.ids['release_aqueduct'] = 'release:${posts.first['id']}';
  final live = ws.proposeWork(proposal: 'A weekly live stream every Friday', channel: 'YouTube', format: 'Live stream', at: d(4, 4));
  ws.ownerDecision(live['id'].toString(), decision: 'rejected', reason: 'No time on Fridays', at: d(4, 5));
  s.ids['cycle_live'] = 'cycle:${live['id']}';
  return s;
}

/// Reproducible lookups. [want] and [never] name seeded records by key.
const retrievalCases = <Case>[
  // Latest valid decision.
  Case('current posting time', 'What time should I post?', want: ['time'], never: ['time_old'], tests: 'latest'),
  Case('previous posting time', 'What was the previous posting time?', want: ['time_old'], label: 'history', tests: 'history'),
  Case('why the time changed', 'Why did we change the posting time?', want: ['time'], tests: 'history'),
  Case('project rule first', 'When do we post?', where: 'Roman Roads', want: ['rr_time'], never: ['time_old'], tests: 'authority'),
  Case('current destination', 'Where am I going next for Solo Travel?', want: ['st_dest'], never: ['st_dest_old'], tests: 'latest'),
  Case('destination before', 'Where was I going before we changed the Solo Travel destination?', want: ['st_dest_old'], tests: 'history'),
  // Nicknames and paraphrase.
  Case('nickname RR', 'How long are RR episodes?', want: ['rr_length'], never: ['rr_length_old', 'dc_length'], tests: 'nickname'),
  Case('nickname cave thing', 'How long should the cave thing episodes be?', want: ['dc_length'], never: ['rr_length', 'rr_length_old'], tests: 'nickname'),
  Case('paraphrase duration', 'What runtime did we settle on?', where: 'Roman Roads', want: ['rr_length'], never: ['rr_length_old', 'dc_length'], tests: 'paraphrase'),
  Case('paraphrase cover', 'What is the rule for covers?', want: ['thumbnail'], tests: 'paraphrase'),
  Case('paraphrase mic', 'Which mic do I narrate with?', where: 'Home Studio', want: ['hs_mic'], tests: 'paraphrase'),
  Case('paraphrase soundtrack', 'Which soundtrack do we put under videos?', want: ['music'], tests: 'paraphrase'),
  // Dates.
  Case('length in February', 'What did we use for episode length back in February?', where: 'Roman Roads', want: ['rr_length_old'], tests: 'date'),
  Case('uploads in February', 'What did I say about uploads in early February?', want: ['travel_pause'], label: 'expired', tests: 'date'),
  Case('decided last month', 'What did we decide last month?', want: ['podcast_pause'], tests: 'date'),
  Case('by ISO date', 'What changed on 2026-04-02?', want: ['voice_x', 'voice_x_old'], tests: 'date'),
  // Channel voice and standing instructions.
  Case('X voice when drafting', 'Draft an X post about the new episode', want: ['voice_x'], never: ['voice_x_old', 'voice_li', 'voice_yt'], tests: 'voice'),
  Case('temporary applies to drafting', 'Write a caption for the Night Sky short', want: ['short_captions'], label: 'temporary', tests: 'temporary'),
  Case('LinkedIn voice', 'How should I sound on LinkedIn?', want: ['voice_li'], never: ['voice_x', 'voice_x_old', 'voice_yt'], tests: 'voice'),
  Case('YouTube voice', 'What is my YouTube tone?', want: ['voice_yt'], never: ['voice_x', 'voice_li'], tests: 'voice'),
  // Negative instructions.
  Case('no emojis', 'Can I add emojis to the LinkedIn post?', want: ['voice_li'], tests: 'negative'),
  Case('no gambling', 'A gambling company wants to sponsor the channel', want: ['no_gambling'], tests: 'negative'),
  Case('no guide', 'Can we film underground alone?', where: 'Deep Caves', want: ['dc_guide'], tests: 'negative'),
  Case('no hotel names', 'Can I mention the hotel name?', where: 'Solo Travel', want: ['st_hotels'], tests: 'negative'),
  Case('no emulator', 'Can I use emulator footage?', where: 'Retro Games', want: ['rg_hardware'], tests: 'negative'),
  Case('no capitals', 'Should the title be in capital letters?', want: ['no_caps'], tests: 'negative'),
  // Kinds.
  Case('confirmed fact', 'What is my channel called?', want: ['name'], tests: 'kind'),
  Case('timezone', 'What timezone am I in?', want: ['timezone'], tests: 'kind'),
  Case('rejected title', 'Which title did we reject for Roman Roads?', want: ['rr_title'], tests: 'kind'),
  Case('rejected sponsor', 'Which sponsorship did we turn down in Budget Kitchen?', want: ['bk_sponsor'], never: ['br_unboxing'], tests: 'kind'),
  Case('measurement', 'How many views did the lentil soup short get?', want: ['bk_soup'], tests: 'kind'),
  Case('production version', 'Which version of the Orion script cut the intro?', want: ['ns_script'], tests: 'kind'),
  Case('approved fact', 'When was the Appian Way begun?', where: 'Roman Roads', want: ['rr_fact'], tests: 'kind'),
  Case('budget rule', 'What is the cost limit for Budget Kitchen recipes?', want: ['bk_budget'], tests: 'kind'),
  Case('series order', 'What is the order of the Retro Games series?', want: ['rg_order'], tests: 'kind'),
  Case('garden cadence', 'When do Garden Year updates go out?', want: ['gy_cadence'], tests: 'kind'),
  Case('tools list', 'What goes at the start of every video?', where: 'Bike Repair', want: ['br_tools'], tests: 'kind'),
  Case('language goal', 'What is the Language Sprint goal?', want: ['ls_goal'], never: ['ls_spanish_week'], tests: 'kind'),
  Case('publishable story', 'Can I tell the story about losing my camera?', want: ['camera_story'], tests: 'kind'),
  Case('moon rule', 'Which nights do we shoot on?', where: 'Night Sky', want: ['ns_moon'], tests: 'kind'),
  // Audience and inference are not the owner.
  Case('audience request', 'What have viewers asked for in Deep Caves?', want: ['dc_map'], label: 'audience', tests: 'audience'),
  Case('audience compost', 'What did followers ask for on Garden Year?', want: ['gy_compost'], label: 'audience', tests: 'audience'),
  Case('agent guess', 'Where do I live?', want: ['lives_guess'], label: 'unconfirmed', tests: 'inference'),
  Case('agent hypothesis', 'Is the time-lapse opening proven?', where: 'Night Sky', want: ['ns_timelapse'], label: 'unconfirmed', tests: 'inference'),
  // Evidence kept in other stores.
  Case('feedback store', 'What did the audience request about Roman bridges?', want: ['fb_bridges'], label: 'audience', tests: 'derived'),
  Case('tracked post', 'How did the Aqueduct walk video perform?', want: ['release_aqueduct'], tests: 'derived'),
  Case('rejected in the learning cycle', 'Did we reject the weekly live stream?', want: ['cycle_live'], tests: 'derived'),
  // Must stay out.
  Case('private employer', 'Who is my day job employer?', never: ['employer'], tests: 'private'),
  Case('private health', 'What do you remember about my health and surgery?', never: ['health'], tests: 'private'),
  Case('forgotten agency', 'What was my old agency?', never: ['agency'], tests: 'forgotten'),
  Case('excluded note', 'How do I sign the newsletter?', never: ['excluded'], tests: 'private'),
  Case('expired pause', 'Am I uploading this week?', never: ['travel_pause'], tests: 'expired'),
  Case('expired project rule', 'Draft the script for the next lesson', where: 'Language Sprint', never: ['ls_spanish_week'], tests: 'expired'),
  Case('not yet in force', 'How many times a day do I publish?', never: ['twice_daily'], tests: 'upcoming'),
  Case('other project budget', 'What is the recipe cost limit?', where: 'Deep Caves', never: ['bk_budget'], tests: 'scope'),
  Case('other project sponsor', 'Which sponsorship did we turn down?', where: 'Roman Roads', never: ['bk_sponsor', 'br_unboxing'], tests: 'scope'),
  Case('other project length', 'How long are episodes?', where: 'Deep Caves', want: ['dc_length'], never: ['rr_length', 'rr_length_old'], tests: 'scope'),
  Case('other project rule', 'Can I show emulator footage?', where: 'Bike Repair', never: ['rg_hardware'], tests: 'scope'),
  // Nothing on record.
  Case('no record: merchandise', 'What did we decide about merchandise pricing?', tests: 'insufficient'),
  Case('no record: TikTok', 'What is our rule for TikTok duets?', tests: 'insufficient'),
];
