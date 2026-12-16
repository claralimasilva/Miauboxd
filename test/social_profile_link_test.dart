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
}
