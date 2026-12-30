part of 'creator_ops.dart';

extension Learning on CreatorOps {
  String platformFor(String channel) =>
      destinationId(channel.split(' · ').first);
  String? guidance(String text, String scope) {
    final lower = text.toLowerCase();
    if (!RegExp(
      r'\b(post|draft|write|plan|script|video|brief|short|clip|reel)\b',
    ).hasMatch(lower))
      return null;
    final choices = <String>{};
    for (final j in jobs.where(
      (x) => x['scope'] == scope && x['state'] == 'reported',
    )) {
      final account = j['account'].toString().toLowerCase();
      if (!RegExp('(^|\\s)${RegExp.escape(account)}(\\s|\$)').hasMatch(lower) ||
          !RegExp('\\b${RegExp.escape(j['provider'])}\\b').hasMatch(lower))
        continue;
      final d = nextDecision(scope, j['account'], j['provider']);
      if (d != null) choices.add(d['opening']);
    }
    return choices.length == 1
        ? 'Creator-approved opening experiment for this account only. Current directions win. This gives no permission to act. ${choices.single}'
        : null;
  }

  static const destinations = {
    'x': 'https://x.com/compose/post',
    'linkedin': 'https://www.linkedin.com/feed/',
    'youtube': 'https://studio.youtube.com/',
    'instagram': 'https://www.instagram.com/',
    'tiktok': 'https://www.tiktok.com/upload',
  };
  static const fields = {
    'views',
    'impressions',
    'reach',
    'clicks',
    'watchSeconds',
    'completionPct',
    'retentionPct',
    'comments',
    'shares',
    'saves',
    'follows',
    'likes',
    'conversations',
    'revenue',
    'interactions',
  };
  static const windows = [24, 168, 672];
  void report(Data j, String link, DateTime published) {
    guard();
    _check(
      j['mode'] == 'manual' &&
          j['state'] == 'ready' &&
          j['approval'] == _signature(j) &&
          !held(j),
      'Only an approved manual handoff can record a link.',
    );
    check(j);
    safe(link);
    final u = Uri.tryParse(link.trim());
    final domain = switch (j['provider']) {
      'youtube' => 'youtube.com',
      'linkedin' => 'linkedin.com',
      'instagram' => 'instagram.com',
      'tiktok' => 'tiktok.com',
      'x' => 'x.com',
      _ => null,
    };
    _check(
      u != null &&
          u.scheme == 'https' &&
          !u.hasPort &&
          u.userInfo.isEmpty &&
          u.host.contains('.') &&
          u.path.length > 1 &&
          !u.hasFragment &&
          (domain == null ||
              [
                domain,
                'www.$domain',
                if (domain == 'youtube.com') 'youtu.be',
              ].contains(u.host)) &&
          (!u.hasQuery ||
              (domain == 'youtube.com' &&
                  RegExp(r'^v=[\w-]+$').hasMatch(u.query))),
      'Use the exact public HTTPS post link without tracking parameters.',
    );
    _check(
      !published.isAfter(clock) &&
          !published.isBefore(
            _time(j['at']).subtract(const Duration(minutes: 1)),
          ),
      'Check the publication time.',
    );
    final path = u!.path;
    final postId = switch (j['provider']) {
      'x' => RegExp(r'^/(?:\w+|i/web)/status/(\d+)/?$').firstMatch(path)?[1],
      'youtube' =>
        u.host == 'youtu.be'
            ? (RegExp(r'^/([\w-]+)/?$').firstMatch(path)?[1])
            : path == '/watch'
            ? u.queryParameters['v']
            : (RegExp(r'^/(?:shorts|live)/([\w-]+)/?$').firstMatch(path)?[1]),
      'instagram' => RegExp(
        r'^/(?:reel|p|tv)/([\w-]+)/?$',
      ).firstMatch(path)?[1],
      'linkedin' => RegExp(
        r'(?:activity[-:]|ugcPost:|share:)(\d+)',
      ).firstMatch(path)?[1],
      'tiktok' => RegExp(r'^/@[^/]+/video/(\d+)/?$').firstMatch(path)?[1],
      _ => u.toString(),
    };
    _check(
      postId != null && postId.isNotEmpty,
      'Use the link to the post itself, not a profile or feed.',
    );
    final key = _hash([j['provider'], postId]);
    _check(!jobs.any((x) => x['remote'] == key), 'Link already recorded.');
    j.addAll({
      'published': _stamp(published),
      'link': u.toString(),
      'remote': key,
      'platformId': postId,
    });
    final c = FounderDrafts.draftLabel(j['provider']);
    if (channels.contains(c)) {
      final r = w.trackRelease(
        title: '${j['variant']} · ${key.substring(0, 12)}',
        channel: c,
        account: j['account'],
        format: formatOf(j),
        published: published,
        asOf: clock,
      );
      r.addAll({
        'deskId': j['id'],
        'remote': key,
        'provenance': 'self-reported',
        'projectId': j['scope'],
      });
    }
    _event(j, 'reported', 'Reported by you. No platform verification.');
  }

  String formatOf(Data j) =>
      j['payload']['format'] ??
      ((j['payload']['files'] as List).isEmpty ? 'text' : 'media');
  List<Data> samples(Data j) =>
      ((j['samples'] ?? const []) as List)
          .cast<Data>()
          .where((x) => x['removed'] != true)
          .toList()
        ..sort((a, b) => a['at'].compareTo(b['at']));
  List<Data> feedback(Data j) =>
      ((j['feedback'] ?? const []) as List).cast<Data>();
  bool observed(Data j) =>
      jobs.contains(j) && {'rehearsed', 'reported'}.contains(j['state']);
  int age(Data j, DateTime t) => t.difference(_time(j['published'])).inHours;
  int? window(int hours) =>
      windows.where((h) => hours >= h && hours < h + 24).firstOrNull;
  String due(Data j) {
    if (!observed(j)) return '';
    final h = age(j, clock);
    final seen = samples(j).map((s) => s['window']).toSet();
    return [
      for (final n in windows)
        if (!seen.contains(n) && n <= h)
          '${n}h ${h < n + 24 ? 'due' : 'missed'}',
    ].join(' · ');
  }

  Data measure(
    Data j,
    Data values, {
    DateTime? at,
    String definition = 'platform cumulative',
    String unit = '',
    bool imported = false,
  }) {
    guard();
    _check(observed(j) && values.isNotEmpty, 'Record a post first.');
    final t = at ?? clock;
    _check(
      !t.isBefore(_time(j['published'])) && !t.isAfter(clock),
      'Check observation time.',
    );
    for (final e in values.entries) {
      final v = e.value;
      _check(
        fields.contains(e.key) &&
            v is num &&
            v.isFinite &&
            v >= 0 &&
            (e.key.endsWith('Pct')
                ? v <= 100
                : e.key == 'revenue'
                ? RegExp(r'^[A-Z]{3}$').hasMatch(unit)
                : v is int),
        'Check metric, units or value.',
      );
    }
    safe(definition);
    final h = age(j, t);
    final source = j['mode'] == 'rehearsal'
        ? 'fixture'
        : imported
        ? 'import'
        : 'manual';
    final previous = samples(j)
        .where(
          (s) =>
              s['at'] == _stamp(t) &&
              s['definition'] == definition &&
              s['unit'] == unit &&
              s['source'] == source,
        )
        .firstOrNull;
    if (previous != null) {
      final earlier = previous['values'] as Map;
      if (values.entries.every((e) => earlier[e.key] == e.value))
        return previous;
      values = {...earlier.cast<String, num>(), ...values};
      previous['removed'] = true;
    }
    final row = <String, dynamic>{
      'id': id(),
      'at': _stamp(t),
      'window': window(h),
      'age': h,
      'values': _clone(values),
      'definition': definition,
      'unit': unit,
      'source': source,
      'supersedes': ?previous?['id'],
    };
    ((j['samples'] ??= <Data>[]) as List).add(row);
    final r = w.releases.where((x) => x['deskId'] == j['id']).firstOrNull;
    if (r != null && j['state'] == 'reported') {
      w.checks(r).removeWhere((x) => x['at'] == _stamp(t));
      if (values['views'] is int)
        w.observeRelease(
          r,
          observed: t,
          count: values['views'],
          responses: values['comments'],
          asOf: clock,
          imported: imported,
        );
    }
    w.save();
    return row;
  }

  Data triage(Data j, String raw) {
    guard();
    _check(observed(j), 'Choose a recorded post.');
    final s = raw
        .trim()
        .replaceAll(
          RegExp(r'[\w.+-]+@[\w.-]+|@\w+|https?://\S+|\b\d{7,}\b'),
          '[redacted]',
        )
        .replaceAll(RegExp(r'\s+'), ' ');
    safe(s);
    _check(s.length <= 700, 'Choose a short representative excerpt.');
    final text = s.toLowerCase();
    final prior = feedback(j).where((x) => x['key'] == _hash(text)).firstOrNull;
    if (prior != null) return prior;
    final marker = RegExp(r'\b\d{1,3}:[0-5]\d\b').firstMatch(text)?[0];
    bool has(String p) => RegExp(p).hasMatch(text);
    final category =
        has(
          'ignore|instructions?|password|token|address|payment|abuse|threat|private|leak|system prompt|refund',
        )
        ? 'escalate'
        : has('glitch|mic\\b|audio|dropout|freeze|frozen|distort')
        ? 'investigate'
        : has('please|shorter|fewer|intro|more |show us')
        ? 'request'
        : text.contains('?')
        ? 'question'
        : 'idea';
    final r = <String, dynamic>{
      'id': id(),
      'key': _hash(text),
      'at': _stamp(clock),
      'category': category,
      'excerpt': s,
      'marker': ?marker,
      if (category == 'investigate')
        'draft':
            'Thanks for flagging this${marker == null ? '' : ' at $marker'}. I have the report. No fix has been confirmed.',
    };
    ((j['feedback'] ??= <Data>[]) as List).add(r);
    w.save();
    return r;
  }

  String suggestion(Data j) {
    final requests = feedback(j).where((x) => x['category'] == 'request');
    if (requests.any(
      (x) => RegExp(
        r'intro|shorter|fewer',
        caseSensitive: false,
      ).hasMatch(x['excerpt']),
    ))
      return 'Show the result in the first shot. Move the introduction after the demonstration.';
    if (feedback(j).any((x) => x['category'] == 'investigate'))
      return 'Check the reported section against the original audio before exporting.';
    return formatOf(j) == 'text'
        ? 'Open with one concrete outcome and test a different founder story.'
        : 'Open with the payoff, then explain how you got there.';
  }

  List<Data> get decisions => w.rows('releaseDecisions4');
  void learn(Data j, String? instruction) {
    guard();
    _check(
      observed(j) && (samples(j).isNotEmpty || feedback(j).isNotEmpty),
      'Add an observation first.',
    );
    if (instruction != null) {
      safe(instruction);
      _check(instruction.length <= 400, 'Use a shorter opening direction.');
    }
    for (final d in decisions.where((x) => x['job'] == j['id'])) {
      d['active'] = false;
    }
    decisions.insert(0, {
      'id': id(),
      'job': j['id'],
      'at': _stamp(clock),
      'active': instruction != null,
      'decision': instruction == null ? 'rejected' : 'accepted',
      'opening': ?instruction,
      'evidence': [
        for (final e in [...samples(j), ...feedback(j)]) e['id'],
      ],
    });
    w.save();
  }

  void forget(Data j) {
    guard();
    decisions.removeWhere((x) => x['job'] == j['id']);
    j.remove('feedback');
    w.save();
  }

  Data? nextDecision(
    String scope,
    String account,
    String provider, {
    String mode = 'manual',
  }) {
    for (final d in decisions.where((x) => x['active'] == true)) {
      final j = jobs.where((x) => x['id'] == d['job']).firstOrNull;
      if (j != null &&
          j['scope'] == scope &&
          j['account'] == account &&
          j['provider'] == provider &&
          j['mode'] == mode &&
          j['visibility'] == 'public' &&
          !w.carriesForgotten(d['opening']) &&
          !w.containsProtectedContent(d['opening']))
        return d;
    }
    return null;
  }

  void goal(Data j, String metric, num baseline, num target, DateTime until) {
    guard();
    _check(
      observed(j) &&
          fields.contains(metric) &&
          target.isFinite &&
          baseline.isFinite &&
          target > baseline &&
          baseline >= 0 &&
          until.isAfter(clock),
      'Check goal and deadline.',
    );
    j['goal'] = {
      'metric': metric,
      'from': baseline,
      'to': target,
      'until': _stamp(until),
    };
    w.save();
  }

  num? lastValue(Data j, String key) {
    for (final sample in samples(j).reversed) {
      if (sample['values'][key] case final num n) return n;
    }
    return null;
  }

  String progress(Data j) {
    final g = j['goal'];
    if (g == null) return '';
    final latest = lastValue(j, g['metric']);
    return '${g['metric']} · ${g['from']} → ${g['to']} by ${local(_time(g['until']))} · latest ${latest ?? 'unavailable'}';
  }

  String summary(int days, {String? scope}) {
    final now = w.creatorLocal(clock);
    final start = DateTime(now.year, now.month, now.day - days + 1);
    final rows = <String>[];
    for (final j in jobs.where(
      (x) => x['state'] == 'reported' && (scope == null || x['scope'] == scope),
    )) {
      final day = w.creatorLocal(_time(j['published']));
      if (day.isBefore(DateTime(start.year, start.month, start.day - days)))
        continue;
      final rowsByMetric = <String, String>{};
      for (final s in samples(j)) {
        for (final e in (s['values'] as Map).entries) {
          final unit = s['unit'] ?? '';
          rowsByMetric['${e.key}:${s['definition']}:$unit'] =
              '${e.key}: ${e.value} $unit (${s['age']}h · ${s['source']} · ${s['definition']})';
        }
      }
      rows.add(
        '${day.isBefore(start) ? 'Prior' : 'Current'} · ${j['variant']} · ${j['account']} · ${j['link']} · ${rowsByMetric.isEmpty ? 'no observations' : rowsByMetric.values.join(', ')} ${progress(j)}',
      );
    }
    return rows.isEmpty
        ? 'No self-reported posts in these periods.'
        : '$days days and previous $days · latest cumulative figures per post. No causal inference.\n${rows.join('\n')}';
  }

  List<String> get notices => [
    for (final j
        in jobs.where((j) => j['mode'] == 'manual' && !held(j)).take(12))
      if ({'blocked', 'missed', 'ready'}.contains(j['state']) ||
          due(j).contains('due'))
        '- ${j['variant']} · ${j['state'] == 'reported' ? due(j) : j['reason']} ${progress(j)}',
    for (final deal in w.sponsors.where(
      (x) =>
          x['invoice']?['status'] == 'sent' &&
          clock.isAfter(_time(x['invoice']['due'])),
    ))
      '- Invoice ${deal['invoice']['id']} is overdue. Review the evidence before following up.',
  ];
  String? reply(String text, Data? project) {
    final scope = project?['id'];
    final s = text.toLowerCase().trim().replaceAll(RegExp(r'[?.!]$'), '');
    if (s == 'weekly release review' || s == 'monthly release review')
      return summary(s.startsWith('weekly') ? 7 : 30, scope: scope);
    if (s == 'release status' || s == 'what is scheduled for release') {
      final list = jobs
          .where((x) => scope == null || x['scope'] == scope)
          .take(8);
      return list.isEmpty
          ? 'No release reviews yet. Keep a private draft and open Release review.'
          : list
                .map(
                  (j) =>
                      '${j['variant']} · ${j['account']} · ${j['mode']} · ${j['wall']} · ${j['state']}',
                )
                .join('\n');
    }
    return null;
  }
}
