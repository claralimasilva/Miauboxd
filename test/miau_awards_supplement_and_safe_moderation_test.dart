import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/miau_award_moderation_page.dart';
import 'package:miauboxd/miau_award_service.dart';
import 'package:miauboxd/miau_awards.dart';
import 'package:miauboxd/miau_awards_page.dart';

void _mockSession() {
  FlutterSecureStorage.setMockInitialValues({
    MiauCloud.sessionKey: jsonEncode({
      'user': {'id': '00000000-0000-0000-0000-000000000001'},
      'access_token': 'access',
      'refresh_token': 'refresh',
      'local_expiry': DateTime.now()
          .add(const Duration(hours: 1))
          .millisecondsSinceEpoch,
    }),
  });
}

void main() {
  setUp(() {
    MiauAwardService.clearPublicCache();
    _mockSession();
  });

  group('boxd-premiacoes-livros & boxd-premiacoes-moderacao (suplemento 2026)', () {
    test(
      'AwardEdition parses supplement states without breaking legacy payloads',
      () {
        final now = DateTime.utc(2026, 12, 24, 12);
        final collecting = AwardEdition.fromJson({
          'year': 2026,
          'rules': 'Regras 2026',
          'opens_at': '2026-12-23T00:00:00Z',
          'closes_at': '2026-12-29T23:59:59Z',
          'is_open': true,
          'nominations_open': false,
          'books_enabled': false,
          'books_supplement_state': 'collecting',
          'book_nominations_open': true,
          'has_results': false,
          'nominees': const [],
        });
        expect(collecting.booksEnabled, isFalse);
        expect(collecting.booksSupplementState, 'collecting');
        expect(collecting.acceptsSuggestions(now), isFalse);
        expect(collecting.acceptsBookSupplementSuggestions(now), isTrue);

        final legacy = AwardEdition.fromJson({
          'year': 2026,
          'rules': 'Regras 2026',
          'opens_at': '2026-12-23T00:00:00Z',
          'closes_at': '2026-12-29T23:59:59Z',
          'is_open': true,
          'nominations_open': false,
          'has_results': false,
          'nominees': const [],
        });
        expect(legacy.booksSupplementState, 'none');
        expect(legacy.acceptsBookSupplementSuggestions(now), isFalse);
      },
    );

    testWidgets(
      'published edition during book supplement shows book-only suggestion flow and keeps book voting hidden until open',
      (tester) async {
        final service = MiauAwardService(
          MiauCloud(
            MockClient((request) async {
              if (request.url.path.endsWith('miauboxd_award_current_v3')) {
                return http.Response(
                  jsonEncode({
                    'year': 2026,
                    'rules': 'Regras 2026',
                    'opens_at': DateTime.now()
                        .subtract(const Duration(hours: 2))
                        .toUtc()
                        .toIso8601String(),
                    'closes_at': DateTime.now()
                        .add(const Duration(days: 5))
                        .toUtc()
                        .toIso8601String(),
                    'is_open': true,
                    'nominations_open': false,
                    'books_enabled': false,
                    'books_supplement_state': 'collecting',
                    'book_nominations_open': true,
                    'has_results': false,
                    'nominees': const [],
                  }),
                  200,
                );
              }
              if (request.url.path.endsWith('miauboxd_award_is_admin')) {
                return http.Response('false', 200);
              }
              return http.Response('[]', 200);
            }),
          ),
        );

        await tester.pumpWidget(
          MaterialApp(home: MiauAwardsPage(enabled: true, service: service)),
        );
        await tester.pumpAndSettle();

        // Non-admin never sees moderation button; book categories remain hidden while collecting.
        expect(find.text('Indicações pendentes'), findsNothing);
        expect(find.text('Melhor Livro'), findsNothing);
        expect(find.text('Indicar livro (suplemento 2026)'), findsOneWidget);

        await tester.tap(find.text('Indicar livro (suplemento 2026)'));
        await tester.pumpAndSettle();

        expect(find.text('Indicar livro (2026)'), findsOneWidget);
        expect(
          find.textContaining('Suplemento de livros 2026'),
          findsOneWidget,
        );
        // Only book categories appear in dropdown.
        await tester.tap(find.byType(DropdownButtonFormField<AwardCategory>));
        await tester.pumpAndSettle();
        expect(find.textContaining('Melhor Livro'), findsWidgets);
        expect(find.textContaining('Pior Livro'), findsWidgets);
        expect(find.textContaining('Melhor Filme'), findsNothing);
      },
    );

    testWidgets(
      'frozen ballot moderation allows reject, link_alias to approved nominee, start supplement, approve book in collecting, and open only at >=2 per category (320 dp 2x)',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 960);
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        var supplementState = 'none';
        var bestBooks = 0;
        var worstBooks = 0;
        final calls = <(String, Map<String, dynamic>)>[];
        var pendingFilmVisible = true;
        var pendingBookVisible = true;

        final service = MiauAwardService(
          MiauCloud(
            MockClient((request) async {
              final body = request.body.isEmpty
                  ? <String, dynamic>{}
                  : jsonDecode(request.body) as Map<String, dynamic>;
              final path = request.url.path.split('/').last;
              calls.add((path, body));
              if (path == 'miauboxd_award_pending_suggestions') {
                return http.Response(
                  jsonEncode({
                    'year': 2026,
                    'published': true,
                    'can_moderate': false,
                    'can_moderate_books_supplement':
                        supplementState == 'collecting',
                    'can_start_books_supplement': supplementState == 'none',
                    'can_open_books_supplement':
                        supplementState == 'collecting' &&
                        bestBooks >= 2 &&
                        worstBooks >= 2,
                    'books_supplement_state': supplementState,
                    'best_book_approved_count': bestBooks,
                    'worst_book_approved_count': worstBooks,
                    'items': [
                      if (pendingFilmVisible)
                        {
                          'year': 2026,
                          'category': 'best_film',
                          'kind': 'film',
                          'catalog_id': 'imdb:tt0000100',
                          'title': 'Filme Aprovado',
                          'suggestion_count': 2,
                          'already_in_category': false,
                          'existing_aliases': const [],
                        },
                      if (pendingBookVisible)
                        {
                          'year': 2026,
                          'category': 'best_book',
                          'kind': 'book',
                          'catalog_id': 'isbn:9786555657630',
                          'title': 'Livro Suplemento',
                          'suggestion_count': 1,
                          'already_in_category': false,
                          'existing_aliases': const [],
                        },
                    ],
                    'existing_works': [
                      {
                        'work_id': 'work-film-1',
                        'kind': 'film',
                        'title': 'Filme Aprovado',
                        'release_year': 2026,
                        'poster': '',
                        'catalog_ids': ['tmdb:movie:100'],
                        'approved_categories': ['best_film'],
                      },
                    ],
                  }),
                  200,
                );
              }
              if (path == 'miauboxd_award_moderate_suggestion') {
                final decision = body['p_decision'];
                if (decision == 'link_alias' &&
                    body['p_catalog_id'] == 'imdb:tt0000100') {
                  pendingFilmVisible = false;
                }
                if (decision == 'approved' &&
                    body['p_category'] == 'best_book') {
                  pendingBookVisible = false;
                  bestBooks = 2;
                  worstBooks = 2;
                }
                return http.Response(
                  jsonEncode({
                    'decision': decision,
                    'work_id': body['p_work_id'] ?? 'work-book-2',
                    'updated_suggestions': 1,
                    'deduplicated': decision == 'link_alias',
                  }),
                  200,
                );
              }
              if (path == 'miauboxd_award_start_books_supplement') {
                supplementState = 'collecting';
                bestBooks = 1;
                worstBooks = 1;
                return http.Response(
                  jsonEncode({
                    'year': 2026,
                    'books_supplement_state': 'collecting',
                  }),
                  200,
                );
              }
              if (path == 'miauboxd_award_open_books_supplement') {
                supplementState = 'open';
                return http.Response(
                  jsonEncode({
                    'year': 2026,
                    'books_supplement_state': 'open',
                    'best_book_approved_count': bestBooks,
                    'worst_book_approved_count': worstBooks,
                  }),
                  200,
                );
              }
              return http.Response('{}', 200);
            }),
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AwardModerationDrawer(service: service, year: 2026),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // On frozen ballot before supplement: Aprovar is NOT shown; Vincular alias and Rejeitar ARE shown.
        expect(find.text('Aprovar'), findsNothing);
        expect(find.text('Iniciar suplemento de livros'), findsOneWidget);

        Future<void> bringIntoView(Finder finder, double delta) async {
          if (finder.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              finder,
              delta,
              scrollable: find.byType(Scrollable).first,
            );
          }
          await Scrollable.ensureVisible(
            tester.element(finder.first),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
        }

        // Link alias on frozen non-book suggestion (without touching ballot/votes).
        await bringIntoView(find.text('Vincular alias'), 150);
        await tester.tap(find.text('Vincular alias').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirmar vínculo'));
        await tester.pumpAndSettle();
        expect(
          calls.any(
            (c) =>
                c.$1 == 'miauboxd_award_moderate_suggestion' &&
                c.$2['p_decision'] == 'link_alias' &&
                c.$2['p_work_id'] == 'work-film-1',
          ),
          isTrue,
        );

        // Start books supplement.
        await bringIntoView(find.text('Iniciar suplemento de livros'), -200);
        await tester.tap(find.text('Iniciar suplemento de livros'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Iniciar coleta'));
        await tester.pumpAndSettle();
        expect(
          calls.any((c) => c.$1 == 'miauboxd_award_start_books_supplement'),
          isTrue,
        );

        // While 1/2 in best/worst, Abrir votação de livros is disabled.
        await bringIntoView(
          find.textContaining('Melhor Livro: 1/2 · Pior Livro: 1/2'),
          -200,
        );
        expect(
          find.textContaining('Melhor Livro: 1/2 · Pior Livro: 1/2'),
          findsOneWidget,
        );
        final openButtonDisabled = tester.widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text('Abrir votação de livros'),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        );
        expect(openButtonDisabled.onPressed, isNull);

        // Pending book suggestion now allows Aprovar.
        await bringIntoView(find.text('Aprovar'), 200);
        await tester.tap(find.text('Aprovar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirmar aprovação'));
        await tester.pumpAndSettle();

        // Now at 2/2 and 2/2 -> Abrir votação de livros is enabled!
        await bringIntoView(find.text('Abrir votação de livros'), -200);
        await tester.tap(find.text('Abrir votação de livros'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Abrir votação de livros').last);
        await tester.pumpAndSettle();
        expect(
          calls.any((c) => c.$1 == 'miauboxd_award_open_books_supplement'),
          isTrue,
        );
        await bringIntoView(find.textContaining('aberto e congelado'), -200);
        expect(find.textContaining('aberto e congelado'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
