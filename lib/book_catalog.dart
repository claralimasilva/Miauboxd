import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable, visibleForTesting;
import 'package:http/http.dart' as http;

import 'api_cache.dart';
import 'catalog_synopsis.dart';

class BookEdition {
  const BookEdition({
    required this.id,
    required this.title,
    required this.provider,
    this.author = '',
    this.publisher = '',
    this.language = '',
    this.isbn = '',
    this.coverUrl = '',
    this.sourceUrl = '',
    this.description = '',
    this.publicationDate = '',
    this.workYear = '',
    this.pageCount,
    this.workKey = '',
    this.subjects = const [],
    this.recoveryReviewOnly = false,
  });

  final String id;
  final String title;
  final String author;
  final String publisher;
  final String language;
  final String isbn;
  final String coverUrl;
  final String sourceUrl;
  final String description;
  final String publicationDate;
  final String workYear;
  final String provider;
  final int? pageCount;
  final String workKey;
  final List<String> subjects;
  // A truncated edition list may offer choices but cannot prove uniqueness.
  final bool recoveryReviewOnly;

  static String extractYear(String value) =>
      RegExp(r'\b(1[0-9]{3}|20[0-9]{2})\b').firstMatch(value)?.group(1) ?? '';

  String get editionYear => extractYear(publicationDate);
  String get normalizedWorkYear => extractYear(workYear);
  String get displayWorkYear =>
      normalizedWorkYear.isNotEmpty ? normalizedWorkYear : editionYear;
  bool get hasDistinctEditionYear =>
      normalizedWorkYear.isNotEmpty &&
      editionYear.isNotEmpty &&
      normalizedWorkYear != editionYear;
}

enum BookDiscovery { popular, trending, recent }

/// Motivo de uma falha temporária na busca de capas (sem dados pessoais).
enum BookCoverFailureKind {
  timeout,
  rateLimited,
  serverError,
  other,
  localQuota,
  quotaLimited,
}

/// Falha temporária observada em uma fonte pública da busca de capas.
@immutable
class BookCoverProviderFailure {
  const BookCoverProviderFailure({required this.provider, required this.kind});

  final String provider;
  final BookCoverFailureKind kind;

  @override
  bool operator ==(Object other) =>
      other is BookCoverProviderFailure &&
      other.provider == provider &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(provider, kind);
}

class BookCoverLookupUnavailable implements Exception {
  const BookCoverLookupUnavailable([
    this.kind = BookCoverFailureKind.other,
    this.failures = const {},
  ]);
  final BookCoverFailureKind kind;
  final Set<BookCoverProviderFailure> failures;
}

/// Classifica o status HTTP de uma falha. 404 é ausência de correspondência,
/// não falha, e não passa por aqui.
@visibleForTesting
BookCoverFailureKind classifyCoverHttpFailure(
  int status, {
  Map<String, String> headers = const {},
}) {
  if (headers['x-miau-circuit-paused'] == '1') {
    return BookCoverFailureKind.other;
  }
  if (headers['x-miau-local-quota'] == '1') {
    return BookCoverFailureKind.localQuota;
  }
  if (status == 429) return BookCoverFailureKind.rateLimited;
  if (status >= 500 && status <= 599) return BookCoverFailureKind.serverError;
  return BookCoverFailureKind.other;
}

@visibleForTesting
BookCoverFailureKind classifyCoverStaleReason(String? reason) =>
    switch (reason) {
      'rate_limited' => BookCoverFailureKind.rateLimited,
      'local_quota' => BookCoverFailureKind.localQuota,
      'quota_limited' => BookCoverFailureKind.quotaLimited,
      'server_error' => BookCoverFailureKind.serverError,
      'timeout' => BookCoverFailureKind.timeout,
      _ => BookCoverFailureKind.other,
    };

/// Public metadata only. Call on a submitted search, not on every keystroke.
class BookCatalog {
  static const coverRecoveryHosts = <String>[
    'www.googleapis.com',
    'openlibrary.org',
    'itunes.apple.com',
    'meta.kafka.com.br',
    'brasilapi.com.br',
    'api.mangadex.org',
    'api.mangaupdates.com',
  ];

  static const coverRecoveryProviders = <String>[
    'Google Books',
    'Open Library',
    'Apple Books',
    'BAU',
    'BrasilAPI',
    'MangaDex',
    'MangaUpdates',
  ];

  static String coverProviderForHost(String host) => switch (host) {
    'www.googleapis.com' => 'Google Books',
    'openlibrary.org' => 'Open Library',
    'itunes.apple.com' => 'Apple Books',
    'meta.kafka.com.br' => 'BAU',
    'brasilapi.com.br' => 'BrasilAPI',
    'api.mangadex.org' => 'MangaDex',
    'api.mangaupdates.com' => 'MangaUpdates',
    _ => '',
  };

  BookCatalog(
    this._client, {
    this._timeout = const Duration(seconds: 6),
    this._ttl = const Duration(minutes: 15),
    this.specializedSources = false,
  });

  final http.Client _client;
  final Duration _timeout;
  final Duration _ttl;
  final bool specializedSources;
  final _cache = <String, (DateTime, List<BookEdition>)>{};
  final _pending = <String, Future<List<BookEdition>>>{};

  // Com ApiCacheClient, o cache em disco, a fila por provedor e a união de
  // chamadas iguais ficam nele. Uma segunda memória aqui esconderia a
  // atualização manual, o aviso de dado antigo e o cancelamento da tela.
  late final ApiCacheClient? _managed = switch (_client) {
    final ApiCacheClient client => client,
    _ => null,
  };
  int _localMisses = 0;

  Future<void> _discoveryQueue = Future.value();
  DateTime? _lastDiscoveryRequest;

  Future<List<BookEdition>> discover(BookDiscovery chart, {int page = 1}) {
    if (page < 1 || page > 20) return Future.value(const []);
    final year = DateTime.now().year;
    return _cached('chart:${chart.name}:$year:$page', () {
      Future<List<BookEdition>> load() async {
        final data = await _json(
          Uri.https('openlibrary.org', '/search.json', {
            'q': chart == BookDiscovery.recent
                ? 'language:por first_publish_year:[${year - 1} TO $year]'
                : 'language:por',
            'lang': 'pt',
            'sort': switch (chart) {
              BookDiscovery.popular => 'readinglog',
              BookDiscovery.trending => 'trending',
              BookDiscovery.recent => 'new',
            },
            'limit': '20',
            'page': '$page',
            'fields': 'key,title,author_name,cover_i,first_publish_year,editions,editions.title,editions.language,subject',
          }),
        );
        if (data == null || data['docs'] is! List) {
          throw const BookDiscoveryUnavailable();
        }
        return _rank(
          _list(data['docs']).map(_openWork).whereType<BookEdition>(),
        );
      }

      // A fila do ApiCacheClient já espaça a Open Library, só quando há rede.
      if (_managed != null) return load();
      final future = _discoveryQueue.then((_) async {
        final last = _lastDiscoveryRequest;
        if (last != null) {
          final wait =
              const Duration(milliseconds: 1100) -
              DateTime.now().difference(last);
          if (wait > Duration.zero) await Future<void>.delayed(wait);
        }
        _lastDiscoveryRequest = DateTime.now();
        return load();
      });
      _discoveryQueue = future.then<void>((_) {}, onError: (Object _) {});
      return future;
    }, cacheEmpty: true);
  }

  /// One existing public Open Library search. The caller checks actual
  /// overlap, so search engine ranking is never presented as a recommendation.
  Future<List<BookEdition>> similarMetadata({
    required List<String> subjects,
    required String author,
  }) {
    String? safePhrase(String value) {
      final text = value.trim();
      if (text.isEmpty ||
          text.length > 80 ||
          text.contains(RegExp(r'[\x00-\x1f\x7f"\\]'))) {
        return null;
      }
      return text;
    }

    final terms = <String>{
      for (final name in subjects)
        if (safePhrase(name) case final subject?) 'subject:"$subject"',
    }.take(2).toList();
    if (safePhrase(author) case final name?) terms.add('author:"$name"');
    if (terms.isEmpty) return Future.value(const []);
    final query = terms.join(' OR ');
    return _cached('similar:$query', () async {
      final data = await _json(
        Uri.https('openlibrary.org', '/search.json', {
          'q': query,
          'lang': 'pt',
          'limit': '20',
          'fields': 'key,title,author_name,cover_i,first_publish_year,editions,editions.title,editions.language,subject',
        }),
      );
      if (data == null || data['docs'] is! List) {
        throw http.ClientException('Catálogo de livros indisponível');
      }
      return _list(data['docs'])
          .take(20)
          .map(_openWork)
          .whereType<BookEdition>()
          .toList();
    }, cacheEmpty: true);
  }

  Future<List<BookEdition>> search(String query) {
    final value = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (value.isEmpty || value.length > 160) return Future.value(const []);
    final isbn = _isbn(value);
    final qualified = _authorQualifiedTitle(value);
    final cleanTitle = _seriesSearchTitle(qualified?.title ?? value);
    final cleanQuery = qualified == null
        ? cleanTitle
        : '$cleanTitle ${qualified.author}';
    final key = isbn.isEmpty
        ? 'search:${cleanQuery.toLowerCase()}'
        : 'isbn:$isbn';
    return _cached(key, () async {
      final results = await _search(cleanQuery, isbn);
      final hasExactMatchWithCover = results.any(
        (book) =>
            book.coverUrl.isNotEmpty &&
            (isbn.isNotEmpty
                ? book.isbn == isbn
                : _exactTitleWithOptionalAuthor(
                        book,
                        cleanTitle,
                        qualified?.author ?? '',
                      ) &&
                      (book.language.toLowerCase().startsWith('pt') ||
                          !_looksPortuguese(cleanQuery))),
      );
      if (!specializedSources ||
          Zone.current[_coverAttempt] != null ||
          hasExactMatchWithCover) {
        return _rankSearch(results, cleanQuery);
      }
      final brazil = await _bauBooks(cleanQuery, isbn);
      return _rankSearch([...brazil, ...results], cleanQuery);
    });
  }

  /// Dedicated comic metadata search. The caller classifies explicit subjects
  /// before deduplication, avoiding the general book search's title-based
  /// edition collapsing. No paid providers or extra pages are requested.
  Future<List<BookEdition>> searchComicMetadata(String query) async {
    final value = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (value.length < 2 || value.length > 160) return const [];
    void ensureActive() {
      if (_managed?.cancelled ?? false) {
        throw http.ClientException('Consulta cancelada');
      }
    }

    ensureActive();
    final isbn = normalizedIsbn(value);
    // _json returns null for an unavailable or invalid response. A successful
    // empty result has a valid provider-specific response shape instead.
    final results = await Future.wait([
      _json(
        Uri.https('www.googleapis.com', '/books/v1/volumes', {
          'q': isbn.isEmpty ? value : 'isbn:$isbn',
          'maxResults': '20',
          'printType': 'books',
        }),
      ),
      if (isbn.isNotEmpty)
        _json(
          Uri.https('openlibrary.org', '/api/books', {
            'bibkeys': 'ISBN:$isbn',
            'jscmd': 'data',
            'format': 'json',
          }),
        )
      else
        _json(
          Uri.https('openlibrary.org', '/search.json', {
            'q': value,
            'limit': '20',
            'fields':
                'key,title,author_name,cover_i,first_publish_year,subject',
          }),
        ),
    ]);
    ensureActive();
    final google = results[0];
    final open = results[1];
    final googleAvailable =
        google != null &&
        (google['items'] is List ||
            (google['totalItems'] == 0 && !google.containsKey('items')));
    final openAvailable =
        open != null &&
        (isbn.isNotEmpty
            ? open.isEmpty || open['ISBN:$isbn'] is Map
            : open['docs'] is List);
    if (!googleAvailable && !openAvailable) {
      throw const BookDiscoveryUnavailable();
    }
    final googleBooks = googleAvailable
        ? _list(google['items']).take(20).map(_google).whereType<BookEdition>()
        : const <BookEdition>[];
    final openBooks = !openAvailable
        ? const <BookEdition>[]
        : isbn.isNotEmpty
        ? [?_openEdition(_map(open['ISBN:$isbn']), isbn)]
        : _list(open['docs']).take(20).map(_openWork).whereType<BookEdition>();
    return [
      ...googleBooks,
      ...openBooks,
    ].where((book) => matchesSearchQuery(book, value)).toList();
  }

  /// Use the existing keyless Apple Books adapter without collapsing titles
  /// across storefronts. Three bounded storefronts cover local, US and French
  /// catalogs; this is used only when the other HQ providers found no comics.
  Future<List<BookEdition>> searchAppleComicMetadata(String query) async {
    final value = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (value.length < 2 || value.length > 160) return const [];
    void ensureActive() {
      if (_managed?.cancelled ?? false) {
        throw http.ClientException('Consulta cancelada');
      }
    }

    ensureActive();
    final isbn = normalizedIsbn(value);
    final results = await Future.wait([
      for (final country in const ['br', 'us', 'fr'])
        _json(
          isbn.isEmpty
              ? Uri.https('itunes.apple.com', '/search', {
                  'term': value,
                  'country': country,
                  'media': 'ebook',
                  'entity': 'ebook',
                  'limit': '12',
                })
              : Uri.https('itunes.apple.com', '/lookup', {
                  'isbn': isbn,
                  'country': country,
                }),
        ),
    ]);
    ensureActive();
    var available = false;
    final books = <BookEdition>[];
    for (final data in results) {
      if (data == null || data['results'] is! List) continue;
      available = true;
      books.addAll(
        _list(data['results'])
            .take(12)
            .map(_apple)
            .whereType<BookEdition>()
            // ISBN lookup must return explicit matching edition metadata.
            // Never attach a printed ISBN to a digital title by assumption.
            .where((book) => matchesSearchQuery(book, value)),
      );
    }
    if (!available) throw const BookDiscoveryUnavailable();
    // Same Apple ID across storefronts is the same catalog item. Distinct IDs
    // must remain separate, even if their titles and author match.
    return books;
  }

  static bool _exactTitleWithOptionalAuthor(
    BookEdition book,
    String title,
    String author,
  ) {
    final target = _tokens(title).join(' ');
    if (target.isEmpty || _tokens(book.title).join(' ') != target) {
      return false;
    }
    if (author.isEmpty) return true;
    final authorTerms = _tokens(author);
    final candidateAuthor = _tokens(book.author).toSet();
    return authorTerms.isNotEmpty &&
        authorTerms.every(candidateAuthor.contains);
  }

  static bool _looksPortuguese(String text) {
    if (RegExp(r'[áàãâéêíóôõúç]', caseSensitive: false).hasMatch(text)) {
      return true;
    }
    const words = {
      'de',
      'da',
      'do',
      'das',
      'dos',
      'em',
      'no',
      'na',
      'nos',
      'nas',
      'para',
      'com',
      'uma',
      'livro',
    };
    return _tokens(text).any(words.contains);
  }

  static final _coverAttempt = Object();

  Future<String> recoverCoverWithStatus({
    required String title,
    required String author,
    required String isbn,
    String publisher = '',
    String language = '',
    void Function()? onPartialAvailability,
    void Function(Set<BookCoverFailureKind>)? onFailureKinds,
    void Function(Set<BookCoverProviderFailure>)? onProviderFailures,
    void Function(List<BookEdition>)? onCandidates,
  }) async {
    var hasCandidates = false;
    final attempt = (
      available: <String>{},
      failed: <String>{},
      kinds: <BookCoverFailureKind>[],
      failures: <BookCoverProviderFailure>{},
    );
    final result = await runZoned(
      () => recoverCover(
        title: title,
        author: author,
        isbn: isbn,
        publisher: publisher,
      ),
      zoneValues: {
        _coverAttempt: attempt,
        _coverLanguage: language,
        _coverCandidates: (List<BookEdition> editions) {
          if (editions.isNotEmpty) hasCandidates = true;
          onCandidates?.call(editions);
        },
      },
    );
    if (result.isEmpty && !hasCandidates && attempt.failed.isNotEmpty) {
      final kinds = Set<BookCoverFailureKind>.unmodifiable(
        attempt.kinds.isEmpty
            ? const {BookCoverFailureKind.other}
            : attempt.kinds,
      );
      final providerFailures = Set<BookCoverProviderFailure>.unmodifiable(
        attempt.failures,
      );
      onFailureKinds?.call(kinds);
      onProviderFailures?.call(providerFailures);
      if (attempt.available.isEmpty) {
        throw BookCoverLookupUnavailable(
          _dominantFailure(attempt.kinds),
          providerFailures,
        );
      }
      onPartialAvailability?.call();
    }
    return result;
  }

  static BookCoverFailureKind _dominantFailure(
    List<BookCoverFailureKind> kinds,
  ) {
    for (final k in const [
      BookCoverFailureKind.rateLimited,
      BookCoverFailureKind.localQuota,
      BookCoverFailureKind.quotaLimited,
      BookCoverFailureKind.serverError,
      BookCoverFailureKind.timeout,
    ]) {
      if (kinds.contains(k)) return k;
    }
    return BookCoverFailureKind.other;
  }

  static final _coverLanguage = Object();
  static final _coverCandidates = Object();

  static String _authorKey(String value) {
    final parts = value.split(',');
    return _tokens(
      parts.length == 2 ? '${parts.last.trim()} ${parts.first.trim()}' : value,
    ).join(' ');
  }

  // Imported series labels (e.g. "O Timbre (Scythe #3)" or
  // "The Murder of Roger Ackroyd (Poirot)") are not necessarily printed in
  // the edition title. Keep the original identity and use the main title
  // only to retrieve candidates for explicit review.
  static final _titleSuffix = RegExp(r'\s+\(([^()]+)\)\s*$');
  static final _volumeSuffix = RegExp(
    r'(?:\s*[-–—,:]\s*|\s+)(?:livro|book|volume|vol\.?)\s*(?:\d+|[IVXLCDM]+)\s*$',
    caseSensitive: false,
  );
  static final _seriesVolume = RegExp(
    r'(?:#\s*|(?:livro|book|volume|vol\.?)\s*)(\d+|[IVXLCDM]+)\b',
    caseSensitive: false,
  );

  static int? _volumeNumber(String? text) {
    if (text == null) return null;
    final numeric = int.tryParse(text);
    if (numeric != null) return numeric;
    const digits = {
      'I': 1,
      'V': 5,
      'X': 10,
      'L': 50,
      'C': 100,
      'D': 500,
      'M': 1000,
    };
    var total = 0;
    var previous = 0;
    for (final character in text.toUpperCase().split('').reversed) {
      final value = digits[character];
      if (value == null) return null;
      total += value < previous ? -value : value;
      previous = value;
    }
    return total > 0 ? total : null;
  }

  static final _subtitleSeparator = RegExp(r'\s*:\s*|\s+[–—-]\s+');

  static String _seriesSearchTitle(String value) {
    final stripped = value
        .trim()
        .replaceFirst(_titleSuffix, '')
        .replaceFirst(_volumeSuffix, '')
        .trim();
    return stripped.isEmpty ? value.trim() : stripped;
  }

  static bool _seriesTitleCandidate(String first, String second) {
    final core = _seriesSearchTitle(first);
    if (core == first.trim()) return false;
    final candidate = _seriesSearchTitle(second);
    final requestedVolume = _seriesVolume.firstMatch(first)?.group(1);
    final returnedVolume = _seriesVolume.firstMatch(second)?.group(1);
    if (requestedVolume != null &&
        returnedVolume != null &&
        _volumeNumber(requestedVolume) != _volumeNumber(returnedVolume)) {
      return false;
    }
    final key = _tokens(core).join(' ');
    if (key.isEmpty) return false;
    return _tokens(candidate).join(' ') == key ||
        _tokens(candidate.split(_subtitleSeparator).first).join(' ') == key;
  }

  static bool _plausibleTitle(String first, String second) {
    const stopwords = {
      'a',
      'o',
      'as',
      'os',
      'de',
      'do',
      'da',
      'dos',
      'das',
      'the',
      'of',
      'an',
      'and',
      'e',
    };
    if (_seriesTitleCandidate(first, second)) return true;
    final a = _tokens(first).where((w) => !stopwords.contains(w)).toList();
    final b = _tokens(second).where((w) => !stopwords.contains(w)).toList();
    if (a.isEmpty || a.length != b.length) return false;
    if (a.join(' ') == b.join(' ')) return true;
    // Only one one-character substitution in a long word; never auto apply.
    if (a.length < 2) return false;
    var differences = 0;
    for (var i = 0; i < a.length; i++) {
      if (a[i] == b[i]) continue;
      if (a[i].length < 5 || a[i].length != b[i].length || ++differences > 1) {
        return false;
      }
      var letters = 0;
      for (var j = 0; j < a[i].length; j++) {
        if (a[i][j] != b[i][j] && ++letters > 1) return false;
      }
    }
    return true;
  }

  static void _reviewCandidates(Iterable<BookEdition> editions) {
    final callback = Zone.current[_coverCandidates];
    if (callback is! void Function(List<BookEdition>)) return;
    final unique = <String, BookEdition>{};
    for (final book in editions) {
      unique.putIfAbsent(book.coverUrl, () => book);
    }
    if (unique.isNotEmpty) callback(unique.values.take(5).toList());
  }

  /// Recover only a public cover, without modifying the local work identity.
  Future<String> recoverCover({
    required String title,
    required String author,
    required String isbn,
    String publisher = '',
  }) async {
    final exact = _isbn(isbn);
    if (exact.isNotEmpty) {
      final matches = await search(exact);
      for (final book in matches) {
        if (_isbn(book.isbn) == exact && _trustedRecoveryCover(book.coverUrl)) {
          return book.coverUrl;
        }
      }
      final book = await details('', exact);
      if (book != null &&
          _isbn(book.isbn) == exact &&
          _trustedRecoveryCover(book.coverUrl)) {
        return book.coverUrl;
      }
      if (specializedSources) {
        final brazil = await _bauBooks('', exact);
        _reviewCandidates(brazil.where((row) => row.isbn == exact));
      }
      return '';
    }

    final titleKey = _tokens(title).join(' ');
    final authorKey = _authorKey(author);
    final publisherKey = _tokens(publisher).join(' ');
    if (titleKey.isEmpty || authorKey.isEmpty) return '';
    final query = '${_seriesSearchTitle(title)} $author'.trim();
    if (query.length > 160) return '';
    final language = _languageCode(
      Zone.current[_coverLanguage] as String? ?? '',
    );
    final preferredLanguage = RegExp(r'^[a-z]{2}$').hasMatch(language)
        ? language
        : '';
    final books = await _cached(
      'cover-v2:${title.toLowerCase()}:${author.toLowerCase()}:$language',
      () async {
        final google = await _json(
          Uri.https('www.googleapis.com', '/books/v1/volumes', {
            'q': query,
            'maxResults': '20',
            'printType': 'books',
            if (preferredLanguage.isNotEmpty) 'langRestrict': preferredLanguage,
          }),
        );
        final open = await _json(
          Uri.https('openlibrary.org', '/search.json', {
            'q': query,
            'limit': '20',
            if (preferredLanguage.isNotEmpty) 'lang': preferredLanguage,
            'fields':
                'key,title,author_name,cover_i,editions,editions.key,'
                'editions.title,editions.language,editions.cover_i,'
                'editions.publisher,editions.isbn',
          }),
        );
        final candidates = [
          ..._list(google?['items']).map(_google).whereType<BookEdition>(),
          ...await _openRecoveryCandidates(
            _list(open?['docs']),
            title: title,
            authorKey: authorKey,
            requestedLanguage: language,
          ),
        ];
        // Imported books often do not specify a language. Search the
        // Portuguese catalog only when the broad search was inconclusive;
        // never repeat an unavailable provider just to try another query.
        final attempt =
            Zone.current[_coverAttempt]
                as ({
                  Set<String> available,
                  Set<String> failed,
                  List<BookCoverFailureKind> kinds,
                  Set<BookCoverProviderFailure> failures,
                })?;
        if (language.isEmpty &&
            attempt != null &&
            !attempt.failed.contains('www.googleapis.com') &&
            google != null &&
            !candidates.any(
              (book) =>
                  _authorKey(book.author) == authorKey &&
                  _plausibleTitle(title, book.title) &&
                  _trustedRecoveryCover(book.coverUrl),
            )) {
          final local = await _json(
            Uri.https('www.googleapis.com', '/books/v1/volumes', {
              'q': query,
              'maxResults': '20',
              'printType': 'books',
              'langRestrict': 'pt',
            }),
          );
          candidates.addAll(
            _list(local?['items']).map(_google).whereType<BookEdition>(),
          );
        }
        return candidates;
      },
    );
    final matches = <String, String>{};
    var requiresReview = false;
    final plausible = <BookEdition>[];
    for (final book in books) {
      final candidateLanguage = _languageCode(book.language);
      if (_trustedRecoveryCover(book.coverUrl) &&
          _authorKey(book.author) == authorKey &&
          _plausibleTitle(title, book.title) &&
          (language.isEmpty ||
              candidateLanguage.isEmpty ||
              candidateLanguage == language)) {
        plausible.add(book);
      }
      if (_trustedRecoveryCover(book.coverUrl) &&
          _tokens(book.title).join(' ') == titleKey &&
          _authorKey(book.author) == authorKey &&
          (publisherKey.isEmpty ||
              _tokens(book.publisher).join(' ') == publisherKey)) {
        if (language.isNotEmpty && _languageCode(book.language) != language) {
          continue;
        }
        if (book.recoveryReviewOnly) {
          requiresReview = true;
          continue;
        }
        final edition = _isbn(book.isbn);
        matches.putIfAbsent(
          edition.isEmpty ? book.coverUrl : 'isbn:$edition',
          () => book.coverUrl,
        );
      }
    }
    // Different covers for a verified same edition are not ambiguous.
    if (!requiresReview && matches.length == 1) return matches.values.single;
    if (!requiresReview && matches.values.toSet().length == 1) {
      return matches.values.first;
    }
    // The Brazilian storefront supplies translated titles, including recent
    // editions. Its search result does not prove the publisher or language.
    // If either is known, keep matches as explicit choices, never auto-apply.
    if (requiresReview ||
        matches.isNotEmpty ||
        (language.isNotEmpty && language != 'pt') ||
        Zone.current[_coverAttempt] == null) {
      if (specializedSources &&
          plausible.isEmpty &&
          Zone.current[_coverAttempt] != null) {
        plausible.addAll(await _extraCoverCandidates(title, author, language));
      }
      _reviewCandidates(plausible);
      return '';
    }
    final apple = await _json(
      Uri.https('itunes.apple.com', '/search', {
        'term': query,
        'country': 'br',
        'media': 'ebook',
        'entity': 'ebook',
        'limit': '12',
      }),
    );
    final appleCandidates = _list(apple?['results'])
        .map(_apple)
        .whereType<BookEdition>()
        .where(
          (book) =>
              _authorKey(book.author) == authorKey &&
              _plausibleTitle(title, book.title) &&
              _trustedRecoveryCover(book.coverUrl),
        )
        .toList();
    final covers = <String, String>{
      for (final book in appleCandidates)
        if (_tokens(book.title).join(' ') == titleKey) book.id: book.coverUrl,
    };
    if (language.isEmpty &&
        publisherKey.isEmpty &&
        plausible.isEmpty &&
        covers.values.toSet().length == 1) {
      return covers.values.first;
    }
    final suggestions = [...plausible, ...appleCandidates];
    if (specializedSources && suggestions.isEmpty) {
      suggestions.addAll(await _extraCoverCandidates(title, author, language));
    }
    _reviewCandidates(suggestions);
    return '';
  }

  // Brazilian editions come from the BAU public catalogue. The image
  // must belong to that edition's own ISBN, not the aggregate work.
  Future<List<BookEdition>> _bauBooks(String query, String isbn) async {
    final result = isbn.isNotEmpty
        ? await _json(Uri.https('meta.kafka.com.br', '/v1/editions/$isbn'))
        : await _json(
            Uri.https('meta.kafka.com.br', '/v1/works/editions', {
              'q': query,
              'size': '5',
            }),
          );
    final rows = isbn.isNotEmpty
        ? [
            {
              'editions': [?result],
            },
          ]
        : _list(result?['results']);
    final books = <BookEdition>[];
    for (final raw in rows.take(5)) {
      final group = _map(raw);
      final work = _map(group?['work']);
      for (final rawEdition in _list(group?['editions']).take(10)) {
        final edition = _map(rawEdition);
        final editionIsbn = _isbn(_text(edition?['isbn']));
        final title = _text(edition?['title']);
        if (editionIsbn.isEmpty ||
            title.isEmpty ||
            (isbn.isNotEmpty && editionIsbn != isbn)) {
          continue;
        }
        final authors =
            [..._list(work?['credits']), ..._list(edition?['credits'])]
                .map(_map)
                .whereType<Map<String, dynamic>>()
                .where((credit) => _text(credit['role']) == 'A01')
                .map((credit) => _text(credit['name']))
                .where((name) => name.isNotEmpty)
                .toSet();
        final images = _list(edition?['images']);
        final cover = images
            .map((image) => _text(_map(image)?['url']))
            .where(
              (url) =>
                  _trustedRecoveryCover(url) &&
                  Uri.parse(url).host == 'public.kafka.com.br' &&
                  Uri.parse(url).pathSegments.last.split('.').first ==
                      editionIsbn,
            )
            .firstOrNull;
        if (cover == null) continue;
        books.add(
          BookEdition(
            id: 'isbn:$editionIsbn',
            title: title,
            author: authors.join(', '),
            publisher: _text(_map(edition?['publisher'])?['name']),
            language: _languageCode(_text(edition?['language'])),
            isbn: editionIsbn,
            coverUrl: cover,
            publicationDate: _text(edition?['year']),
            workYear: BookEdition.extractYear(
              _text(work?['year'] ?? work?['first_publish_year']),
            ),
            sourceUrl: 'https://meta.kafka.com.br/v1/editions/$editionIsbn',
            provider: 'BAU',
          ),
        );
      }
    }
    return books;
  }

  static bool _sameAuthor(String author, String candidate) =>
      _authorKey(author) == _authorKey(candidate) ||
      _authorKey(author) == _authorKey(_seriesSearchTitle(candidate));

  static String? _matchedSeriesTitle(String title, Iterable<String> names) {
    final key = _tokens(_seriesSearchTitle(title)).join(' ');
    if (key.isEmpty) return null;
    return names.where((name) => _tokens(name).join(' ') == key).firstOrNull;
  }

  static final _coverUuid = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
    caseSensitive: false,
  );
  static final _coverFile = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}\.(?:jpg|jpeg|png|webp)$',
    caseSensitive: false,
  );

  Future<List<BookEdition>> _mangaDexCovers(
    String title,
    String author,
    String language,
  ) async {
    final data = await _json(
      Uri.https('api.mangadex.org', '/manga', {
        'title': _seriesSearchTitle(title),
        'limit': '5',
        'includes[]': ['author', 'cover_art'],
        'contentRating[]': ['safe', 'suggestive'],
      }),
    );
    final candidates = <BookEdition>[];
    final volume = _volumeNumber(_seriesVolume.firstMatch(title)?.group(1));
    for (final row in _list(data?['data']).take(5)) {
      final item = _map(row);
      final id = _text(item?['id']);
      final attr = _map(item?['attributes']);
      if (!_coverUuid.hasMatch(id) || _text(item?['type']) != 'manga') continue;
      final titles = [
        ...?_map(attr?['title'])?.values,
        for (final alt in _list(attr?['altTitles'])) ...?_map(alt)?.values,
      ].map(_text);
      final matched = _matchedSeriesTitle(title, titles);
      if (matched == null) continue;
      final rel = _list(item?['relationships'])
          .map(_map)
          .whereType<Map<String, dynamic>>();
      final verifiedAuthor = rel
          .where((r) => r['type'] == 'author')
          .map((r) => _text(_map(r['attributes'])?['name']))
          .where((name) => _sameAuthor(author, name))
          .firstOrNull;
      if (verifiedAuthor == null) continue;
      final cover = rel
          .where((r) => r['type'] == 'cover_art')
          .map((r) => _map(r['attributes']))
          .whereType<Map<String, dynamic>>()
          .toList();
      final attempt =
          Zone.current[_coverAttempt]
              as ({
                Set<String> available,
                Set<String> failed,
                List<BookCoverFailureKind> kinds,
                Set<BookCoverProviderFailure> failures,
              })?;
      // The expanded cover is usually the latest volume. Query the bounded
      // cover list only for a specific volume or when looking for PT-BR art.
      if ((volume != null || language == 'pt') &&
          !(attempt?.failed.contains('api.mangadex.org') ?? false)) {
        final byVolume = await _json(
          Uri.https('api.mangadex.org', '/cover', {
            'manga[]': id,
            'limit': '12',
            if (volume != null) 'volume': '$volume',
          }),
        );
        cover.addAll(
          _list(byVolume?['data'])
              .map((r) => _map(_map(r)?['attributes']))
              .whereType<Map<String, dynamic>>(),
        );
      }
      for (final art in cover) {
        final file = _text(art['fileName']);
        final locale = _text(art['locale']);
        final actualVolume = _text(art['volume']);
        if (!_coverFile.hasMatch(file) ||
            (volume != null && int.tryParse(actualVolume) != volume)) {
          continue;
        }
        final coverUrl =
            'https://uploads.mangadex.org/covers/$id/$file.256.jpg';
        candidates.add(
          BookEdition(
            id: 'mangadex:$id:$file',
            title: matched,
            author: verifiedAuthor,
            language: locale,
            coverUrl: coverUrl,
            sourceUrl: 'https://mangadex.org/title/$id',
            provider: actualVolume.isEmpty
                ? 'MangaDex'
                : 'MangaDex · vol. $actualVolume',
          ),
        );
      }
      if (candidates.isNotEmpty) break;
    }
    final unique = {for (final row in candidates) row.coverUrl: row};
    final list = unique.values.toList();
    // Prefer Brazilian art; otherwise keep the edition labelled for manual selection.
    list.sort(
      (a, b) => (b.language == 'pt-br' ? 1 : 0).compareTo(
        a.language == 'pt-br' ? 1 : 0,
      ),
    );
    return list.take(5).toList();
  }

  Future<List<BookEdition>> _mangaUpdatesCovers(
    String title,
    String author,
  ) async {
    // MangaUpdates supplies work-level art, not an identified volume.
    if (_seriesVolume.hasMatch(title)) return const [];
    final found = await _json(
      Uri.https('api.mangaupdates.com', '/v1/series/search'),
      body: {'search': _seriesSearchTitle(title), 'perpage': 5, 'page': 1},
    );
    final attempt =
        Zone.current[_coverAttempt]
            as ({
              Set<String> available,
              Set<String> failed,
              List<BookCoverFailureKind> kinds,
              Set<BookCoverProviderFailure> failures,
            })?;
    if (attempt?.failed.contains('api.mangaupdates.com') ?? false) {
      return const [];
    }
    final records = _list(found?['results'])
        .map((r) => _map(_map(r)?['record']))
        .whereType<Map<String, dynamic>>()
        .toList();
    final exact = records
        .where(
          (row) => _matchedSeriesTitle(title, [_text(row['title'])]) != null,
        )
        .toList();
    // Aliases may differ from the search result's primary title. Cap detail calls.
    for (final record in (exact.isEmpty ? records : exact).take(2)) {
      final id = _text(record['series_id']);
      if (!RegExp(r'^\d{1,16}$').hasMatch(id)) continue;
      final details = await _json(
        Uri.https('api.mangaupdates.com', '/v1/series/$id'),
      );
      if (_text(details?['series_id']) != id) continue;
      final matched = _matchedSeriesTitle(title, [
        _text(details?['title']),
        ..._list(details?['associated'])
            .map((row) => _text(_map(row)?['title'])),
      ]);
      final creator = _list(details?['authors'])
          .map(_map)
          .whereType<Map<String, dynamic>>()
          .where((row) => row['type'] == 'Author')
          .map((row) => _text(row['name']))
          .where((name) => _sameAuthor(author, name))
          .firstOrNull;
      final image = _map(_map(details?['image'])?['url']);
      final cover = _text(image?['thumb']);
      if (matched == null ||
          creator == null ||
          !_trustedRecoveryCover(cover) ||
          Uri.parse(cover).host != 'cdn.mangaupdates.com') {
        continue;
      }
      return [
        BookEdition(
          id: 'mangaupdates:$id',
          title: matched,
          author: creator,
          coverUrl: cover,
          sourceUrl: 'https://www.mangaupdates.com/',
          provider: 'MangaUpdates',
        ),
      ];
    }
    return const [];
  }

  Future<List<BookEdition>> _extraCoverCandidates(
    String title,
    String author,
    String language,
  ) async {
    if (language.isEmpty || language == 'pt') {
      final brazil = await _bauBooks(
        '${_seriesSearchTitle(title)} $author',
        '',
      );
      final matches = brazil
          .where(
            (row) =>
                _plausibleTitle(title, row.title) &&
                row.author.split(', ').any((name) => _sameAuthor(author, name)),
          )
          .toList();
      if (matches.isNotEmpty) return matches;
    }
    final manga = await _mangaDexCovers(title, author, language);
    if (manga.isNotEmpty) return manga;
    return _mangaUpdatesCovers(title, author);
  }

  // Search returns only the best nested edition even when numFound is
  // larger. Fetch a bounded list for plausible works; incomplete results
  // can be shown for review, not treated as uniquely identified.
  Future<List<BookEdition>> _openRecoveryCandidates(
    List<dynamic> rows, {
    required String title,
    required String authorKey,
    required String requestedLanguage,
  }) async {
    final candidates = <BookEdition>[];
    var remainingLookups = 2;
    for (final raw in rows) {
      final item = _map(raw);
      final work = _openWork(raw);
      if (item == null ||
          work == null ||
          _authorKey(work.author) != authorKey) {
        continue;
      }
      final editionGroup = _map(item['editions']);
      final editions = _list(editionGroup?['docs']);
      final nestedCount = _pages(editionGroup?['numFound']);
      final truncated = nestedCount != null && nestedCount > editions.length;
      final workId = _workKey(work.id.replaceFirst('openlibrary:', ''));
      final plausible =
          _plausibleTitle(title, _text(item['title'])) ||
          editions.any(
            (row) => _plausibleTitle(title, _text(_map(row)?['title'])),
          );
      final attempt =
          Zone.current[_coverAttempt]
              as ({
                Set<String> available,
                Set<String> failed,
                List<BookCoverFailureKind> kinds,
                Set<BookCoverProviderFailure> failures,
              })?;
      if (truncated &&
          plausible &&
          workId.isNotEmpty &&
          remainingLookups > 0 &&
          !(attempt?.failed.contains('openlibrary.org') ?? false)) {
        remainingLookups--;
        final full = await _json(
          Uri.https('openlibrary.org', '$workId/editions.json', {
            'limit': '20',
          }),
        );
        final entries = _list(full?['entries']);
        final size = int.tryParse(_text(full?['size']));
        if (entries.isNotEmpty) {
          final parsed = entries
              .map(
                (row) => _openRecoveryEdition(
                  row,
                  work,
                  requestedLanguage,
                  detailed: true,
                  reviewOnly: size == null || size > entries.length,
                ),
              )
              .whereType<BookEdition>()
              .toList();
          if (parsed.isNotEmpty) {
            candidates.addAll(parsed);
            continue;
          }
        }
      }
      if (editions.isEmpty) {
        // A work-level cover cannot supply edition language or publisher.
        // Preserve the existing fallback only when no edition was returned.
        if (!truncated) candidates.add(work);
        continue;
      }
      candidates.addAll(
        editions
            .map(
              (row) => _openRecoveryEdition(
                row,
                work,
                requestedLanguage,
                reviewOnly: truncated,
              ),
            )
            .whereType<BookEdition>(),
      );
    }
    return candidates;
  }

  // Never copy the aggregate work's cover onto a localized edition.
  static BookEdition? _openRecoveryEdition(
    dynamic value,
    BookEdition work,
    String requestedLanguage, {
    bool detailed = false,
    bool reviewOnly = false,
  }) {
    final edition = _map(value);
    if (edition == null) return null;
    final title = _text(edition['title']);
    final rawKey = _text(edition['key']);
    final key = rawKey.startsWith('/') ? rawKey : '/books/$rawKey';
    final cover = detailed
        ? _list(edition['covers']).map(_pages).whereType<int>().firstOrNull
        : _pages(edition['cover_i']);
    if (title.isEmpty ||
        cover == null ||
        !RegExp(r'^/books/OL\d{1,12}M$').hasMatch(key)) {
      return null;
    }
    final languages =
        (detailed
                ? _list(
                    edition['languages'],
                  ).map((value) => _text(_map(value)?['key']).split('/').last)
                : _list(edition['language']).map(_text))
            .map(_languageCode)
            .where((code) => code.isNotEmpty)
            .toSet();
    if (requestedLanguage.isNotEmpty &&
        languages.isNotEmpty &&
        !languages.contains(requestedLanguage)) {
      return null;
    }
    final isbn =
        (detailed
                ? [..._list(edition['isbn_13']), ..._list(edition['isbn_10'])]
                : _list(edition['isbn']))
            .map((number) => _isbn(_text(number)))
            .firstWhere((number) => number.isNotEmpty, orElse: () => '');
    return BookEdition(
      id: 'openlibrary:$key',
      title: title,
      author: work.author,
      publisher: _join(edition[detailed ? 'publishers' : 'publisher']),
      language: languages.contains(requestedLanguage)
          ? requestedLanguage
          : languages.length == 1
          ? languages.single
          : '',
      isbn: isbn,
      coverUrl: 'https://covers.openlibrary.org/b/id/$cover-M.jpg',
      sourceUrl: 'https://openlibrary.org$key',
      provider: 'Open Library',
      recoveryReviewOnly: reviewOnly,
    );
  }

  static String _languageCode(String value) {
    final code = value.trim().toLowerCase().split(RegExp('[-_]')).first;
    final name = _tokens(value).join(' ');
    if (name == 'portugues' ||
        name.startsWith('portugues ') ||
        name == 'portuguese' ||
        name == 'ptbr') {
      return 'pt';
    }
    if (name == 'english' || name == 'ingles' || name.startsWith('ingles ')) {
      return 'en';
    }
    if (name == 'spanish' || name == 'espanhol' || name == 'espanol') {
      return 'es';
    }
    return switch (code) {
      'por' => 'pt',
      'eng' => 'en',
      'spa' => 'es',
      _ => code,
    };
  }

  static bool isTrustedRecoveryCover(String value) =>
      _trustedRecoveryCover(value);

  static bool _trustedRecoveryCover(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      return false;
    }
    return switch (uri.host) {
      'covers.openlibrary.org' => RegExp(
        r'^/b/id/[0-9]+-[SML]\.jpg$',
      ).hasMatch(uri.path),
      'books.google.com' ||
      'books.google.com.br' ||
      'books.googleusercontent.com' => uri.path == '/books/content',
      'public.kafka.com.br' =>
        !uri.hasQuery &&
            RegExp(
              r'^/covers/(?:97[89]\d{10})\.(?:jpg|jpeg|png|webp)$',
              caseSensitive: false,
            ).hasMatch(uri.path),
      'uploads.mangadex.org' =>
        !uri.hasQuery &&
            RegExp(
              r'^/covers/[a-f0-9-]{36}/[a-f0-9-]{36}\.(?:jpg|png|jpeg|webp)(?:\.256\.jpg)?$',
              caseSensitive: false,
            ).hasMatch(uri.path),
      'cdn.mangaupdates.com' =>
        !uri.hasQuery &&
            RegExp(
              r'^/image/(?:thumb/)?i\d+\.(?:jpg|jpeg|png|webp)$',
              caseSensitive: false,
            ).hasMatch(uri.path),
      _ => !uri.hasQuery && _appleCoverUrl(value) == value,
    };
  }

  /// Only the public ratings/volume routes. _json rejects redirects and
  /// uses the same transport, timeouts and provider policies as book details.
  Future<Map<String, dynamic>?> publicRatingData(Uri uri) {
    final work =
        uri.host == 'openlibrary.org' &&
        RegExp(r'^/works/OL[0-9]{1,12}W/ratings\.json$').hasMatch(uri.path) &&
        !uri.hasQuery;
    final volume =
        uri.host == 'www.googleapis.com' &&
        RegExp(r'^/books/v1/volumes/[A-Za-z0-9_-]{1,40}$').hasMatch(uri.path) &&
        !uri.hasQuery;
    final isbn =
        uri.host == 'www.googleapis.com' &&
        uri.path == '/books/v1/volumes' &&
        uri.queryParameters.length == 2 &&
        uri.queryParameters['maxResults'] == '8' &&
        RegExp(r'^isbn:97[89][0-9]{10}$')
            .hasMatch(uri.queryParameters['q'] ?? '');
    if (uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.port != 443 ||
        !(work || volume || isbn)) {
      return Future.value(null);
    }
    return _json(uri);
  }

  /// A similarity seed may not choose the first of multiple ISBN hits.
  /// Require a complete bounded response and a single matching volume.
  Future<BookEdition?> exactIsbnSimilarityDetails(String rawIsbn) async {
    final isbn = _isbn(rawIsbn);
    if (isbn.isEmpty) return null;
    final result = await _cached('similar-isbn:$isbn', () async {
      final data = await publicRatingData(
        Uri.https('www.googleapis.com', '/books/v1/volumes', {
          'q': 'isbn:$isbn',
          'maxResults': '8',
        }),
      );
      final rows = _list(data?['items']);
      if (rows.isEmpty ||
          rows.length > 8 ||
          data?['totalItems'] != rows.length) {
        return const [];
      }
      final matches = <BookEdition>[];
      for (final row in rows) {
        final item = _map(row);
        final id = _text(item?['id']);
        if (!RegExp(r'^[A-Za-z0-9_-]{1,40}$').hasMatch(id)) return const [];
        final info = _map(item?['volumeInfo']);
        final isbns = {
          for (final identifier in _list(
            info?['industryIdentifiers'],
          ).whereType<Map>())
            if (identifier['type'] == 'ISBN_13' ||
                identifier['type'] == 'ISBN_10')
              _isbn(_text(identifier['identifier'])),
        }..remove('');
        if (!isbns.contains(isbn)) continue;
        if (isbns.length != 1) return const [];
        final book = _google(item);
        if (book == null || book.isbn != isbn) return const [];
        matches.add(book);
      }
      return matches.length == 1 ? matches : const [];
    }, cacheEmpty: true);
    return result.firstOrNull;
  }

  Future<BookEdition?> details(String id, String isbn) async {
    final exact = _isbn(isbn.isEmpty ? id : isbn);
    final workId = _workKey(id.replaceFirst('openlibrary:', ''));
    final googleId = RegExp(r'^google:([A-Za-z0-9_-]{1,40})$')
        .firstMatch(id)
        ?.group(1);
    if (exact.isEmpty && workId.isEmpty && googleId == null) return null;
    final results = await _cached('detail:$exact:$workId:$googleId', () async {
      var work = workId;
      BookEdition? book;
      if (exact.isNotEmpty) {
        final google = await _json(
          Uri.https('www.googleapis.com', '/books/v1/volumes', {
            'q': 'isbn:$exact',
            'maxResults': '8',
          }),
        );
        book = _list(google?['items'])
            .map(_google)
            .whereType<BookEdition>()
            .where((volume) => volume.isbn == exact)
            .firstOrNull;
        if (book == null ||
            book.coverUrl.isEmpty ||
            book.description.isEmpty ||
            book.pageCount == null) {
          final open = await _json(
            Uri.https('openlibrary.org', '/api/books', {
              'bibkeys': 'ISBN:$exact',
              'jscmd': 'data',
              'format': 'json',
            }),
          );
          final row = _map(open?['ISBN:$exact']);
          final fallback = _openEdition(row, exact);
          if (fallback != null) book = _detailsMerge(book, fallback);
          final attempt =
              Zone.current[_coverAttempt]
                  as ({
                    Set<String> available,
                    Set<String> failed,
                    List<BookCoverFailureKind> kinds,
                    Set<BookCoverProviderFailure> failures,
                  })?;
          final key = _text(row?['key']);
          if (RegExp(r'^/books/OL\d{1,12}M$').hasMatch(key) &&
              !(attempt?.failed.contains('openlibrary.org') ?? false)) {
            final edition = await _json(
              Uri.https('openlibrary.org', '$key.json'),
            );
            final numbers = [
              ..._list(edition?['isbn_13']),
              ..._list(edition?['isbn_10']),
            ];
            if (_text(edition?['key']) == key &&
                numbers.any((n) => _isbn(_text(n)) == exact)) {
              final works = _list(edition?['works'])
                  .map((row) => _workKey(_text(_map(row)?['key'])))
                  .where((id) => id.isNotEmpty)
                  .toSet();
              if (works.length == 1) work = works.single;
            }
          }
        }
      } else if (googleId != null) {
        final google = await _json(
          Uri.https('www.googleapis.com', '/books/v1/volumes/$googleId'),
        );
        if (_text(google?['id']) == googleId) book = _google(google);
      }
      final attempt =
          Zone.current[_coverAttempt]
              as ({
                Set<String> available,
                Set<String> failed,
                List<BookCoverFailureKind> kinds,
                Set<BookCoverProviderFailure> failures,
              })?;
      if (work.isNotEmpty &&
          !(attempt?.failed.contains('openlibrary.org') ?? false)) {
        final row = await _json(Uri.https('openlibrary.org', '$work.json'));
        if (_text(row?['key']) == work) {
          final description = row?['description'];
          final image = _list(row?['covers'])
              .map(_pages)
              .whereType<int>()
              .firstOrNull;
          book = _detailsMerge(
            book,
            BookEdition(
              id: 'openlibrary:$work',
              title: _text(row?['title']),
              provider: 'Open Library',
              workKey: work,
              subjects: _list(row?['subjects']).whereType<String>().toList(),
              description: cleanCatalogSynopsis(
                description is Map ? description['value'] : description,
              ),
              coverUrl: exact.isNotEmpty || image == null
                  ? ''
                  : 'https://covers.openlibrary.org/b/id/$image-M.jpg?default=false',
            ),
          );
        }
      }
      return [?book];
    }, cacheEmpty: true);
    return results.firstOrNull;
  }

  static String _workKey(String value) =>
      RegExp(r'^/works/OL\d{1,12}W$').hasMatch(value) ? value : '';

  static BookEdition _detailsMerge(BookEdition? first, BookEdition second) {
    if (first == null) return second;
    return BookEdition(
      id: first.id,
      title: first.title,
      provider: first.provider,
      isbn: first.isbn,
      author: first.author.isEmpty ? second.author : first.author,
      publisher: first.publisher,
      language: first.language,
      sourceUrl: first.sourceUrl,
      publicationDate: first.publicationDate.isEmpty
          ? second.publicationDate
          : first.publicationDate,
      workYear: first.workYear.isEmpty ? second.workYear : first.workYear,
      workKey: first.workKey.isEmpty ? second.workKey : first.workKey,
      coverUrl: first.coverUrl.isEmpty ? second.coverUrl : first.coverUrl,
      description: first.description.isEmpty
          ? second.description
          : first.description,
      pageCount: first.pageCount ?? second.pageCount,
      subjects: {...first.subjects, ...second.subjects}.toList(),
    );
  }

  Future<List<BookEdition>> _cached(
    String key,
    Future<List<BookEdition>> Function() request, {
    bool cacheEmpty = false,
  }) {
    // A recovered result must reflect this lookup's provider outcomes, not
    // an unrelated search or a cached negative result from a partial outage.
    if (Zone.current[_coverAttempt] != null) return request();
    if (_managed != null) return _managedLookup(request);
    final cached = _cache[key];
    if (cached != null && DateTime.now().isBefore(cached.$1)) {
      return Future.value(cached.$2);
    }
    return _pending.putIfAbsent(key, () async {
      try {
        final books = List<BookEdition>.unmodifiable(await request());
        if (books.isNotEmpty || cacheEmpty) {
          _cache.remove(key);
          if (_cache.length >= 40) _cache.remove(_cache.keys.first);
          _cache[key] = (DateTime.now().add(_ttl), books);
        }
        return books;
      } finally {
        _pending.remove(key);
      }
    });
  }

  Future<List<BookEdition>> _managedLookup(
    Future<List<BookEdition>> Function() request,
  ) async {
    final misses = _localMisses;
    final books = List<BookEdition>.unmodifiable(await request());
    // Sem registro local não é o mesmo que "nenhum livro encontrado".
    if (books.isEmpty && _localMisses != misses) {
      throw http.ClientException('Sem dados recentes no cache');
    }
    return books;
  }

  Future<List<BookEdition>> _search(String query, String isbn) async {
    final brazilian =
        isbn.startsWith('97865') ||
        isbn.startsWith('97885') ||
        isbn.startsWith('97965');
    if (brazilian) {
      final result = await _json(
        Uri.https('brasilapi.com.br', '/api/isbn/v1/$isbn'),
      );
      final book = _brazil(result, isbn);
      if (book != null) return [book];
    }

    final google = await _json(
      Uri.https('www.googleapis.com', '/books/v1/volumes', {
        'q': isbn.isEmpty ? query : 'isbn:$isbn',
        'maxResults': '20',
        'printType': 'books',
      }),
    );
    final parsed = _list(google?['items'])
        .map(_google)
        .whereType<BookEdition>()
        .where((item) => isbn.isEmpty || item.isbn == isbn)
        .toList();
    if (isbn.isNotEmpty && parsed.isNotEmpty) return _rank(parsed);
    if (parsed.any((book) => _matches(book, query))) {
      final shortTitle = _shortTitleSearch(query, parsed);
      return shortTitle || _needsCover(query, parsed)
          ? _withAppleBooks(parsed, query, query, international: shortTitle)
          : _rankSearch(parsed, query);
    }

    if (isbn.isNotEmpty) {
      final open = await _json(
        Uri.https('openlibrary.org', '/api/books', {
          'bibkeys': 'ISBN:$isbn',
          'jscmd': 'data',
          'format': 'json',
        }),
      );
      final book = _openEdition(_map(open?['ISBN:$isbn']), isbn);
      return book == null ? [] : [book];
    }

    final qualified = _authorQualifiedTitle(query);
    final providerQuery = qualified == null
        ? query
        : '${qualified.title} ${qualified.author}';
    final open = await _json(
      Uri.https('openlibrary.org', '/search.json', {
        'q': providerQuery,
        'limit': '20',
        'lang': 'pt',
        'fields': 'key,title,author_name,cover_i,editions,editions.title,editions.language,subject',
      }),
    );
    final works = _list(open?['docs']).map(_openWork).whereType<BookEdition>();
    final known = [...parsed, ...works];
    final shortTitle = _shortTitleSearch(query, known);
    if (!shortTitle &&
        !_needsCover(query, known) &&
        known.any((book) => _matches(book, query))) {
      return _rankSearch(known, query);
    }
    return _withAppleBooks(
      known,
      query,
      providerQuery,
      international: shortTitle,
    );
  }

  Future<List<BookEdition>> _withAppleBooks(
    Iterable<BookEdition> known,
    String query,
    String providerQuery, {
    required bool international,
  }) async {
    Future<List<BookEdition>> storefront(String country) async {
      final apple = await _json(
        Uri.https('itunes.apple.com', '/search', {
          'term': providerQuery,
          'country': country,
          'media': 'ebook',
          'entity': 'ebook',
          'limit': '12',
        }),
      );
      return _list(apple?['results'])
          .map(_apple)
          .whereType<BookEdition>()
          .where((book) => _matches(book, query))
          .toList();
    }

    if (!international) {
      return _rankSearch([...known, ...await storefront('br')], query);
    }

    // A regional catalog may contain a different exact-title edition. Check
    // both stores concurrently and alternate their ranked results.
    final [local, other] = await Future.wait([
      storefront('br'),
      storefront('us'),
    ]);
    return _rankSearch([
      for (var i = 0; i < local.length || i < other.length; i++) ...[
        if (i < local.length) local[i],
        if (i < other.length) other[i],
      ],
      ...known,
    ], query);
  }

  static List<String> _tokens(String text) {
    var normalized = text.toLowerCase();
    const variants = {
      'a': '[áàãâä]',
      'e': '[éèêë]',
      'i': '[íìîï]',
      'o': '[óòõôö]',
      'u': '[úùûü]',
      'c': 'ç',
    };
    for (final entry in variants.entries) {
      normalized = normalized.replaceAll(RegExp(entry.value), entry.key);
    }
    return normalized
        .split(RegExp(r'[^a-z0-9\p{L}]+', unicode: true))
        .where((token) => token.isNotEmpty)
        .toList();
  }

  static final _authorConnector = RegExp(
    r"^(.+)\s+(?:da|das|de|do|dos|por|by)\s+([\p{L}][\p{L}'.’-]*(?:\s+[\p{L}][\p{L}'.’-]*){1,4})$",
    caseSensitive: false,
    unicode: true,
  );

  static ({String title, String author})? _authorQualifiedTitle(String query) {
    final match = _authorConnector.firstMatch(query);
    if (match == null) return null;
    return (title: match[1]!.trim(), author: match[2]!.trim());
  }

  static bool _shortTitleSearch(String query, Iterable<BookEdition> books) {
    final terms = _tokens(query);
    if (terms.length != 2) return false;
    final title = terms.join(' ');
    // An exact and complete edition already satisfies the search without
    // introducing two more calls. Incomplete or ambiguous results may not.
    if (books.any(
      (book) =>
          _tokens(book.title).join(' ') == title &&
          book.isbn.isNotEmpty &&
          book.coverUrl.isNotEmpty &&
          book.description.isNotEmpty,
    )) {
      return false;
    }
    if (books.any((book) => _tokens(book.title).take(2).join(' ') == title)) {
      return true;
    }
    // Keep a clear author-only search on its original path.
    return !books.any((book) => _tokens(book.author).join(' ') == title);
  }

  static bool _needsCover(String query, Iterable<BookEdition> books) {
    final title = _tokens(query).join(' ');
    final exact = books.where((book) => _tokens(book.title).join(' ') == title);
    return exact.isNotEmpty && exact.every((book) => book.coverUrl.isEmpty);
  }

  /// True when a search result satisfies the same title/author and ISBN
  /// criteria used to rank normal book results.
  static bool matchesSearchQuery(BookEdition book, String query) {
    final value = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    final isbn = _isbn(value);
    if (isbn.isNotEmpty) return book.isbn == isbn;
    final qualified = _authorQualifiedTitle(value);
    final title = _seriesSearchTitle(qualified?.title ?? value);
    final cleanQuery = qualified == null ? title : '$title ${qualified.author}';
    return _matches(book, cleanQuery);
  }

  static bool _matches(BookEdition book, String query) {
    final terms = _tokens(query);
    final metadata = _tokens('${book.title} ${book.author}').toSet();
    if (terms.isNotEmpty && terms.every(metadata.contains)) return true;

    final qualified = _authorQualifiedTitle(query);
    if (qualified == null) return false;
    final author = _tokens(book.author).toSet();
    return _tokens(qualified.title).join(' ') ==
            _tokens(book.title).join(' ') &&
        _tokens(qualified.author).every(author.contains);
  }

  static List<BookEdition> _rankSearch(
    Iterable<BookEdition> books,
    String query,
  ) {
    final keywords = _tokens(query).join(' ');
    final ranked = _dedupeEditions(_rank(_collapseAppleEditions(books)));
    final matches = ranked.where((book) => _matches(book, query)).toList();
    return [
      ...matches.where(
        (book) =>
            _tokens(book.title).join(' ') == keywords &&
            book.coverUrl.isNotEmpty,
      ),
      ...matches.where(
        (book) =>
            _tokens(book.title).join(' ') == keywords && book.coverUrl.isEmpty,
      ),
      ...matches.where((book) => _tokens(book.title).join(' ') != keywords),
      ...ranked.where((book) => !_matches(book, query)),
    ].take(20).toList();
  }

  /// Deduplicates identical editions across providers without merging distinct
  /// authors, publishers or editions.
  static List<BookEdition> _dedupeEditions(Iterable<BookEdition> books) {
    final seen = <(String, String, String, String), int>{};
    final out = <BookEdition>[];
    int richness(BookEdition book) =>
        (book.language.toLowerCase().startsWith('pt') ? 4 : 0) +
        (book.coverUrl.isNotEmpty ? 2 : 0) +
        (book.description.isNotEmpty ? 1 : 0) +
        (book.isbn.isNotEmpty ? 1 : 0);
    for (final book in books) {
      final author = _tokens(book.author).join(' ');
      final publisher = _tokens(book.publisher).join(' ');
      final year = book.editionYear;
      if (author.isEmpty || publisher.isEmpty || year.isEmpty) {
        out.add(book);
        continue;
      }
      final key = (_tokens(book.title).join(' '), author, publisher, year);
      final existing = seen[key];
      if (existing == null) {
        seen[key] = out.length;
        out.add(book);
      } else if (richness(book) > richness(out[existing])) {
        out[existing] = book;
      }
    }
    return out;
  }

  static List<BookEdition> _collapseAppleEditions(Iterable<BookEdition> books) {
    final byWork = <(String, String), int>{};
    final results = <BookEdition>[];
    for (final book in books) {
      final author = _tokens(book.author).join(' ');
      if (book.provider != 'Apple Books' || author.isEmpty) {
        results.add(book);
        continue;
      }
      final key = (_tokens(book.title).join(' '), author);
      final previous = byWork[key];
      if (previous == null) {
        byWork[key] = results.length;
        results.add(book);
      } else if (results[previous].coverUrl.isEmpty &&
          book.coverUrl.isNotEmpty) {
        results[previous] = book;
      }
    }
    return results;
  }

  static BookEdition? _apple(dynamic value) {
    final item = _map(value);
    final id = _text(item?['trackId']);
    final title = _text(item?['trackName']);
    final link = Uri.tryParse(_text(item?['trackViewUrl']));
    if (item?['kind'] != 'ebook' ||
        !RegExp(r'^\d{1,16}$').hasMatch(id) ||
        title.isEmpty ||
        link == null ||
        link.scheme != 'https' ||
        link.host != 'books.apple.com' ||
        link.userInfo.isNotEmpty ||
        !link.path.endsWith('/id$id')) {
      return null;
    }
    return BookEdition(
      id: 'applebooks:$id',
      title: title,
      author: _text(item?['artistName']),
      coverUrl: _appleCoverUrl(item?['artworkUrl100']),
      description: cleanCatalogSynopsis(item?['description']),
      sourceUrl: link.toString().split(RegExp(r'[?#]')).first,
      publicationDate: _text(item?['releaseDate']).split('T').first,
      isbn: _appleIsbn(item),
      subjects: [
        _text(item?['primaryGenreName']),
        ..._list(item?['genres']).whereType<String>(),
      ].where((value) => value.isNotEmpty).toSet().toList(),
      provider: 'Apple Books',
    );
  }

  static String _appleIsbn(Map<String, dynamic>? item) {
    final values = const ['isbn', 'isbn13']
        .map((key) => _isbn(_text(item?[key])))
        .where((value) => value.isNotEmpty)
        .toSet();
    return values.length == 1 ? values.single : '';
  }

  static String _appleCoverUrl(dynamic value) {
    final url = Uri.tryParse(_text(value));
    if (url == null ||
        url.scheme != 'https' ||
        url.port != 443 ||
        url.userInfo.isNotEmpty ||
        !RegExp(r'^is[1-9]\d*-ssl\.mzstatic\.com$').hasMatch(url.host) ||
        !url.path.startsWith('/image/thumb/')) {
      return '';
    }
    return url.toString().split(RegExp(r'[?#]')).first;
  }

  Future<Map<String, dynamic>?> _json(
    Uri uri, {
    Map<String, Object>? body,
  }) async {
    final attempt =
        Zone.current[_coverAttempt]
            as ({
              Set<String> available,
              Set<String> failed,
              List<BookCoverFailureKind> kinds,
              Set<BookCoverProviderFailure> failures,
            })?;
    void recordFailure(BookCoverFailureKind kind) {
      if (attempt == null) return;
      attempt.failed.add(uri.host);
      attempt.kinds.add(kind);
      final provider = coverProviderForHost(uri.host);
      if (provider.isNotEmpty) {
        attempt.failures.add(
          BookCoverProviderFailure(provider: provider, kind: kind),
        );
      }
    }

    try {
      final request = http.Request(body == null ? 'GET' : 'POST', uri)
        ..followRedirects = false;
      request.headers['Accept'] = 'application/json';
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      // O ApiCacheClient limita só a rede; a espera na fila não é falha.
      final managed = _managed;
      final response = managed != null
          ? await managed.send(request)
          : await _client.send(request).timeout(_timeout);
      final responseBody = await response.stream
          .bytesToString(utf8)
          .timeout(_timeout);
      if (attempt != null && response.headers['x-miau-stale'] == 'true') {
        recordFailure(
          classifyCoverStaleReason(response.headers['x-miau-stale-reason']),
        );
        return response.statusCode == 200
            ? _map(jsonDecode(responseBody))
            : null;
      }
      if (response.statusCode == 200) {
        final result = _map(jsonDecode(responseBody));
        if (result != null) {
          attempt?.available.add(uri.host);
          return result;
        }
      }
      if (response.statusCode == 404) {
        attempt?.available.add(uri.host);
      } else {
        recordFailure(
          classifyCoverHttpFailure(
            response.statusCode,
            headers: response.headers,
          ),
        );
      }
    } on Exception catch (e) {
      if (_managed?.cancelled ?? false) rethrow;
      if (_managed?.cacheOnly ?? false) _localMisses++;
      recordFailure(
        e is TimeoutException
            ? BookCoverFailureKind.timeout
            : BookCoverFailureKind.other,
      );
    }
    return null;
  }

  static List<BookEdition> _rank(Iterable<BookEdition> books) {
    final distinct = <String, BookEdition>{};
    final list = books.toList();
    for (final b in [
      ...list.where((b) => b.language.toLowerCase().startsWith('pt')),
      ...list.where((b) => !b.language.toLowerCase().startsWith('pt')),
    ]) {
      distinct.putIfAbsent(b.id, () => b);
    }
    return distinct.values.toList();
  }

  static BookEdition? _google(dynamic value) {
    final item = _map(value);
    final info = _map(item?['volumeInfo']);
    final title = _text(info?['title']);
    final id = _text(item?['id']);
    if (title.isEmpty || id.isEmpty) return null;
    final isbn = _list(info?['industryIdentifiers'])
        .whereType<Map>()
        .where((i) => i['type'] == 'ISBN_13' || i['type'] == 'ISBN_10')
        .map((i) => _isbn(_text(i['identifier'])))
        .firstWhere((i) => i.isNotEmpty, orElse: () => '');
    final images = _map(info?['imageLinks']);
    return BookEdition(
      id: isbn.isEmpty ? 'google:$id' : 'isbn:$isbn',
      title: title,
      author: _join(info?['authors']),
      publisher: _text(info?['publisher']),
      language: _text(info?['language']),
      isbn: isbn,
      coverUrl: _image(images?['thumbnail'] ?? images?['smallThumbnail']),
      description: cleanCatalogSynopsis(info?['description']),
      publicationDate: _text(info?['publishedDate']),
      pageCount: _pages(info?['pageCount']),
      subjects: _list(info?['categories']).whereType<String>().toList(),
      provider: 'Google Books',
    );
  }

  static BookEdition? _brazil(Map<String, dynamic>? item, String isbn) {
    final title = _text(item?['title']);
    if (title.isEmpty || _isbn(_text(item?['isbn'])) != isbn) return null;
    return BookEdition(
      id: 'isbn:$isbn',
      title: title,
      author: _join(item?['authors']),
      publisher: _text(item?['publisher']),
      isbn: isbn,
      coverUrl: _image(item?['cover_url']),
      description: cleanCatalogSynopsis(item?['synopsis']),
      publicationDate: _text(item?['year']),
      pageCount: _pages(item?['page_count']),
      provider: 'BrasilAPI',
    );
  }

  static BookEdition? _openEdition(Map<String, dynamic>? item, String isbn) {
    final title = _text(item?['title']);
    if (title.isEmpty) return null;
    final cover = _map(item?['cover']);
    return BookEdition(
      id: 'isbn:$isbn',
      title: title,
      author: _names(item?['authors']),
      publisher: _names(item?['publishers']),
      isbn: isbn,
      coverUrl: _image(cover?['medium'] ?? cover?['small']),
      publicationDate: _text(item?['publish_date']),
      pageCount: _pages(item?['number_of_pages']),
      subjects: _list(item?['subjects'])
          .map((subject) => _text(_map(subject)?['name']))
          .where((name) => name.isNotEmpty)
          .toList(),
      provider: 'Open Library',
    );
  }

  // A work result is not a specific edition. Do not assign arbitrary ISBN,
  // publication year or median page count from its aggregate search record.
  static BookEdition? _openWork(dynamic value) {
    final item = _map(value);
    final localized = _list(_map(item?['editions'])?['docs'])
        .whereType<Map<String, dynamic>>()
        .where((edition) => _list(edition['language']).contains('por'))
        .map((edition) => _text(edition['title']))
        .firstWhere((title) => title.isNotEmpty, orElse: () => '');
    final title = localized.isEmpty ? _text(item?['title']) : localized;
    final key = _text(item?['key']);
    final id = key.startsWith('/') ? key : '/works/$key';
    if (title.isEmpty || !RegExp(r'^/works/OL\d+W$').hasMatch(id)) return null;
    final cover = _pages(item?['cover_i']);
    return BookEdition(
      id: 'openlibrary:$id',
      title: title,
      author: _join(item?['author_name']),
      workYear: BookEdition.extractYear(_text(item?['first_publish_year'])),
      subjects: _list(item?['subject']).whereType<String>().toList(),
      coverUrl: cover == null
          ? ''
          : 'https://covers.openlibrary.org/b/id/$cover-M.jpg',
      provider: 'Open Library',
    );
  }

  static Map<String, dynamic>? _map(Object? value) =>
      value is Map<String, dynamic> ? value : null;
  static List<dynamic> _list(Object? value) =>
      value is List<dynamic> ? value : const [];
  static String _text(Object? value) => switch (value) {
    final String text => text.replaceAll(RegExp(r'<[^>]*>'), '').trim(),
    final num numeric => numeric.toString(),
    _ => '',
  };
  static String _join(Object? value) =>
      _list(value).map(_text).where((i) => i.isNotEmpty).join(', ');
  static String _names(Object? value) =>
      _list(value)
          .map((v) => _text(_map(v)?['name']))
          .where((i) => i.isNotEmpty)
          .join(', ');
  static int? _pages(Object? value) {
    final number = int.tryParse(_text(value));
    return number != null && number > 0 ? number : null;
  }

  static String _image(Object? value) {
    final uri = Uri.tryParse(_text(value));
    return uri != null &&
            (uri.scheme == 'https' || uri.scheme == 'http') &&
            uri.hasAuthority &&
            uri.userInfo.isEmpty
        ? uri.replace(scheme: 'https').toString()
        : '';
  }

  static String normalizedIsbn(String input) => _isbn(input);

  static String _isbn(String input) {
    final value = input
        .trim()
        .replaceFirst(
          RegExp(r'^isbn(?:-1[03])?\s*:?\s*', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'[-\s]'), '')
        .toUpperCase();
    if (RegExp(r'^\d{9}[\dX]$').hasMatch(value)) {
      var sum = 0;
      for (var i = 0; i < 10; i++) {
        sum += (10 - i) * (value[i] == 'X' ? 10 : int.parse(value[i]));
      }
      if (sum % 11 != 0) return '';
      final prefix = '978${value.substring(0, 9)}';
      return '$prefix${_checkDigit(prefix)}';
    }
    if (!RegExp(r'^97[89]\d{10}$').hasMatch(value)) return '';
    return _checkDigit(value.substring(0, 12)) == int.parse(value[12])
        ? value
        : '';
  }

  static int _checkDigit(String prefix) {
    var sum = 0;
    for (var i = 0; i < 12; i++) {
      sum += int.parse(prefix[i]) * (i.isEven ? 1 : 3);
    }
    return (10 - sum % 10) % 10;
  }
}

class BookDiscoveryUnavailable implements Exception {
  const BookDiscoveryUnavailable();
}
