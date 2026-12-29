import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_profile_link.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('invitation contains a public handle and HTTPS profile URL', () {
    final url = profileShareUrl(' @Clara_01 ');
    expect(url.scheme, 'https');
    expect(url.host, 'miau-conta.vercel.app');
    expect(url.path, '/miauboxd/abrir');
    expect(url.queryParameters, {'u': 'clara_01'});
    expect(
      profileInvitation('Clara_01'),
      'Me adicione no Miauboxd @clara_01: https://miau-conta.vercel.app/miauboxd/abrir?u=clara_01',
    );
  });

  test('rejects invalid handles and URL injection', () {
    for (final value in ['a', 'a/b', 'a?token=secret', 'https://example.org']) {
      expect(normalizeProfileHandle(value), isNull);
      expect(() => profileShareUrl(value), throwsArgumentError);
    }
  });

  test('work links contain public identity without personal library data', () {
    final entry = MediaEntry(
      id: 'tmdb:movie:42',
      kind: MediaKind.film,
      title: 'Filme & ação',
      favorite: true,
      rating: 5,
      review: 'Private comment',
    );
    final url = workShareUrl(entry)!;
    expect(url.host, 'miau-conta.vercel.app');
    expect(url.queryParameters, {
      'w': 'tmdb:movie:42',
      'k': 'film',
      't': 'Filme & ação',
    });
    final parsed = parseSharedWorkLink(url.toString())!;
    expect(parsed.id, entry.id);
    expect(parsed.kind, entry.kind);
    expect(parsed.favorite, isFalse);
    expect(parsed.review, isEmpty);
    expect(parsed.rating, 0);
    final fallback = Uri(
      scheme: 'miauboxd',
      host: 'work',
      queryParameters: url.queryParameters,
    );
    expect(parseSharedWorkLink(fallback.toString())?.id, entry.id);
  });

  test('native manga links use namespaced public IDs only', () {
    for (final provider in ['mal', 'anilist', 'kitsu']) {
      final uri = Uri(
        scheme: 'miauboxd',
        host: 'work',
        queryParameters: {'w': '$provider:manga:42', 'k': 'book', 't': '原題'},
      );
      final parsed = parseSharedWorkLink(uri.toString())!;
      expect(parsed.id, '$provider:manga:42');
      expect(parsed.kind, MediaKind.book);
      expect(parsed.title, '原題');
      expect(parsed.progress, 0);
      expect(parsed.sourceUrl, isEmpty);
      expect(
        parseSharedWorkLink(
          uri
              .replace(queryParameters: {...uri.queryParameters, 'k': 'anime'})
              .toString(),
        ),
        isNull,
      );
    }
    final lookup = Uri(
      scheme: 'miauboxd',
      host: 'work',
      queryParameters: {'w': 'miauyomi:lookup', 'k': 'book', 't': 'Original'},
    );
    expect(parseSharedWorkLink(lookup.toString())?.id, 'miauyomi:lookup');
    expect(
      parseSharedWorkLink(
        'https://miauboxd.vercel.app/?w=miauyomi:lookup&k=book&t=Original',
      ),
      isNull,
    );
    expect(isMangaWorkLinkId('mal:manga:0'), isFalse);
    expect(isMangaWorkLinkId('mal:42'), isFalse);
  });

  test(
    'native title handoff opens only exact local comics without a request',
    () async {
      final request = parseSharedWorkLink(
        Uri(
          scheme: 'miauboxd',
          host: 'work',
          queryParameters: {
            'w': 'miauyomi:lookup',
            'k': 'book',
            't': 'FOG LAND',
          },
        ).toString(),
      )!;
      final saved = MediaEntry(
        id: 'custom:1',
        kind: MediaKind.book,
        title: 'Fog Land',
        platforms: ['Manhwa'],
        progress: 8,
      );
      final novel = MediaEntry(
        id: 'custom:2',
        kind: MediaKind.book,
        title: 'Fog Land',
        platforms: ['Light Novel'],
      );
      final sequel = MediaEntry(
        id: 'custom:3',
        kind: MediaKind.book,
        title: 'Fog Land II',
        platforms: ['Mangá'],
      );
      final alias = MediaEntry(
        id: 'custom:4',
        kind: MediaKind.book,
        title: 'Outra edição',
        comicCatalogTitles: ['Fog Land'],
        platforms: ['Mangá'],
      );
      Future<MediaEntry> noFetch(MediaEntry _) async =>
          fail('Title navigation must not query a catalog');
      final result = await resolveMangaWorkLink(request, [
        saved,
        novel,
        sequel,
      ], noFetch);
      expect(result.existing, [saved]);
      expect(result.candidate, isNull);
      expect(saved.progress, 8);
      final ambiguous = await resolveMangaWorkLink(request, [
        saved,
        alias,
      ], noFetch);
      expect(ambiguous.existing, [saved, alias]);
      expect(ambiguous.candidate, isNull);
      final unavailable = await resolveMangaWorkLink(request, [
        novel,
        sequel,
      ], noFetch);
      expect(unavailable.existing, isEmpty);
      expect(unavailable.candidate, isNull);

      final curvedRequest = parseSharedWorkLink(
        Uri(
          scheme: 'miauboxd',
          host: 'work',
          queryParameters: {
            'w': 'miauyomi:lookup',
            'k': 'book',
            't': 'Baby Dragon to the Duke\u2019s Rescue',
          },
        ).toString(),
      )!;
      final straightSaved = MediaEntry(
        id: 'custom:5',
        kind: MediaKind.book,
        title: "Baby Dragon to the Duke's Rescue",
        platforms: ['Manhwa'],
      );
      final apostropheMatch = await resolveMangaWorkLink(curvedRequest, [
        straightSaved,
      ], noFetch);
      expect(apostropheMatch.existing, [straightSaved]);
      expect(apostropheMatch.candidate, isNull);
    },
  );

  test('manga handoff selects saved identities before any request', () async {
    final requested = MediaEntry(
      id: 'mal:manga:42',
      kind: MediaKind.book,
      title: 'Original',
    );
    final saved = MediaEntry(
      id: 'anilist:manga:11',
      kind: MediaKind.book,
      title: 'Mine',
      externalIds: ['mal:manga:42'],
      progress: 8,
    );
    final result = await resolveMangaWorkLink(requested, [
      saved,
    ], (_) async => fail('No request on exact match'));
    expect(result.existing, [saved]);
    expect(result.candidate, isNull);
    expect(saved.progress, 8);
    final second = MediaEntry(
      id: 'mal:manga:42',
      kind: MediaKind.book,
      title: 'Second',
    );
    final ambiguous = await resolveMangaWorkLink(requested, [
      saved,
      second,
    ], (_) async => fail('No automatic selection'));
    expect(ambiguous.existing, [saved, second]);
    expect(ambiguous.candidate, isNull);
  });

  test(
    'manga handoff resolves aliases or offers one confirmed new ficha',
    () async {
      final requested = MediaEntry(
        id: 'mal:manga:42',
        kind: MediaKind.book,
        title: 'Original',
      );
      final verified = MediaEntry(
        id: requested.id,
        kind: MediaKind.book,
        title: 'Public title',
        platforms: ['Manhwa'],
        sourceUrl: 'https://myanimelist.net/manga/42',
        externalIds: ['anilist:manga:11'],
      );
      final saved = MediaEntry(
        id: 'anilist:manga:11',
        kind: MediaKind.book,
        title: 'Saved',
      );
      final alias = await resolveMangaWorkLink(requested, [
        saved,
      ], (_) async => verified);
      expect(alias.existing, [saved]);
      expect(alias.candidate, isNull);
      final result = await resolveMangaWorkLink(
        requested,
        [],
        (_) async => verified,
      );
      expect(result.existing, isEmpty);
      expect(result.candidate, same(verified));
      final unavailable = await resolveMangaWorkLink(
        requested,
        [],
        (_) async => requested,
      );
      expect(unavailable.candidate, isNull);
      final unrelated = MediaEntry(
        id: 'mal:manga:99',
        kind: MediaKind.book,
        title: 'Other',
        sourceUrl: 'https://myanimelist.net/manga/99',
        platforms: ['Mangá'],
      );
      expect(
        (await resolveMangaWorkLink(
          requested,
          [],
          (_) async => unrelated,
        )).candidate,
        isNull,
      );
    },
  );

  test('rejects ambiguous, injected and unsupported links', () {
    const path = 'https://miau-conta.vercel.app/miauboxd/abrir';
    for (final raw in [
      '$path?w=tmdb:movie:42&k=anime&t=Wrong',
      '$path?w=tmdb:movie:42&k=film&t=Film&w=tmdb:movie:1',
      '$path?w=tmdb:movie:42&k=film&t=Film&token=secret',
      'https://example.org/miauboxd/abrir?w=tmdb:movie:42&k=film&t=Film',
    ]) {
      expect(parseSharedWorkLink(raw), isNull);
    }
    expect(
      workShareUrl(
        MediaEntry(
          id: 'local-only',
          title: 'Obra manual',
          kind: MediaKind.film,
        ),
      ),
      isNull,
    );
  });
  test('GitHub Pages receives only validated public share destinations', () {
    final profile = Uri.parse(miauboxdWebOrigin)
        .replace(queryParameters: {'u': 'clara_01'});
    expect(parseWebProfileLink(profile), 'clara_01');
    expect(isValidWebShareLink(profile), isTrue);
    final work = Uri.parse(miauboxdWebOrigin).replace(
      queryParameters: {
        'w': 'tmdb:movie:1170608',
        'k': 'film',
        't': 'Duna: Parte Três',
      },
    );
    expect(isValidWebShareLink(work), isTrue);
    expect(parseSharedWorkLink(work.toString())?.id, 'tmdb:movie:1170608');
    expect(parseSharedWorkLink(work.toString())?.title, 'Duna: Parte Três');
    for (final invalid in [
      '$miauboxdWebOrigin?u=clara_01&token=secret',
      '$miauboxdWebOrigin?u=clara_01&u=other',
      '$miauboxdWebOrigin?code=code&state=state',
      'https://claralimasilva.github.io/other/?u=clara_01',
      '$miauboxdWebOrigin?u=clara_01#fragment',
    ]) {
      expect(isValidWebShareLink(Uri.parse(invalid)), isFalse);
    }
  });
}
