/// Vocabulary used by memory lookup. Data only, so it can grow without
/// touching the ranker.
library;

/// Ways a channel is named in ordinary speech. A match means the message is
/// about that channel.
const channelAliases = <String, String>{
  'X': r'\b(?:twitter|tweets?|tweeting|retweets?|x\.com|x (?:posts?|threads?|account|profile|feed|timeline))\b',
  'LinkedIn': r'\b(?:linked ?in|professional network|linkedin\.com)\b',
  'YouTube': r'\b(?:youtube|yt|youtube\.com|you ?tube (?:shorts?|videos?|channel))\b',
};

/// Words that mean the same thing in creator work. The first word of a group
/// is the one records are indexed under.
const creatorThesaurus = <List<String>>[
  // Time of day and calendar.
  ['morning', 'mornings', 'am', 'early', 'breakfast', 'sunrise', 'dawn'],
  ['night', 'nights', 'evening', 'evenings', 'late', 'pm', 'midnight', 'dusk', 'sunset'],
  ['afternoon', 'afternoons', 'noon', 'midday', 'lunchtime', 'lunch'],
  ['weekend', 'weekends', 'saturday', 'sunday'],
  ['weekday', 'weekdays', 'workday', 'workdays'],
  ['daily', 'everyday', 'nightly'],
  ['weekly', 'fortnightly'],
  ['monthly', 'quarterly'],
  ['schedule', 'cadence', 'timing', 'slot', 'timetable', 'calendar', 'frequency', 'often', 'routine', 'rhythm'],
  ['deadline', 'due', 'cutoff', 'overdue'],
  // Publishing.
  ['publish', 'upload', 'release', 'post', 'posting', 'posts', 'share', 'ship', 'launch', 'premiere'],
  ['stream', 'livestream', 'broadcast', 'streaming'],
  ['draft', 'drafts', 'wip'],
  ['version', 'revision', 'iteration', 'rewrite', 'redraft'],
  ['approve', 'approved', 'approval', 'signoff', 'greenlight', 'cleared'],
  // Parts of a piece.
  ['thumbnail', 'cover', 'thumb', 'thumbnails', 'poster'],
  ['title', 'headline', 'heading', 'titles', 'headlines'],
  ['intro', 'opening', 'hook', 'open', 'start', 'begin', 'beginning', 'opener', 'introduction'],
  ['outro', 'ending', 'close', 'closing', 'finish', 'conclusion', 'end'],
  ['caption', 'captions', 'subtitle', 'subtitles', 'transcript'],
  ['description', 'blurb', 'summary', 'synopsis'],
  ['script', 'screenplay', 'outline', 'storyboard'],
  ['hashtag', 'hashtags', 'tags', 'tag'],
  ['emoji', 'emojis', 'emoticon', 'emoticons', 'smiley', 'smileys'],
  ['link', 'links', 'url', 'urls'],
  ['length', 'duration', 'runtime', 'long', 'minutes', 'mins'],
  ['shorten', 'shorter', 'tighter', 'tighten', 'trim', 'trimmed', 'brief', 'concise', 'cut', 'condense'],
  ['short', 'shorts', 'reel', 'reels', 'vertical', 'tiktok', 'clip', 'clips'],
  ['episode', 'episodes', 'instalment', 'installment', 'chapter', 'part'],
  ['series', 'season', 'playlist', 'saga'],
  ['video', 'videos', 'vlog', 'vlogs', 'film', 'films', 'footage'],
  ['podcast', 'podcasts'],
  ['email', 'newsletter', 'mailing', 'emails', 'newsletters', 'substack'],
  ['article', 'blog', 'essay', 'writeup'],
  // Voice.
  ['voice', 'tone', 'style', 'sound', 'register', 'manner', 'wording', 'phrasing', 'persona'],
  ['casual', 'relaxed', 'informal', 'playful', 'chatty', 'friendly', 'conversational', 'lighthearted'],
  ['formal', 'professional', 'serious', 'polished', 'corporate', 'businesslike'],
  ['funny', 'humour', 'humor', 'jokes', 'joke', 'witty', 'comedic'],
  ['swear', 'swearing', 'profanity', 'cursing', 'curse', 'expletive', 'expletives'],
  ['clickbait', 'sensational', 'hype', 'hyped', 'shouting', 'shouty'],
  ['capital', 'capitals', 'caps', 'uppercase', 'capitalised', 'capitalized'],
  ['spelling', 'spell', 'spelt', 'spelled'],
  // Production.
  ['narration', 'narrator', 'narrate', 'narrated', 'voiceover', 'voiceovers', 'commentary'],
  ['microphone', 'mic', 'mics', 'microphones'],
  ['camera', 'cameras', 'lens', 'lenses', 'dslr'],
  ['light', 'lighting', 'lights', 'lamp', 'lamps', 'softbox'],
  ['music', 'soundtrack', 'track', 'song', 'songs', 'tune', 'score', 'bgm'],
  ['colour', 'color', 'palette', 'colours', 'colors', 'grade', 'grading'],
  ['photo', 'photos', 'picture', 'pictures', 'image', 'images', 'photograph', 'photographs', 'shot', 'shots'],
  ['record', 'recording', 'filming', 'shoot', 'shooting', 'capture'],
  ['equipment', 'gear', 'kit', 'hardware', 'tools', 'tool'],
  ['software', 'app', 'apps', 'program', 'editor'],
  // People.
  ['audience', 'viewer', 'viewers', 'follower', 'followers', 'subscriber', 'subscribers', 'people', 'fans', 'commenters', 'community', 'listeners', 'readers', 'anyone', 'everyone'],
  ['request', 'ask', 'asking', 'asked', 'want', 'wanted', 'requesting', 'requested', 'requests', 'suggested', 'suggestion', 'demand'],
  ['comment', 'comments', 'reply', 'replies', 'feedback', 'reactions'],
  ['guest', 'guests', 'interview', 'interviews', 'interviewee', 'collab', 'collaboration', 'collaborator'],
  ['guide', 'guides', 'guided', 'guiding', 'escort', 'instructor', 'supervised', 'supervision'],
  ['alone', 'solo', 'unaccompanied', 'myself'],
  ['employer', 'job', 'workplace', 'company', 'office'],
  ['home', 'address', 'residence'],
  ['name', 'named', 'called', 'handle', 'username'],
  // Money and deals.
  ['cost', 'price', 'budget', 'spend', 'spent', 'expense', 'cheap', 'cheaper', 'expensive', 'afford', 'affordable', 'money', 'pricey', 'costs', 'priced'],
  ['sponsor', 'sponsorship', 'sponsored', 'advert', 'ads', 'deal', 'deals', 'brand', 'brands', 'partnership', 'partner', 'endorsement', 'promo', 'promotion', 'advertiser', 'paid'],
  ['gambling', 'gamble', 'betting', 'bet', 'bets', 'casino', 'casinos', 'wager', 'lottery', 'poker', 'bookmaker', 'sportsbook'],
  ['alcohol', 'beer', 'wine', 'spirits', 'liquor', 'brewery'],
  ['crypto', 'cryptocurrency', 'bitcoin', 'nft', 'nfts', 'token'],
  ['unboxing', 'unboxings', 'haul', 'hauls'],
  ['revenue', 'income', 'earnings', 'monetisation', 'monetization', 'payout'],
  // Decisions.
  ['reject', 'rejected', 'dropped', 'drop', 'scrap', 'scrapped', 'ruled', 'declined', 'refused', 'refuse', 'vetoed', 'cancelled', 'canceled'],
  ['decide', 'decided', 'decision', 'agreed', 'chose', 'chosen', 'settled', 'pick', 'picked'],
  ['pause', 'paused', 'hold', 'hiatus', 'break', 'postpone', 'postponed', 'shelved'],
  ['goal', 'target', 'aim', 'aiming', 'objective', 'milestone'],
  ['idea', 'ideas', 'pitch', 'pitches', 'concept', 'proposal'],
  ['test', 'experiment', 'trial', 'hypothesis', 'proven', 'prove', 'evidence'],
  // Results.
  ['perform', 'performance', 'performed', 'views', 'reach', 'impressions', 'numbers', 'stats', 'analytics', 'metrics', 'well', 'results'],
  ['retention', 'watchtime', 'dropoff'],
  ['growth', 'grow', 'grew', 'gain', 'gained'],
  // Common subjects.
  ['destination', 'going', 'headed', 'travelling', 'traveling', 'trip', 'trips', 'journey', 'city', 'cities', 'country', 'location', 'place', 'visit', 'visiting'],
  ['hotel', 'hotels', 'room', 'rooms', 'accommodation', 'hostel', 'airbnb', 'lodging'],
  ['recipe', 'recipes', 'dish', 'dishes', 'meal', 'meals', 'cooking', 'cook'],
  ['ingredient', 'ingredients', 'groceries', 'produce'],
  ['console', 'consoles', 'handheld', 'system', 'platform'],
  ['language', 'languages', 'vocabulary', 'grammar', 'fluency'],
  ['level', 'proficiency', 'standard'],
  ['safety', 'safe', 'unsafe', 'danger', 'dangerous', 'risk', 'risky', 'secure'],
  ['main', 'primary', 'key', 'principal'],
  ['order', 'sequence', 'ordering', 'lineup'],
  ['position', 'placement', 'placed', 'sits', 'angle', 'goes'],
  ['show', 'showing', 'shown', 'reveal', 'display', 'feature', 'include'],
  ['avoid', 'ban', 'banned', 'forbidden', 'prohibited'],
];

/// What a saved value is about, read from its form. Lets "what hour" find a
/// rule that only says "8am".
const valueConcepts = <String, ({String asked, String value})>{
  'clocktime': (
    asked: r"\b(?:when|what time|which time|hours?|o.clock|time of day)\b",
    value: r'\b(?:\d{1,2}(?::\d\d)? ?(?:am|pm)|\d{1,2}:\d\d|noon|midnight|midday)\b',
  ),
  'amount': (
    asked: r'\b(?:how much|how cheap|how expensive|what price|what budget|cost|price|budget)\b',
    value: r'(?:[$£€₹] ?\d|\b\d+(?:\.\d+)? ?(?:dollars?|pounds?|euros?|rupees?|usd|gbp|eur|inr)\b)',
  ),
  'span': (
    asked: r'\b(?:how long|what length|duration|runtime|how short)\b',
    value: r'\b\d+(?:\.\d+)? ?(?:seconds?|secs?|minutes?|mins?|hours?|hrs?)\b',
  ),
  'rate': (
    asked: r'\b(?:how often|how frequently|how many times|what cadence|which days?)\b',
    value: r'\b(?:every|each|once|twice|daily|weekly|monthly|fortnightly|(?:mon|tues|wednes|thurs|fri|satur|sun)days?)\b',
  ),
};

/// Kinds that are rules the creator set, as opposed to evidence.
const ruleKinds = {'preference', 'platform_voice', 'temporary', 'project_decision'};
