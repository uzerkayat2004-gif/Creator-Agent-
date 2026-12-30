part of '../main.dart';

extension _Round2Ui on _DeskState {
  /// Asks for a few lines of text. The first field is required.
  Future<List<String>?> _form(String title, List<String> labels, String save) async {
    final values = List.filled(labels.length, '');
    final ok = await panel<bool>(
      title,
      (c, u) => [
        for (var i = 0; i < labels.length; i++)
          field(labels[i], (s) => u(() => values[i] = s.trim())),
        FilledButton(
          onPressed: values[0].isEmpty ? null : () => Navigator.pop(c, true),
          child: Text(save),
        ),
      ],
    );
    return ok == true ? values : null;
  }

  Future<List<String>?> _pickProjects(String name) {
    final picked = <String>{};
    return panel<List<String>>(
      'What can $name see?',
      (c, u) => [
        if (ws.active.isEmpty) Text('Create a project first.', style: small),
        for (final p in ws.active)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(p['name'].toString()),
            value: picked.contains(p['id']),
            onChanged: (on) => u(
              () => on == true ? picked.add(p['id'].toString()) : picked.remove(p['id']),
            ),
          ),
        gap,
        FilledButton(
          onPressed: picked.isEmpty ? null : () => Navigator.pop(c, picked.toList()),
          child: const Text('Add'),
        ),
      ],
    );
  }

  // ignore: unused_element
  void streamingDialog() {
    panel<void>(
      'Streaming',
      (c, u) => [
        FilledButton(
          onPressed: () async {
            final v = await _form('Plan a stream', const ['Title', 'Platform', 'Run of show'], 'Save plan');
            if (v == null) return;
            ws.planStream(
              title: v[0],
              platform: v[1].isEmpty ? 'YouTube' : v[1],
              runOfShow: v[2],
            );
            ws.save();
            u(() {});
          },
          child: const Text('Plan a stream'),
        ),
        gap,
        for (final stream in ws.streams)
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${stream["title"]} · ${stream["status"]}', style: label),
                Text(stream['runOfShow']?.toString() ?? '', style: small),
                Wrap(
                  spacing: 6,
                  children: [
                    OutlinedButton(
                      onPressed: () async {
                        final v = await _form('Log a problem', const ['What happened'], 'Log problem');
                        if (v == null) return;
                        ws.recordStreamIncident(
                          stream['id'].toString(),
                          kind: 'note',
                          evidence: v[0],
                        );
                        ws.save();
                        u(() {});
                      },
                      child: const Text('Log a problem'),
                    ),
                    TextButton(
                      onPressed: () {
                        tell(ws.afterStreamReport(stream['id'].toString()));
                        ws.save();
                      },
                      child: const Text('After-stream report'),
                    ),
                  ],
                ),
                for (final incident in (stream['incidents'] as List? ?? const []))
                  Text(
                    '• ${incident["evidence"]}',
                    style: caption,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  // ignore: unused_element
  void sponsorsDialog() {
    panel<void>(
      'Sponsors',
      (c, u) => [
        FilledButton(
          onPressed: () async {
            final v = await _form('Add a sponsor', const ['Name', 'Why they fit'], 'Add sponsor');
            if (v == null) return;
            ws.addSponsor(name: v[0], projectFit: v[1]);
            ws.save();
            u(() {});
          },
          child: const Text('Add a sponsor'),
        ),
        gap,
        for (final sponsor in ws.sponsors)
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${sponsor["name"]} · ${sponsor["status"]}', style: label),
                Text(sponsor['projectFit'].toString(), style: small),
                Wrap(
                  spacing: 6,
                  children: [
                    OutlinedButton(
                      onPressed: () {
                        ws.dryRunSponsorOutreach(sponsor['id'].toString());
                        ws.save();
                        tell('Outreach preview is waiting in Approvals. Nothing was sent.');
                        u(() {});
                      },
                      child: const Text('Preview outreach'),
                    ),
                    OutlinedButton(
                      onPressed: () {
                        tell(ws.sponsorPackage(sponsor['id'].toString()));
                        ws.save();
                        u(() {});
                      },
                      child: const Text('Deliverable package'),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ignore: unused_element
  void collaboratorsDialog() {
    panel<void>(
      'Collaborators',
      (c, u) => [
        FilledButton(
          onPressed: () async {
            final v = await _form('Add a collaborator', const ['Name'], 'Continue');
            if (v == null) return;
            final ids = await _pickProjects(v[0]);
            if (ids == null || ids.isEmpty) return;
            ws.inviteCollaborator(
              name: v[0],
              projectIds: ids,
              expiresAt: DateTime.now().add(const Duration(days: 14)),
            );
            ws.save();
            u(() {});
          },
          child: const Text('Add a collaborator'),
        ),
        gap,
        for (final person in ws.collaborators)
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${person["name"]} · ${person["status"]}', style: label),
                Text(
                  'Visible projects: ${ws.collaboratorScope(person["id"].toString()).map((p) => p["name"]).join(", ")}',
                  style: small,
                ),
                TextButton(
                  onPressed: () {
                    ws.revokeCollaborator(person['id'].toString());
                    ws.save();
                    u(() {});
                  },
                  child: const Text('Revoke access'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ignore: unused_element
  void connectorsDialog() {
    panel<void>(
      'External connectors',
      (c, u) => [
        FilledButton(
          onPressed: () {
            ws.connectExternalAgent('Personal agent');
            ws.save();
            u(() {});
          },
          child: const Text('Connect a scoped personal agent'),
        ),
        gap,
        for (final row in ws.connectors)
          pane(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${row["name"]} · ${row["status"]}', style: label),
                Text(
                  ws.externalAgentCanRead(row['id'].toString())
                      ? 'Can read the professional workspace.'
                      : 'Access ended. Unrelated local work continues.',
                  style: small,
                ),
                TextButton(
                  onPressed: () {
                    ws.revokeExternalAgent(row['id'].toString());
                    ws.save();
                    u(() {});
                  },
                  child: const Text('Revoke connector'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ignore: unused_element
  void acceptanceDialog() {
    panel<void>(
      'Live test notes',
      (c, u) => [
        Text(
          'Record founder timing, three real mornings, and the operational matrix here. These notes stay on this device.',
          style: small,
        ),
        gap,
        for (final item in const [
          ('R65', 'Manual or approved-account release'),
          ('R88', 'Three founder mornings'),
          ('R89', 'Founder timing study'),
          ('R90', 'Operational matrix'),
        ])
          choose(c, item.$1, item.$2, Icons.edit_note, () async {
            String result = 'passed';
            String notes = '';
            final ok = await panel<bool>(
              'Record ${item.$1}',
              (d, v) => [
                field('Result: passed, failed, blocked', (s) => result = s, initial: result),
                field('Notes', (s) => notes = s, lines: 3),
                FilledButton(
                  onPressed: () => Navigator.pop(d, true),
                  child: const Text('Save note'),
                ),
              ],
            );
            if (ok == true) {
              ws.recordAcceptance(requirement: item.$1, result: result, notes: notes);
              ws.save();
              tell('Saved ${item.$1} result.');
            }
          }),
        gap,
        for (final note in ws.acceptanceNotes.take(8))
          Text('${note["requirement"]} · ${note["result"]} · ${note["notes"]}', style: small),
      ],
    );
  }

  Future<void> updatesDialog({bool manual = false}) async {
    final updates = ctrl.updates;
    if (manual || updates.phase == UpdatePhase.idle) {
      tell('Checking GitHub Releases…');
      await updates.check(manual: true);
    }
    if (!mounted) return;
    await panel<void>(
      'Updates',
      (c, u) {
        final plan = updates.selection;
        final sizeLine = plan == null
            ? null
            : plan.downloadRuntime
                ? 'Download ${formatByteSize(plan.appBytes)} app + ${formatByteSize(plan.runtimeBytes)} runtime.'
                : 'Download ${formatByteSize(plan.appBytes)} app update. Runtime ${plan.requiredRuntimeHash.isEmpty ? "stays in place" : ComponentLayout.shortHash(plan.requiredRuntimeHash)} is already installed.';
        final progress = updates.downloadTotal > 0
            ? (updates.downloadReceived / updates.downloadTotal).clamp(0.0, 1.0)
            : null;
        return [
          Text(
            'Creator Agent $creatorAgentVersionLabel · Phase 5 · Local review',
            style: label,
          ),
          Text(
            updates.updateAvailable
                ? 'Update available · ${updates.availableVersion}'
                : (updates.error ?? 'You are on the latest checked release.'),
            style: small,
          ),
          if (sizeLine != null) ...[
            gap,
            Text(sizeLine, style: caption),
          ],
          if (updates.phase == UpdatePhase.downloading) ...[
            gap,
            Text(
              'Downloading ${updates.downloadLabel} · ${formatByteSize(updates.downloadReceived)}'
              '${updates.downloadTotal > 0 ? " / ${formatByteSize(updates.downloadTotal)}" : ""}',
              style: caption,
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: progress),
          ],
          if ((updates.notes ?? '').trim().isNotEmpty) ...[
            gap,
            Text(updates.notes!, style: caption),
          ],
          gap,
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: () async {
                  await updates.check(manual: true);
                  u(() {});
                },
                child: const Text('Check for updates'),
              ),
              if (updates.updateAvailable)
                FilledButton(
                  onPressed: updates.phase == UpdatePhase.downloading
                      ? null
                      : () async {
                          updates.onProgress = () => u(() {});
                          await updates.download();
                          updates.onProgress = null;
                          u(() {});
                          if (updates.phase != UpdatePhase.ready) {
                            tell(updates.error ?? 'Download failed.');
                            return;
                          }
                          final runtimeNote = updates.selection?.downloadRuntime == true
                              ? ' The runtime engines will be replaced because their hash changed.'
                              : ' Installed engines stay in place.';
                          final yes = await confirm(
                            'Install ${updates.availableVersion}?',
                            'Creator Agent will close, apply the verified update, and reopen.$runtimeNote Your projects stay on this PC.',
                            'Install and relaunch',
                          );
                          if (!yes) return;
                          await updates.installAfterConfirm(userClicked: true);
                          if (updates.phase == UpdatePhase.installing) {
                            exit(0);
                          }
                          tell(updates.error ?? 'Install did not start.');
                        },
                  child: const Text('Download and install'),
                ),
            ],
          ),
        ];
      },
    );
  }

  Future<void> openDeepLink(String raw) async {
    final link = raw.trim();
    if (link == 'chat' || link == 'activity') {
      go(Scene.chat);
      return;
    }
    if (link == 'tasks') {
      tasksDialog();
      return;
    }
    if (link.startsWith('approval:')) {
      approvalsDialog();
      return;
    }
    if (link.startsWith('project:')) {
      final id = link.substring('project:'.length);
      final match = ws.find(id);
      if (match != null) enter(match);
      return;
    }
    if (link.startsWith('incident:')) {
      final incident = ws.incidents.where((i) => i['id'] == link.substring('incident:'.length)).firstOrNull;
      if (incident != null) incidentDialog(incident);
      return;
    }
    if (link.startsWith('finished:')) {
      final done = ws.find(link.substring('finished:'.length));
      if (done != null) await archiveProjectDialog(done);
      return;
    }
    if (link.startsWith('post:')) {
      metrics(4);
      return;
    }
    final project = ws.matchOpenProject(link);
    if (project != null) enter(project);
  }

  Future<void> _backgroundSources() async {
    final link = ctrl.phoneLink;
    var access = await link.status();
    if (!mounted) return;
    ({String topic, int hours, DateTime when, String key})? pending;
    var query = '';
    var delay = 0;
    var busy = false;
    String? note;
    List<Data> jobs = [];
    final initial = await link.sourceChecks();
    if (!mounted) return;
    if (initial['ok'] == true) {
      jobs = (initial['jobs'] as List).cast<Data>();
    } else {
      note = 'Could not load previous checks. Refresh before retrying.';
    }
    await panel<void>('Background source checks', (c, u) {
      Future<void> run([Future<Data> Function()? action]) async {
        if (busy) return;
        u(() { busy = true; note = null; });
        try {
          final response = await action?.call();
          access = await link.status();
          final current = await link.sourceChecks();
          if (!c.mounted) return;
          jobs = current['ok'] == true ? (current['jobs'] as List).cast<Data>() : [];
          if (response != null && response['ok'] != true) {
            note = response['error']?.toString() ?? 'Request unconfirmed. Check the list before retrying.';
          } else if (current['ok'] != true) {
            note = 'Could not reload the queue. Refresh before retrying.';
          }
        } finally {
          if (c.mounted) u(() => busy = false);
        }
      }
      return [
        if (!link.isReader && !Platform.isAndroid && access['ok'] == true) ...[
          Text('Phone access · ${access['researchPeers'] ?? 0} of ${access['peers']} paired', style: label),
          Wrap(children: [
            if (access['peers'] != access['researchPeers'] && access['peers'] != 0)
              TextButton(onPressed: busy ? null : () async {
                final server = ctrl.gateway.url;
                if (await confirm('Allow paired phones?',
                    'Currently paired phones can request public searches even when this PC is off. They share your daily limit. You can see and cancel their checks. They cannot see desktop checks.',
                    'Allow searches') && c.mounted && server == ctrl.gateway.url) {
                  await run(() => link.allowPhoneResearch(true));
                }
              }, child: const Text('Allow current phones')),
            if (access['phoneResearch'] == true)
              TextButton(onPressed: busy ? null : () async {
                final server = ctrl.gateway.url;
                if (await confirm('Stop phone searches?',
                    'This cancels pending phone checks and erases their results on the server. Desktop searches are kept.',
                    'Stop and erase') && c.mounted && server == ctrl.gateway.url) {
                  await run(() => link.allowPhoneResearch(false));
                }
              }, child: const Text('Revoke and erase phone checks')),
          ]),
        ],
        if (link.isReader && access['phoneResearch'] != true) ...[
          Text('On the PC, open Background source checks and allow current phones. Refresh here after pairing.', style: small),
          TextButton(onPressed: busy ? null : () => run(), child: const Text('Refresh access')),
        ] else ...[
        Text('One public Wikipedia search per request. It runs on your connected server, even with this PC off if the server stays online. Results are leads to check, not verified facts or social trends.', style: small),
        Text('Remote · 5 pending and 12 requests per day across devices. Phone topics and results are visible on the paired PC.', style: small),
        gap,
        field('Public topic', (s) => query = s.trim()),
        Wrap(spacing: 6, children: [
          for (final h in [0, 1, 8])
            ChoiceChip(label: Text(h == 0 ? 'Next check' : h == 1 ? 'In 1 hour' : 'In $h hours'),
              selected: delay == h, onSelected: busy ? null : (_) => u(() => delay = h)),
        ]),
        gap,
        FilledButton(
          onPressed: busy ? null : () async {
            final topic = query;
            if (topic.isEmpty) {
              u(() => note = 'Enter a public topic first.');
              return;
            }
            final gateway = ctrl.gateway.url;
            final agreed = await confirm('Share this public topic?',
              '“$topic”\n\nThe topic goes to ${Uri.tryParse(gateway ?? '')?.host} and Wikipedia. No chats or files are included. The worker removes finished checks after seven days. Cancel here before going offline. Local pause cannot stop a disconnected server.',
              'Schedule check');
            if (!c.mounted || !agreed || gateway != ctrl.gateway.url) return;
            if (pending?.topic != topic || pending?.hours != delay) {
              pending = (topic: topic, hours: delay,
                  when: DateTime.now().add(Duration(hours: delay)), key: id());
            }
            final request = pending!;
            await run(() async {
              final reply = await link.scheduleSourceCheck(topic: request.topic,
                  when: request.when, requestId: request.key, confirmed: true);
              if (reply['ok'] == true) pending = null;
              return reply;
            });
          },
          child: const Text('Review source check'),
        ),
        TextButton(onPressed: busy ? null : () => run(), child: Text(busy ? 'Checking…' : 'Refresh status')),
        if (note != null) Text(note!, style: small.copyWith(color: coral)),
        for (final job in jobs) ...[
          const Divider(),
          Text('${job['payload']['query']}', style: label),
          Text('Server · ${job['fromPhone'] == true ? 'Phone' : 'PC'} · ${job['status']} · ${DateTime.fromMillisecondsSinceEpoch(job['runAt'] as int).toString().substring(0,16)} local', style: small),
          if (const {'queued', 'running'}.contains(job['status']))
            TextButton(onPressed: busy ? null : () => run(() => link.cancelSourceCheck('${job['id']}')),
              child: const Text('Cancel check')),
          if (job['result'] case final Map result) ...[
            if (result['error'] != null) Text('${result['error']}', style: small),
            if (result['results'] case final List rows) ...[
              if (rows.isEmpty) const Text('No matching articles.'),
              for (final row in rows.whereType<Map>())
                Padding(padding: const EdgeInsets.only(top: 10),
                  child: SelectableText("${row['title']}\n${row['excerpt']}\n${row['url']}")),
            ],
          ],
        ],
        ],
      ];
    });
  }

  Future<void> pairPhone() async {
    final link = ctrl.phoneLink;
    var address = ctrl.gateway.url ?? '';
    var code = '';
    String? shownCode;
    String? note;
    var busy = false;
    var disconnectFailed = false;
    await panel<void>(Platform.isAndroid ? 'Connect to your PC' : 'Connect a phone', (c, u) {
      Future<void> run(Future<String?> Function() work) async {
        u(() {
          busy = true;
          note = null;
        });
        final problem = await work();
        if (!c.mounted) return;
        u(() {
          busy = false;
          note = problem;
        });
      }

      final connected = ctrl.gateway.configured;
      return [
        Text(
          ctrl.gateway.companionOnly
              ? 'Private companion · Sync and public source checks only. AI work waits for the paired PC. This server cannot publish.'
              : 'Connect both devices to the same private server. Background work requires that server to stay online.',
          style: small,
        ),
        gapLg,
        if (!connected) ...[
          field('Gateway address', (s) => address = s, initial: address),
          FilledButton(
            onPressed: busy
                ? null
                : () => run(() async {
                    final problem = await link.connect(address);
                    if (problem == null) unawaited(ctrl.start());
                    return problem;
                  }),
            child: Text(busy ? 'Checking…' : 'Connect'),
          ),
        ] else ...[
          tile(
            Uri.tryParse(ctrl.gateway.url!)?.host ?? 'Gateway',
            link.lastSync == null ? 'Connected' : 'Last sync ${clock(link.lastSync!)}',
            Icons.cloud_done_outlined,
            null,
            trailing: TextButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      final problem = await link.disconnect(force: disconnectFailed);
                      disconnectFailed = problem != null;
                      if (problem == null) shownCode = null;
                      return problem;
                    }),
              child: Text(disconnectFailed ? 'Remove here only' : 'Disconnect'),
            ),
          ),
          const Divider(height: 28),
          if (Platform.isAndroid && !link.isReader) ...[
            Text('Enter the code from your PC', style: label),
            gap,
            field('Pairing code', (s) => code = s),
            FilledButton(
              onPressed: busy ? null : () => run(() => link.enterCode(code)),
              child: const Text('Connect to PC'),
            ),
          ] else if (link.isReader) ...[
            Text('Connected to your PC', style: label),
            const SizedBox(height: 4),
            Text(
              link.sharing
                  ? 'Your daily brief arrives in Chat. Requests wait here until your PC is on.'
                  : 'Your daily brief arrives in Chat, even when the PC is off. To do more from here, turn on Work from your phone on the PC.',
              style: small,
            ),
            gap,
            OutlinedButton(
              onPressed: busy ? null : () => run(() => link.sync(force: true)),
              child: const Text('Check now'),
            ),
            OutlinedButton.icon(
              onPressed: busy ? null : _backgroundSources,
              icon: const Icon(Icons.travel_explore),
              label: const Text('Background source checks'),
            ),
          ] else ...[
            OutlinedButton.icon(
              onPressed: busy ? null : _backgroundSources,
              icon: const Icon(Icons.travel_explore),
              label: const Text('Background source checks'),
            ),
            gapLg,
            Text('Pair your phone', style: label),
            const SizedBox(height: 4),
            Text('Open Creator Agent on your phone, go to Settings, then Connect a phone, and enter this code.', style: small),
            gap,
            if (shownCode != null) ...[
              Center(
                child: SelectableText(
                  shownCode!,
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: 5),
                ),
              ),
              Center(child: Text('Works for 10 minutes', style: caption)),
              gap,
            ],
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      final res = await link.createCode();
                      if (res['ok'] != true) {
                        return res['error']?.toString() ?? 'Could not create a code.';
                      }
                      shownCode = res['code'].toString();
                      return null;
                    }),
              child: Text(shownCode == null ? 'Create code' : 'New code'),
            ),
            const Divider(height: 28),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Brief when this PC is off'),
              subtitle: const Text(
                'Sends task and project titles, dates, progress and counts to your gateway. Chats, drafts and private topics stay here.',
              ),
              value: link.briefEnabled,
              onChanged: busy ? null : (on) => run(() => link.setBrief(on)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Work from your phone'),
              subtitle: const Text(
                'Your phone can change tasks, answer approvals and send requests this PC runs when it is on. Tasks, projects, approval previews and those replies pass through your gateway. Private topics stay here.',
              ),
              value: link.sharing,
              onChanged: busy ? null : (on) => run(() => link.setSharing(on)),
            ),
          ],
        ],
        if (note != null) ...[
          gap,
          Text(note!, style: small.copyWith(color: coral)),
        ],
      ];
    });
    refresh();
  }
}
