import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';

void main() {
  MediaEntry book({String isbn = '9780140328721', int total = 320}) =>
      MediaEntry(
        id: 'isbn:$isbn',
        title: 'Example',
        kind: MediaKind.book,
        total: total,
        bookAuthor: 'Author',
        bookPublisher: 'Publisher',
        bookIsbn: isbn,
        bookLanguage: 'pt-BR',
      );

  test('book appends without changing legacy enum ordinals', () {
    expect(MediaKind.values, [
      MediaKind.series,
      MediaKind.film,
      MediaKind.anime,
      MediaKind.game,
      MediaKind.book,
    ]);
  });

  test('books round-trip edition metadata and page-based activity', () {
    final entry = book()..setBookProgress(80);
    expect(entry.bookProgressPercent, 25);
    expect(entry.episodic, isFalse);
    expect(entry.watchedEpisodes, isEmpty);
    expect(entry.status, MediaStatus.active);
    entry.recordActivity(DateTime.utc(2026));
    final restored = decodeLibrary(encodeLibrary([entry])).single;
    expect(restored.progress, 320);
    expect(restored.status, MediaStatus.completed);
    expect(restored.history.single.label, 'Livro lido');
    expect(restored.bookAuthor, 'Author');
    expect(restored.bookPublisher, 'Publisher');
    expect(restored.bookIsbn, '9780140328721');
    expect(restored.bookLanguage, 'pt-BR');
  });

  test('unknown page count can keep percentage without fake pages', () {
    final entry = book(total: 0)..setBookProgressPercent(45);
    final restored = decodeLibrary(encodeLibrary([entry])).single;
    expect(restored.total, 0);
    expect(restored.progress, 0);
    expect(restored.bookProgressPercent, 45);
    expect(restored.status, MediaStatus.active);
  });

  test('reported ebook percentage survives a known edition length', () {
    final entry = book(total: 7)..setBookProgressPercent(42);
    final restored = decodeLibrary(encodeLibrary([entry])).single;
    expect(restored.bookProgressPercent, 42);
    expect(restored.progress, 0);
    expect(restored.bookProgressLabel, '42% lido · edição de 7 páginas');
    restored.setBookProgress(3);
    expect(restored.bookExplicitPercent, isNull);
    expect(restored.bookProgressLabel, '42% lido · 3 de 7 páginas');
  });

  test('zero and unknown progress are distinct', () {
    final entry = book(total: 0);
    expect(entry.bookProgressLabel, isNull);
    entry.setBookProgressPercent(0);
    expect(entry.bookProgressLabel, '0% lido');
    entry.setBookProgressPercent(100);
    expect(entry.bookProgressLabel, '100% lido');
  });

  test('same title does not collapse different editions', () {
    expect(sameCatalogWork(book(), book(isbn: '9780140328721')), isTrue);
    expect(sameCatalogWork(book(), book(isbn: '0140328726')), isTrue);
    expect(sameCatalogWork(book(), book(isbn: '9780142410370')), isFalse);
  });
}
