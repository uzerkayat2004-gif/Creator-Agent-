import 'package:creator_agent/main.dart'
    show browserPostRequest, browserPostTargets;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('browserPostTargets', () {
    test('matches single-platform upload, post, and share requests', () {
      expect(browserPostTargets('Publish this on X'), ['x']);
      expect(browserPostTargets('Post my latest draft on LinkedIn'), ['linkedin']);
      expect(browserPostTargets('Can you upload this to YouTube?'), ['youtube']);
      expect(
        browserPostTargets('Can you upload this video to YouTube?'),
        ['youtube'],
      );
      expect(browserPostTargets('Share this reel to Instagram'), ['instagram']);
      expect(
        browserPostTargets('Please upload the latest short to TikTok'),
        ['tiktok'],
      );
      expect(browserPostTargets('Post this on Threads'), ['threads']);
      expect(browserPostTargets('Upload it to Facebook'), ['facebook']);
      expect(browserPostTargets('Upload this to Twitter now'), ['x']);
    });

    test('matches multi-platform and all-account requests', () {
      expect(
        browserPostTargets('Upload this to YouTube and X'),
        ['youtube', 'x'],
      );
      expect(
        browserPostTargets('Upload this video to YouTube, Instagram, and TikTok'),
        ['youtube', 'instagram', 'tiktok'],
      );
      expect(
        browserPostTargets('Post to X / LinkedIn / Threads'),
        ['x', 'linkedin', 'threads'],
      );
      expect(
        browserPostTargets('Upload this to YouTube and YouTube'),
        ['youtube'],
      );
      const allSites = [
        'youtube',
        'x',
        'linkedin',
        'instagram',
        'tiktok',
        'threads',
        'facebook',
      ];
      expect(browserPostTargets('Post to all accounts'), allSites);
      expect(browserPostTargets('Upload this video to all platforms'), allSites);
      expect(browserPostTargets('Share this short everywhere'), allSites);
      expect(browserPostTargets('Post to all my channels'), allSites);
    });

    test('matches video-only and polite automate-upload requests', () {
      expect(browserPostTargets('Upload this video'), isEmpty);
      expect(browserPostTargets('Can you upload this short?'), isEmpty);
      expect(browserPostTargets('Can you automate uploading this short?'), isEmpty);
      expect(
        browserPostTargets('Can you automate uploading this short to YouTube and X?'),
        ['youtube', 'x'],
      );
    });

    test('ignores non-upload, negated, and general prompts', () {
      for (final prompt in [
        'Make a YouTube Short',
        'Create a video for TikTok',
        'How is YouTube going',
        'How do I grow on YouTube?',
        'Draft a post for X',
        'Never publish this on X',
        "Don't upload this to YouTube",
        'Check my YouTube analytics',
        'What is the best time to post on Instagram?',
        'Upload',
        'Upload my resume to LinkedIn',
        'Post this on my blog',
      ]) {
        expect(browserPostTargets(prompt), isNull, reason: prompt);
      }
    });
  });

  group('browserPostRequest backward compatibility', () {
    test('returns single site id or null for multi/generic/non-upload', () {
      expect(browserPostRequest('Publish this on X'), 'x');
      expect(browserPostRequest('Post my latest draft on LinkedIn'), 'linkedin');
      expect(browserPostRequest('Can you upload this to YouTube?'), 'youtube');
      expect(browserPostRequest('Upload this to YouTube and X'), isNull);
      expect(browserPostRequest('Post to all accounts'), isNull);
      expect(browserPostRequest('Upload this video'), isNull);
      expect(browserPostRequest('Make a YouTube Short'), isNull);
      expect(browserPostRequest('Never publish this on X'), isNull);
      expect(browserPostRequest('Draft a post for X'), isNull);
    });
  });
}
