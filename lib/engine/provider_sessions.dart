import 'dart:io';

import 'accounts.dart' show googlePrefix;

/// Rules for when a chat a provider still holds may be continued, and what is
/// checked before a model and thinking level are used. Pure helpers; the
/// engine keeps the state.

final _levelEnd = RegExp(r'-(minimal|low|medium|high|xhigh|max)$');
final _effortName = RegExp(r'^[a-z]{2,12}$');

/// The model's own name, without the provider in front.
String modelId(String model) =>
    model.startsWith(googlePrefix) ? model.substring(googlePrefix.length) : model.split('/').last;

/// Models a provider conversation can move between. Google names one model
/// once per thinking level, so those share a family; any other model is its
/// own. A chat started with one family is not continued by another.
String modelFamily(String model) {
  final id = modelId(model);
  if (model.startsWith(googlePrefix)) return 'google/${id.replaceFirst(_levelEnd, '')}';
  return 'openai/${id.isEmpty ? 'default' : id}';
}

/// The role a chat's key was made for (`agent:<role>:<thread>`), if it names one.
String? roleOfSession(String sessionKey) {
  final parts = sessionKey.split(':');
  return parts.length >= 3 && parts.first == 'agent' ? parts[1] : null;
}

/// A chat key made for one role is never continued by another role.
bool roleFitsSession(String sessionKey, String agentId) {
  final role = roleOfSession(sessionKey);
  return role == null || role == agentId;
}

/// A provider's model list and the account it was read under.
class ModelListing {
  const ModelListing(this.account, this.levels);
  final String account;

  /// Model name to the thinking levels it offers.
  final Map<String, List<String>> levels;
}

/// The thinking level a reply really runs at. Google's is part of the model
/// name. ChatGPT's is the one asked for when the model offers it, and
/// otherwise `auto`: the model's own usual level.
String usedEffort(bool google, String model, String? asked, List<String>? offered) {
  if (google) return _levelEnd.firstMatch(modelId(model))?.group(1) ?? 'auto';
  if (asked == null || asked == 'auto' || !_effortName.hasMatch(asked)) return 'auto';
  if (offered != null && offered.isNotEmpty && !offered.contains(asked)) return 'auto';
  return asked;
}

/// Deletes the copies of the given conversations that ChatGPT's program saved
/// in the app's own profile folder. Sign-in files there are never opened.
void removeSavedRollouts(String codexHome, Set<String> conversations) {
  if (conversations.isEmpty) return;
  try {
    final dir = Directory('$codexHome${Platform.pathSeparator}sessions');
    if (!dir.existsSync()) return;
    for (final file in dir.listSync(recursive: true, followLinks: false).whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (name.endsWith('.jsonl') && conversations.any(name.contains)) file.deleteSync();
    }
  } on FileSystemException {
    // In use or already gone. The saved link is ended either way.
  }
}
