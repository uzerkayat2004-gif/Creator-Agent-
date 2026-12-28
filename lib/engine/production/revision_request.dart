import 'timeline.dart';
import 'timeline_ops.dart';

class RevisionRequest {
  const RevisionRequest._(this.timeline, this.question, this.excluded);
  final Timeline? timeline;
  final String? question;
  final Set<String> excluded;

  static final _take = RegExp(
    r'\b(?:take|recording|clip)\s*[-#]?\s*([a-z]|\d+|one|two|three|four|five|six|seven|eight|nine|ten)\b|\b(first|second|third|fourth)\s+take\b',
  );
  static final _range = RegExp(
    r'\b((?:\d+:)?\d+:\d{2}(?:\.\d+)?|\d+(?:\.\d+)?)\s*(?:seconds?|secs?|s)?\s*(?:[-–—]|to|through|until|and)\s*((?:\d+:)?\d+:\d{2}(?:\.\d+)?|\d+(?:\.\d+)?)\s*(?:seconds?|secs?|s)?\b',
  );
  static final _smaller = RegExp(
    r'\b(?:captions?|subtitles?)\b.{0,24}\b(?:smaller|tinier|down|reduced)\b|\b(?:shrink|reduce|smaller|decrease|scale down)\b.{0,28}\b(?:captions?|subtitles?)\b',
  );
  static final _keepPause = RegExp(
    r'\b(?:keep|preserve|retain|save|leave|don.t (?:cut|remove|touch))\b.{0,25}\b(?:pause|silence|breath|beat)\b',
  );
  static final _exclude = RegExp(
    r"\b(?:leave|skip|except|excluding|avoid|keep|don.t (?:change|touch|edit)|do not (?:change|edit|touch))\s+(?:(?:my|the)\s+)?(linkedin|twitter|x|youtube|instagram|tiktok)\b",
  );
  static const _numbers = {
    'first': '1',
    'second': '2',
    'third': '3',
    'fourth': '4',
    'one': '1',
    'two': '2',
    'three': '3',
    'four': '4',
    'five': '5',
    'six': '6',
    'seven': '7',
    'eight': '8',
    'nine': '9',
    'ten': '10',
  };

  static int _frame(Timeline t, String text) {
    final pieces = text.split(':');
    var seconds = 0.0;
    for (final (i, p) in pieces.indexed) {
      final value = double.parse(p);
      requireEdit(
        i == 0 || value < 60,
        'Which start and end times should I use?',
      );
      seconds = seconds * 60 + value;
    }
    return (seconds * t.timebase.rate).round();
  }

  static RevisionRequest parse(Timeline timeline, String input) {
    final text = input.toLowerCase().trim();
    final excluded = {
      for (final m in _exclude.allMatches(text))
        m[1] == 'twitter' ? 'x' : m[1]!,
    };
    var t = timeline;
    try {
      final matches = _take.allMatches(text);
      final resize = _smaller.hasMatch(text);
      requireEdit(
        !RegExp(
              r'\b(?:instead of|or take|maybe|should i|what if|analy[sz]e|ignore|publish|upload|delete)\b',
            ).hasMatch(text) &&
            !RegExp(
              r"\b(?:don.t|do not|never|avoid)\s+(?:use|replace|swap|shrink|reduce|make|switch)",
            ).hasMatch(text),
        'Which single change should I make?',
      );
      requireEdit(
        matches.length <= 1,
        'Which take should replace the current one?',
      );
      requireEdit(
        matches.isNotEmpty || resize,
        'Which shot or caption should I change?',
      );
      if (matches.isNotEmpty) {
        requireEdit(
          RegExp(
            r'\b(?:replace|use|switch|swap|put|go with|pick|change|choose|substitute|cut to)\b',
          ).hasMatch(text),
          'Should I replace the selected shot?',
        );
        final value = matches.single[1] ?? matches.single[2]!;
        final token = _numbers[value] ?? value;
        final assets = t.assets.where((a) {
          // Phase 2 also assigns opaque asset IDs. Only an explicit take
          // label in the basename may match, never free text as an instruction.
          final name = a.path.split('/').last.split('.').first;
          return [a.id, name].any((value) {
            final label = value.toLowerCase().replaceAll(RegExp('[ _-]'), '');
            return label == token ||
                label == 'take$token' ||
                label == 'clip$token' ||
                label.endsWith('take$token');
          });
        }).toList();
        requireEdit(assets.length == 1, 'Which recording is take $value?');
        final asset = assets.single;
        final ranges = _range.allMatches(text);
        requireEdit(
          ranges.length <= 1 &&
              (ranges.isNotEmpty ||
                  !RegExp(r'\d+:\d+|\d\s*seconds?\b').hasMatch(text)),
          'What exact start and end should I replace?',
        );
        final start = ranges.isEmpty ? null : _frame(t, ranges.single[1]!);
        final end = ranges.isEmpty ? null : _frame(t, ranges.single[2]!);
        final candidates = t.clips.where((c) {
          if (c.assetId == null ||
              c.assetId == asset.id ||
              t.track(c.trackId).kind !=
                  (asset.kind == 'audio' ? 'audio' : 'video')) {
            return false;
          }
          if (start != null && (start < c.start || end! > c.end)) return false;
          final role = asset.data['shotRole'];
          return role == null || t.asset(c.assetId!).data['shotRole'] == role;
        }).toList();
        requireEdit(
          candidates.length == 1,
          'Which shot should I replace with take $value?',
        );
        final c = candidates.single;
        var from = start ?? c.start;
        final to = end ?? c.end;
        if (_keepPause.hasMatch(text)) {
          final pauses = t.intents
              .where(
                (i) =>
                    const {'pause', 'silence'}.contains(i['kind']) &&
                    i['start'] < to,
              )
              .toList();
          requireEdit(
            pauses.length == 1,
            'Where does the pause before your reaction end?',
          );
          final pause = pauses.single;
          if (pause['end'] > from) {
            requireEdit(
              start == null && pause['end'] < to,
              'Where should the replacement start after the pause?',
            );
            from = pause['end'];
          }
        }
        t = replaceTake(t, c.id, asset.id, start: from, end: to);
      }
      if (resize) {
        final percent = RegExp(r'(\d+)\s*%').firstMatch(text);
        final scale = (t.data['captionStyle']?['scale'] as num?) ?? 1;
        t = captionSize(
          t,
          scale * (percent == null ? 0.85 : 1 - int.parse(percent[1]!) / 100),
        );
      }
      return RevisionRequest._(t, null, excluded);
    } on TimelineRefusal catch (e) {
      return RevisionRequest._(
        null,
        e.message.endsWith('?')
            ? e.message
            : '${e.message} Which range should I use?',
        excluded,
      );
    }
  }

  /// Model proposals contain only existing IDs and bounded edit parameters.
  /// Never accept an asset path, generator, permission or scope from a model.
  static Timeline structured(Timeline t, TimelineJson request) {
    try {
      requireEdit(
        request.keys.every(const {'version', 'ops'}.contains) &&
            request['version'] == t.version,
        'Review the current version first.',
        'stale_version',
      );
      final ops = request['ops'] as List;
      requireEdit(
        ops.isNotEmpty && ops.length <= 64,
        'Choose up to 64 precise changes.',
      );
      for (final op in ops.cast<TimelineJson>()) {
        final name = op['op'];
        final id = op['id'] as String? ?? '';
        final fields = switch (name) {
          'replace' => {'id', 'assetId', 'start', 'end', 'sourceIn'},
          'trim' || 'hold' => {'id', 'start', 'end'},
          'delete' => {'start', 'end'},
          'split' || 'reorder' => {'id', 'frame'},
          'caption' => {'id', 'text'},
          'captionSize' => {'scale', 'variant'},
          'gain' => {'id', 'gainDb'},
          'jCut' || 'lCut' => {'id', 'frames'},
          'pip' => {'id', 'rect'},
          'splitScreen' => {'id', 'right'},
          'align' => {'id', 'sourceMarker', 'targetMarker'},
          'cutaway' ||
          'insert' ||
          'overlay' => {'id', 'trackId', 'assetId', 'start', 'end', 'sourceIn'},
          _ => throw const TimelineRefusal(
            'operation',
            'Choose a supported timeline change.',
          ),
        };
        requireEdit(
          op.keys.every((k) => k == 'op' || fields.contains(k)),
          'Only include fields for this edit.',
        );
        TimelineClip addition() => TimelineClip.fromJson({...op}..remove('op'));
        t = switch (name) {
          'replace' => replaceTake(
            t,
            id,
            op['assetId'],
            start: op['start'],
            end: op['end'],
            sourceIn: op['sourceIn'] ?? '0/1',
          ),
          'trim' => trim(t, id, op['start'], op['end']),
          'hold' => hold(t, id, op['start'], op['end']),
          'delete' => rippleDelete(t, op['start'], op['end']),
          'split' => split(t, id, op['frame']),
          'reorder' => reorder(t, id, op['frame']),
          'caption' => captionText(t, id, op['text']),
          'captionSize' => captionSize(t, op['scale'], variant: op['variant']),
          'gain' => audioOnly(t, id, gainDb: op['gainDb'] as num),
          'jCut' => jCut(t, id, op['frames']),
          'lCut' => lCut(t, id, op['frames']),
          'pip' => pictureInPicture(t, id, rect: List<num>.from(op['rect'])),
          'splitScreen' => splitScreen(t, id, op['right']),
          'align' => align(
            t,
            id,
            sourceMarker: op['sourceMarker'],
            targetMarker: op['targetMarker'],
          ),
          'cutaway' => cutaway(t, addition()),
          'overlay' => overlay(t, addition()),
          'insert' => insert(t, [addition()]),
          _ => throw const TimelineRefusal(
            'operation',
            'Choose a supported timeline change.',
          ),
        };
      }
      return t;
    } on TimelineRefusal {
      rethrow;
    } catch (_) {
      throw const TimelineRefusal(
        'operation',
        'Check the shot identifiers, frames and values.',
      );
    }
  }
}
