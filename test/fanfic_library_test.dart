import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_library.dart';
import 'package:miauboxd/social_review_projection.dart';

void main() {
  test(
    'fanfic flag persists in personal backup and never projects publicly',
    () {
      final now = DateTime(2026, 12, 20);
      final fanfic = MediaEntry(
        id: 'isbn:9786555657630',
        title: 'Minha fanfic de teste',
        kind: MediaKind.book,
        bookFanfic: true,
        status: MediaStatus.active,
        rating: 5,
        review: 'Minha resenha',
        history: [ActivityRecord(now, null, 'Progresso de leitura atualizado')],
      );
      final regular = MediaEntry(
        id: 'isbn:9788545702870',
        title: 'Outro livro',
        kind: MediaKind.book,
        status: MediaStatus.active,
      );
      final restored = decodeLibrary(encodeLibrary([fanfic, regular]));
      expect(restored.map((work) => work.isFanfic), [true, false]);
      expect(socialProjection(restored, {}).single['title'], 'Outro livro');
      expect(
        socialProgressProjection(restored, {}, includeActivity: true, now: now),
        isEmpty,
      );
      expect(socialReviewProjection(restored, {}), isEmpty);
    },
  );

  test('legacy entries and other media never become fanfics', () {
    final old = MediaEntry(
      id: 'old',
      title: 'Livro antigo',
      kind: MediaKind.book,
    );
    expect(MediaEntry.fromJson(old.toJson()).isFanfic, isFalse);
    final game = MediaEntry(
      id: 'game',
      title: 'Game',
      kind: MediaKind.game,
      bookFanfic: true,
    );
    expect(game.toJson().containsKey('bookFanfic'), isFalse);
  });
}
