import 'package:creator_agent/data/memory_vocabulary.dart';
import 'package:creator_agent/data/workspace.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no word of the thesaurus folds into two groups', () {
    final seen = <String, int>{};
    final clashes = <String>[];
    for (final (i, group) in creatorThesaurus.indexed) {
      for (final word in group) {
        final root = MemoryRecords.stem(word);
        if (seen.containsKey(root) && seen[root] != i) clashes.add('$word: ${creatorThesaurus[seen[root]!].first} and ${group.first}');
        seen[root] = i;
      }
    }
    expect(clashes, isEmpty);
  });

  test('channel names: aliases are recognised, a lower-case x and other words are not', () {
    expect(MemoryRecords.channelsIn('Any rules for tweets?'), {'X'});
    expect(MemoryRecords.channelsIn('Draft something for X'), {'X'});
    expect(MemoryRecords.channelsIn('a post for the professional network'), {'LinkedIn'});
    expect(MemoryRecords.channelsIn('my YT intro'), {'YouTube'});
    expect(MemoryRecords.channelsIn('multiply x by 2 in the video'), isEmpty);
  });

  test('forms of one word match, different words do not', () {
    expect(MemoryRecords.sameRoot(MemoryRecords.stem('approval'), MemoryRecords.stem('approve')), true);
    expect(MemoryRecords.sameRoot(MemoryRecords.stem('guiding'), MemoryRecords.stem('guide')), true);
    expect(MemoryRecords.sameRoot('port', 'porto'), false);
    expect(MemoryRecords.sameRoot('station', 'stadium'), false);
  });
}
