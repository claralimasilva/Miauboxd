import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('episode progress completes at known limit', () {
    final item = MediaEntry(
      id: '1',
      title: 'Série',
      kind: MediaKind.series,
      total: 2,
    );
    item.advance();
    expect(item.status, MediaStatus.active);
    item.advance();
    item.advance();
    expect(item.progress, 2);
    expect(item.status, MediaStatus.completed);
  });

  test('unknown episode count stays active', () {
    final item = MediaEntry(id: '1', title: 'Anime', kind: MediaKind.anime);
    item.advance();
    expect(item.progress, 1);
    expect(item.status, MediaStatus.active);
  });

  test('film and review survive JSON roundtrip', () {
    final item = MediaEntry(
      id: '1',
      title: 'Filme',
      kind: MediaKind.film,
      rating: 4.5,
      review: 'Gostei',
    );
    item.advance();
    final restored = decodeLibrary(encodeLibrary([item])).single;
    expect(restored.toJson(), item.toJson());
    expect(restored.status, MediaStatus.completed);
  });
}
