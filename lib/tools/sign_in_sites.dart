/// Sites the creator can sign in to from a chat. The sign-in page and the
/// check that it worked live in `toolkit/browser_service.py`.
const signInSites = <String, String>{
  'x': 'X',
  'linkedin': 'LinkedIn',
  'youtube': 'YouTube',
  'google': 'Google',
  'instagram': 'Instagram',
  'facebook': 'Facebook',
  'tiktok': 'TikTok',
};

const _hosts = <String, String>{
  'x.com': 'x',
  'twitter.com': 'x',
  'linkedin.com': 'linkedin',
  'youtube.com': 'youtube',
  'accounts.google.com': 'google',
  'instagram.com': 'instagram',
  'facebook.com': 'facebook',
  'tiktok.com': 'tiktok',
};

/// The site a page belongs to, or null when it is not one of [signInSites].
String? signInSiteFor(String url) {
  final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  for (final e in _hosts.entries) {
    if (host == e.key || host.endsWith('.${e.key}')) return e.value;
  }
  return null;
}

/// The sign-in a tool result asks the creator for, if any: an agent asked for
/// one, or its browser stopped at a sign-in page of a known site.
Map<String, dynamic>? signInAsked(
  String tool,
  Map<String, dynamic> result, {
  String project = 'home',
  String role = 'creator-manager',
}) {
  final asked = result['signIn'];
  if (asked is Map && signInSites.containsKey(asked['site']))
    return Map<String, dynamic>.from(asked);
  if (!tool.startsWith('ca_browser_') || result['needsUser'] != true)
    return null;
  if (!(result['blockerReason']?.toString() ?? '').startsWith('Sign-in'))
    return null;
  final site = signInSiteFor(result['url']?.toString() ?? '');
  if (site == null) return null;
  return {
    'site': site,
    'projectId': result['projectId']?.toString() ?? project,
    'role': result['role']?.toString() ?? role,
  };
}
