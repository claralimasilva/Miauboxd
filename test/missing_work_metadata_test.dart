import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/igdb.dart';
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

  test('IGDB candidates expose safe cover, year and platform metadata', () {
    final candidate = igdbMetadataEntry({
      'id': 42,
      'name': 'Game',
      'first_release_date': 1704067200,
      'cover': {'image_id': 'co1234'},
      'summary': 'Summary',
      'platforms': [
        {'name': 'PlayStation 5'},
      ],
      'url': 'https://www.igdb.com/games/game',
    })!;
    expect(candidate.id, 'igdb:42');
    expect(
      candidate.poster,
      'https://images.igdb.com/igdb/image/upload/t_cover_big/co1234.jpg',
    );
    expect(candidate.releaseYear, '2024');
    expect(candidate.platforms, ['PlayStation 5']);
    expect(catalogIdentifiers(candidate), contains('igdb:42'));
    expect(
      igdbMetadataEntry({
        'id': 42,
        'name': 'Game',
        'cover': {'image_id': '../bad'},
      })!.poster,
      isEmpty,
    );
  });

  test('broken cover replacement is explicit and never replaces synopsis', () {
    final original = MediaEntry(
      id: 'rawg:1',
      title: 'Game',
      kind: MediaKind.game,
      poster: 'https://example.com/broken.jpg',
      synopsis: 'Mine',
      review: 'My review',
    );
    final candidate = MediaEntry(
      id: 'igdb:2',
      title: 'Game',
      kind: MediaKind.game,
      poster: 'https://example.com/fixed.jpg',
      synopsis: 'Provider',
    );
    expect(
      fillMissingWorkMetadata(original, candidate).poster,
      original.poster,
    );
    final next = fillMissingWorkMetadata(
      original,
      candidate,
      replaceBrokenPoster: true,
    );
    expect(next.poster, candidate.poster);
    expect(next.synopsis, original.synopsis);
    expect(next.review, original.review);
    expect(next.id, original.id);
  });
}
