import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/steam.dart';
import 'package:miauboxd/playstation.dart';

void main() {
  test('only missing metadata is filled, preserving local record', () {
    final existing = MediaEntry(
      id: 'local-1',
      title: 'Meu título',
      kind: MediaKind.game,
      status: MediaStatus.active,
      favorite: true,
      rating: 4.5,
      review: 'Minha resenha',
      privateReview: true,
      steamAppId: 123,
      steamMinutes: 600,
      platforms: ['Steam'],
    );
    final candidate = MediaEntry(
      id: 'rawg:42',
      title: 'Game',
      kind: MediaKind.game,
      poster: 'https://example.com/cover.jpg',
      synopsis: 'Sinopse',
      platforms: ['PC', 'PS5'],
    );
    final result = fillMissingWorkMetadata(existing, candidate);
    expect(result.id, existing.id);
    expect(result.title, existing.title);
    expect(result.status, existing.status);
    expect(result.rating, existing.rating);
    expect(result.review, existing.review);
    expect(result.privateReview, isTrue);
    expect(result.favorite, isTrue);
    expect(result.steamMinutes, 600);
    expect(result.platforms, ['Steam']);
    expect(result.poster, candidate.poster);
    expect(result.synopsis, candidate.synopsis);
    expect(result.externalIds, contains('rawg:42'));
    expect(existing.poster, isEmpty);
    final again = fillMissingWorkMetadata(
      result,
      MediaEntry(
        id: 'rawg:42',
        title: 'Game',
        kind: MediaKind.game,
        poster: 'https://example.com/other.jpg',
        synopsis: 'Outra',
      ),
    );
    expect(again.poster, candidate.poster);
    expect(again.synopsis, candidate.synopsis);
  });

  test('reject conflicting provider IDs and unsafe URLs', () {
    final original = MediaEntry(
      id: 'rawg:1',
      title: 'Game',
      kind: MediaKind.game,
    );
    final other = MediaEntry(
      id: 'rawg:2',
      title: 'Game',
      kind: MediaKind.game,
      poster: 'https://example.com/cover.jpg',
    );
    expect(fillMissingWorkMetadata(original, other), same(original));
    expect(validCatalogPoster('http://example.com/cover.jpg'), isFalse);
    expect(validCatalogPoster('https://user:password@example.com/a'), isFalse);
    expect(validCatalogPoster('https://example.com'), isFalse);
    expect(validCatalogPoster('https://example.com/a'), isTrue);
  });

  test('Steam sync fills a missing cover without merging PlayStation', () {
    final steam = MediaEntry(
      id: 'steam:123',
      title: 'Game',
      kind: MediaKind.game,
      steamAppId: 123,
      rating: 3.5,
    );
    final ps = MediaEntry(
      id: 'psn:played:123',
      title: 'Game',
      kind: MediaKind.game,
      source: 'PlayStation',
    );
    final updated = mergeSteam(
      [steam, ps],
      [
        MediaEntry(
          id: 'steam:123',
          title: 'Game',
          kind: MediaKind.game,
          steamAppId: 123,
          poster: 'https://example.com/steam.jpg',
        ),
      ],
    );
    expect(updated.length, 2);
    expect(updated.first.poster, 'https://example.com/steam.jpg');
    expect(updated.first.rating, 3.5);
    expect(updated.last.poster, isEmpty);
  });

  test('PSN sync fills missing cover for the exact played title', () {
    MediaEntry game(String poster) => MediaEntry(
      id: 'psn:played:123',
      title: 'Game',
      kind: MediaKind.game,
      source: 'PlayStation',
      poster: poster,
      playStation: {
        'played:123': PlayStationGame(id: 'played:123', platform: 'PS5'),
      },
    );
    final updated = mergePlayStation(
      [game('')],
      [game('https://example.com/ps.jpg')],
    );
    expect(updated.single.poster, 'https://example.com/ps.jpg');
  });
}
