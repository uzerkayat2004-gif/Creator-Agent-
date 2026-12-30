part of '../main.dart';

extension _ReleaseUI on _DeskState {
  CreatorOps get _ops => ctrl.releaseDesk;
  Widget _buttons(List<Widget> items) =>
      Wrap(spacing: 8, runSpacing: 6, children: items);
  Widget _op(
    String title,
    StateSetter update,
    FutureOr<void> Function() work, {
    bool primary = false,
  }) {
    Future<void> tap() async {
      try {
        _ops.guard();
        await work();
        if (mounted) {
          refresh();
          update(() {});
        }
      } on Object catch (e) {
        if (mounted)
          await panel<void>(
            'Check this step',
            (c, u) => [
              Text(
                e is StateError
                    ? e.message
                    : 'Check the details and try again.',
              ),
            ],
          );
      }
    }

    return primary
        ? FilledButton(onPressed: tap, child: Text(title))
        : OutlinedButton(onPressed: tap, child: Text(title));
  }

  void _releases() {
    final o = _ops;
    panel<void>('Releases & results', (c, u) {
      final paused = o.pauses.any((p) => p['key'] == 'all');
      return [
        Text('Local review · no automatic posting', style: small),
        gap,
        _buttons([
          _op('Choose draft', u, () async {
            draftLibrary();
          }, primary: true),
          _op(
            paused ? 'Resume releases' : 'Pause releases',
            u,
            () => o.pause('all', !paused),
          ),
          _op('Refresh', u, o.tick),
        ]),
        gap,
        if (o.jobs.isEmpty)
          const Text(
            'Choose a private draft. Keep the version you want, then select Release review.',
          ),
        for (final j in o.jobs)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              o.observed(j) ? Icons.insights : Icons.schedule_outlined,
            ),
            title: Text('${j['variant']} · ${j['account']}'),
            subtitle: Text(
              '${j['mode']} · ${j['state']} · ${j['wall']}\n${o.due(j).isEmpty ? j['reason'] : o.due(j)}',
            ),
            onTap: () async {
              await _releaseDetail(j);
              if (c.mounted) u(() {});
            },
          ),
        const Divider(),
        for (final n in [7, 30])
          ExpansionTile(
            title: Text(n == 7 ? 'Weekly review' : 'Monthly review'),
            children: [SelectableText(o.summary(n))],
          ),
        for (final r in o.rules.where((r) => r['active'] == true))
          ListTile(
            title: Text('X rehearsal · ${r['account']}'),
            subtitle: Text('Ends ${r['until']}'),
            trailing: _op('Revoke', u, () => o.revoke(r)),
          ),
        for (final p in o.pauses.where((p) => p['key'] != 'all'))
          ListTile(
            title: Text('Paused · ${p['key']}'),
            trailing: _op('Resume', u, () => o.pause(p['key'], false)),
          ),
        gap,
        choose(
          c,
          'Stream rehearsal',
          'Check the feed and mark moments',
          Icons.videocam_outlined,
          _practices,
        ),
        choose(
          c,
          'Sponsorships',
          'Private terms, deliverables and invoices',
          Icons.handshake_outlined,
          _sponsors4,
        ),
      ];
    });
  }

  void _prepareRelease(Data post, String channel) {
    final o = _ops,
        scope = post['projectId'] ?? 'general',
        provider = o.platformFor(channel);
    var name = '', when = '', visibility = 'public', mode = 'rehearsal';
    Data? target, rule;
    panel<void>('Review $channel', (c, u) {
      final account = target?['account'] ?? name.trim();
      return [
        Text(
          'Choose one destination. Other versions stay private.',
          style: small,
        ),
        gap,
        for (final t in o.targets(scope, provider))
          ListTile(
            title: Text(t['label']),
            subtitle: Text(t['account']),
            leading: Icon(
              t['binding'] == target?['binding']
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
            ),
            onTap: () => u(() {
              target = t;
              rule = null;
            }),
          ),
        if (target == null)
          field(
            'Account or channel · local label only',
            (s) => u(() {
              name = s;
              rule = null;
            }),
            key: const ValueKey('release-account'),
          )
        else
          TextButton(
            onPressed: () => u(() {
              target = null;
              rule = null;
            }),
            child: const Text('Use a local label instead'),
          ),
        Text('Delivery', style: caption),
        _buttons([
          for (final m in ['rehearsal', 'manual'])
            ChoiceChip(
              label: Text(
                m == 'manual' ? 'Remind me to post' : 'Simulate only',
              ),
              selected: m == mode,
              onSelected: (_) => u(() {
                mode = m;
                rule = null;
              }),
            ),
        ]),
        gap,
        Text('Intended audience', style: caption),
        _buttons([
          for (final a in ['public', 'private', 'unlisted'])
            ChoiceChip(
              label: Text(a),
              selected: visibility == a,
              onSelected: (_) => u(() => visibility = a),
            ),
        ]),
        gap,
        field('Local time · blank for now', (s) => when = s),
        Text(
          'Try “tomorrow at 8 pm” or YYYY-MM-DD HH:mm. Current time is ${o.local(o.clock)}. Keep the app awake. Quiet hours apply and slots close after 15 minutes.',
          style: small,
        ),
        if (provider == 'x' && mode == 'rehearsal' && account != '') ...[
          for (final r in o.rules.where(
            (r) =>
                r['scope'] == scope &&
                r['account'] == account &&
                r['active'] == true,
          ))
            CheckboxListTile(
              value: rule == r,
              title: const Text('Apply founder rehearsal limit'),
              onChanged: (v) => u(() => rule = v == true ? r : null),
            ),
          _op('Review founder limit', u, () async {
            if (await confirm(
              'Founder limit',
              'X · $account · $scope\nRehearse reviewed founder text only. Up to two attempts per rolling seven days for 30 days in ${o.zone(o.clock)}. No media, sponsorships, links or costs. No automatic posts. Revoke in Releases & results.',
              'Activate for rehearsals',
            ))
              rule = o.founderRule(account, scope);
          }),
        ],
        gap,
        FilledButton(
          onPressed: () async {
            try {
              final j = o.prepare(
                post,
                channel,
                account: account,
                target: target,
                at: when.trim().isEmpty ? o.clock : o.resolve(when),
                visibility: visibility,
                mode: mode,
                rule: rule?['id'],
              );
              refresh();
              Navigator.pop(c);
              await _releaseDetail(j);
            } on Object catch (e) {
              if (c.mounted)
                await panel<void>(
                  'Check your preview',
                  (c, u) => [
                    Text(
                      e is StateError
                          ? e.message
                          : 'Check file access and time.',
                    ),
                  ],
                );
            }
          },
          child: const Text('Preview exact version'),
        ),
      ];
    });
  }

  Future<void> _releaseDetail(Data j) async {
    var slot = '', link = '', reported = '';
    final o = _ops;
    await panel<void>('${j['variant']} · Release review', (c, u) {
      final mode = j['mode'], state = j['state'], payload = j['payload'];
      final p = ws.rows('posts').where((x) => x['id'] == j['post']).firstOrNull;
      final key = 'job:${j['id']}';
      final paused = o.pauses.any((x) => x['key'] == key);
      return [
        Text(
          '${j['target']?['label'] ?? 'Local label'} · ${j['account']}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        Text(
          '${j['wall']}\n${j['visibility']} · v${j['revision']} · $mode · no charge',
          style: small,
        ),
        gap,
        SelectableText(payload['text']),
        if (j['timeline'] != null)
          Text('Private cut · ${j['timeline']}', style: caption),
        for (final k in payload.keys.where(
          (k) =>
              !{'files', 'text'}.contains(k) &&
              !{'', '[]', '{}'}.contains('${payload[k]}'),
        ))
          Text('$k · ${payload[k]}'),
        for (final f in payload['files'])
          Text(
            '${f['role']} · ${f['name']} · ${f['rights']} · ${f['sha256'].substring(0, 12)}',
          ),
        if (j['accountRef'] != null)
          Text('Original draft label · ${j['accountRef']}'),
        const Divider(),
        Text('$state · ${j['reason']}'),
        gap,
        if (state == 'review')
          _buttons([
            _op(
              mode == 'manual' ? 'Approve reminder' : 'Approve simulation',
              u,
              () async {
                o.decide(j, 'approve');
                await o.tick();
              },
              primary: true,
            ),
            _op('Reject', u, () => o.decide(j, 'reject')),
          ]),
        if (mode == 'rehearsal' && CreatorOps.unresolved.contains(state))
          _buttons([
            if (state != 'incident' && !o.held(j))
              _op('Check receipt', u, () => o.tick(receiptOnly: j)),
            _op('End rehearsal', u, () async {
              if (await confirm(
                'End this rehearsal?',
                'Keep the history and any pauses. This will not retry or mark the simulation successful.',
                'End rehearsal',
              )) {
                o.closeRehearsal(j);
              }
            }),
          ]),
        if (CreatorOps.pending.contains(state)) ...[
          gap,
          _buttons([
            if (p != null) _op('Edit draft', u, () => editPost(p)),
            _op(paused ? 'Resume' : 'Pause', u, () => o.pause(key, !paused)),
            _op('Cancel', u, () => o.decide(j, 'cancel')),
            _op('Check now', u, o.tick),
          ]),
          gap,
          field('New local date and time', (v) => slot = v),
          _op(
            'Reschedule for review',
            u,
            () => o.reschedule(j, o.resolve(slot)),
          ),
        ],
        if (state == 'ready' && mode == 'manual' && !o.held(j)) ...[
          gap,
          const Text(
            'Check the signed-in identity yourself. This app cannot verify your post.',
          ),
          _buttons([
            _op('Copy text', u, () {
              o.check(j);
              return Clipboard.setData(ClipboardData(text: payload['text']));
            }),
            if (Platform.isWindows &&
                Learning.destinations.containsKey(j['provider']))
              _op('Open website', u, () {
                o.check(j);
                return DesktopShell.openExternal(
                  Learning.destinations[j['provider']]!,
                );
              }),
            _op('Export selected files', u, () async {
              final folder = o.exportSelected(
                j,
                Directory('${ctrl.dataDir}/Release copies'),
              );
              await panel<void>(
                'Private copy',
                (c, v) => [
                  SelectableText(folder.path),
                  const Text(
                    'Open the folder and upload only the files you intended. Check embedded metadata and credits first.',
                  ),
                ],
              );
            }),
          ]),
          gap,
          field('Exact HTTPS post link', (s) => link = s),
          field('Published local time · blank for now', (s) => reported = s),
          _op(
            'Record my post',
            u,
            () => o.report(
              j,
              link,
              reported.isEmpty ? o.clock : o.resolve(reported),
            ),
            primary: true,
          ),
        ],
        if (o.observed(j)) ...[
          if (j['link'] != null) SelectableText(j['link']),
          Text(o.due(j)),
          _op(
            mode == 'manual' ? 'Results & feedback' : 'Practice results',
            u,
            () => _outcomes(j),
            primary: true,
          ),
        ],
        ExpansionTile(
          title: const Text('History'),
          children: [
            SelectableText(
              'Review ${j['id']}\nItem ${j['item']}\nAttempt ${j['attempt'] ?? '—'}\nReceipt ${j['remote'] ?? '—'}\n${j['reviewHash']}',
            ),
            for (final e in j['events'])
              Text('${e['at']} · ${e['state']} · ${e['reason']}'),
          ],
        ),
      ];
    });
  }

  Future<void> _outcomes(Data j) async {
    final o = _ops;
    var key = 'views',
        amount = '',
        comment = '',
        direction = o.suggestion(j),
        target = '';
    await panel<void>(
      j['mode'] == 'manual' ? 'My observations' : 'Test data only',
      (c, u) => [
        Text(
          'Cumulative post counts · ${j['account']}\n${o.due(j)}',
          style: small,
        ),
        gap,
        DropdownButton<String>(
          value: key,
          isExpanded: true,
          items: [
            for (final f in Learning.fields.where((x) => x != 'revenue'))
              DropdownMenuItem(value: f, child: Text(f)),
          ],
          onChanged: (v) => u(() => key = v!),
        ),
        field('Count at this moment', (s) => amount = s),
        _op(
          'Record observation',
          u,
          () => o.measure(j, {key: num.tryParse(amount)}),
        ),
        for (final s in o.samples(j))
          Text(
            '${s['age']}h · ${(s['values'] as Map).entries.map((e) => "${e.key} ${e.value}").join(" · ")} · ${s['source']}',
          ),
        gap,
        field('Target for the next 30 days', (s) => target = s),
        _op(
          'Set goal',
          u,
          () => o.goal(
            j,
            key,
            o.lastValue(j, key) ??
                (throw StateError('Record a baseline for $key first.')),
            num.parse(target),
            o.clock.add(const Duration(days: 30)),
          ),
        ),
        Text(o.progress(j)),
        const Divider(),
        field('Anonymized viewer feedback', (s) => comment = s, lines: 2),
        _op('Triage privately', u, () {
          o.triage(j, comment);
          direction = o.suggestion(j);
        }),
        for (final f in o.feedback(j))
          Text('${f['category']} · ${f['excerpt']}\n${f['draft'] ?? ''}'),
        gap,
        const Text('Opening experiment · hypothesis only'),
        gap,
        field(
          'Next direction',
          (s) => direction = s,
          initial: direction,
          lines: 3,
          key: ValueKey(o.feedback(j).length),
        ),
        _buttons([
          _op('Accept', u, () => o.learn(j, direction), primary: true),
          _op('Reject', u, () => o.learn(j, null)),
          _op('Forget', u, () async {
            if (await confirm(
              'Forget feedback?',
              'Remove viewer excerpts and directions for this post. Metrics remain.',
              'Forget',
            ))
              o.forget(j);
          }),
        ]),
        for (final x in o.decisions.where((x) => x['job'] == j['id']))
          Text('${x['decision']} · ${x['opening'] ?? ''}'),
      ],
    );
  }

  void _practices() {
    var title = '', continuous = false;
    panel<void>(
      'Stream rehearsal',
      (c, u) => [
        field('Event name', (s) => title = s),
        SwitchListTile(
          title: const Text('Continuous test input'),
          value: continuous,
          onChanged: (v) => u(() => continuous = v),
        ),
        _op(
          'Plan private rehearsal',
          u,
          () => _ops.practice(title, continuous: continuous),
        ),
        for (final s in ws.streams.where((s) => s['localOnly'] == true))
          ExpansionTile(
            title: Text(s['title']),
            subtitle: Text('${s['status']} · ${s['operator']}'),
            children: [
              Text(s['runOfShow']),
              if (s['recap'] != null)
                SelectableText(s['recap'])
              else ...[
                for (final check in StudioOps.preflight)
                  CheckboxListTile(
                    value: s['checked'].contains(check),
                    title: Text(check),
                    onChanged: (v) => u(() => _ops.ready(s, check, v == true)),
                  ),
                _buttons([
                  _op('Start simulator', u, () => _ops.arm(s)),
                  if (s['operator'] == 'simulator')
                    _op(
                      'Test mic dropout',
                      u,
                      () => _ops.sample(
                        s,
                        peak: 0,
                        silentMs: 2500,
                        frozenMs: 0,
                        expectedScene: true,
                      ),
                    ),
                  for (final a in StudioOps.signals.keys)
                    _op(a, u, () => _ops.signal(s, a)),
                ]),
                for (final r in s['incidents'])
                  Text('${r['evidence']} · ${r['action']}'),
                Text('${s['markers'].length} clip proposals'),
              ],
            ],
          ),
      ],
    );
  }

  void _sponsors4() {
    var name = '', fit = '', conflicts = '';
    panel<void>(
      'Sponsorships',
      (c, u) => [
        const Text(
          'Private planning only. You handle outreach, agreements and payments.',
        ),
        gap,
        field('Brand', (s) => name = s),
        field('Event and evidence of fit', (s) => fit = s),
        field('Open conflicts, if any', (s) => conflicts = s),
        _op('Shortlist', u, () => _ops.shortlist(name, fit, conflicts)),
        for (final d in ws.sponsors.where((d) => d['desk'] == true))
          ListTile(
            title: Text(d['name']),
            subtitle: Text(
              '${d['status']} · ${d['invoice']?['status'] ?? 'no invoice'}',
            ),
            onTap: () async {
              await _deal4(d);
              if (c.mounted) u(() {});
            },
          ),
      ],
    );
  }

  Future<void> _deal4(Data d) async {
    final o = _ops;
    var evidence = '',
        date = '',
        type = '',
        disclosure = '',
        money = '',
        currency = '';
    await panel<void>(
      d['name'],
      (c, u) => [
        SelectableText('Draft · ${d['outreachDraft']}'),
        Text(
          'Follow up · ${o.local(DateTime.parse(d['followUp']))}\nConflicts · ${d['conflicts']}',
        ),
        gap,
        field(
          'Evidence or reference · no payment details',
          (s) => evidence = s,
          lines: 2,
        ),
        _buttons([
          for (final k in ['reply', 'meeting', 'offer', 'expense'])
            _op('Log $k', u, () => o.note(d, k, evidence)),
        ]),
        gap,
        field('Due date and time', (s) => date = s),
        field('Agreed format', (s) => type = s),
        field('Required disclosure', (s) => disclosure = s),
        _op(
          'Record agreed obligation',
          u,
          () => o.obligation(d, type, disclosure, o.resolve(date), evidence),
        ),
        for (final item in d['deliverables']) ...[
          Text(
            '${item['format']} · ${item['disclosure']} · ${item['status']} · ${o.local(DateTime.parse(item['due']))}',
          ),
          if (item['status'] != 'delivered')
            _op(
              item['status'] == 'approved'
                  ? 'Log delivery evidence'
                  : 'Log brand approval',
              u,
              () => o.delivery(d, item, evidence),
            ),
        ],
        if (d['invoice'] == null) ...[
          gap,
          field('Amount in minor units, e.g. cents', (s) => money = s),
          field('Currency, e.g. INR', (s) => currency = s.toUpperCase()),
          _op(
            'Draft invoice for due date',
            u,
            () => o.invoice(d, int.parse(money), currency, o.resolve(date)),
          ),
        ] else ...[
          SelectableText(
            'Invoice ${d['invoice']['id']}\n${d['invoice']['minor']} minor units · ${d['invoice']['currency']} · ${d['invoice']['status']}\nDue ${d['invoice']['due']}',
          ),
          _buttons([
            for (final state in ['sent', 'disputed', 'paid'])
              _op(
                'Record $state',
                u,
                () => o.invoiceEvidence(d, state, evidence),
              ),
          ]),
        ],
        for (final x in d['history']) Text('${x['kind']} · ${x['note']}'),
      ],
    );
  }
}
