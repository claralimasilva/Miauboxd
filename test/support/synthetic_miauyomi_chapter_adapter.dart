import 'package:miauboxd/library.dart';
import 'package:miauboxd/miauyomi_chapter_history.dart';

const syntheticMiauyomiOwner = '10000000-0000-4000-8000-000000000001';
const syntheticMiauyomiLink = '30000000-0000-4000-8000-000000000001';

/// Simulates accepted rows of #238 for a single confirmed link.
class SyntheticMiauyomiChapterAdapter {
  SyntheticMiauyomiChapterAdapter(MediaEntry confirmedEdition)
    : history = MiauyomiChapterHistory(
        ownerId: syntheticMiauyomiOwner,
        linkId: syntheticMiauyomiLink,
        confirmedEdition: confirmedEdition,
      );

  final MiauyomiChapterHistory history;

  void emit(Map<String, String> row) {
    history.receive(
      MiauyomiChapterRead(
        ownerId: row['user_id']!,
        linkId: row['link_id']!,
        chapterKey: row['chapter_key']!,
        label: row['chapter_label']!,
        recordedAt: DateTime.parse(row['recorded_at']!),
      ),
    );
  }
}

Map<String, String> syntheticChapter({
  String key = 'a',
  String label = 'Capítulo 12.5',
  String recordedAt = '2026-12-25T12:00:00Z',
}) => {
  'user_id': syntheticMiauyomiOwner,
  'link_id': syntheticMiauyomiLink,
  'chapter_key': key * 64,
  'chapter_label': label,
  'recorded_at': recordedAt,
};
