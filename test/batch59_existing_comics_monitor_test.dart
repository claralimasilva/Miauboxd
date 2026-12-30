import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miauyomi_chapter_history.dart';

void main() {
  const incarnation = '40000000-0000-4000-8000-000000000001';
  MediaEntry work(
    List<String> genres, {
    List<String> platforms = const [],
    bool fanfic = false,
    String? id = incarnation,
  }) => MediaEntry(
    id: 'openlibrary:fixture',
    title: 'Synthetic western comic',
    kind: MediaKind.book,
    incarnationId: id,
    platforms: platforms,
    genres: genres,
    bookFanfic: fanfic,
  );
  test(
    'HQ recognized from existing format evidence without rewriting identity',
    () {
      final entry = work(['Graphic novels', 'Comics & Graphic Novels']);
      final before = entry.toJson();
      expect(MiauyomiChapterHistory.supports(entry), isTrue);
      expect(entry.toJson(), before);
      expect(entry.platforms, isEmpty);
      expect(
        MiauyomiChapterHistory.supports(
          work(['Graphic novels / History and criticism']),
        ),
        isFalse,
      );
      expect(MiauyomiChapterHistory.supports(work(['Manga'])), isFalse);
      expect(
        MiauyomiChapterHistory.supports(
          work(['Graphic novels'], platforms: ['Novel']),
        ),
        isFalse,
      );
      expect(
        MiauyomiChapterHistory.supports(work(['Graphic novels'], fanfic: true)),
        isFalse,
      );
      expect(
        MiauyomiChapterHistory.supports(work(['Graphic novels'], id: null)),
        isFalse,
      );
      expect(
        MiauyomiChapterHistory.supports(work([], platforms: ['HQ'])),
        isTrue,
      );
    },
  );
}
