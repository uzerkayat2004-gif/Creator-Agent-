/// Reads creative choices, story types and standing rules out of ordinary
/// sentences. Local and deterministic: no model, no network, no workspace.
library;

/// One creative choice found in a sentence.
class CreativePick {
  const CreativePick(
    this.dimension,
    this.value, {
    this.destination,
    this.exclude = false,
  });

  final String dimension;
  final Object value;

  /// The platform this applies to when the sentence tied it to one.
  final String? destination;

  /// The creator ruled this value out.
  final bool exclude;

  Map<String, dynamic> toJson() => {
    'dimension': dimension,
    'value': value,
    'destination': ?destination,
    if (exclude) 'exclude': true,
  };

  static CreativePick fromJson(Map json) => CreativePick(
    '${json['dimension']}',
    json['value'] as Object,
    destination: json['destination']?.toString(),
    exclude: json['exclude'] == true,
  );

  @override
  String toString() =>
      '${exclude ? 'not ' : ''}$dimension=$value${destination == null ? '' : '@$destination'}';
}

enum SegmentKind { request, statement, narrative, question, otherVoice }

class CreatorSegment {
  const CreatorSegment(this.text, this.kind);
  final String text;
  final SegmentKind kind;

  /// Only the creator's own request or statement can hold a preference.
  bool get own => kind == SegmentKind.request || kind == SegmentKind.statement;
}

/// Dimensions where several values can stand together.
const manyValued = {'destination', 'format', 'asset', 'instruction'};

/// Dimensions that only mean something when a video is made.
const videoOnly = {
  'duration',
  'presence',
  'voice',
  'visual_style',
  'captions',
  'aspect',
  'sound',
  'shot_cadence',
};

const videoFormats = {'short_video', 'long_video', 'reel'};
bool isVideoFormat(Object? f) => videoFormats.contains(f);

const destinationLabels = <String, String>{
  'x': 'X',
  'linkedin': 'LinkedIn',
  'instagram': 'Instagram',
  'youtube': 'YouTube',
  'tiktok': 'TikTok',
  'facebook': 'Facebook',
  'threads': 'Threads',
  'bluesky': 'Bluesky',
  'reddit': 'Reddit',
  'pinterest': 'Pinterest',
  'newsletter': 'Newsletter',
  'podcast': 'Podcast',
  'livestream': 'Livestream',
  'blog': 'Blog',
  'brand': 'Brand deliverable',
};

String destinationLabel(String id) =>
    destinationLabels[id.toLowerCase()] ??
    (id.isEmpty ? id : '${id[0].toUpperCase()}${id.substring(1)}');

/// The stable name of a destination, from its label or a name for it.
String destinationId(String label) {
  final low = label.trim().toLowerCase();
  for (final e in destinationLabels.entries) {
    if (e.value.toLowerCase() == low) return e.key;
  }
  return switch (low) {
    'twitter' || 'x.com' || 'x / twitter' => 'x',
    'youtube short' || 'youtube shorts' || 'shorts' => 'youtube',
    'instagram reels' || 'reels' || 'ig' => 'instagram',
    _ => low,
  };
}

RegExp _r(String s) => RegExp(s, caseSensitive: false);

final _destinations = <String, RegExp>{
  'x': RegExp(
    r'(?<![\w@/.])X(?![\w.-])|\b(?:[Tt]witter|[Tt]weet(?:s|ing|ed)?|x\.com|(?:on|for|to) [Xx](?=\s*(?:$|[,.;!]|and\b|plus\b|today\b|tomorrow\b))|x (?:posts?|threads?|versions?|drafts?|copy))\b',
  ),
  'linkedin': _r(r'\blinked ?in\b'),
  'instagram': _r(r'\b(?:instagram|insta|ig|reels?)\b'),
  'youtube': _r(r'\b(?:you ?tube|yt)\b'),
  'tiktok': _r(r'\btik ?toks?\b'),
  'facebook': _r(r'\bfacebook\b'),
  'threads': RegExp(r'\b(?:on|for|to) Threads\b'),
  'bluesky': _r(r'\bbluesky\b'),
  'reddit': _r(r'\breddit\b'),
  'pinterest': _r(r'\bpinterest\b'),
  'newsletter': _r(r'\b(?:newsletters?|substack|email (?:list|issue))\b'),
  'podcast': _r(r'\bpodcasts?\b'),
  'livestream': _r(r'\b(?:live ?streams?|twitch)\b'),
  'blog': _r(r'\bblogs?(?: posts?)?\b'),
  'brand': _r(r'\b(?:sponsor(?:ed|ship)?|brand) (?:deliverables?|videos?|posts?|briefs?|package)\b'),
};

final _formats = <String, RegExp>{
  'text': _r(
    r'\b(?:text[- ]only|only text|just (?:the )?text|text posts?|written posts?|text versions?|tweets?)\b',
  ),
  'thread': _r(r'\bthreads?\b'),
  'long_video': _r(
    r'\b(?:long[- ]?form(?: videos?)?|long (?:youtube )?videos?|documentar(?:y|ies)|full[- ]length videos?|\d{1,2}[- ]minute (?:\w+ )?(?:videos?|documentar(?:y|ies)))\b',
  ),
  'short_video': _r(
    r'\b(?:short[- ]?form(?: videos?)?|reels?|youtube shorts?|shorts?(?= (?:about|on|for|from|out|with|and|video)|[,.;!]|$)|(?<!long )(?<!full-length )videos?|clips?|tik ?toks?)\b',
  ),
  'carousel': _r(r'\b(?:carousels?|swipe posts?|slides)\b'),
  'image': _r(r'\b(?:image posts?|images?|infographics?|photos? posts?|graphics?)\b'),
  'article': _r(r'\b(?:articles?|essays?|long posts?)\b'),
  'story': _r(r'\b(?:instagram stor(?:y|ies)|story (?:beats|frames|slides))\b'),
  'shot_list': _r(r'\bshot ?lists?\b'),
};

const _spelled = <String, int>{
  'ten': 10, 'fifteen': 15, 'twenty': 20, 'thirty': 30, 'forty': 40,
  'forty-five': 45, 'fifty': 50, 'sixty': 60, 'ninety': 90, 'one': 1,
  'two': 2, 'three': 3, 'five': 5, 'eight': 8, 'a': 1,
};
final _seconds = _r(
  r'\b(\d{1,3}|ten|fifteen|twenty|thirty|forty(?:-five)?|fifty|sixty|ninety)(?:\s*|-)(?:seconds?|secs?|s)\b(?! (?:slide|shot|scene))',
);
final _minutes = _r(
  r'\b(\d{1,3}|one|two|three|five|eight|ten|fifteen|twenty|a)(?:\s*|-)(?:minutes?|mins?)\b',
);

/// Single choices written in words, tried in order; the first match of each
/// dimension wins.
final _single = <(String, Object, RegExp)>[
  ('presence', 'faceless', _r(r"\b(?:faceless|no face|without (?:showing )?my face|(?:don'?t|do not|never) show my face|not on camera|off camera)\b")),
  ('presence', 'on_camera', _r(r'\b(?:face[- ]to[- ]camera|talking[- ]head|on[- ]camera|with my face|show my face|me talking)\b')),
  ('voice', 'none', _r(r'\b(?:no (?:voice ?over|narration|voice)|without (?:a )?(?:voice ?over|narration)|silent)\b')),
  ('voice', 'reaction', _r(r'\breaction\b')),
  ('voice', 'narration', _r(r'\b(?:narrat(?:ed|ion|or)|voice ?over|voiced)\b')),
  ('visual_style', 'picture_led', _r(r'\b(?:picture|photo|image|still)s?[- ](?:led|based|driven)\b')),
  ('visual_style', 'screen_recording', _r(r'\bscreen (?:recording|capture|share)s?\b')),
  ('visual_style', 'animation', _r(r'\b(?:animated video|animation|motion graphics)\b')),
  ('captions', 'none', _r(r'\b(?:no|without|skip the) (?:captions?|subtitles?)\b')),
  ('captions', 'plain', _r(r'\b(?:plain|simple|clean|minimal|basic)(?: white)? (?:captions?|subtitles?|subs)\b')),
  ('captions', 'animated', _r(r'\b(?:animated|bold|bouncy|colou?rful|karaoke|word[- ]by[- ]word) (?:captions?|subtitles?|subs)\b')),
  ('captions', 'on', _r(r'\b(?:with|add|include|keep) (?:the )?(?:captions?|subtitles?)\b')),
  ('aspect', 'vertical', _r(r'\b(?:vertical|9:16)\b')),
  ('aspect', 'horizontal', _r(r'\b(?:horizontal|landscape|16:9)\b')),
  ('sound', 'no_music', _r(r'\b(?:no|without) (?:background )?music\b')),
  ('sound', 'music', _r(r'\b(?:with|add|soft|quiet|light) (?:background )?music\b')),
  ('shot_cadence', 'fast', _r(r'\b(?:fast|quick) (?:cuts|pacing|cutting)\b')),
  ('shot_cadence', 'slow', _r(r'\b(?:slow|calm|long) (?:cuts|pacing|shots)\b')),
  ('emoji', 'none', _r(r"\b(?:no|without|skip|avoid|never use|don'?t use|do not use|stop using|drop the) (?:any )?emojis?\b")),
  ('emoji', 'light', _r(r'\b(?:one|a few|some|light) emojis?\b')),
  ('hashtags', 'none', _r(r"\b(?:no|without|skip|avoid|never (?:use|want|add|like)|don'?t (?:use|want|like|add)|do not (?:use|want|like|add)|hate|stop using|drop the) (?:any |using )?hashtags?\b")),
  ('hashtags', 'some', _r(r'\b(?:one|two|three|a few|some|add) hashtags?\b')),
  ('links', 'none', _r(r'\b(?:no|without|skip) (?:any )?links?\b')),
  ('call_to_action', 'none', _r(r"\b(?:no|without|skip|drop|avoid|never (?:add|use)|don'?t (?:add|use)) (?:the |an? |any )?(?:call[- ]to[- ]action|cta)s?\b")),
  ('call_to_action', 'soft', _r(r'\b(?:soft|gentle) (?:call[- ]to[- ]action|cta)\b')),
  ('perspective', 'first_person', _r(r'\bfirst[- ]person\b')),
  ('perspective', 'company', _r(r'\b(?:company|brand|third[- ]person) (?:voice|perspective|point of view)\b')),
  ('structure', 'reflection', _r(r'\breflections?\b')),
  ('length', 'short', _r(r'\b(?:concise|brief|punchy|tight|shorter|(?:short|quick) (?:tweet|posts?|x posts?|captions?|message|linked ?in posts?))\b')),
  ('length', 'long', _r(r'\b(?:longer|detailed|in[- ]depth) (?:posts?|captions?|version|write[- ]?up|linked ?in posts?)\b')),
  ('tone', 'less_promotional', _r(r"\b(?:less (?:promotional|salesy|pushy)|not (?:so |too )?(?:promotional|salesy)|don'?t (?:sound|be) (?:salesy|promotional))\b")),
  ('tone', 'casual', _r(r'\b(?:casual|relaxed|informal|conversational|chatty)\b')),
  ('tone', 'professional', _r(r'\b(?:professional|formal|businesslike)\b')),
  ('tone', 'warm', _r(r'\b(?:warm|warmer|friendly|friendlier)\b')),
  ('tone', 'direct', _r(r'\b(?:direct|blunt|matter[- ]of[- ]fact|plain[- ]spoken)\b')),
  ('tone', 'funny', _r(r'\b(?:funny|funnier|witty|humou?rous|playful)\b')),
  ('opening', 'question', _r(r'\b(?:open|start|begin) with a question\b')),
  ('opening', 'number', _r(r'\b(?:open|start|begin) with (?:the|a) number\b')),
  ('opening', 'outcome', _r(r'\b(?:open|start|begin) with (?:the|an?) (?:outcome|result|ending)\b')),
  ('script_style', 'checklist', _r(r'\b(?:checklist|shot ?list|bullet points|talking points)\b')),
  ('script_style', 'word_for_word', _r(r'\b(?:word[- ]for[- ]word|full script|exact script)\b')),
  ('stop_point', 'outline', _r(r'\b(?:stop at|only|just) (?:the |an? )?outline\b')),
  ('stop_point', 'script', _r(r'\b(?:stop at|only|just) (?:the |a )?script\b')),
  ('stop_point', 'no_render', _r(r"\b(?:don'?t|do not|no) render(?:ing)?\b")),
  ('review_style', 'one_by_one', _r(r'\b(?:one (?:at a time|by one)) (?:review|approval)|review (?:each|them) (?:separately|one by one)\b')),
];

/// Every value a choice may have. Nothing outside this list is accepted from
/// a model. Length in seconds is checked as a number.
final creativeValues = <String, Set<Object>>{
  'format': _formats.keys.toSet(),
  'destination': destinationLabels.keys.toSet(),
  'duration': const {},
  for (final (dimension, _, _) in _single)
    dimension: {for (final (d, v, _) in _single) if (d == dimension) v},
};

/// Text dimensions that belong to a platform when the clause names one.
const _perPlatform = {
  'perspective', 'structure', 'length', 'tone', 'opening', 'emoji',
  'hashtags', 'links', 'call_to_action',
};

final _notBefore = _r(
  r"(?:\b(?:no|not|skip(?:ping)?|without|except|instead of|rather than|never|drop|avoid|stop)(?: (?:post(?:ing)?|us(?:e|ing)|mak(?:e|ing)|do(?:ing)?|writ(?:e|ing)))?(?: (?:on|for|to|with|it on|this on|that on))?|\b(?:don'?t|do not) (?:\w+ ){1,3}?(?:on|for|to|with)?)\s*(?:an?|the|any|my|more)?\s*$",
);

final _url = RegExp(r'(?:https?://|www\.)\S+');
final _clause = _r(r'\s*[,;:]\s*|\s+(?:and|then|plus|but|while)\s+|\s+[–—-]\s+');

String withoutUrls(String text) => text.replaceAll(_url, ' ');

/// The choices one of the creator's own sentences makes. The caller decides
/// whether the sentence is the creator's; this only reads it.
List<CreativePick> picksIn(String sentence) {
  final text = withoutUrls(sentence).trim();
  if (text.isEmpty) return const [];
  final out = <CreativePick>[];
  final seen = <String>{};
  void add(CreativePick p) {
    if (seen.add('$p')) out.add(p);
  }

  final only = <String>{};
  String? carried;
  for (final clause in text.split(_clause)) {
    if (clause.trim().isEmpty) continue;
    bool negated(int at) => _notBefore.hasMatch(clause.substring(0, at));
    final here = <String>{};
    for (final e in _destinations.entries) {
      for (final m in e.value.allMatches(clause)) {
        final no = negated(m.start);
        if (!no) here.add(e.key);
        add(CreativePick('destination', e.key, exclude: no));
      }
    }
    if (here.length == 1) carried = here.single;
    final lone = here.length == 1 ? here.single : here.isEmpty ? carried : null;
    final spans = <(int, int)>[];
    for (final e in _formats.entries) {
      for (final m in e.value.allMatches(clause)) {
        // "long video" is one choice, not also a short one; "picture-led" and
        // "video call" are not formats.
        if (spans.any((s) => m.start < s.$2 && m.end > s.$1)) continue;
        if (RegExp(r'^\s*(?:call|chat|meeting)', caseSensitive: false).hasMatch(clause.substring(m.end))) continue;
        spans.add((m.start, m.end));
        add(CreativePick('format', e.key, exclude: negated(m.start)));
        if (RegExp(r'text[- ]only|only text|just', caseSensitive: false).hasMatch(m[0]!)) only.add(e.key);
      }
    }
    final s = _seconds.firstMatch(clause), min = _minutes.firstMatch(clause);
    final n = s?[1] ?? min?[1];
    if (n != null) {
      final v = int.tryParse(n) ?? _spelled[n.toLowerCase()] ?? 0;
      if (v > 0) add(CreativePick('duration', s != null ? v : v * 60));
    }
    final done = <String>{};
    for (final (dimension, value, cue) in _single) {
      if (done.contains(dimension) || !cue.hasMatch(clause)) continue;
      done.add(dimension);
      add(CreativePick(
        dimension,
        value,
        destination: _perPlatform.contains(dimension) ? lone : null,
      ));
    }
  }
  // "Text only" rules the rest out, and a stated length makes a video long.
  if (only.contains('text')) {
    out.removeWhere((p) => p.dimension == 'format' && !p.exclude && isVideoFormat(p.value));
  }
  final duration = out.where((p) => p.dimension == 'duration').firstOrNull?.value;
  if (duration is int && duration > 180) {
    final i = out.indexWhere((p) => p.dimension == 'format' && p.value == 'short_video');
    if (i >= 0) out[i] = CreativePick('format', 'long_video', exclude: out[i].exclude);
  }
  final ids = <String>{};
  out.retainWhere((p) => ids.add('$p'));
  return out;
}

final _quotes = RegExp(r'“[^”]{3,}”|"[^"]{3,}"');
final _otherVoice = RegExp(
  r"\b(?:[Hh]e|[Ss]he|[Tt]hey|[Ss]omeone|[Ee]veryone|[Pp]eople|[Mm]y (?:friend|competitor|client|customer|boss|co-?founder|partner|audience|viewers?|followers?|editor|team|wife|husband)|[Oo]ur (?:client|customer|audience|competitor|users?)s?|[Tt]he (?:client|customer|comments?|article|video|guide|docs?|post|agency|audience|report|assistant|model|page)|[Aa] (?:viewer|follower|friend|customer|client|commenter)|(?!I\b|We\b|You\b|Please\b|Always\b|Never\b)[A-Z][a-z]{2,}) (?:always |usually |never |just |also )?(?:says?|said|prefers?|likes?|wants?|wanted|asked|told|thinks?|recommends?|recommended|suggests?|suggested|uses|wrote|commented|loves?|hates?|swears?)\b",
);
final _notMine = _r(r'^(?:according to|as .{2,30} (?:says?|puts it)|quote:|comment:|transcript:|result:|output:)');
const _verbs =
    r"make|turn|create|write|draft|cut|edit|prepare|produce|do|give|use|keep|post|shorten|tighten|publish|render|record|choose|pick|go with|start|build|put|add|skip|drop|share|trim|stick|switch|try|have|get|don'?t|do not|stop|never|always|leave|remove|call|title";
final _asks = _r(
  "(?:^|[,;:.]\\s*|\\b(?:and|then|please|now|so|just|let'?s|let us|(?:can|could|would|will) (?:you|we)(?: please)?|i(?:'d| would)? (?:want|like|need|love)(?: you| us)? to|we should|actually|instead|ok(?:ay)?|also|here|today|this time|(?:posts?|videos?|stories|setbacks?|demos?|wins|updates|shorts|reels|content)),?\\s+)(?:$_verbs)\\b",
);
final _wants = _r(
  r"\b(?:i (?:prefer|always (?:use|want|do|post|make)|never (?:use|want|post|do)|usually (?:use|want|do|post|make)|like (?:my|to|the|it)|love|hate|want|don'?t (?:want|like)|no longer|decided to)|i'?d (?:like|prefer|rather)|my (?:usual|preferred|default|favou?rite|style|name|channel|audience|goal|timezone|series|brand|posting schedule)|we (?:decided|agreed|always (?:use|post)))\b",
);
final _politeAsk = _r(
  r"^(?:so |and |ok(?:ay)?,? |hey,? |also,? )?(?:can|could|would|will|shall|should) (?:you|we|i)\b.{0,40}\b(?:make|turn|create|write|draft|use|do|cut|shorten|post|prepare|have|keep|render|produce|get|put|build|edit)\b",
);
final _advice = _r(r"^(?:so |and |also,? )?(?:should|shall) (?:i|we)\b|\b(?:do you think|is it better|would it be better|what if|which)\b");
final _story = _r(
  r'\b(?:i|we|it|they|he|she|you|that|this|which)\b.{0,40}\b(?:was|were|took|had|went|got|spent|lost|broke|found|made|said|kept|came|felt|did|could|\w{3,}ed)\b',
);

/// Splits a message into sentences and says whose words each one is.
List<CreatorSegment> segmentsOf(String message) {
  final out = <CreatorSegment>[];
  final plain = withoutUrls(message.replaceAll('’', "'"));
  for (final m in RegExp(r'[^.!?\n]+(?:\.(?=\d)[^.!?\n]*)*[.!?\n]?').allMatches(plain)) {
    final raw = m[0]!.trim();
    final text = raw.replaceAll(_quotes, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').length < 2) continue;
    out.add(CreatorSegment(text, _kindOf(text)));
  }
  return out;
}

SegmentKind _kindOf(String text) {
  if (_notMine.hasMatch(text) || _otherVoice.hasMatch(text)) {
    return SegmentKind.otherVoice;
  }
  if (text.endsWith('?')) {
    return _politeAsk.hasMatch(text) && !_advice.hasMatch(text)
        ? SegmentKind.request
        : SegmentKind.question;
  }
  if (standingCue.hasMatch(text) && (_asks.hasMatch(text) || _wants.hasMatch(text) || picksIn(text).isNotEmpty)) {
    return SegmentKind.statement;
  }
  if (_wants.hasMatch(text)) return SegmentKind.statement;
  if (_asks.hasMatch(text)) return SegmentKind.request;
  // A bare correction: "30 seconds, plain captions".
  if (text.split(' ').length <= 14 &&
      !_r(r"^(?:we|they|it|he|she|you|our|i|there)\b").hasMatch(text) &&
      !_story.hasMatch(text) && picksIn(text).isNotEmpty) {
    return SegmentKind.request;
  }
  return SegmentKind.narrative;
}

final standingCue = _r(
  r"\b(?:from now on|going forward|as a rule|by default|always|every time|each time|any ?time i|whenever|never|every (?:founder|history|setback|story|demo|win)|for all (?:my|founder|history|future)|don'?t ever|stop (?:using|adding|writing|posting|suggesting|making)|for good|permanently)\b",
);
final oneOffCue = _r(
  r'\b(?:just this once|this time(?: only)?|for (?:this|today.?s) (?:one|email|draft|post|message|story|video|tweet)|one[- ]off|only (?:today|this time|this one|for today)|(?:only|just|instead) (?:for )?today|today only|just for (?:now|today)|only for now|for today|tonight)\b|\bonly\b.{0,20}\btoday\b|\btoday\b.{0,20}\bonly\b',
);

/// The creator wants this kept to the conversation.
final keepPrivateCue = _r(
  r"\b(?:just|only) (?:venting|letting off steam|telling you|thinking out loud|sharing with you|between us)\b|\bvent(?:ing)? (?:for a|to you)\b|\bneed(?:ed)? to vent\b|\bkeep (?:this|that|it|these)(?: \w+)? (?:private|secret|between us|to yourself|confidential|off the record)\b|\b(?:in confidence|off the record|between (?:us|you and me)|just between)\b|\bdear diary\b|\b(?:diary|journal) (?:note|entry)\b|\bnot for (?:content|posting|publishing|sharing|the public)\b|\b(?:don'?t|do not) (?:make|turn|post|share|publish|use|draft|create|do|prepare) (?:this|that|it|anything|content|a thing)\b|\bnothing public\b|\b(?:just|only) remember (?:this|that|it)\b|\bno (?:content|posts?) (?:from|about|out of) (?:this|that|it)\b",
);

final _usual = _r(r'\b(?:my|the|our) (?:usual|normal|regular)\b|\b(?:same|like) (?:as|way as) (?:usual|always|last time|before)\b|\bas usual\b');
bool asksForUsual(String text) => _usual.hasMatch(text);

/// A rule that lets a story start private preparation by itself.
final _tells = _r(
  r'\b(?:whenever|every ?time|each ?time|any ?time|when(?:ever)?|if) (?:i|we) (?:\w+ )?(?:share|tell|talk|mention|describe|bring|give|send|say|have|post|hit)\b',
);
final _prepares = _r(
  r'\b(?:prepare|make|create|draft|turn|produce|start|build|write|put together|do|get)\b',
);
bool isPreparationRule(String sentence) {
  final cue = _tells.firstMatch(sentence);
  return cue != null &&
      _prepares.hasMatch(sentence.replaceRange(cue.start, cue.end, ' ')) &&
      !_r(r"\b(?:don'?t|do not|never|stop) (?:\w+ )?(?:prepare|make|create|draft|turn|produce|start|build|write)\b").hasMatch(sentence);
}

// --- Story types ------------------------------------------------------------

final _history = _r(
  r'\b(?:ancient|medieval|romans?|empires?|emperors?|\w+ century|centuries|dynasty|pharaohs?|vikings?|ottomans?|napoleon\w*|world war|civil war|historical|histories|history|legions?|cathedrals?|renaissance|archaeolog\w*|aqueducts?|(?:1[0-8]\d\d|\d{1,4} ?(?:bc|bce|ad|ce))s?)\b',
);
final _business = _r(
  r"\b(?:launch\w*|releas\w+|ship(?:ped|ping)?|builds?|deploy\w*|features?|products?|apps?|start-?ups?|customers?|clients?|onboarding|sign-?ups?|checkout|pricing|investors?|pitch|hires?|hiring|sprints?|code\w*|servers?|databases?|apis?|websites?|site|landing page|prototypes?|beta|users?|saas|invoices?|payments?|billing|migrations?|founders?|company|business|integrations?|pipelines?|software|bugs?|roadmap|demos?|contract|supplier|shipment|stock|store|dashboard|login|emails? (?:queue|service)|backend|frontend|update|subscriptions?|refunds?|cloud|domain|partners?|deadlines?|homepage|testers?|sales?|ads?|budget|branch|developers?|importer|plan|shop|orders?|deals?|suppliers?|settings?|servers?)\b",
);
final _setback = _r(
  r"\b(?:melted|died|(?:throw|threw|thrown) (?:away|out)|offline|unavailable|forgot\w*|pulled out|backed out|walked away|cancell?ed (?:on us|the|our)|vanished|deleted (?:the|our|my) (?:wrong|whole)|wiped|locked out|expired|overcharged|leaked|froze|frozen|had to (?:redo|rebuild|restart|rewrite|restore|cancel)|from scratch|(?:ate|swallowed|killed|ruined|consumed|cost|burned|burnt|wrecked) (?:\w+ ){0,3}(?:weekends?|days?|nights?|weeks?|hours|sleep|evenings?|month)|(?:took|spent|lost|wasted|needed|burned) (?:\w+ ){0,5}(?:hours?|days?|weeks?|nights?|weekends?|evenings?|saturday|sunday|month)|broke|broken|breaks|crash\w*|outage|went down|down for|bugs?|errors?|fail\w*|stuck|blocked|delay\w*|setbacks?|slipped|postpon\w*|roll(?:ed)? ?back|missed (?:the |our |a )?(?:deadline|date|launch)|went wrong|gone wrong|mistakes?|mess(?:ed|y)?|disaster|fell (?:apart|through|over)|scrapp?ed|rejected|churn\w*|lost (?:a|an|our|the|my) \w+|did ?n.?t work|does ?n.?t work|not working|stopped (?:working|sending|loading)|backfired|regression|incident|corrupt\w*|hiccup|snag|hit a wall|all-?nighter|debugg\w*|issues?|problems?|struggl\w+|nightmare|chasing|hunting (?:down|for)|wrestl\w+|blew up|unravell?ed|collapsed|refund\w* everyone|start(?:ed)? over)\b",
);
final _win = _r(
  r'\b(?:milestone|first (?:\w+ )?(?:customers?|sales?|users?|hire|client|revenue)|closed (?:our|the|a) \w+|raised|profitable|sold out|doubled|tripled|grew|record (?:day|week|month)|went live|signed (?:our|a|the)|finally (?:launched|shipped|released)|launched|hit (?:\w+ )?\d[\d,.k]*|celebrat\w+)\b',
);
final _demo = _r(r'\b(?:demos?|walk-?through|feature tour|use case|how (?:it|our \w+|the \w+) works|show(?:ing|case)? (?:the|our) (?:product|feature|app))\b');
final _tutorial = _r(r'\b(?:how to|step[- ]by[- ]step|tutorial|tips for|guide to)\b');
final _personal = _r(r'\b(?:my (?:mum|mom|dad|wife|husband|daughter|son|kids?|dog|cat|doctor|therap\w+|health|marriage|sister|brother)|hospital|funeral|birthday|holiday|divorce)\b');
final _me = _r(r'\b(?:i|we|my|our|me|us|i.m|we.re|i.ve|we.ve)\b');

/// Signs that something went badly, whatever the event was.
final _against = _r(
  r"\b(?:no ?(?:one|body)|never|couldn'?t|could not|can'?t|cannot|won'?t|wouldn'?t|didn'?t|did not|nothing|zero|wrong|blank|late|lose|loses|losing|lost|quit|resigned|said no|turned (?:us|me|it) down|declined|refused|fault|waste|useless|unusable|terrible|awful|painful|worse|worst|too (?:late|few|little|slow|expensive)|unpaid|angry|furious|chewed|down again|under-?priced|over-?priced|burned)\b",
);
final _worked = _r(r"\b(?:finally (?:works?|fixed|shipped|launched)|loved (?:it|them)|thrilled|success\w*|so happy|proud|best (?:day|week|month))\b");

/// True for the creator's own story whose kind the words alone do not settle.
bool storyKindUnsure(String text, String? storyClass) =>
    (storyClass == null || storyClass == 'founder_story') && _me.hasMatch(withoutUrls(text));

/// What kind of story a text tells, from its meaning rather than from any
/// one word it shares with an earlier story. Null when it is not a story.
String? storyClassOf(String text) {
  final t = withoutUrls(text);
  final mine = _me.hasMatch(t);
  final business = _business.allMatches(t).map((m) => m[0]!.toLowerCase()).toSet().length;
  final setback = _setback.hasMatch(t);
  final past = _history.allMatches(t).length;
  if (past > 0 && (past > 1 || !(mine && business > 0) || _r(r'\b(?:about|on) (?:\w+ ){0,3}(?:roman|ancient|medieval|history)').hasMatch(t))) {
    return 'history_story';
  }
  if (_personal.hasMatch(t) && business == 0) return 'personal';
  if (business > 0 && setback) return 'founder_setback';
  if (_tutorial.hasMatch(t)) return 'tutorial';
  if (_demo.hasMatch(t)) return 'product_demo';
  if (business > 0 && _win.hasMatch(t) && !_against.hasMatch(t)) return 'founder_win';
  if (mine && business > 0 && _against.hasMatch(t) && !_worked.hasMatch(t)) return 'founder_setback';
  if (business > 0 && mine) return 'founder_story';
  if (setback && mine && _r(r'\b(?:work|project|team|ship|deadline)\b').hasMatch(t)) return 'founder_setback';
  return null;
}

final _seriesWord = _r(r'\b(?:series|episodes?|instal?lments?|season)\b');
final _seriesNames = RegExp(
  r'''\b(?:[Mm]y|[Oo]ur|[Tt]he|[Ff]or|[Ii]n|[Oo]f)\s+["“']?([\p{L}\p{N}][\p{L}\p{N}'’&-]*(?:\s+[\p{L}\p{N}][\p{L}\p{N}'’&-]*){0,4}?)["”']?\s+[Ss]eries\b(?!\s+[A-F]\b)|\b[Ss]eries\s+(?:called|named)\s+["“']?([\p{L}\p{N}][\p{L}\p{N}'’&-]*(?:\s+(?!and\b|with\b|always\b|use\b|should\b)[\p{L}\p{N}][\p{L}\p{N}'’&-]*){0,4})''',
  unicode: true,
);
const _noSeries = {
  'my', 'our', 'the', 'a', 'an', 'this', 'that', 'whole', 'entire', 'new', 'next', 'last', 'first', 'same', 'other', 'another',
  'world', 'time', 'tv', 'video', 'videos', 'short', 'mini', 'current', 'old', 'content', 'post', 'whole new', 'web',
};

/// The series a text names, or one of [known] it is clearly about. Two
/// different series in one text name neither.
String? seriesNamed(String text, Iterable<String> known) {
  final plain = withoutUrls(text), low = plain.toLowerCase();
  final found = <String, String>{};
  for (final k in known) {
    final at = RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(k.toLowerCase())}(?![\\p{L}\\p{N}])', unicode: true);
    if (at.hasMatch(low) && (_seriesWord.hasMatch(plain) || k != k.toLowerCase() && plain.contains(k))) found[k.toLowerCase()] = k;
  }
  if (found.isEmpty) {
    for (final m in _seriesNames.allMatches(plain)) {
      final name = (m[1] ?? m[2] ?? '').trim().replaceFirst(RegExp(r'^(?:my|our|the|a|this|that)\s+', caseSensitive: false), '');
      if (name.length < 2 || _noSeries.contains(name.toLowerCase())) continue;
      found[name.toLowerCase()] = name;
    }
  }
  return found.length == 1 ? found.values.single : null;
}

final _named = <(String, RegExp)>[
  ('history_story', _r(r'\bhistor(?:y|ical) (?:stor(?:y|ies)|videos?|shorts?|content|posts?|episodes?)\b|\bfor history\b')),
  ('founder_setback', _r(r'\b(?:(?:founder|product|startup|business|launch|build) )?(?:setbacks?|failures?|mistakes|hard days?|bad (?:days?|weeks?))\b|\b(?:something|things) (?:goes|go|went|going) wrong\b|\bsomething breaks\b')),
  ('founder_win', _r(r'\b(?:founder |product |business )?(?:wins|win stories|milestones?|good news)\b')),
  ('product_demo', _r(r'\b(?:product )?demos?\b')),
  ('tutorial', _r(r'\b(?:tutorials?|how-?tos?)\b')),
  ('founder_story', _r(r'\b(?:founder|startup|build(?:ing)? in public) (?:stor(?:y|ies)|posts?|content|updates?|moments?)\b')),
];

/// The story type a rule is about: "for founder setbacks".
String? storyClassNamed(String text) =>
    _named.where((e) => e.$2.hasMatch(text)).firstOrNull?.$1;

/// How well a rule for [rule] fits a story of type [story]: 2 exact, 1 the
/// wider family, 0 a rule for everything, null when it does not apply.
int? storyClassFit(String? rule, String? story) {
  if (rule == null || rule.isEmpty) return 0;
  if (rule == story) return 2;
  if (rule == 'founder_story' && story != null && story.startsWith('founder_')) return 1;
  return null;
}

const storyClassNames = <String, String>{
  'founder_setback': 'founder setbacks',
  'founder_win': 'founder wins',
  'founder_story': 'founder stories',
  'product_demo': 'product demos',
  'history_story': 'history stories',
  'tutorial': 'tutorials',
  'personal': 'personal moments',
};
String storyClassName(String? c) =>
    c == null || c.isEmpty ? 'your work' : storyClassNames[c] ?? '${c.replaceAll('_', ' ')} content';

/// One choice in the creator's words.
String pickLabel(String dimension, Object value) {
  final v = '$value';
  return switch (dimension) {
    'destination' => destinationLabel(v),
    'format' => const {
      'text': 'a text post',
      'thread': 'a thread',
      'short_video': 'a short video',
      'long_video': 'a long video',
      'carousel': 'a carousel',
      'image': 'an image',
      'article': 'an article',
      'story': 'story frames',
      'shot_list': 'a shot list',
    }[v] ?? v.replaceAll('_', ' '),
    'duration' => value is int && value >= 120 && value % 60 == 0 ? '${value ~/ 60} minutes long' : '$v seconds long',
    'presence' => v == 'faceless' ? 'without your face' : 'with you on camera',
    'voice' => const {'narration': 'narrated', 'reaction': 'your reaction', 'none': 'no voice'}[v] ?? v,
    'visual_style' => const {'picture_led': 'led by pictures', 'screen_recording': 'screen recordings', 'animation': 'animated'}[v] ?? v,
    'captions' => const {'plain': 'plain captions', 'animated': 'animated captions', 'none': 'no captions', 'on': 'captions'}[v] ?? v,
    'aspect' => v,
    'sound' => v == 'no_music' ? 'no music' : 'background music',
    'shot_cadence' => '$v cuts',
    'emoji' => v == 'none' ? 'no emoji' : 'a few emoji',
    'hashtags' => v == 'none' ? 'no hashtags' : 'a few hashtags',
    'links' => 'no links',
    'call_to_action' => v == 'none' ? 'no call to action' : 'a soft call to action',
    'perspective' => v == 'first_person' ? 'first person' : 'the company’s voice',
    'structure' => 'a reflection',
    'length' => v == 'short' ? 'concise' : 'longer',
    'tone' => 'a ${v.replaceAll('_', ' ')} tone',
    'opening' => 'opening with the $v',
    'script_style' => v == 'checklist' ? 'a checklist instead of a script' : 'a word-for-word script',
    'stop_point' => v == 'no_render' ? 'stopping before the render' : 'stopping at the $v',
    _ => v.replaceAll('_', ' '),
  };
}
