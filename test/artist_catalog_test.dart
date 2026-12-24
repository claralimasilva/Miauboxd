import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/artist_catalog.dart';
import 'package:miauboxd/library.dart';

void main() {
  test(
    'TMDB keeps exact person identity, role and character, filters crew',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/3/movie/42/credits');
        return http.Response(
          jsonEncode({
            'cast': [
              {
                'id': 7,
                'name': 'Alex',
                'character': 'Hero',
                'profile_path': '/a.jpg',
              },
              {'id': 7, 'name': 'Alex', 'character': 'Hero'},
              {'id': 7, 'name': 'Alex', 'character': 'Other'},
              {'id': 8, 'name': 'Alex', 'character': 'Villain'},
              {'id': 9, 'name': 'Invalid', 'adult': true},
            ],
            'crew': [
              {'id': 7, 'name': 'Alex', 'job': 'Director'},
              {'id': 11, 'name': 'Writer', 'job': 'Writer'},
            ],
          }),
          200,
        );
      });
      final credits = await ArtistCatalog(client).credits(
        MediaEntry(id: 'tmdb:movie:42', title: 'Film', kind: MediaKind.film),
        tmdb: 'personal-key',
      );
      expect(credits.length, 4);
      expect(credits.first.id, 'tmdb:person:7');
      expect(credits.first.photo, 'https://image.tmdb.org/t/p/w185/a.jpg');
      expect(credits[1].character, 'Other');
      expect(credits[2].id, 'tmdb:person:8');
      expect(credits.last.role, ArtistRole.director);
      client.close();
    },
  );

  test(
    'AniList credits use staff identity and actual voice actor photo',
    () async {
      final client = MockClient((request) async {
        expect(request.url.host, 'graphql.anilist.co');
        final query = jsonDecode(request.body);
        expect(query['variables']['id'], 42);
        expect(query['query'], contains('idMal'));
        return http.Response(
          jsonEncode({
            'data': {
              'Media': {
                'characters': {
                  'edges': [
                    {
                      'node': {
                        'name': {'full': 'Character'},
                      },
                      'voiceActors': [
                        {
                          'id': 15,
                          'name': {'full': 'Actor'},
                          'languageV2': 'Portuguese',
                          'image': {'medium': 'https://example.org/actor.jpg'},
                        },
                      ],
                    },
                  ],
                },
                'staff': {
                  'edges': [
                    {
                      'role': 'Director',
                      'node': {
                        'id': 16,
                        'name': {'full': 'Director'},
                      },
                    },
                  ],
                },
              },
            },
          }),
          200,
        );
      });
      final credits = await ArtistCatalog(client).credits(
        MediaEntry(id: 'mal:42', title: 'Anime', kind: MediaKind.anime),
      );
      expect(credits.first.id, 'anilist:staff:15');
      expect(credits.first.role, ArtistRole.voiceActor);
      expect(credits.first.character, 'Character');
      expect(credits.first.language, 'Portuguese');
      expect(credits.first.photo, 'https://example.org/actor.jpg');
      expect(credits.last.role, ArtistRole.director);
      client.close();
    },
  );

  test('Tenrai fallback uses explicit MAL ID after AniList failure', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'graphql.anilist.co') {
        return http.Response('{}', 503);
      }
      expect(request.url.path, '/v1/anime/42/characters');
      return http.Response(
        jsonEncode({
          'data': [
            {
              'character': {'name': 'Hero'},
              'voice_actors': [
                {
                  'person': {'mal_id': 5, 'name': 'Voice'},
                  'language': 'Japanese',
                },
              ],
            },
          ],
        }),
        200,
      );
    });
    final credits = await ArtistCatalog(
      client,
    ).credits(MediaEntry(id: 'mal:42', title: 'Anime', kind: MediaKind.anime));
    expect(credits.single.id, 'mal:person:5');
    expect(credits.single.character, 'Hero');
    client.close();
  });

  test('games and unidentified works do not query invented credits', () async {
    final client = MockClient(
      (_) async => throw StateError('Unexpected request'),
    );
    final catalog = ArtistCatalog(client);
    expect(
      await catalog.credits(
        MediaEntry(id: 'steam:1', title: 'Game', kind: MediaKind.game),
      ),
      isEmpty,
    );
    expect(
      await catalog.credits(
        MediaEntry(id: 'manual', title: 'Unknown', kind: MediaKind.film),
        tmdb: 'key',
      ),
      isEmpty,
    );
    client.close();
  });
}
