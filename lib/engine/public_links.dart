import 'dart:io';

class PublicLink {
  const PublicLink({
    this.platform,
    this.id,
    this.canonicalUrl,
    this.rejectionReason,
  });

  final String? platform;
  final String? id;
  final String? canonicalUrl;
  final String? rejectionReason;

  bool get eligible => canonicalUrl != null && rejectionReason == null;
}

final _youtubeId = RegExp(r'^[A-Za-z0-9_-]{11}$');
final _redditId = RegExp(r'^[A-Za-z0-9]+$');
final _videoId = RegExp(r'^[0-9]+$');

PublicLink? normalizePublicLink(String input) {
  PublicLink reject(String reason) => PublicLink(rejectionReason: reason);
  final raw = input.trim();
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.host.isEmpty) return reject('Enter a complete public URL.');
  if (uri.scheme.toLowerCase() != 'https') {
    return reject('Only HTTPS public links are accepted.');
  }
  if (uri.userInfo.isNotEmpty || uri.hasFragment) {
    return reject('Links with credentials or fragments are not accepted.');
  }
  if (uri.port != 443) return reject('Links using a non-standard port are not accepted.');
  final host = uri.host.toLowerCase();
  if (_privateHost(host)) return reject('Private-network links are not accepted.');

  if (const {'youtube.com', 'www.youtube.com', 'm.youtube.com'}.contains(host)) {
    final segments = uri.pathSegments;
    final id = uri.path == '/watch'
        ? uri.queryParameters['v']
        : segments.length >= 2 && const {'shorts', 'live'}.contains(segments[0])
        ? segments[1]
        : null;
    if (id == null || !_youtubeId.hasMatch(id)) {
      return reject('This is not a recognized public YouTube video link.');
    }
    return PublicLink(
      platform: 'YouTube',
      id: id,
      canonicalUrl: 'https://www.youtube.com/watch?v=$id',
    );
  }
  if (host == 'youtu.be') {
    final segments = uri.pathSegments;
    final id = segments.isEmpty ? null : segments.first;
    if (id == null || !_youtubeId.hasMatch(id)) {
      return reject('This is not a recognized public YouTube video link.');
    }
    return PublicLink(
      platform: 'YouTube',
      id: id,
      canonicalUrl: 'https://www.youtube.com/watch?v=$id',
    );
  }
  if (host == 'tiktok.com' || host == 'www.tiktok.com') {
    final match = RegExp(r'^/@([A-Za-z0-9._]+)/video/([0-9]+)$')
        .firstMatch(uri.path);
    if (match == null || !_videoId.hasMatch(match[2]!)) {
      return reject('This is not a recognized public TikTok video link.');
    }
    final id = match[2]!;
    return PublicLink(
      platform: 'TikTok',
      id: id,
      canonicalUrl: 'https://www.tiktok.com/@${match[1]}/video/$id',
    );
  }
  if (host == 'reddit.com' || host == 'www.reddit.com') {
    final match = RegExp(r'^/r/([A-Za-z0-9_]+)/comments/([A-Za-z0-9]+)(?:/|$)')
        .firstMatch(uri.path);
    if (match == null || !_redditId.hasMatch(match[2]!)) {
      return reject('This is not a recognized public Reddit post link.');
    }
    final id = match[2]!;
    return PublicLink(
      platform: 'Reddit',
      id: id,
      canonicalUrl: 'https://www.reddit.com/r/${match[1]}/comments/$id/',
    );
  }
  if (uri.hasQuery) {
    return reject('This site’s query parameters cannot be safely normalized.');
  }
  return PublicLink(
    platform: host,
    canonicalUrl: Uri.https(host, uri.path).toString(),
  );
}

bool _privateHost(String host) {
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal')) {
    return true;
  }
  final address = InternetAddress.tryParse(host);
  if (address == null) return false;
  if (address.type == InternetAddressType.IPv4) {
    return _privateIpv4(address.rawAddress);
  }
  final octets = address.rawAddress;
  return address.isLoopback ||
      octets.every((value) => value == 0) ||
      octets.first == 0xff ||
      octets.length == 16 &&
          octets.take(10).every((value) => value == 0) &&
          octets[10] == 0xff &&
          octets[11] == 0xff &&
          _privateIpv4(octets.sublist(12)) ||
      octets.first == 0xfc ||
      octets.first == 0xfd ||
      octets[0] == 0xfe && (octets[1] & 0xc0) == 0x80;
}

bool _privateIpv4(List<int> parts) =>
    parts[0] == 0 ||
    parts[0] == 10 ||
    parts[0] == 127 ||
    parts[0] >= 224 ||
    parts[0] == 100 && parts[1] >= 64 && parts[1] <= 127 ||
    parts[0] == 169 && parts[1] == 254 ||
    parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31 ||
    parts[0] == 192 &&
        (parts[1] == 0 || parts[1] == 168 || parts[1] == 88) ||
    parts[0] == 198 && (parts[1] == 18 || parts[1] == 19);
