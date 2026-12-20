import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/portable_library.dart';

void main() {
  test(
    'Papel CSV separates date added from reading and preserves dropped status',
    () {
      const fixture =
          'Title,Author,ISBN,My Rating,Date Read,Date Added,Date Started,'
          'Bookshelves,Exclusive Shelf,Binding,Number of Pages,My Review,Spoiler,'
          'Private Notes,Read Count,Owned Copies\n'
          'Livro A,Autora,0000000000,4,2026/07/03,2026/06/01,2026/07/01,'
          'ficção,read,Kindle Edition,240,Resenha fictícia,true,Nota fictícia,1,0\n'
          'Livro B,Autor,0000000000,0,,2026/07/05,,,did-not-finish,,100,,,,0,0\n'
          'Livro C,Autor,,0,,2026/08/05,,,currently-reading,,100,,,,0,0\n';
      final rows = decodePapelAmassado(fixture).entries;
      expect(rows.length, 3);
      expect(rows[0].history.map((event) => event.label), [
        'Leitura iniciada',
        'Livro lido',
      ]);
      expect(rows[0].history.last.at, DateTime(2026, 7, 3));
      expect(rows[0].history.first.at, DateTime(2026, 7, 1));
      expect(rows[0].bookImportDetails['dateAdded'], '2026-06-01');
      expect(rows[0].bookImportDetails['binding'], 'Kindle Edition');
      expect(rows[0].bookImportDetails['spoiler'], 'true');
      expect(rows[0].bookImportDetails['privateNotes'], 'Nota fictícia');
      expect(rows[0].review, 'Resenha fictícia');
      expect(rows[0].privateReview, isTrue);
      expect(rows[0].bookIsbn, isEmpty);
      expect(rows[1].status, MediaStatus.dropped);
      expect(rows[1].history, isEmpty);
      expect(rows[2].status, MediaStatus.active);
      expect(rows[2].history, isEmpty);
      expect(rows[0].id, isNot(rows[1].id));
      expect(
        MediaEntry.fromJson(rows[0].toJson()).bookImportDetails,
        rows[0].bookImportDetails,
      );
      final local = MediaEntry(
        id: rows[0].id,
        title: rows[0].title,
        kind: MediaKind.book,
        review: 'Resenha pública antiga',
      );
      final merged = mergePortableLibrary(
        [local],
        [rows[0]],
        ConflictPolicy.preferImported,
      );
      expect(merged.entries.single.review, 'Resenha fictícia');
      expect(merged.entries.single.privateReview, isTrue);
      expect(
        merged.entries.single.bookImportDetails['dateAdded'],
        '2026-06-01',
      );
    },
  );

  test('Papel Amassado export excludes other works and private content', () {
    final books = [
      MediaEntry(
        id: 'isbn:9786555657630',
        title: 'Um livro, com "aspas"',
        kind: MediaKind.book,
        status: MediaStatus.active,
        bookAuthor: 'Autora',
        rating: 4.5,
      )..review = 'Resenha confidencial',
      MediaEntry(
        id: 'catalog:missing-isbn',
        title: '=Fórmula',
        kind: MediaKind.book,
        status: MediaStatus.dropped,
      ),
      MediaEntry(id: 'film', title: 'Filme privado', kind: MediaKind.film),
    ];
    final csv = exportPapelAmassadoCsv(books);
    expect(parseImportCsv(csv), [
      ['Título', 'Autor', 'ISBN', 'Status', 'Avaliação'],
      ['Um livro, com "aspas"', 'Autora', '9786555657630', 'lendo', '5'],
      ["'=Fórmula", '', '', 'abandonado', ''],
    ]);
    expect(csv, isNot(contains('Resenha confidencial')));
    expect(csv, isNot(contains('Filme privado')));
  });

  test('CSV rejects unbounded and inconsistent records before restore', () {
    final entry = MediaEntry(id: 'bad', title: 'Bad', kind: MediaKind.series);
    final invalid = entry.toJson()
      ..['progress'] = 1000000000
      ..remove('watchedEpisodes');
    final inconsistent = entry.toJson()
      ..['progress'] = 2
      ..['watchedEpisodes'] = [1];
    String field(Map<String, Object?> record) =>
        '"${jsonEncode(record).replaceAll('"', '""')}"';
    final csv = 'record_json\n${field(invalid)}\n${field(inconsistent)}';
    final preview = decodePortableLibrary(csv, ImportFormat.miauboxdCsv);
    expect(preview.entries, isEmpty);
    expect(preview.skipped, 2);
  });

  test('portable import never merges different IMDb IDs by title and year', () {
    MediaEntry film(String id) => MediaEntry(
      id: id,
      title: 'Same title',
      kind: MediaKind.film,
      releaseYear: '2020',
    );
    expect(
      mergePortableLibrary(
        [film('imdb:tt1')],
        [film('imdb:tt2')],
        ConflictPolicy.preferImported,
      ).entries,
      hasLength(2),
    );
  });

  test('keep local preserves rating while retaining verified import aliases', () {
    final local = MediaEntry(
      id: 'imdb:tt1',
      title: 'Film',
      kind: MediaKind.film,
      rating: 4,
    );
    final imported = decodePortableLibrary(
      '[{"movie":{"title":"Film","ids":{"imdb":"tt1","tmdb":42,"trakt":99}},"rating":2}]',
      ImportFormat.trakt,
    ).entries.single;
    final result = mergePortableLibrary(
      [local],
      [imported],
      ConflictPolicy.keepLocal,
    ).entries.single;
    expect(result.rating, 4);
    expect(
      result.externalIds,
      containsAll(['tmdb:movie:42', 'trakt:movie:99']),
    );
  });

  test('CSV round trip preserves escaped text and progress', () {
    final entry = MediaEntry(
      id: 'a',
      title: 'Filme, "teste"',
      kind: MediaKind.film,
      review: 'linha 1\nlinha 2',
      rating: 4.5,
    );
    final restored = decodePortableLibrary(
      exportLibraryCsv([entry]),
      ImportFormat.miauboxdCsv,
    ).entries.single;
    expect(restored.toJson(), entry.toJson());
  });
  test('Letterboxd watchlist and watched files differ', () {
    const csv =
        'Name,Year,Rating,Letterboxd URI\nFilm,2020,4.5,https://boxd.it/abc';
    final planned = decodePortableLibrary(
      csv,
      ImportFormat.letterboxd,
      letterboxdList: 'watchlist',
    ).entries.single;
    final watched = decodePortableLibrary(
      csv,
      ImportFormat.letterboxd,
    ).entries.single;
    expect(planned.status, MediaStatus.planned);
    expect(watched.status, MediaStatus.completed);
    expect(watched.rating, 4.5);
    expect(
      mergePortableLibrary(
        [planned],
        [watched],
        ConflictPolicy.keepLocal,
      ).entries.single.status,
      MediaStatus.planned,
    );
    expect(
      mergePortableLibrary(
        [planned],
        [watched],
        ConflictPolicy.preferImported,
      ).entries.single.status,
      MediaStatus.completed,
    );
  });
  test('MAL XML preserves watched count and converts score', () {
    final entry = decodePortableLibrary(
      '<myanimelist><anime><series_animedb_id>2</series_animedb_id><series_title><![CDATA[A & B]]></series_title><series_episodes>12</series_episodes><my_watched_episodes>5</my_watched_episodes><my_status>Watching</my_status><my_score>8</my_score></anime></myanimelist>',
      ImportFormat.myAnimeList,
    ).entries.single;
    expect(entry.title, 'A & B');
    expect(entry.progress, 5);
    expect(entry.rating, 4);
  });
  test('Trakt episode history does not invent absolute episode numbers', () {
    final entry = decodePortableLibrary(
      '[{"show":{"title":"Show","ids":{"tmdb":1}},"episode":{"season":2,"number":3},"watched_at":"2026-01-01T00:00:00Z"}]',
      ImportFormat.trakt,
    ).entries.single;
    expect(entry.progress, 0);
    expect(entry.status, MediaStatus.active);
  });
}
