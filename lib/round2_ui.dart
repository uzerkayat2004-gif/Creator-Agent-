part of 'main.dart';

extension _Round2Ui on _DeskState {
  Future<void> profileEditor() async {
    await panel<void>(
      'Creator profile',
      (c, u) => [
        const Text(
          'Each field keeps its own channel. Confirmed, imported, and inferred stay labeled. Changing LinkedIn tone leaves X voice and history narration unchanged.',
          style: small,
        ),
        gap,
        for (final field in Round2.profileFields)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${field.$2}${field.$3.isEmpty ? "" : " · ${field.$3}"} · ${ws.profileProvenance(field.$1)}',
                  style: caption,
                ),
                TextFormField(
                  key: ValueKey('profile-${field.$1}'),
                  initialValue: ws.profile[field.$1]?.toString() ?? '',
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(labelText: field.$2),
                  onChanged: (value) {
                    ws.setProfileField(field.$1, value, provenanceKind: 'creator-confirmed');
                    ws.save();
                  },
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final kind in const [
                      ('creator-confirmed', 'Confirmed'),
                      ('imported', 'Imported'),
                      ('inferred', 'Inferred'),
                    ])
                      ChoiceChip(
                        label: Text(kind.$2),
                        selected: ws.profileProvenance(field.$1) == kind.$1,
                        onSelected: (_) {
                          ws.setProfileField(
                            field.$1,
                            ws.profile[field.$1]?.toString() ?? '',
                            provenanceKind: kind.$1,
                          );
                          ws.save();
                          u(() {});
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        TextButton(
          onPressed: () {
            Navigator.pop(c);
            unawaited(profile());
          },
          child: const Text('Review the working interview'),
        ),
      ],
    );
    refresh();
  }

  void laterWorkflows() {
    panel<void>(
      'Studio workflows',
      (c, u) => [
        const Text(
          'Local-first streaming, sponsors, collaborators, and connectors. Live voice and cloud computers stay later.',
          style: small,
        ),
        gap,
        choose(c, 'Streaming', 'Plan, simulate a low-audio incident, after-stream report', Icons.videocam_outlined, streamingDialog),
        choose(c, 'Sponsors', 'Shortlist, dry-run outreach, deliverable package', Icons.handshake_outlined, sponsorsDialog),
        choose(c, 'Collaborators', 'Invite to specific projects, expiry, revoke', Icons.group_outlined, collaboratorsDialog),
        choose(c, 'External connectors', 'Scoped workspace access with revoke', Icons.hub_outlined, connectorsDialog),
        choose(c, 'Live test notes', 'Record R65, R88, R89, and R90 results', Icons.fact_check_outlined, acceptanceDialog),
      ],
    );
  }

  void streamingDialog() {
    panel<void>(
      'Streaming',
      (c, u) => [
        FilledButton(
          onPressed: () {
            ws.planStream(
              title: 'Evening stream',
              platform: 'YouTube',
              runOfShow: 'Open, demo, questions, close',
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
                      onPressed: () {
                        ws.recordStreamIncident(
                          stream['id'].toString(),
                          kind: 'low_audio',
                          evidence: 'Input meter stayed below -24 dB for 12 seconds.',
                        );
                        ws.save();
                        u(() {});
                      },
                      child: const Text('Simulate low audio'),
                    ),
                    OutlinedButton(
                      onPressed: () {
                        ws.recordStreamIncident(
                          stream['id'].toString(),
                          kind: 'low_audio',
                          evidence: 'Input meter stayed below -24 dB for 12 seconds.',
                          grantFix: true,
                        );
                        ws.save();
                        u(() {});
                      },
                      child: const Text('Fix under granted control'),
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
                    '${incident["kind"]}: ${incident["evidence"]} · ${incident["action"] ?? "logged"}',
                    style: caption,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  void sponsorsDialog() {
    panel<void>(
      'Sponsors',
      (c, u) => [
        FilledButton(
          onPressed: () {
            ws.addSponsor(
              name: 'Football boots sample',
              projectFit: 'History Short about early football kits',
            );
            ws.save();
            u(() {});
          },
          child: const Text('Add sample football sponsor'),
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
                        tell('Dry run held for approval. Nothing was sent.');
                        u(() {});
                      },
                      child: const Text('Dry-run outreach'),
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

  void collaboratorsDialog() {
    panel<void>(
      'Collaborators',
      (c, u) => [
        FilledButton(
          onPressed: () {
            final ids = ws.active.take(2).map((p) => p['id'].toString()).toList();
            ws.inviteCollaborator(
              name: 'Contract editor',
              projectIds: ids,
              expiresAt: DateTime.now().add(const Duration(days: 14)),
            );
            ws.save();
            u(() {});
          },
          child: const Text('Invite editor to two projects'),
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

  void acceptanceDialog() {
    panel<void>(
      'Live test notes',
      (c, u) => [
        const Text(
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
          Text('Creator Agent $creatorAgentVersionLabel', style: label),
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
    if (link.startsWith('post:')) {
      metrics();
      return;
    }
    final project = ws.matchOpenProject(link);
    if (project != null) enter(project);
  }

  Future<void> pairPhone() async {
    final client = ctrl.gateway;
    if (!client.configured) {
      tell('Owner gateway is not configured. Pairing stays off until it is.');
      return;
    }
    final started = await client.tool('pair_start', {
      'device': Platform.isAndroid ? 'android' : 'windows',
    });
    if (started['ok'] != true) {
      tell(started['error']?.toString() ?? 'Could not start pairing.');
      return;
    }
    tell('Pairing code ${started["code"]}. Enter it on the other device.');
  }
}
