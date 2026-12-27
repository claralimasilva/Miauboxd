import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/work_similar_panel.dart';

MediaEntry _film(String id, String title, {List<String> aliases = const []}) =>
    MediaEntry(
      id: id,
      title: title,
      kind: MediaKind.film,
      externalIds: aliases,
    );

void main() {
  test(
    'one exact Portuguese page, no unrelated provider or ambiguous ID',
    () async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        requests.add(request.url);
        final movie = request.url.path == '/3/movie/42/similar';
        final type = movie ? 'movie' : 'tv';
        final field = movie ? 'title' : 'name';
        final original = movie ? 'original_title' : 'original_name';
        return http.Response(
          jsonEncode({
            'results': [
              {'id': 42, field: 'Obra atual'},
              {
                'id': 7,
                field: 'Título português',
                original: 'Original title',
                'poster_path': '/poster.jpg',
                'media_type': type,
              },
              {'id': 7, field: 'Repetida'},
              {
                'id': 8,
                field: 'Outra categoria',
                'media_type': movie ? 'tv' : 'movie',
              },
              {'id': 9, field: 'Adulto', 'adult': true},
              {'id': -1, field: 'Inválida'},
              {'id': '10', field: 'ID textual'},
              {'id': 11, field: '', original: 'Título original'},
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      final catalog = Catalog(client);
      final film = _film('local:42', 'Atual', aliases: ['tmdb:movie:42']);
      final films = await catalog.similarWorks(film, tmdb: 'fixture');
      expect(films.map((entry) => entry.id), ['tmdb:movie:7', 'tmdb:movie:11']);
      expect(films.map((entry) => entry.title), [
        'Título português',
        'Título original',
      ]);
      expect(films.first.poster, 'https://image.tmdb.org/t/p/w342/poster.jpg');
      final series = MediaEntry(
        id: 'tmdb:tv:42',
        title: 'Série',
        kind: MediaKind.series,
      );
      final shows = await catalog.similarWorks(series, tmdb: 'fixture');
      expect(shows.map((entry) => entry.id), ['tmdb:tv:7', 'tmdb:tv:11']);
      expect(shows.every((entry) => entry.kind == MediaKind.series), isTrue);
      final ambiguous = _film(
        'tmdb:movie:42',
        'Ambígua',
        aliases: ['tmdb:movie:43'],
      );
      expect(await catalog.similarWorks(ambiguous, tmdb: 'fixture'), isEmpty);
      expect(
        await catalog.similarWorks(
          MediaEntry(id: 'mal:42', title: 'Anime', kind: MediaKind.anime),
          tmdb: 'fixture',
        ),
        isEmpty,
      );
      expect(requests.map((uri) => uri.path), [
        '/3/movie/42/similar',
        '/3/tv/42/similar',
      ]);
      for (final uri in requests) {
        expect(uri.host, 'api.themoviedb.org');
        expect(uri.queryParameters, {
          'api_key': 'fixture',
          'language': 'pt-BR',
          'page': '1',
        });
      }
    },
  );

  testWidgets(
    'collapsed drawer loads once, reopens cache and selects exact work',
    (tester) async {
      final current = _film('local:42', 'Atual', aliases: ['tmdb:movie:42']);
      final match = _film('tmdb:movie:7', 'Título português');
      final pending = Completer<List<MediaEntry>>();
      int calls = 0;
      final opened = <MediaEntry>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const Text('Elenco'),
                  WorkSimilarPanel(
                    entry: current,
                    loadSimilar: (entry) {
                      expect(identical(entry, current), isTrue);
                      calls++;
                      return pending.future;
                    },
                    onOpenWork: (entry) async => opened.add(entry),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('Obras similares'), findsOneWidget);
      expect(find.text('Título português'), findsNothing);
      expect(calls, 0);
      await tester.tap(find.text('Ver similares'));
      await tester.pump();
      expect(calls, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.text('Ocultar similares'));
      await tester.pump();
      pending.complete([
        _film('tmdb:movie:42', 'A própria obra'),
        match,
        _film('tmdb:movie:7', 'Repetida'),
        MediaEntry(id: 'tmdb:tv:9', title: 'Série', kind: MediaKind.series),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Título português'), findsNothing);
      await tester.tap(find.text('Ver similares'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('Título português'), findsOneWidget);
      expect(find.text('A própria obra'), findsNothing);
      expect(find.text('Repetida'), findsNothing);
      expect(find.text('Série'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('similar-work:tmdb:movie:7')));
      await tester.pumpAndSettle();
      expect(opened.single, same(match));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'stale result cannot populate a different work; error retry works',
    (tester) async {
      final old = Completer<List<MediaEntry>>();
      final failed = Completer<List<MediaEntry>>();
      final retried = Completer<List<MediaEntry>>();
      final calls = <String>[];
      Widget host(MediaEntry entry) => MaterialApp(
        home: Scaffold(
          body: WorkSimilarPanel(
            entry: entry,
            loadSimilar: (entry) {
              calls.add(entry.id);
              return entry.id == 'tmdb:movie:1'
                  ? old.future
                  : calls.length == 2
                  ? failed.future
                  : retried.future;
            },
          ),
        ),
      );
      await tester.pumpWidget(host(_film('tmdb:movie:1', 'Primeira')));
      await tester.tap(find.text('Ver similares'));
      await tester.pump();
      await tester.pumpWidget(host(_film('tmdb:movie:2', 'Segunda')));
      await tester.pumpAndSettle();
      expect(find.text('Ver similares'), findsOneWidget);
      old.complete([_film('tmdb:movie:3', 'Resposta antiga')]);
      await tester.pumpAndSettle();
      expect(find.text('Resposta antiga'), findsNothing);
      await tester.tap(find.text('Ver similares'));
      await tester.pump();
      failed.completeError(const CatalogException('Fonte indisponível'));
      await tester.pumpAndSettle();
      expect(
        find.text('Não foi possível carregar obras similares.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Tentar novamente'));
      await tester.pump();
      retried.complete([]);
      await tester.pumpAndSettle();
      expect(
        find.text('Nenhuma obra similar disponível no TMDB.'),
        findsOneWidget,
      );
      expect(find.text('Resposta antiga'), findsNothing);
      expect(calls, ['tmdb:movie:1', 'tmdb:movie:2', 'tmdb:movie:2']);
      expect(tester.takeException(), isNull);
    },
  );
}
