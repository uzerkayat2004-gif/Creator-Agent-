import '../../data/memory_meaning.dart' show destinationId;
import '../../data/workspace.dart';
import '../../tools/creator_toolkit.dart';
import 'direction.dart';
import 'private_handoff.dart';
import 'timeline.dart';
import 'timeline_store.dart';

typedef HandoffReply = ({String message, String? file});

/// Only the creator's explicit local turn may initiate a handoff. Resolve
/// variants here rather than sending a saved conversation to a model.
final class HandoffChat {
  HandoffChat(this.ws, this.toolkit);
  final Workspace ws;
  final CreatorToolkit toolkit;
  final _busy = <String>{};

  static final _command = RegExp(
    r'^(?:(?:please|now|just|can you|could you|would you|go ahead and|i want you to)[, ]+)*'
    r'(export|bundle|package (?:this|it|my|the)|deliver (?:the |a )?(?:files|bundle|package)|'
    r'(?:reopen|open) (?:my |the |this |last |latest |private |approved )*(?:package|bundle|zip|export))\b',
    caseSensitive: false,
  );

  static bool matches(String input) =>
      _command.hasMatch(creatorRequest(input)) && !conversationOnly(input);

  Future<HandoffReply?> reply(
    String input,
    String thread,
    Data? project, {
    required bool Function() current,
  }) async {
    if (!matches(input)) return null;
    final own = creatorRequest(input);
    final action = _command.firstMatch(own)![1]!.toLowerCase();
    final reopen = action.startsWith('open') || action.startsWith('reopen');
    final intent = directionIntent(ws, own, thread);
    if (intent.private || (!reopen && intent.stopAt != 'export')) return null;
    HandoffReply note(String message) => (message: message, file: null);
    if (!current() ||
        (project == null
            ? thread != 'home'
            : thread != '${project['id']}/0' ||
                  !identical(ws.find(project['id']), project))) {
      return note('Choose the current project manager chat.');
    }
    if (!_busy.add(thread)) {
      return note('This chat already has a package in progress.');
    }
    try {
      if (RegExp(
        r'\b(?:research|without|except|exclude|skip|leave|no|not|never|don.t|publish|upload|post it|send it|rather than|instead of|unless|if|after|when|later|tomorrow)\b',
        caseSensitive: false,
      ).hasMatch(own)) {
        return note('Name only the versions you want in the private package.');
      }
      if (RegExp(
        r'\b(?:(?:v|version|revision)\s*#?\d+|previous|older|original|first|second|third|another|different)\b',
        caseSensitive: false,
      ).hasMatch(own)) {
        return note('Choose that specific version in private review first.');
      }
      final projectId = project?['id'] as String?;
      final scope = project ?? ws.homeWorkIfAny;
      final focus = scope?['workingItemId'];
      final item = intent.itemId ?? focus;
      final pid = projectId ?? HomeWork.id;
      final posts = ws
          .rows('posts')
          .where(
            (p) =>
                p['projectId'] == projectId &&
                p['discarded'] != true &&
                (item == null || (p['workItemId'] ?? p['itemId']) == item),
          )
          .toList();
      final jobs = ws.goals
          .where(
            (j) =>
                j['workspaceId'] == pid &&
                j['itemId'] == item &&
                j['revisionId'] != null &&
                const {'awaiting_review', 'reviewed'}.contains(j['status']) &&
                j['files'] != null &&
                j['quality'] != 'preview',
          )
          .toList();
      bool stillCurrent() =>
          current() &&
          scope?['workingItemId'] == focus &&
          (scope == null ||
              identical(scope, ws.find(pid)) && scope['closed'] != true);
      final confirmed = RegExp(
        r'^export extract: i verified (?:cues|captions) (\d{1,6})[-–](\d{1,6}) as (?:one|a) complete thought[.!]?$',
        caseSensitive: false,
      ).firstMatch(own);
      final api = PrivateHandoff(
        ws,
        toolkit,
        current: stillCurrent,
        confirmedCues: confirmed == null
            ? null
            : (int.parse(confirmed[1]!), int.parse(confirmed[2]!)),
      );
      final destinations = requestedDestinations(own, [
        ...intent.destinations,
        if (RegExp(r'\bx\b', caseSensitive: false).hasMatch(own)) 'x',
        if (RegExp(r'\bthreads\b', caseSensitive: false).hasMatch(own))
          'threads',
      ]).toSet();
      if (destinations.isEmpty &&
          RegExp(
            r'\bonly\b|\b(?:on|to|for)\s+(?!(?:my |the |a )?(?:editor|review|editing|me|handoff|private review)\b)',
            caseSensitive: false,
          ).hasMatch(own)) {
        return note('Choose a saved destination in private review first.');
      }
      if (reopen) {
        bool matchesReceipt(Data owner, Data receipt) {
          final expectedProject =
              owner['workspaceId'] ??
              owner['projectId'] ??
              (owner['workItemId'] == null ? 'general' : HomeWork.id);
          final expectedItem =
              owner['workItemId'] ?? owner['itemId'] ?? owner['id'];
          if (receipt['projectId'] != expectedProject ||
              receipt['itemId'] != expectedItem) {
            return false;
          }
          final channels = receipt['channels'] as List;
          return destinations.isEmpty ||
              channels.length == destinations.length &&
                  channels
                      .map((c) => destinationId(c.split(' · ').first))
                      .toSet()
                      .containsAll(destinations);
        }

        final receipts = [
          for (final row in [...posts, ...jobs])
            if (row['lastPrivatePackage'] case final Data receipt)
              if (matchesReceipt(row, receipt)) receipt,
        ];
        if (receipts.length != 1) {
          return note('Choose one exported item to reopen.');
        }
        final receipt = receipts.single;
        final opened = await api.open(
          projectId: receipt['projectId'],
          itemId: receipt['itemId'],
          path: receipt['path'],
        );
        if (opened['ok'] != true || !stillCurrent()) {
          return note(
            'The package could not be verified. Export the approved version again.',
          );
        }
        final manifest = projectFile(
          toolkit.workspaceOutputDir(receipt['projectId']),
          "${opened['path']}/manifest.json",
        );
        return (
          message:
              'Reopened and verified ${opened['manifest']['files'].length} private files.',
          file: manifest.path,
        );
      }
      if (posts.isEmpty && jobs.isEmpty && project != null && item != null) {
        // Keep the selected brief's actionable waiting state for unfinished work.
        return null;
      }
      final extractMatch = RegExp(
        r'\b(?:extract|clip)\s*#?(\d+)\b',
        caseSensitive: false,
      ).firstMatch(own);
      final extract = confirmed == null
          ? int.tryParse(extractMatch?[1] ?? '')
          : 1;
      if (RegExp(
            r'\b(?:extracts?|clips?)\b',
            caseSensitive: false,
          ).hasMatch(own) &&
          extract == null) {
        return note(
          'Say “export extract 1” for a verified thought, or after checking the captions, '
          '“Export extract: I verified cues 1-2 as one complete thought”.',
        );
      }
      final videoOnly =
          extract != null ||
          RegExp(
            r'\b(?:cut|video|timeline)\b',
            caseSensitive: false,
          ).hasMatch(own);
      final options = <Data, List<String>>{};
      for (final post in posts) {
        final labels = FounderDrafts.draftChannels(post);
        final selected = labels
            .where(
              (label) =>
                  (destinations.isEmpty ||
                      destinations.contains(
                        destinationId(label.split(' · ').first),
                      )) &&
                  (!videoOnly || ws.draftFiles(post, label).isNotEmpty),
            )
            .toList();
        if (selected.isNotEmpty &&
            selected
                .map((c) => destinationId(c.split(' · ').first))
                .toSet()
                .containsAll(destinations)) {
          options[post] = selected;
        }
      }
      final cuts = jobs
          .where(
            (j) =>
                destinations.isEmpty ||
                destinations.length == 1 &&
                    destinations.contains(
                      destinationId(j['variant'] ?? 'editor'),
                    ),
          )
          .toList();
      final Data owner;
      final List<String> channels;
      final Data result;
      if (options.length == 1 &&
          !(videoOnly && destinations.isEmpty && cuts.length == 1)) {
        owner = options.keys.single;
        channels = options.values.single;
        if (destinations.isNotEmpty && channels.length != destinations.length) {
          return note('Choose one version per destination in private review.');
        }
        result = await api.export(owner, channels, extract: extract);
      } else if ((options.isEmpty || videoOnly) && cuts.length == 1) {
        owner = cuts.single;
        channels = [owner['variant'] ?? 'editor'];
        result = await api.exportCut(owner, extract: extract);
      } else {
        return note(
          'Choose an item and destination in private review, then ask me to export it.',
        );
      }
      if (result['ok'] != true || !stillCurrent()) {
        return note(
          'The private package was not verified. Check the files and permissions before retrying.',
        );
      }
      final manifest = result['manifest'] as Data;
      final path = result['path'] as String;
      final file = projectFile(
        toolkit.workspaceOutputDir(manifest['projectId']),
        path,
      );
      owner['lastPrivatePackage'] = {
        'path': path,
        'projectId': manifest['projectId'],
        'itemId': manifest['itemId'],
        'channels': channels,
      };
      final shown = ws
          .messages(thread)
          .any((m) => m['artifactPath'] == file.path);
      return (
        message:
            'Private package ready · ${channels.join(', ')}. Nothing was published.',
        file: shown ? null : file.path,
      );
    } on TimelineRefusal catch (e) {
      return note(e.message);
    } on StateError catch (e) {
      return note(e.message);
    } catch (_) {
      return note(
        'Check the selected files and current private review before retrying.',
      );
    } finally {
      _busy.remove(thread);
    }
  }
}
