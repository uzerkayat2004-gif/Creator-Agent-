import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../platform/gateway_client.dart';
import 'secret_vault.dart';
import 'workspace.dart';

/// Account registry, approval-bound publication queue, receipts, and incidents.
/// Official APIs run only after an exact approval. Simulated destinations are
/// used in tests.
class PublishingService {
  PublishingService({
    required this.workspace,
    required this.vault,
    this.gateway,
    this.simulate = false,
  });

  final Workspace workspace;
  final SecretVault vault;
  final GatewayClient? gateway;
  final bool simulate;
  bool simulateTimeout = false;
  final Map<String, Map<String, dynamic>> _destinationReceipts = {};

  final _sending = <String>{};

  static const providers = ['youtube', 'linkedin', 'x'];

  List<Data> get accounts => workspace.rows('accounts');
  List<Data> get queue => workspace.rows('publications');

  Data accountFor(String provider) {
    final existing = accounts.where((a) => a['provider'] == provider).firstOrNull;
    if (existing != null) return existing;
    final row = <String, dynamic>{
      'provider': provider,
      'status': 'disconnected',
      'canRead': false,
      'canPublish': false,
      'identity': '',
      'scopes': <String>[],
      'lastUse': null,
    };
    accounts.add(row);
    return row;
  }

  void decline(String provider) {
    final row = accountFor(provider);
    row['status'] = 'declined';
    row['canRead'] = false;
    row['canPublish'] = false;
    workspace.recordAudit(
      actor: 'creator',
      action: 'account_declined',
      outcome: 'ok',
      detail: provider,
    );
    workspace.save();
  }

  Future<Data> connect(String provider) async {
    final row = accountFor(provider);
    if (simulate) {
      row['status'] = 'connected';
      row['canRead'] = true;
      row['canPublish'] = true;
      row['identity'] = 'simulated-$provider';
      row['scopes'] = provider == 'youtube'
          ? ['youtube.readonly', 'youtube.upload']
          : ['read', 'write'];
      row['lastUse'] = now();
      workspace.save();
      return {'ok': true, 'account': row};
    }
    final client = gateway;
    if (client == null || !client.configured) {
      return {
        'ok': false,
        'error':
            'Owner gateway is not configured. Private drafting still works. Connect later from Accounts.',
      };
    }
    final start = await client.tool('oauth_start', {'provider': provider});
    if (start['ok'] != true) return start;
    row['status'] = 'pending';
    row['authUrl'] = start['url'];
    row['oauthState'] = start['state'];
    workspace.save();
    return start;
  }

  Future<Data> finishConnect(String provider, String state) async {
    final client = gateway;
    if (client == null || !client.configured) {
      return {'ok': false, 'error': 'Owner gateway is not configured.'};
    }
    for (var i = 0; i < 20; i++) {
      final poll = await client.tool('oauth_poll', {'provider': provider, 'state': state});
      if (poll['pending'] == true) {
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      if (poll['ok'] != true) return poll;
      final token = poll['accessToken']?.toString() ?? '';
      if (token.isEmpty) {
        return {'ok': false, 'error': 'Gateway returned no access token.'};
      }
      vault.write('$provider-access-token', token);
      if ((poll['refreshToken']?.toString() ?? '').isNotEmpty) {
        vault.write('$provider-refresh-token', poll['refreshToken'].toString());
      }
      final row = accountFor(provider);
      row['status'] = 'connected';
      row['canRead'] = true;
      row['canPublish'] = poll['canPublish'] == true;
      row['identity'] = poll['identity'] ?? provider;
      row['scopes'] = poll['scopes'] ?? <String>[];
      row['lastUse'] = now();
      workspace.save();
      return {'ok': true, 'account': row};
    }
    return {'ok': false, 'error': 'Sign-in is still pending. Finish it in the browser, then try again.'};
  }

  Future<Data> previewPublish(String provider, String body) async {
    final client = gateway;
    if (simulate) {
      return {'ok': true, 'preview': body, 'provider': provider};
    }
    if (client == null || !client.configured) {
      return {'ok': false, 'error': 'Owner gateway is not configured.'};
    }
    final token = vault.read('$provider-access-token') ?? '';
    return client.tool('publish_preview', {
      'provider': provider,
      'accessToken': token,
      'body': body,
    });
  }

  Future<Data> readAccount(String provider) async {
    final client = gateway;
    if (simulate) {
      return {'ok': true, 'identity': 'simulated-$provider', 'missing': false};
    }
    if (client == null || !client.configured) {
      return {'ok': false, 'error': 'Owner gateway is not configured.'};
    }
    return client.tool('account_read', {
      'provider': provider,
      'accessToken': vault.read('$provider-access-token') ?? '',
    });
  }

  Future<Data> lookupReceipt(String provider, String receiptId) async {
    final client = gateway;
    if (simulate) {
      return {'ok': true, 'receipt': {'id': receiptId, 'provider': provider, 'verified': true}};
    }
    if (client == null || !client.configured) {
      return {'ok': false, 'error': 'Owner gateway is not configured.'};
    }
    return client.tool('publish_receipt', {
      'provider': provider,
      'accessToken': vault.read('$provider-access-token') ?? '',
      'id': receiptId,
    });
  }

  Future<void> revoke(String provider) async {
    final client = gateway;
    if (!simulate && client != null && client.configured) {
      await client.tool('oauth_revoke', {
        'provider': provider,
        'accessToken': vault.read('$provider-access-token') ?? '',
      });
    }
    vault.delete('$provider-access-token');
    vault.delete('$provider-refresh-token');
    final row = accountFor(provider);
    row['status'] = 'revoked';
    row['canRead'] = false;
    row['canPublish'] = false;
    row['identity'] = '';
    workspace.pauseWorkForAccount(provider);
    workspace.save();
  }

  /// Everything a post would send, as one fingerprint. An approval holds this,
  /// so changing a word, a file, the account or the visibility needs a new one.
  static String releaseDigest({
    required String provider,
    required String destination,
    required String body,
    required String visibility,
    String? mediaPath,
  }) {
    final media = mediaPath == null
        ? null
        : File(mediaPath).existsSync()
        ? sha256.convert(File(mediaPath).readAsBytesSync()).toString()
        : 'missing';
    return sha256.convert(utf8.encode(jsonEncode([provider, destination, body, visibility, media]))).toString();
  }

  static String _digestOf(Data job) => releaseDigest(
    provider: job['provider'].toString(),
    destination: job['destination'].toString(),
    body: job['body'].toString(),
    visibility: job['visibility'].toString(),
    mediaPath: job['mediaPath']?.toString(),
  );

  static bool _expired(Data approval) =>
      DateTime.tryParse(approval['expiresAt']?.toString() ?? '')?.isBefore(DateTime.now()) == true;

  Data enqueue({
    required String approvalId,
    required String provider,
    required String destination,
    required String contentVersion,
    required String body,
    String visibility = 'private',
    String? projectId,
    String? mediaPath,
  }) {
    final approval = workspace.approvals
        .where((a) => a['id'] == approvalId)
        .firstOrNull;
    if (approval == null || approval['status'] != 'approved') {
      throw StateError('Publication needs an approved decision for this exact version.');
    }
    if (approval['contentVersion'] != contentVersion) {
      throw StateError('Approval is bound to a different version.');
    }
    if (_expired(approval)) {
      approval['status'] = 'expired';
      throw StateError('Approval expired. Request a fresh decision.');
    }
    if (projectId != null) {
      final project = workspace.find(projectId);
      if (project != null && workspace.publishBlocked(project)) {
        throw StateError(
          project['unreadyReason']?.toString() ??
              'This cut is not ready. Publishing stays blocked.',
        );
      }
    }
    if (workspace.data['quotaPaused'] == true) {
      throw StateError('Quota is paused. Inputs are kept and no paid route was used.');
    }
    final shown = provider == 'youtube' ? 'private' : visibility;
    final digest = releaseDigest(
      provider: provider,
      destination: destination,
      body: body,
      visibility: shown,
      mediaPath: mediaPath,
    );
    final approved = approval['releaseDigest'];
    if (approved == null ? !simulate : approved != digest) {
      throw StateError('This is not exactly what was approved. Ask for a new approval.');
    }
    final existing = queue
        .where((q) => q['approvalId'] == approvalId && q['status'] != 'failed')
        .firstOrNull;
    if (existing != null) {
      if (existing['digest'] == digest) return existing;
      throw StateError('That approval was already used for a different post.');
    }
    final job = <String, dynamic>{
      'id': id(),
      'approvalId': approvalId,
      'provider': provider,
      'destination': destination,
      'contentVersion': contentVersion,
      'body': body,
      'visibility': shown,
      'digest': digest,
      'projectId': ?projectId,
      'mediaPath': ?mediaPath,
      'status': 'queued',
      'createdAt': now(),
    };
    queue.insert(0, job);
    workspace.save();
    return job;
  }

  Future<Data> dispatch(String publicationId) async {
    final job = queue.where((q) => q['id'] == publicationId).firstOrNull;
    if (job == null) return {'ok': false, 'error': 'Publication not found.'};
    if (job['status'] == 'published') {
      return {'ok': true, 'receipt': job['receipt'], 'duplicate': true};
    }
    // A job still marked as sending was cut off, so nobody knows if it arrived.
    if (job['status'] == 'sending' && !_sending.contains(publicationId)) {
      job['status'] = 'unknown';
      workspace.save();
    }
    if (job['status'] == 'sending') {
      return {'ok': false, 'error': 'This post is being sent right now.'};
    }
    if (job['status'] == 'unknown') {
      final existing = _destinationReceipts[job['id'].toString()];
      if (existing != null) {
        job['status'] = 'published';
        job['receipt'] = existing;
        workspace.save();
        return {'ok': true, 'receipt': existing, 'reconciled': true};
      }
      return {
        'ok': false,
        'error': 'Outcome is unknown. Check the destination before retrying.',
        'unknown': true,
      };
    }
    final approval = workspace.approvals
        .where((a) => a['id'] == job['approvalId'])
        .firstOrNull;
    if (approval == null ||
        approval['status'] != 'approved' ||
        _expired(approval) ||
        job['digest'] != _digestOf(job)) {
      job['status'] = 'blocked';
      workspace.save();
      return {'ok': false, 'error': 'The approval is missing, expired, revoked or for a different version.'};
    }
    if (job['incidentId'] != null) {
      return {'ok': false, 'error': 'This post is held because of a wrong post on the same channel.'};
    }
    final ruleId = job['ruleId'];
    if (ruleId != null) {
      final rule = workspace.postingRules.where((r) => r['id'] == ruleId).firstOrNull;
      final problem = rule == null ? 'The rule was removed.' : _ruleProblem(rule, job);
      if (problem != null) {
        job['status'] = 'blocked';
        job['blockReason'] = problem;
        workspace.save();
        return {'ok': false, 'error': problem};
      }
    }
    if (workspace.data['publishPaused'] == true || workspace.data['allPaused'] == true) {
      job['status'] = 'paused';
      workspace.save();
      return {'ok': false, 'error': 'Publishing is paused.'};
    }
    job['status'] = 'sending';
    _sending.add(publicationId);
    workspace.save();
    try {
      if (simulate && simulateTimeout) {
        job['status'] = 'unknown';
        workspace.save();
        return {
          'ok': false,
          'error': 'Platform response timed out. Check the destination before retry.',
          'unknown': true,
        };
      }
      final receipt = simulate
          ? await _simulate(job)
          : await _official(job);
      if (receipt['verified'] != true || receipt['id'] == null) {
        job['status'] = 'unknown';
        workspace.save();
        return {
          'ok': false,
          'error': 'No confirmed receipt yet. Check the destination before retry.',
          'unknown': true,
        };
      }
      job['status'] = 'published';
      job['receipt'] = receipt;
      _destinationReceipts[job['id'].toString()] = receipt;
      job['publishedAt'] = now();
      workspace.trackRelease(
        title: clip(clean('${job['body']}'), 90),
        channel: channels.firstWhere((c) => c.toLowerCase() == job['provider']),
        account: clean('${job['destination']}'),
        format: job['mediaPath'] == null ? 'Text' : 'Video',
        published: DateTime.now(),
      )
        ..['publicationId'] = job['id']
        ..['receipt'] = receipt;
      workspace.save();
      return {'ok': true, 'receipt': receipt};
    } catch (e) {
      // Only a refusal that came before sending is safe to try again.
      final sent = e is! _NotSent;
      job['status'] = sent ? 'unknown' : 'failed';
      job['error'] = e.toString();
      final incident = {
        'id': id(),
        'publicationId': job['id'],
        'provider': job['provider'],
        'detail': e.toString(),
        'status': 'open',
        'at': now(),
      };
      workspace.incidents.insert(0, incident);
      workspace.save();
      return {'ok': false, 'error': e.toString(), if (sent) 'unknown': true, 'incidentId': incident['id']};
    } finally {
      _sending.remove(publicationId);
    }
  }

  Future<Map<String, dynamic>> _simulate(Data job) async {
    return {
      'id': 'sim-${job["id"]}',
      'provider': job['provider'],
      'visibility': job['visibility'],
      'url': 'https://example.invalid/${job["provider"]}/${job["id"]}',
      'verified': true,
      'simulated': true,
    };
  }

  Future<Map<String, dynamic>> _official(Data job) async {
    final client = gateway;
    if (client == null || !client.configured) {
      throw _NotSent(
        'Official publish needs the owner gateway. Use the labeled handoff instead.',
      );
    }
    final token = vault.read('${job["provider"]}-access-token');
    if (token == null || token.isEmpty) {
      throw _NotSent('Connect ${job["provider"]} before publishing.');
    }
    final media = job['mediaPath']?.toString();
    String? mediaBase64;
    if (media != null && File(media).existsSync()) {
      mediaBase64 = base64Encode(File(media).readAsBytesSync());
    }
    final res = await client.tool('publish', {
      'provider': job['provider'],
      'accessToken': token,
      'body': job['body'],
      'visibility': job['visibility'],
      'mediaBase64': mediaBase64,
      // One id per post: a repeat gets the first receipt, never a second post.
    }, requestId: 'publish-${job["id"]}');
    if (res['ok'] != true) {
      throw StateError(res['error']?.toString() ?? 'Publish failed.');
    }
    return Map<String, dynamic>.from(res['receipt'] as Map? ?? res);
  }

  String? _ruleProblem(Data rule, Data job) => workspace.ruleProblem(
    rule,
    channel: channels.firstWhere((c) => c.toLowerCase() == job['provider'], orElse: () => ''),
    body: '${job['body']}',
    projectId: job['projectId']?.toString(),
    at: DateTime.now(),
    exceptJob: '${job['id']}',
  );

  /// Queues a routine text post under one of the creator's own rules. Anything
  /// a rule does not cover comes back with the reason and needs an approval.
  Data enqueueByRule({
    required Data rule,
    required String destination,
    required String contentVersion,
    required String body,
    required String projectId,
    DateTime? at,
  }) {
    final time = at ?? DateTime.now();
    final channel = '${rule['channel']}';
    final problem = workspace.postingRules.contains(rule)
        ? workspace.ruleProblem(rule, channel: channel, body: body, projectId: projectId, at: time)
        : 'The rule was removed.';
    if (problem != null) throw StateError(problem);
    final approval = workspace.createApproval(
      action: 'publish',
      destination: destination,
      contentVersion: contentVersion,
      preview: body,
      projectId: projectId,
      actor: 'posting rule ${rule['id']}',
      releaseDigest: releaseDigest(
        provider: '${rule['provider']}',
        destination: destination,
        body: body,
        visibility: 'public',
      ),
    );
    approval['status'] = 'approved';
    approval['resolvedAt'] = now();
    approval['ruleId'] = rule['id'];
    // The post may not go out late, after the rule's window has closed.
    approval['expiresAt'] = DateTime(time.year, time.month, time.day)
        .add(Duration(minutes: rule['to'] as int))
        .toIso8601String();
    return enqueue(
      approvalId: '${approval['id']}',
      provider: '${rule['provider']}',
      destination: destination,
      contentVersion: contentVersion,
      body: body,
      visibility: 'public',
      projectId: projectId,
    )..['ruleId'] = rule['id'];
  }
}

/// Raised only when nothing has left this device.
class _NotSent extends StateError {
  _NotSent(super.message);
}
