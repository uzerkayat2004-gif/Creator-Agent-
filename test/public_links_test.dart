import 'package:creator_agent/engine/public_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('YouTube URLs normalize to a video-ID URL and drop tracking', () {
    for (final url in [
      'https://youtube.com/watch?v=dQw4w9WgXcQ&si=share&t=4&list=abc&utm_source=x',
      'https://m.youtube.com/shorts/dQw4w9WgXcQ?feature=share',
      'https://youtu.be/dQw4w9WgXcQ?t=12',
      'https://youtube.com/live/dQw4w9WgXcQ?feature=share',
    ]) {
      final link = normalizePublicLink(url)!;
      expect(link.eligible, isTrue, reason: url);
      expect(link.platform, 'YouTube');
      expect(link.id, 'dQw4w9WgXcQ');
      expect(
        link.canonicalUrl,
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      );
    }
  });

  test('TikTok and Reddit public post links keep canonical content IDs', () {
    expect(
      normalizePublicLink(
        'https://www.tiktok.com/@creator/video/1234567890?utm_source=share',
      )!
          .canonicalUrl,
      'https://www.tiktok.com/@creator/video/1234567890',
    );
    expect(
      normalizePublicLink(
        'https://www.reddit.com/r/history/comments/abc123/post/?utm_source=share',
      )!
          .canonicalUrl,
      'https://www.reddit.com/r/history/comments/abc123/',
    );
  });

  test('hostile hosts and private network addresses are rejected with reasons', () {
    for (final url in [
      'https://youtube.com.attacker.example/watch?v=dQw4w9WgXcQ',
      'https://127.0.0.1/private',
      'https://192.168.1.5/private',
      'http://example.com/video',
    ]) {
      final link = normalizePublicLink(url)!;
      expect(link.eligible, isFalse, reason: url);
      expect(link.rejectionReason, isNotEmpty, reason: url);
    }
  });

  test('unknown query parameters are not forwarded to generic hosts', () {
    final link = normalizePublicLink('https://example.com/video?token=value')!;
    expect(link.eligible, isFalse);
    expect(link.rejectionReason, contains('query parameters'));
  });

  test('invalid YouTube IDs and private IPv6 addresses are rejected', () {
    for (final url in [
      'https://youtube.com/watch?v=short',
      'https://[::]/private',
      'https://[::ffff:127.0.0.1]/private',
    ]) {
      final link = normalizePublicLink(url)!;
      expect(link.eligible, isFalse, reason: url);
      expect(link.rejectionReason, isNotEmpty, reason: url);
    }
  });
}
