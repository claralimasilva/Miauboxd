import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/episode_list.dart';
import 'package:miauboxd/episode_preview.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('TMDB prefers PT-BR and falls back only for the same chapter', () async {
    final requests = <String>[];
    final catalog = Catalog(
      MockClient((request) async {
        final url = request.url;
        final language = url.queryParameters['language'];
        requests.add('${url.path}:$language');
        final Object data = switch ((url.path, language)) {
          ('/3/tv/42', 'pt-BR') => {
            'genres': [
              {'id': 10766, 'name': 'Soap'},
            ],
            'seasons': [
              {'season_number': 1},
            ],
          },
          ('/3/tv/42/season/1', 'pt-BR') => {
            'episodes': [
              {'episode_number': 1, 'overview': 'Resumo em português'},
              {'episode_number': 2, 'overview': '  '},
              {'episode_number': 3},
            ],
          },
          ('/3/tv/42/season/1', 'en-US') => {
            'episodes': [
              {'episode_number': 2, 'overview': 'Second chapter only'},
              {'episode_number': 1, 'overview': 'Alternate first chapter'},
              {'episode_number': 4, 'overview': 'Different chapter'},
            ],
          },
          _ => throw StateError('Unexpected request: $url'),
        };
        return http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
      }),
    );

    final rows = await loadEpisodes(
      catalog,
      MediaEntry(id: 'tmdb:tv:42', title: 'Obra', kind: MediaKind.series),
      tmdb: 'test',
    );

    expect(rows.map((row) => row.isChapter), everyElement(isTrue));
    expect(rows.map((row) => row.synopsis), [
      'Resumo em português',
      'Second chapter only',
      '',
    ]);
    expect(requests, [
      '/3/tv/42:pt-BR',
      '/3/tv/42/season/1:pt-BR',
      '/3/tv/42/season/1:en-US',
    ]);
  });

  test('TVmaze uses the existing episode list and genre metadata', () async {
    final catalog = Catalog(
      MockClient((request) async {
        expect(request.url.path, '/shows/42/episodes');
        return http.Response(
          jsonEncode([
            {'season': 1, 'number': 1, 'summary': '<p>Resumo</p>'},
            {'season': 1, 'number': 2, 'summary': null},
          ]),
          200,
        );
      }),
    );
    final novela = MediaEntry(
      id: 'tvmaze:42',
      title: 'Obra',
      kind: MediaKind.series,
      genres: ['Soap'],
    );
    final rows = await loadEpisodes(catalog, novela);
    expect(rows.map((row) => row.isChapter), everyElement(isTrue));
    expect(rows.map((row) => row.synopsis), ['Resumo', '']);

    final series = MediaEntry(
      id: novela.id,
      title: 'Obra',
      kind: MediaKind.series,
      genres: ['Drama'],
    );
    expect(
      (await loadEpisodes(catalog, series)).map((row) => row.isChapter),
      everyElement(isFalse),
    );
  });

  test('known TVmaze soap placeholders do not infer a cached season', () async {
    var requests = 0;
    final catalog = Catalog(
      MockClient((request) async {
        requests++;
        expect(request.url.path, '/shows/42/episodes');
        return http.Response('[]', 200);
      }),
    );
    final novela = MediaEntry(
      id: 'tvmaze:42',
      title: 'Obra',
      kind: MediaKind.series,
      genres: ['SOAP'],
      total: 2,
    );
    final rows = await loadEpisodes(catalog, novela);
    expect(rows.map((row) => row.isChapter), everyElement(isTrue));
    expect(rows.map((row) => row.hasChapterIdentity), everyElement(isFalse));
    expect(rows.map((row) => row.absolute), [1, 2]);
    final preview = rows.first.chapterPreview(
      const EpisodeInfo('T1 · E1', 'Cached title', 'Cached summary'),
      source: 'TVmaze (CC BY-SA)',
    );
    expect(preview.label, 'Capítulo 1');
    expect(preview.title, isEmpty);
    expect(preview.synopsis, isEmpty);
    expect(preview.synopsisSource, isEmpty);
    expect(requests, 1);

    final series = MediaEntry(
      id: novela.id,
      title: novela.title,
      kind: MediaKind.series,
      genres: ['Drama'],
      total: 2,
    );
    final ordinary = await loadEpisodes(catalog, series);
    expect(ordinary.map((row) => row.isChapter), everyElement(isFalse));
    expect(ordinary.map((row) => row.absolute), [1, 2]);
    expect(requests, 2);
  });

  test('TMDB soap genre survives a season without episode rows', () async {
    final requests = <String>[];
    final catalog = Catalog(
      MockClient((request) async {
        final url = request.url;
        final language = url.queryParameters['language'];
        requests.add('${url.path}:$language');
        final Object data = switch ((url.path, language)) {
          ('/3/tv/42', 'pt-BR') => {
            'genres': [
              {'id': 10766, 'name': 'Soap'},
            ],
            'seasons': [
              {'season_number': 2},
            ],
          },
          ('/3/tv/42/season/2', 'pt-BR') => {'episodes': []},
          _ => throw StateError('Unexpected request: $url'),
        };
        return http.Response(jsonEncode(data), 200);
      }),
    );

    final rows = await loadEpisodes(
      catalog,
      MediaEntry(
        id: 'tmdb:tv:42',
        title: 'Obra',
        kind: MediaKind.series,
        total: 2,
      ),
      tmdb: 'test',
    );
    expect(rows.map((row) => row.isChapter), everyElement(isTrue));
    expect(rows.map((row) => row.hasChapterIdentity), everyElement(isFalse));
    expect(
      rows.first.chapterPreview(null, source: 'TMDB').synopsis,
      isEmpty,
    );
    expect(requests, ['/3/tv/42:pt-BR', '/3/tv/42/season/2:pt-BR']);
  });

  test('chapter preview reuses only matching cached episode metadata', () {
    const chapter = EpisodeRow(11, 2, 1, synopsis: 'Resumo em português');
    const cached = EpisodeInfo(
      'T2 · E1',
      'Título em cache',
      'Cached alternate synopsis',
      synopsisSource: 'TVmaze',
    );
    final localized = chapter.chapterPreview(cached, source: 'TMDB');
    expect(localized.synopsis, 'Resumo em português');
    expect(localized.synopsisSource, 'TMDB');
    expect(localized.title, 'Título em cache');

    const missing = EpisodeRow(11, 2, 1);
    final fromCache = missing.chapterPreview(cached, source: 'TMDB');
    expect(fromCache.synopsis, 'Cached alternate synopsis');
    expect(fromCache.synopsisSource, 'TVmaze');

    final unavailable = missing.chapterPreview(
      const EpisodeInfo('T1 · E1', 'Outro capítulo', 'Outro resumo'),
      source: 'TMDB',
    );
    expect(unavailable.synopsis, isEmpty);
    expect(unavailable.synopsisSource, isEmpty);
  });
}
