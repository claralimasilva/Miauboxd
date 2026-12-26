import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/book_cover_recovery.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/cover_repair_notification.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/social_notifications_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

MediaEntry _book(
  int index, {
  String poster = '',
  String? isbn,
  String? title,
  bool fanfic = false,
}) => MediaEntry(
  id: 'book-$index',
  title: title ?? 'Obra $index',
  kind: MediaKind.book,
  bookAuthor: 'Autora $index',
  bookIsbn: isbn ?? '',
  bookLanguage: 'pt',
  poster: poster,
  bookFanfic: fanfic,
  review: 'resenha privada $index',
  bookImportDetails: {'privateNotes': 'nota privada $index'},
);

const _optA = BookEdition(
  id: 'google:opt-a',
  title: 'Edição A',
  author: 'Autora',
  provider: 'Google Books',
  coverUrl: 'https://books.google.com/books/content?id=opt-a',
);

const _optB = BookEdition(
  id: 'google:opt-b',
  title: 'Edição B',
  author: 'Autora',
  provider: 'Google Books',
  coverUrl: 'https://books.google.com/books/content?id=opt-b',
);

Future<void> _openCatalogSettings(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(NavigationDestination, 'Perfil'));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Ajustes'));
  await tester.pumpAndSettle();
  final catalogTitle = find.text('Catálogo e disponibilidade');
  await tester.scrollUntilVisible(catalogTitle, 150);
  await tester.ensureVisible(catalogTitle);
  await tester.pumpAndSettle();
  await tester.tap(catalogTitle);
  await tester.pumpAndSettle();
}

http.Response _googleSingleMatch(String id, String title, String author) =>
    http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'items': [
            {
              'id': id,
              'volumeInfo': {
                'title': title,
                'authors': [author],
                'language': 'pt',
                'imageLinks': {
                  'thumbnail': 'https://books.google.com/books/content?id=$id',
                },
              },
            },
          ],
        }),
      ),
      200,
    );

http.Response _googleAmbiguousMatches(
  String id,
  String title,
  String author,
) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'items': [
        {
          'id': '$id-a',
          'volumeInfo': {
            'title': title,
            'authors': [author],
            'language': 'pt',
            'industryIdentifiers': [
              {'type': 'ISBN_13', 'identifier': '9780000000001'},
            ],
            'imageLinks': {
              'thumbnail': 'https://books.google.com/books/content?id=$id-a',
            },
          },
        },
        {
          'id': '$id-b',
          'volumeInfo': {
            'title': title,
            'authors': [author],
            'language': 'pt',
            'industryIdentifiers': [
              {'type': 'ISBN_13', 'identifier': '9780000000002'},
            ],
            'imageLinks': {
              'thumbnail': 'https://books.google.com/books/content?id=$id-b',
            },
          },
        },
      ],
    }),
  ),
  200,
);

void main() {
  group('BookCoverRecoveryCheckpoint & Snapshot unit tests', () {
    test('persists mutually exclusive 96-item breakdown per owner without private data', () {
      final books = [for (var i = 1; i <= 96; i++) _book(i)];
      final updated = [
        for (var i = 0; i < 6; i++)
          MediaEntry.fromJson({
            ...books[i].toJson(),
            'poster': 'https://books.google.com/books/content?id=u-$i',
          }),
      ];
      final library = [...updated, ...books.skip(6)];
      final queue = BookCoverReviewQueue();
      for (final item in updated) {
        queue.recordUpdated(item);
      }
      for (var i = 6; i < 10; i++) {
        queue.add(BookCoverReview(library[i], [_optA, _optB]));
      }
      for (var i = 10; i < 18; i++) {
        queue.add(BookCoverReview(library[i], const []));
      }
      final checkpoint = BookCoverRecoveryCheckpoint();
      checkpoint.recordBatchOutcome(
        updated: updated,
        reviewed: library.sublist(6, 18),
        temporaryFailures: library.sublist(18, 25),
        failureDiagnostics: {
          for (final item in library.sublist(18, 25))
            item.id: {
              const BookCoverProviderFailure(
                provider: 'Google Books',
                kind: BookCoverFailureKind.rateLimited,
              ),
            },
        },
      );

      final raw = checkpoint.serialize('owner-a');
      expect(raw, isNot(contains('resenha privada')));
      expect(raw, isNot(contains('nota privada')));

      // Wrong owner cannot restore another account's progress.
      final wrongOwner = BookCoverRecoveryCheckpoint();
      wrongOwner.restore(
        raw,
        'owner-b',
        library,
        isMissingCover: (b) => b.poster.isEmpty,
        queue: queue,
      );
      expect(wrongOwner.hasState, isFalse);

      // Correct owner restores exact 25/96 state and proven diagnostics.
      final restored = BookCoverRecoveryCheckpoint();
      restored.restore(
        raw,
        'owner-a',
        library,
        isMissingCover: (b) => b.poster.isEmpty,
        queue: queue,
      );
      final snapshot = BookCoverRecoverySnapshot.compute(
        library: library,
        isMissingCover: (b) => b.poster.isEmpty,
        queue: queue,
        checkpoint: restored,
      );
      expect(snapshot.updatedCount, 6);
      expect(snapshot.ambiguousCount, 4);
      expect(snapshot.unrecognizedCount, 8);
      expect(snapshot.temporaryFailureCount, 7);
      expect(snapshot.notConsultedCount, 71);
      expect(snapshot.attemptedCount, 25);
      expect(snapshot.total, 96);
      expect(restored.failureDiagnosticsFor(library[18]), {
        const BookCoverProviderFailure(
          provider: 'Google Books',
          kind: BookCoverFailureKind.rateLimited,
        ),
      });

      // Editing a failed book's title invalidates its stale failure so it becomes eligible again.
      final editedLibrary = [
        for (final item in library)
          item.id == 'book-19'
              ? MediaEntry.fromJson({
                  ...item.toJson(),
                  'title': 'Obra 19 Corrigida',
                })
              : item,
      ];
      restored.reconcile(
        editedLibrary,
        isMissingCover: (b) => b.poster.isEmpty,
        queue: queue,
      );
      final afterEdit = BookCoverRecoverySnapshot.compute(
        library: editedLibrary,
        isMissingCover: (b) => b.poster.isEmpty,
        queue: queue,
        checkpoint: restored,
      );
      expect(afterEdit.temporaryFailureCount, 6);
      expect(afterEdit.notConsultedCount, 72);
      expect(restored.failureDiagnosticsFor(editedLibrary[18]), isNull);

      queue.dispose();
      checkpoint.dispose();
      wrongOwner.dispose();
      restored.dispose();
    });

    test('systemic batch failure policy distinguishes hard, partial and mixed batches', () {
      expect(
        BookCoverRecoveryCheckpoint.isSystemicBatchFailure(
          processed: 5,
          hardFailed: 5,
          temporaryFailed: 5,
          consecutiveAllFailedBatches: 1,
        ),
        isTrue,
      );
      expect(
        BookCoverRecoveryCheckpoint.isSystemicBatchFailure(
          processed: 5,
          hardFailed: 0,
          temporaryFailed: 5,
          consecutiveAllFailedBatches: 1,
        ),
        isFalse,
      );
      expect(
        BookCoverRecoveryCheckpoint.isSystemicBatchFailure(
          processed: 5,
          hardFailed: 0,
          temporaryFailed: 5,
          consecutiveAllFailedBatches: 2,
        ),
        isTrue,
      );
      expect(
        BookCoverRecoveryCheckpoint.isSystemicBatchFailure(
          processed: 5,
          hardFailed: 4,
          temporaryFailed: 4,
          consecutiveAllFailedBatches: 0,
        ),
        isFalse,
      );
    });

    test('ApiCacheClient.nextAvailableAt reads active host cooldowns without altering quotas', () async {
      final now = DateTime.utc(2026, 12, 23, 20, 0, 0);
      final earlier = now.subtract(const Duration(seconds: 10));
      final futureA = now.add(const Duration(seconds: 45));
      final futureB = now.add(const Duration(seconds: 120));
      SharedPreferences.setMockInitialValues({
        'api_cooldown_v1:www.googleapis.com': futureA.millisecondsSinceEpoch,
        'api_cooldown_v1:meta.kafka.com.br': futureB.millisecondsSinceEpoch,
        'api_cooldown_v1:openlibrary.org': earlier.millisecondsSinceEpoch,
      });
      final prefs = await SharedPreferences.getInstance();
      final next = ApiCacheClient.nextAvailableAt(
        prefs,
        BookCatalog.coverRecoveryHosts,
        clock: () => now,
      );
      expect(next, futureB);
    });

    test(
      'CoverRepairNotification supports detail progress and paused summary',
      () async {
        final calls = <(String, Map<String, Object?>?)>[];
        final notifier = CoverRepairNotification(
          enabled: true,
          now: () => DateTime.utc(2026, 12, 23, 20, 0, 0),
          invoke: (method, [args]) async {
            calls.add((method, args));
            return true;
          },
        );
        await notifier.updateProgress(
          done: 5,
          total: 96,
          force: true,
          detail: '5 de 96 · 2 capas atualizadas · 3 falhas temporárias',
        );
        expect(calls.last.$1, 'showCoverProgress');
        expect(calls.last.$2, {
          'done': 5,
          'total': 96,
          'detail': '5 de 96 · 2 capas atualizadas · 3 falhas temporárias',
        });
        await notifier.finish(
          updated: 0,
          ambiguous: 0,
          unrecognized: 0,
          failed: 5,
          notConsulted: 91,
          paused: true,
          canceled: false,
        );
        expect(calls.last.$1, 'finishCoverProgress');
        expect(calls.last.$2?['paused'], isTrue);
        expect(
          calls.last.$2?['summary'],
          '5 com consulta pendente · 91 ainda não consultados',
        );
      },
    );
  });

  group('96-book batch cover recovery integration tests', () {
    testWidgets(
      '96 mixed items: advances by batch, stops at 25/96, persists across restart, resumes remaining 71, retries only failures, preserves manual covers',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          cloudLocalOwnerKey: 'owner-a',
          'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
          'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
        });
        final prefs = await SharedPreferences.getInstance();
        final manualCoverBook = _book(
          999,
          title: 'Capa Manual',
          poster: 'https://example.com/manual.png',
        );
        final fanficBook = _book(998, title: 'Fanfic Privada', fanfic: true);
        final ninetySix = [for (var i = 1; i <= 96; i++) _book(i)];
        final initialEntries = [manualCoverBook, fanficBook, ...ninetySix];

        // Classification for books 1..25:
        // 1..6: updated (6)
        // 7..10: ambiguous (4)
        // 11..18: unrecognized (8)
        // 19..25: temporary failure on first pass, recover on retry (7)
        // 26..96: updated when resumed (71)
        var allowFailureRecovery = false;
        final queriedDuringRun = <int>[];
        Completer<void>? pauseGate;

        BookCatalog makeCatalog() => BookCatalog(
          MockClient((request) async {
            final q =
                request.url.queryParameters['q'] ??
                request.url.queryParameters['term'] ??
                '';
            final match = RegExp(r'Obra (\d+)').firstMatch(q);
            final index = match == null ? null : int.tryParse(match.group(1)!);
            final gate = pauseGate;
            if (index == 26 && gate != null && !gate.isCompleted) {
              await gate.future;
            }
            if (request.url.host == 'www.googleapis.com' && index != null) {
              queriedDuringRun.add(index);
              if (index <= 6 || index >= 26) {
                return _googleSingleMatch(
                  'ok-$index',
                  'Obra $index',
                  'Autora $index',
                );
              }
              if (index <= 10) {
                return _googleAmbiguousMatches(
                  'amb-$index',
                  'Obra $index',
                  'Autora $index',
                );
              }
              if (index <= 18) {
                return http.Response('{"items":[]}', 200);
              }
              // 19..25: temporary failure until allowFailureRecovery is true.
              if (!allowFailureRecovery) {
                return http.Response('{}', 429);
              }
              return _googleSingleMatch(
                'recovered-$index',
                'Obra $index',
                'Autora $index',
              );
            }
            if (request.url.host == 'openlibrary.org') {
              return http.Response('{"docs":[]}', 200);
            }
            if (request.url.host == 'itunes.apple.com') {
              return http.Response('{"resultCount":0,"results":[]}', 200);
            }
            return http.Response('{}', 200);
          }),
        );

        pauseGate = Completer<void>();
        await tester.pumpWidget(
          MaterialApp(
            home: LibraryScreen(
              prefs: prefs,
              initialTab: 3,
              initialEntries: initialEntries,
              bookCoverCatalog: makeCatalog(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openCatalogSettings(tester);
        expect(find.textContaining('96 ainda não consultados'), findsOneWidget);

        await tester.tap(find.text('Buscar capas de livros'));
        // Advance through 5 batches (4 inter-batch delays of 900ms each) until book 26 blocks on pauseGate.
        for (var step = 0; step < 6; step++) {
          await tester.pump(const Duration(seconds: 1));
        }

        // Stop right at 25/96!
        await tester.tap(find.byTooltip('Pausar busca de capas'));
        pauseGate.complete();
        await tester.pumpAndSettle();

        // Real outcome breakdown at 25/96 — NEVER "96 pendentes".
        expect(find.textContaining('25 de 96 consultados'), findsOneWidget);
        expect(find.textContaining('6 capas atualizadas'), findsOneWidget);
        expect(find.textContaining('4 para revisar'), findsOneWidget);
        expect(find.textContaining('8 sem reconhecimento'), findsOneWidget);
        expect(find.textContaining('7 falhas temporárias'), findsOneWidget);
        expect(find.textContaining('71 ainda não consultados'), findsOneWidget);
        expect(find.textContaining('96 pendentes'), findsNothing);

        // Persisted checkpoint contains no private review/notes.
        final savedCheckpoint = prefs.getString(
          BookCoverRecoveryCheckpoint.prefsKey,
        )!;
        expect(savedCheckpoint, isNot(contains('resenha privada')));
        expect(savedCheckpoint, isNot(contains('nota privada')));
        expect(queriedDuringRun.contains(999), isFalse);
        expect(queriedDuringRun.contains(998), isFalse);

        // Simulate closing and reopening the app (fresh LibraryScreen with persisted library + prefs).
        final persistedEntries = decodeLibrary(prefs.getString('library_v1')!);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();

        pauseGate = null;
        queriedDuringRun.clear();
        await tester.pumpWidget(
          MaterialApp(
            home: LibraryScreen(
              prefs: prefs,
              initialTab: 3,
              initialEntries: persistedEntries,
              bookCoverCatalog: makeCatalog(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openCatalogSettings(tester);

        // After restart, progress is still 25/96 with 71 remaining — NEVER reset to 96.
        expect(find.textContaining('25 de 96 consultados'), findsOneWidget);
        expect(find.textContaining('6 capas atualizadas'), findsOneWidget);
        expect(find.textContaining('4 para revisar'), findsOneWidget);
        expect(find.textContaining('8 sem reconhecimento'), findsOneWidget);
        expect(find.textContaining('7 falhas temporárias'), findsOneWidget);
        expect(
          find.textContaining('Google Books — Limite de consultas (429): 7'),
          findsOneWidget,
        );
        expect(find.textContaining('71 ainda não consultados'), findsOneWidget);

        // Resume remaining 71 not-yet-consulted books.
        await tester.tap(find.text('Buscar capas de livros'));
        for (var step = 0; step < 20; step++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.pumpAndSettle();

        // None of books 1..25 were re-queried during the resume of 26..96.
        expect(queriedDuringRun.toSet(), {for (var i = 26; i <= 96; i++) i});
        expect(find.textContaining('77 capas atualizadas'), findsOneWidget);
        expect(find.textContaining('4 para revisar'), findsOneWidget);
        expect(find.textContaining('8 sem reconhecimento'), findsOneWidget);
        expect(find.textContaining('7 falhas temporárias'), findsOneWidget);

        // Pause auto-resume, enable server recovery, and manually retry only the 7 temporary failures.
        await tester.tap(find.byTooltip('Pausar busca de capas'));
        await tester.pumpAndSettle();
        allowFailureRecovery = true;
        queriedDuringRun.clear();

        await tester.tap(find.text('Tentar capas novamente'));
        for (var step = 0; step < 5; step++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.pumpAndSettle();

        // Only books 19..25 were queried on retry!
        expect(queriedDuringRun.toSet(), {for (var i = 19; i <= 25; i++) i});
        expect(find.textContaining('84 capas atualizadas'), findsOneWidget);
        expect(find.textContaining('4 para revisar'), findsOneWidget);
        expect(find.textContaining('8 sem reconhecimento'), findsOneWidget);
        expect(find.textContaining('falha temporária'), findsNothing);
        expect(find.textContaining('falhas temporárias'), findsNothing);
        expect(find.textContaining('Fontes e motivos:'), findsNothing);

        // Verify manual cover and fanfic were completely untouched.
        final finalEntries = decodeLibrary(prefs.getString('library_v1')!);
        final savedManual = finalEntries.firstWhere((e) => e.id == 'book-999');
        final savedFanfic = finalEntries.firstWhere((e) => e.id == 'book-998');
        expect(savedManual.poster, 'https://example.com/manual.png');
        expect(savedFanfic.poster, isEmpty);
      },
    );

    testWidgets(
      '96-item total failure pauses immediately after batch 1 without faking progress across all 96',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          cloudLocalOwnerKey: 'owner-a',
          'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
          'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
        });
        final prefs = await SharedPreferences.getInstance();
        final ninetySix = [for (var i = 1; i <= 96; i++) _book(i)];
        final queriedBooks = <int>{};

        final catalog = BookCatalog(
          MockClient((request) async {
            final q =
                request.url.queryParameters['q'] ??
                request.url.queryParameters['term'] ??
                '';
            final match = RegExp(r'Obra (\d+)').firstMatch(q);
            if (match != null) queriedBooks.add(int.parse(match.group(1)!));
            return http.Response('Service Unavailable', 503);
          }),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: LibraryScreen(
              prefs: prefs,
              initialTab: 3,
              initialEntries: ninetySix,
              bookCoverCatalog: catalog,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openCatalogSettings(tester);

        await tester.tap(find.text('Buscar capas de livros'));
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        // Paused after batch 1 (only books 1..5 queried, 91 untouched).
        expect(queriedBooks, {1, 2, 3, 4, 5});
        expect(
          find.textContaining('Busca pausada por falha temporária'),
          findsOneWidget,
        );
        expect(find.textContaining('5 falhas temporárias'), findsOneWidget);
        expect(
          find.textContaining('Google Books — Resposta indisponível (5xx): 5'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Open Library — Resposta indisponível (5xx): 5'),
          findsOneWidget,
        );
        expect(find.textContaining('91 ainda não consultados'), findsOneWidget);

        // Stop auto-retry timer and verify manual tap while cooldown is active refuses to hammer APIs.
        final pauseButton = find.byTooltip('Pausar busca de capas');
        await tester.ensureVisible(pauseButton);
        await tester.pumpAndSettle();
        await tester.tap(pauseButton);
        await tester.pumpAndSettle();
        final callsBeforeTap = queriedBooks.length;
        final repairTile = find.text('Buscar capas de livros');
        await tester.ensureVisible(repairTile);
        await tester.pumpAndSettle();
        await tester.tap(repairTile);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(queriedBooks.length, callsBeforeTap);
        expect(
          find.textContaining('Fontes em pausa temporária'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '96-item consecutive all-partial failures pause after 2 batches (10 items) leaving 86 unconsulted',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          cloudLocalOwnerKey: 'owner-a',
          'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
          'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
        });
        final prefs = await SharedPreferences.getInstance();
        final ninetySix = [for (var i = 1; i <= 96; i++) _book(i)];
        final queriedBooks = <int>{};

        final catalog = BookCatalog(
          MockClient((request) async {
            final q =
                request.url.queryParameters['q'] ??
                request.url.queryParameters['term'] ??
                '';
            final match = RegExp(r'Obra (\d+)').firstMatch(q);
            if (match != null) queriedBooks.add(int.parse(match.group(1)!));
            if (request.url.host == 'www.googleapis.com') {
              return http.Response('{}', 429);
            }
            if (request.url.host == 'openlibrary.org') {
              return http.Response('{}', 503);
            }
            return http.Response('{"resultCount":0,"results":[]}', 200);
          }),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: LibraryScreen(
              prefs: prefs,
              initialTab: 3,
              initialEntries: ninetySix,
              bookCoverCatalog: catalog,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openCatalogSettings(tester);

        await tester.tap(find.text('Buscar capas de livros'));
        for (var step = 0; step < 4; step++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.pumpAndSettle();

        // Paused after 2 consecutive all-failed batches (10 books), NOT all 96.
        expect(queriedBooks, {for (var i = 1; i <= 10; i++) i});
        expect(
          find.textContaining('Busca pausada por falha temporária'),
          findsOneWidget,
        );
        expect(find.textContaining('10 falhas temporárias'), findsOneWidget);
        expect(
          find.textContaining('Google Books — Limite de consultas (429): 10'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Open Library — Resposta indisponível (5xx): 10'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Uma consulta pode falhar em mais de uma fonte.'),
          findsOneWidget,
        );
        expect(find.textContaining('86 ainda não consultados'), findsOneWidget);

        final partialPauseButton = find.byTooltip('Pausar busca de capas');
        await tester.ensureVisible(partialPauseButton);
        await tester.pumpAndSettle();
        await tester.tap(partialPauseButton);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'account switch clears persisted checkpoint and prevents cross-account leakage',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          cloudLocalOwnerKey: 'owner-a',
          'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
          'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
        });
        final prefs = await SharedPreferences.getInstance();
        final books = [for (var i = 1; i <= 10; i++) _book(i)];
        final gate = Completer<void>();

        final catalog = BookCatalog(
          MockClient((request) async {
            final q = request.url.queryParameters['q'] ?? '';
            if (q.contains('Obra 6') && !gate.isCompleted) {
              await gate.future;
            }
            if (request.url.host == 'www.googleapis.com') {
              final m = RegExp(r'Obra (\d+)').firstMatch(q);
              final idx = m == null ? 0 : int.parse(m.group(1)!);
              if (idx <= 3) {
                return _googleSingleMatch(
                  'ok-$idx',
                  'Obra $idx',
                  'Autora $idx',
                );
              }
              return http.Response('{}', 429);
            }
            return http.Response(
              '{"docs":[],"resultCount":0,"results":[]}',
              200,
            );
          }),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: LibraryScreen(
              prefs: prefs,
              initialTab: 3,
              initialEntries: books,
              bookCoverCatalog: catalog,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openCatalogSettings(tester);
        await tester.tap(find.text('Buscar capas de livros'));
        await tester.pump(const Duration(seconds: 2));

        // Checkpoint exists for owner-a after batch 1.
        expect(
          prefs.getString(BookCoverRecoveryCheckpoint.prefsKey),
          isNotNull,
        );

        expect(
          find.textContaining('Google Books — Limite de consultas (429): 2'),
          findsOneWidget,
        );

        // Switch account while batch 2 is in flight.
        await prefs.setString(cloudLocalOwnerKey, 'owner-b');
        MiauCloud.localAccountRevision.value++;
        gate.complete();
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();

        // Persisted checkpoint & review queue were wiped on account change.
        expect(prefs.getString(BookCoverRecoveryCheckpoint.prefsKey), isNull);
        expect(prefs.getString(BookCoverReviewQueue.prefsKey), isNull);
        expect(find.textContaining('Fontes e motivos:'), findsNothing);
      },
    );

    testWidgets(
      'settings tile renders detailed breakdown cleanly at 320 dp with 2x text scale and never invents reasons when legacy checkpoint lacks them',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 900);
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final books = [for (var i = 1; i <= 96; i++) _book(i)];
        final updated = [
          for (var i = 0; i < 6; i++)
            MediaEntry.fromJson({
              ...books[i].toJson(),
              'poster': 'https://books.google.com/books/content?id=u-$i',
            }),
        ];
        final library = [...updated, ...books.skip(6)];
        final queue = BookCoverReviewQueue();
        for (final item in updated) {
          queue.recordUpdated(item);
        }
        for (var i = 6; i < 10; i++) {
          queue.add(BookCoverReview(library[i], [_optA, _optB]));
        }
        for (var i = 10; i < 18; i++) {
          queue.add(BookCoverReview(library[i], const []));
        }
        final legacyCheckpoint = BookCoverRecoveryCheckpoint()
          ..recordBatchOutcome(
            updated: updated,
            reviewed: library.sublist(6, 18),
            temporaryFailures: library.sublist(18, 25),
          );

        SharedPreferences.setMockInitialValues({
          cloudLocalOwnerKey: 'owner-a',
          BookCoverReviewQueue.prefsKey: queue.serialize('owner-a'),
          BookCoverRecoveryCheckpoint.prefsKey: legacyCheckpoint.serialize(
            'owner-a',
          ),
          'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
          'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
        });
        legacyCheckpoint.dispose();
        final prefs = await SharedPreferences.getInstance();

        await tester.pumpWidget(
          MaterialApp(
            home: LibraryScreen(
              prefs: prefs,
              initialTab: 3,
              initialEntries: library,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openCatalogSettings(tester);
        await tester.scrollUntilVisible(
          find.text('Buscar capas de livros'),
          150,
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('25 de 96 consultados'), findsOneWidget);
        expect(find.textContaining('7 falhas temporárias'), findsOneWidget);
        expect(find.textContaining('71 ainda não consultados'), findsOneWidget);
        // Never invent an unproven reason when an older checkpoint has none.
        expect(find.textContaining('Fontes e motivos:'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();

        final detailedCheckpoint = BookCoverRecoveryCheckpoint()
          ..recordBatchOutcome(
            updated: updated,
            reviewed: library.sublist(6, 18),
            temporaryFailures: library.sublist(18, 25),
            failureDiagnostics: {
              for (final item in library.sublist(18, 22))
                item.id: {
                  const BookCoverProviderFailure(
                    provider: 'Google Books',
                    kind: BookCoverFailureKind.rateLimited,
                  ),
                  const BookCoverProviderFailure(
                    provider: 'Open Library',
                    kind: BookCoverFailureKind.timeout,
                  ),
                },
              for (final item in library.sublist(22, 25))
                item.id: {
                  const BookCoverProviderFailure(
                    provider: 'BAU',
                    kind: BookCoverFailureKind.other,
                  ),
                  const BookCoverProviderFailure(
                    provider: 'Google Books',
                    kind: BookCoverFailureKind.localQuota,
                  ),
                  const BookCoverProviderFailure(
                    provider: 'Open Library',
                    kind: BookCoverFailureKind.quotaLimited,
                  ),
                },
            },
          );
        await prefs.setString(
          BookCoverRecoveryCheckpoint.prefsKey,
          detailedCheckpoint.serialize('owner-a'),
        );
        queue.dispose();
        detailedCheckpoint.dispose();

        await tester.pumpWidget(
          MaterialApp(
            home: LibraryScreen(
              prefs: prefs,
              initialTab: 3,
              initialEntries: library,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _openCatalogSettings(tester);
        await tester.scrollUntilVisible(
          find.text('Buscar capas de livros'),
          150,
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Google Books — Limite de consultas (429): 4'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Open Library — Tempo esgotado: 4'),
          findsOneWidget,
        );
        expect(find.textContaining('BAU — Indisponível: 3'), findsOneWidget);
        expect(
          find.textContaining('Google Books — Limite local de consultas: 3'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Open Library — Limite de consultas: 3'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
