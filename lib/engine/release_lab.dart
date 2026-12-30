part of 'creator_ops.dart';

/// Intercepted request bodies. There is deliberately no HTTP client or
/// credential in this library. Media IDs are local stand-ins for upload IDs.
final class Lab {
  int sent = 0;
  String next = 'complete';
  final requests = <Data>[];
  final receipts = <String, Data>{};
  Data? lookup(String attempt) => receipts[attempt];
  void validate(Data j) {
    final p = j['payload'];
    final video = (p['files'] as List).any(
      (a) => RegExp(
        r'\.(mp4|mov|webm)$',
        caseSensitive: false,
      ).hasMatch(a['name']),
    );
    _check(
      {
        'x',
        'linkedin',
        'youtube',
        'instagram',
        'tiktok',
      }.contains(j['provider']),
      'Manual delivery only. Export this version.',
    );
    if ({'youtube', 'tiktok', 'instagram'}.contains(j['provider']))
      _check(video, 'Choose a finished clip or use manual delivery.');
    if (j['provider'] == 'x')
      _check(
        p['text'].toString().runes.length <= 280,
        'Review X length or export a thread.',
      );
    if (j['provider'] != 'youtube')
      _check(
        j['visibility'] == 'public',
        'Use manual delivery for this audience.',
      );
  }

  Data submit(Data j, {void Function(Data)? onAccepted}) {
    validate(j);
    final p = j['payload'];
    final text = p['text'];
    final account = j['account'];
    final media = [
      for (final f in p['files'])
        if (!{'cover', 'thumbnail', 'captions', 'subtitle'}.contains(f['role']))
          'fixture-${f['sha256']}',
    ];
    final (path, body) = switch (j['provider']) {
      'x' => (
        '/2/tweets',
        {
          'text': text,
          if (media.isNotEmpty) 'media': {'media_ids': media},
        },
      ),
      'linkedin' => (
        '/rest/posts',
        {
          'author': account,
          'commentary': text,
          'lifecycleState': 'PUBLISHED',
          'visibility': 'PUBLIC',
          'distribution': {'feedDistribution': 'MAIN_FEED'},
          if (media.isNotEmpty)
            'content': {
              'media': {'id': media.first},
            },
        },
      ),
      'youtube' => (
        '/upload/youtube/v3/videos',
        {
          'snippet': {
            'title': p['title'] ?? text,
            'description': p['description'] ?? '',
            'tags': p['tags'] ?? [],
          },
          'status': {'privacyStatus': j['visibility']},
        },
      ),
      'instagram' => (
        '/$account/media',
        {
          'caption': text,
          'media_type': 'REELS',
          'video_url': 'https://media.invalid/${media.first}',
        },
      ),
      'tiktok' => (
        '/v2/post/publish/video/init/',
        {
          'post_info': {'title': text, 'privacy_level': 'PUBLIC_TO_EVERYONE'},
          'source_info': {
            'source': 'PULL_FROM_URL',
            'video_url': 'https://media.invalid/${media.first}',
          },
        },
      ),
      _ => throw StateError('Manual only.'),
    };
    requests.add({'path': path, 'body': jsonEncode(body)});
    final action = next;
    next = 'complete';
    sent++;
    if (action == 'missing') throw const FormatException();
    final row = <String, dynamic>{
      'attempt': j['attempt'],
      'account': action == 'wrong' ? 'other' : account,
      'channel': j['target']?['channel'],
      'visibility': action == 'visibility' ? 'other' : j['visibility'],
      'hash': j['approval'],
      'remote': 'lab-${j['attempt']}',
      'status': {'processing', 'failed', 'partial'}.contains(action)
          ? action
          : 'complete',
      'published': j['attemptAt'],
    };
    receipts[j['attempt']] = row;
    onAccepted?.call(row);
    if (action == 'lost') throw const FormatException();
    return row;
  }
}
