import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_hidden_works.dart';
import 'package:miauboxd/social_library.dart';

void main() {
  test('projection omits private metadata and excludes hidden instances', () {
    final entry = MediaEntry(
      id: 'imdb:tt123',
      title: 'Film',
      kind: MediaKind.film,
      status: MediaStatus.completed,
      favorite: true,
      rating: 5,
      review: 'private',
      synopsis: 'not sent',
      poster: 'https://example.com/poster',
      progress: 4,
    );
    final rows = socialProjection([entry, entry], {});
    expect(rows, hasLength(1));
    expect(rows.single.keys.toSet(), {
      'work_key',
      'kind',
      'status',
      'favorite',
      'title',
      'catalog_id',
      'platform',
    });
    expect(socialProjection([entry], {socialWorkKey(entry)}), isEmpty);
    final imported = SharedWork.fromEntry(entry).newEntry();
    expect(imported.status, MediaStatus.planned);
    expect(imported.rating, 0);
    expect(imported.favorite, isFalse);
    expect(imported.progress, 0);
    expect(imported.review, isEmpty);
  });
}
