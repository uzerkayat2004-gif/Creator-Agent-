part of 'creator_ops.dart';

extension StudioOps on CreatorOps {
  static const preflight = [
    'Confirm footage, location and guest rights',
    'Assign director, camera and audio leads',
    'Test commentary mic and backup input',
    'Check wide and close cameras',
    'Clear sponsor cue and disclosure',
    'Test holding scene, fallback network and local recording',
  ];
  static const signals = {
    'clipping': 'Monitor headphones. Ask the operator to reduce input gain.',
    'dropout': 'Check the mic cable and backup feed before switching.',
    'frozen': 'Check the capture feed. Preview a standby scene.',
    'mismatch': 'Confirm the intended camera with the director.',
    'moderation': 'Hold for a human moderator. No account action.',
    'marker': 'Review this moment for a highlight.',
    'disconnect':
        'Operator takeover. Restore connection and run preflight again.',
    'override': 'Manual operator has control.',
    'stop': 'Rehearsal stopped. No live change.',
  };
  Data practice(String title, {bool continuous = false}) {
    guard();
    safe(title);
    final s = w.planStream(
      title: title,
      platform: 'Private rehearsal',
      runOfShow: '00:00 Wide establishing shot · introduce the event and stakes\n02:00 Close camera · introduce guests and rules\n05:00 Main action · wide view and commentary\nBreak · cleared sponsor disclosure only\nWrap · recap, audience questions and highlights',
    );
    s.addAll({
      'localOnly': true,
      'start': _stamp(clock),
      'continuous': continuous,
      'checked': <String>[],
      'operator': 'human',
      'markers': <Data>[],
    });
    w.save();
    return s;
  }

  void _stream(Data s) {
    guard();
    _check(
      s['localOnly'] == true &&
          w.streams.contains(s) &&
          s['status'] != 'reviewed',
      'Select an open rehearsal.',
    );
  }

  void ready(Data s, String check, bool yes) {
    _stream(s);
    _check(preflight.contains(check), 'Unknown check.');
    (s['checked'] as List).remove(check);
    if (yes) {
      s['checked'].add(check);
    } else {
      s['operator'] = 'human';
    }
    w.save();
  }

  void arm(Data s) {
    _stream(s);
    _check(
      !stopped && preflight.every((x) => s['checked'].contains(x)),
      'Complete all equipment and rights checks.',
    );
    s['operator'] = 'simulator';
    s['status'] = 'rehearsing';
    w.save();
  }

  void sample(
    Data s, {
    required double peak,
    required int silentMs,
    required int frozenMs,
    required bool expectedScene,
    bool requested = false,
  }) {
    _stream(s);
    _check(
      !stopped &&
          s['operator'] == 'simulator' &&
          (s['continuous'] == true || requested),
      'Test feed is paused.',
    );
    if (peak >= 1) signal(s, 'clipping');
    if (silentMs >= 1500) signal(s, 'dropout');
    if (frozenMs >= 2000) signal(s, 'frozen');
    if (!expectedScene) signal(s, 'mismatch');
  }

  void signal(Data s, String kind) {
    _stream(s);
    _check(signals.containsKey(kind), 'Unsupported command.');
    final delta = clock.difference(_time(s['start'])).inSeconds.clamp(0, 86400);
    if (kind == 'marker') {
      s['markers'].add({
        'in': (delta - 8).clamp(0, 86400),
        'out': delta + 8,
        'at': _stamp(clock),
      });
    } else {
      final x = w.recordStreamIncident(
        s['id'],
        kind: kind,
        evidence: '${delta}s',
      );
      x['action'] = signals[kind];
      x['at'] = _stamp(clock);
      if ({'override', 'disconnect', 'stop'}.contains(kind))
        s['operator'] = 'human';
      if (kind == 'disconnect') s['checked'] = <String>[];
      if (kind == 'stop') {
        s['recap'] = [
          w.afterStreamReport(s['id']),
          for (final m in s['markers'])
            'Clip proposal · ${m['in']}–${m['out']}s. Verify against the source recording.',
          'No audience analytics connected.',
        ].join('\n');
        if ((s['markers'] as List).isNotEmpty)
          w.saveDrafts(
            source: s['title'],
            drafts: {'Shot list': s['recap']},
            origin: 'Private rehearsal',
            key: 'home',
            emitBubble: false,
          );
      }
    }
    w.save();
  }

  Data shortlist(String brand, String fit, String conflicts) {
    guard();
    safe(brand);
    safe(fit);
    final d = w.addSponsor(name: brand, projectFit: fit);
    d.addAll({
      'desk': true,
      'conflicts': conflicts,
      'history': <Data>[],
      'expenses': <Data>[],
      'deliverables': <Data>[],
      'outreachDraft':
          'Hi $brand team, I’m planning $fit. Would you be open to discussing a clearly disclosed partnership and reviewing the format together?',
      'followUp': _stamp(clock.add(const Duration(days: 5))),
    });
    w.save();
    return d;
  }

  void _deal(Data d) {
    guard();
    _check(
      d['desk'] == true && w.sponsors.contains(d),
      'Select a local sponsorship.',
    );
  }

  void note(Data d, String kind, String evidence) {
    _deal(d);
    safe(evidence);
    _check(
      {
        'reply',
        'meeting',
        'offer',
        'approval',
        'delivered',
        'expense',
        'follow-up',
      }.contains(kind),
      'Unknown evidence type.',
    );
    d['history'].add({'kind': kind, 'note': evidence, 'at': _stamp(clock)});
    w.save();
  }

  void obligation(
    Data d,
    String format,
    String disclosure,
    DateTime due,
    String evidence,
  ) {
    _deal(d);
    safe(format);
    safe(disclosure);
    safe(evidence);
    _check(
      d['conflicts'].toString().trim().isEmpty && due.isAfter(clock),
      'Resolve conflicts and choose a future deadline.',
    );
    final row = {
      'id': id(),
      'format': format,
      'disclosure': disclosure,
      'due': _stamp(due),
      'evidence': evidence,
      'status': 'awaiting brand approval',
    };
    d['deliverables'].add(row);
    d['status'] = 'accepted';
    note(d, 'approval', evidence);
  }

  void delivery(Data d, Data item, String evidence) {
    _deal(d);
    safe(evidence);
    _check(
      d['deliverables'].contains(item) && item['status'] != 'delivered',
      'Check deliverable.',
    );
    final approval = item['status'] == 'awaiting brand approval';
    item[approval ? 'approval' : 'proof'] = evidence;
    item['status'] = approval ? 'approved' : 'delivered';
    note(d, approval ? 'approval' : 'delivered', evidence);
  }

  void invoice(Data d, int minor, String currency, DateTime due) {
    _deal(d);
    _check(
      d['invoice'] == null &&
          d['status'] == 'accepted' &&
          minor > 0 &&
          RegExp(r'^[A-Z]{3}$').hasMatch(currency) &&
          due.isAfter(clock),
      'Check the terms, amount, currency and due date.',
    );
    d['invoice'] = {
      'id': id(),
      'minor': minor,
      'currency': currency,
      'due': _stamp(due),
      'status': 'draft',
    };
    w.save();
  }

  void invoiceEvidence(Data d, String state, String evidence) {
    _deal(d);
    safe(evidence);
    final bill = d['invoice'];
    _check(
      bill != null &&
          switch (bill['status']) {
            'draft' => state == 'sent',
            'sent' => {'paid', 'disputed'}.contains(state),
            'disputed' => state == 'paid',
            _ => false,
          },
      'Check invoice status.',
    );
    bill['status'] = state;
    bill[state] = evidence;
    note(d, 'follow-up', 'Owner reported $state · $evidence');
  }
}
