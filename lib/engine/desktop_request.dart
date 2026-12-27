import 'tool_routing.dart';

/// Whether the words the owner typed in this turn are themselves a request to
/// work in an app on their PC. Naming an app, attaching a file, pasting someone
/// else's instructions or asking about a website is not one, so this reads only
/// the owner's own opening instruction, with quoted and pasted material removed.
bool ownerAsksForDesktop(String typed) {
  final lines = typed.replaceAll('\r', '').split('\n');
  final own = <String>[];
  for (final raw in lines) {
    final line = raw.trim();
    // A blank line, a fence or a quoted line starts material the owner is passing along.
    if (line.isEmpty || line.startsWith('```') || line.startsWith('>')) break;
    own.add(line);
    // "Summarise this:" introduces what follows; it is not part of the request.
    if (line.endsWith(':')) return false;
  }
  if (own.isEmpty || own.length > 3) return false;
  var text = own.join(' ').toLowerCase();
  if (text.length > 280) return false;
  if (RegExp(r'https?:|www\.').hasMatch(text)) return false;
  text = text
      .replaceAll(
        RegExp(r'''"[^"]*"|“[^”]*”|‘[^’]*’|`[^`]*`|(?<!\w)'[^']*'(?!\w)'''),
        ' ',
      )
      .replaceAll(
        RegExp(r'''\S*[\\/]\S*|\b[\w-]+\.[a-z0-9]{1,5}\b|\b\w*_\w*\b'''),
        ' ',
      );
  for (final sentence in text.split(RegExp(r'[.!?;]+\s+|[.!?;]+$'))) {
    if (!desktopIntent(sentence)) continue;
    if (_notMine.hasMatch(sentence) || _elsewhere.hasMatch(sentence)) {
      return false;
    }
    if (_ask.hasMatch(sentence.trim())) return true;
  }
  return false;
}

/// The owner telling the agent to act, with the app named after the verb.
final _ask = RegExp(
  r'^(?:(?:hey|ok|okay|please|now|so|then|can you|could you|would you|will you|i want you to|i need you to|go ahead and|let.s)[ ,]+)*'
  r'(?:inspect|use|check|click|press|scroll|fill|type|enter|put|open|select|look at|pause|play|mute|unmute|control|switch|show|zoom)\b',
);

/// Words that make the sentence a report of someone else's instruction, or about a file or text.
final _notMine = RegExp(
  r'\b(says?|said|told|asks?|asked|wrote|writes|according|summari[sz]e|translate|rewrite|proofread|review|quote|'
  r'instructions?|steps|guide|email|message|comment|transcript|script|file|folder|document|attachment|attached|pasted?|'
  r'if|when|whenever|later|tomorrow|every|schedule|remind|someone|they|he|she|do not|don.t|never|without)\b',
);

/// A request about the web, or about getting an app, belongs to the browser or to nobody.
final _elsewhere = RegExp(
  r'https?:|www\.|\b(website|web|site|page|link|online|browser|search|google|youtube|video|article|docs|forum|'
  r'download|install|buy|price|news|latest|version|update|release|tutorial|research|compare|explain|how|what|why)\b',
);
