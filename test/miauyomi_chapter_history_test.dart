import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';

import 'support/synthetic_miauyomi_chapter_adapter.dart';

MediaEntry comic({
  String id = 'local-comic',
  String language = 'pt',
  String year = '2020',
  bool fanfic = false,
}) => MediaEntry(
  id: id,
  title: 'Quadrinho sintético',
  kind: MediaKind.book,
  status: MediaStatus.active,
  externalIds: const ['anilist:manga:42'],
  bookPublisher: 'Editora sintética',
  bookLanguage: language,
  bookEditionYear: year,
  bookFanfic: fanfic,
  bookPercent: 70,
  progress: 140,
  total: 200,
  history: [ActivityRecord(DateTime.utc(2026, 12, 15), null, 'Leitura manual')],
);

void main() {
  test(
    'receipts retain the first label and date and leave manual data intact',
    () {
      final work = comic();
      final before = encodeLibrary([work]);
      final adapter = SyntheticMiauyomiChapterAdapter(work);
      addTearDown(adapter.history.dispose);
      var updates = 0;
      adapter.history.addListener(() => updates++);

      adapter.emit(syntheticChapter());
      adapter.emit(
        syntheticChapter(
          label: 'Rótulo de retry',
          recordedAt: '2026-12-26T12:00:00Z',
        ),
      );
      adapter.emit(
        syntheticChapter(
          key: 'b',
          label: 'Capítulo 3 — extra',
          recordedAt: '2026-12-22T12:00:00Z',
        ),
      );
      adapter.emit(
        syntheticChapter(key: 'c'),
      ); // Same label, distinct source key.

      final chapters = adapter.history.forWork(
        [work],
        activeOwner: syntheticMiauyomiOwner,
        id: work.id,
      );
      expect(updates, 3);
      expect(chapters.map((chapter) => chapter.label), [
        'Capítulo 12.5',
        'Capítulo 12.5',
        'Capítulo 3 — extra',
      ]);
      expect(chapters.first.at, DateTime.utc(2026, 12, 25, 12));
      expect(encodeLibrary([work]), before);
    },
  );

  test('receipts only resolve for the exact edition, owner and record', () {
    final work = comic();
    final adapter = SyntheticMiauyomiChapterAdapter(work);
    addTearDown(adapter.history.dispose);
    adapter.emit({...syntheticChapter(), 'user_id': 'another-user'});
    adapter.emit({...syntheticChapter(), 'link_id': 'another-link'});
    adapter.emit({...syntheticChapter(), 'chapter_key': 'invalid'});
    adapter.emit(syntheticChapter(label: '   '));

    List<ActivityRecord> project(
      List<MediaEntry> entries, {
      String? owner = syntheticMiauyomiOwner,
      String id = 'local-comic',
    }) => adapter.history.forWork(entries, activeOwner: owner, id: id);

    expect(project([work]), isEmpty);
    adapter.emit(syntheticChapter());
    final other = comic(id: 'other-edition');
    expect(project([work, other]), hasLength(1));
    expect(project([work, other], id: other.id), isEmpty);
    expect(project([other]), isEmpty);
    expect(project([work, comic()]), isEmpty);
    expect(project([comic(language: 'ja')]), isEmpty);
    expect(project([comic(year: '2024')]), isEmpty);
    expect(project([comic(fanfic: true)]), isEmpty);
    expect(project([work], owner: 'another-user'), isEmpty);
    expect(project([work], owner: null), isEmpty);
  });
}
