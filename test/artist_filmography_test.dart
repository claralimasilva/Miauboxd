import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/artist_catalog.dart';
import 'package:miauboxd/artist_filmography.dart';
import 'package:miauboxd/artist_page.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_discover_model.dart';
import 'package:miauboxd/mal_catalog_api.dart';

void main() {
  test('Tenrai person filmography preserves source provenance', () async {
    final client = MockClient((request) async {
      expect(request.url.host, tenraiApiHost);
      expect(request.url.path, '/v1/people/78231/full');
      return http.Response(
        jsonEncode({
          'data': {
            'voices': [
              {
                'anime': {'mal_id': 78232, 'title': 'Anime'},
                'character': {'name': 'Personagem'},
              },
            ],
          },
        }),
        200,
      );
    });
    final result = await ArtistFilmography(client).load(
      const ArtistCredit(
        id: 'mal:person:78231',
        name: 'Dubladora',
        role: ArtistRole.voiceActor,
      ),
    );
    final entry = result.works.single.entry;
    expect(entry.source, tenraiApiSource);
    expect(entry.sourceUrl, 'https://myanimelist.net/anime/78232');
    entry.rating = 5;
    expect(LocalDiscoverModel.feedback(entry), isNull);
    client.close();
  });

  const person = ArtistCredit(
    id: 'tmdb:person:42',
    name: 'Artista',
    role: ArtistRole.actor,
  );
  test(
    'combined credits group exact work IDs and preserve both roles',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/3/person/42/combined_credits');
        return http.Response(
          jsonEncode({
            'cast': [
              {
                'id': 1,
                'media_type': 'movie',
                'title': 'Filme',
                'character': 'Ana',
                'release_date': '2025-01-01',
              },
              {
                'id': 1,
                'media_type': 'movie',
                'title': 'Filme',
                'character': 'Bia',
              },
              {'id': 1, 'media_type': 'tv', 'name': 'Série'},
            ],
            'crew': [
              {
                'id': 1,
                'media_type': 'movie',
                'title': 'Filme',
                'job': 'Director',
              },
              {
                'id': 2,
                'media_type': 'movie',
                'title': 'Outro',
                'job': 'Writer',
              },
            ],
          }),
          200,
        );
      });
      final result = await ArtistFilmography(client).load(person, tmdb: 'key');
      expect(result.works.length, 2);
      final film = result.works.firstWhere(
        (w) => w.entry.kind == MediaKind.film,
      );
      expect(film.roles, {ArtistRole.actor, ArtistRole.director});
      expect(film.characters, {'Ana', 'Bia'});
      expect(film.entry.releaseYear, '2025');
      expect(result.hasNext, isFalse);
      client.close();
    },
  );

  test('AniList uses requested page and retains canonical MAL ID', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'graphql.anilist.co');
      final body = jsonDecode(request.body);
      expect(body['variables'], {'id': 12, 'page': 2});
      return http.Response(
        jsonEncode({
          'data': {
            'Staff': {
              'characterMedia': {
                'pageInfo': {'hasNextPage': true},
                'edges': [
                  {
                    'node': {
                      'id': 8,
                      'idMal': 9,
                      'type': 'ANIME',
                      'title': {'romaji': 'Anime'},
                      'seasonYear': 2024,
                    },
                    'characters': [
                      {
                        'name': {'full': 'Heroína'},
                      },
                    ],
                  },
                ],
              },
              'staffMedia': {
                'pageInfo': {'hasNextPage': false},
                'edges': [],
              },
            },
          },
        }),
        200,
      );
    });
    final result = await ArtistFilmography(client).load(
      const ArtistCredit(
        id: 'anilist:staff:12',
        name: 'Dubladora',
        role: ArtistRole.voiceActor,
      ),
      page: 2,
    );
    expect(result.hasNext, isTrue);
    expect(result.works.single.entry.id, 'mal:9');
    expect(result.works.single.entry.externalIds, ['anilist:8']);
    expect(result.works.single.characters, {'Heroína'});
    client.close();
  });

  testWidgets('artist page filters loaded works and opens selected title', (
    tester,
  ) async {
    MediaEntry? opened;
    final film = MediaEntry(
      id: 'tmdb:movie:1',
      title: 'Filme A',
      kind: MediaKind.film,
    );
    final series = MediaEntry(
      id: 'tmdb:tv:1',
      title: 'Série B',
      kind: MediaKind.series,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ArtistPage(
          artist: person,
          loadPage: (_) async => ArtistFilmographyPage([
            ArtistWork(film, {ArtistRole.actor}, {'Ana'}),
            ArtistWork(series, {ArtistRole.actor}, {'Bia'}),
          ]),
          onOpenWork: (entry) async {
            opened = entry;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Artista'), findsNWidgets(2));
    expect(find.text('Filme A'), findsOneWidget);
    expect(find.text('Série B'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Filme A');
    await tester.pumpAndSettle();
    expect(find.text('Série B'), findsNothing);
    await tester.ensureVisible(find.text('Filme A').last);
    await tester.tap(find.text('Filme A').last);
    await tester.pumpAndSettle();
    expect(opened?.id, film.id);
    expect(tester.takeException(), isNull);
  });
}
