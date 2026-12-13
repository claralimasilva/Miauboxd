import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/emotions.dart';
import 'package:miauboxd/library_backup.dart';

void main() {
  test('episode emotions survive library roundtrip and remain independent', () {
    final entry = MediaEntry(id: 'a', title: 'Anime', kind: MediaKind.anime);
    entry.subEmotions['episode:1'] = 'happy';
    entry.subEmotions['episode:2'] = 'sad';
    final restored = decodeLibrary(encodeLibrary([entry])).single;
    expect(restored.subEmotions, entry.subEmotions);
    expect(restored.subRatings, isEmpty);
    expect(restored.subReviews, isEmpty);
    expect(emotionLabels.length, 6);
    final legacy = entry.toJson()..remove('subEmotions');
    expect(MediaEntry.fromJson(legacy).subEmotions, isEmpty);
  });
  test('backup preserves edited and removed episode emotions', () {
    final entry = MediaEntry(
      id: 'mal:8',
      title: 'Anime',
      kind: MediaKind.anime,
    );
    entry.subEmotions['episode:1'] = 'happy';
    entry.subEmotions['episode:2'] = 'sad';
    entry.subEmotions.remove('episode:1');
    final restored = LibraryBackup.decode(LibraryBackup.encode([entry])).single;
    expect(restored.subEmotions, {'episode:2': 'sad'});
  });
}
