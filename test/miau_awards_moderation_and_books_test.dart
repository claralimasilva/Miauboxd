import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/miau_award_moderation_page.dart';
import 'package:miauboxd/miau_award_service.dart';
import 'package:miauboxd/miau_awards.dart';
import 'package:miauboxd/miau_awards_page.dart';
import 'package:miauboxd/miau_award_suggestion_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAwardCloud extends MiauCloud {
  _TestAwardCloud(super.client, {this.signedUser = 'admin-user'});
  String? signedUser;

  @override
  String? get userId => signedUser;

  @override
  Future<void> readSession() async {}

  @override
  Future<Map<String, String>> headers({String? expectedUser}) async {
    if (expectedUser != null) expect(expectedUser, signedUser);
    return {
      'apikey': cloudKey,
      'authorization': 'Bearer test-token',
      'Content-Type': 'application/json',
    };
  }

  @override
  Future<String> requireAccount({String? expectedUser}) async {
    final user = signedUser;
    if (user == null || (expectedUser != null && expectedUser != user)) {
      throw const CloudFailure('Conta alterada.');
    }
    return user;
  }
}

Map<String, dynamic> _bookEnabledEditionJson({
  bool isOpen = true,
  bool nominationsOpen = false,
  bool booksEnabled = true,
}) => {
  'year': 2026,
  'rules': 'Regras de teste.',
  'opens_at': isOpen ? '2026-12-23T03:00:00Z' : '2027-12-23T03:00:00Z',
  'closes_at': isOpen ? '2026-12-30T03:00:00Z' : '2027-12-30T03:00:00Z',
  'is_open': isOpen,
  'nominations_open': nominationsOpen,
  'books_enabled': booksEnabled,
  'has_results': false,
  'nominees': [
    {
      'work_id': 'w-book-official',
      'category': 'best_book',
      'title': 'Livro Oficial',
      'origin': 'award',
      'release_year': 2026,
      'poster': null,
      'catalog_ids': ['isbn:9786555657630'],
    },
    {
      'work_id': 'w-book-community',
      'category': 'best_book',
      'title': 'Livro Comunidade',
      'origin': 'community',
      'release_year': 2025,
      'poster': null,
      'catalog_ids': ['openlibrary:/works/OL42W'],
    },
    {
      'work_id': 'w-book-worst',
      'category': 'worst_book',
      'title': 'Livro Decepcionante',
      'origin': 'rating',
      'release_year': 2026,
      'poster': null,
      'catalog_ids': ['google:abc_123'],
    },
  ],
};

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    MiauAwardService.clearPublicCache();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(MiauAwardService.clearPublicCache);

  Widget themedApp(Widget home) => MaterialApp(
    theme: MiauboxdApp(prefs: prefs).theme(Brightness.light),
    home: home,
  );

  void useWindow(WidgetTester tester, double width, double textScale) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, 900);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  group('Book categories in Awards', () {
    test('awardCatalogId recognizes book aliases across id, bookIsbn, and externalIds', () {
      expect(
        awardCatalogId(
          MediaEntry(
            id: 'local-book-1',
            title: 'Livro ISBN-10',
            kind: MediaKind.book,
            bookIsbn: '8535902775',
          ),
        ),
        'isbn:9788535902778',
      );
      expect(
        awardCatalogId(
          MediaEntry(
            id: 'local-book-2',
            title: 'Livro Open Library',
            kind: MediaKind.book,
            externalIds: const ['openlibrary:/works/OL12345W'],
          ),
        ),
        'openlibrary:/works/OL12345W',
      );
      expect(
        awardCatalogId(
          MediaEntry(
            id: 'local-book-3',
            title: 'Livro Google',
            kind: MediaKind.book,
            externalIds: const ['google:Vol_99-A'],
          ),
        ),
        'google:Vol_99-A',
      );
      expect(
        awardCatalogId(
          MediaEntry(
            id: 'local-book-4',
            title: 'Livro Apple',
            kind: MediaKind.book,
            externalIds: const ['applebooks:123456789'],
          ),
        ),
        'applebooks:123456789',
      );
    });

    test('AwardEdition infers booksEnabled when approved book nominees are present', () {
      final json = _bookEnabledEditionJson(booksEnabled: false);
      final edition = AwardEdition.fromJson(json);
      expect(edition.booksEnabled, isTrue);
      expect(edition.approvedFor(AwardCategory.bestBook).length, 2);
      expect(edition.approvedFor(AwardCategory.worstBook).length, 1);
    });

    for (final (label, width, scale) in [
      ('320 dp with enlarged text', 320.0, 2.0),
      ('desktop 1280 dp', 1280.0, 1.0),
    ]) {
      testWidgets(
        'renders Melhor Livro and Pior Livro and votes on book nominee ($label)',
        (tester) async {
          useWindow(tester, width, scale);
          String? votedCategory;
          String? votedWorkId;
          final client = MockClient((request) async {
            if (request.url.path.endsWith('/rpc/miauboxd_award_current_v3')) {
              return http.Response(jsonEncode(_bookEnabledEditionJson()), 200);
            }
            if (request.url.path.endsWith('/rpc/miauboxd_award_is_admin')) {
              return http.Response('false', 200);
            }
            if (request.url.path.endsWith('/miauboxd_award_votes')) {
              return http.Response('[]', 200);
            }
            if (request.url.path.endsWith('/miauboxd_award_suggestions')) {
              return http.Response('[]', 200);
            }
            if (request.url.path.endsWith('/rpc/miauboxd_award_cast_vote')) {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              votedCategory = body['p_category'] as String?;
              votedWorkId = body['p_work'] as String?;
              return http.Response(
                jsonEncode({
                  'work_id': votedWorkId,
                  'updated_at': '2026-12-23T12:00:00Z',
                }),
                200,
              );
            }
            return http.Response('Not found', 404);
          });
          addTearDown(client.close);
          final service = MiauAwardService(
            _TestAwardCloud(client, signedUser: 'voter-1'),
          );

          await tester.pumpWidget(
            themedApp(MiauAwardsPage(enabled: true, service: service)),
          );
          await tester.pumpAndSettle();

          await tester.scrollUntilVisible(
            find.text('Melhor Livro'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(find.text('Melhor Livro'), findsOneWidget);
          expect(find.text('Melhor Filme'), findsOneWidget);
          expect(find.text('Indicações pendentes'), findsNothing);
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('Melhor Livro'));
          await tester.pumpAndSettle();

          await tester.scrollUntilVisible(
            find.text('Livro Oficial'),
            200,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.pumpAndSettle();
          expect(find.text('Livro Oficial'), findsOneWidget);

          final voteButtons = find.byTooltip('Votar');
          expect(voteButtons, findsWidgets);
          await tester.ensureVisible(voteButtons.first);
          await tester.pumpAndSettle();
          await tester.tap(voteButtons.first);
          await tester.pumpAndSettle();

          expect(find.text('Confirmar voto?'), findsOneWidget);
          await tester.ensureVisible(find.text('Confirmar'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Confirmar'));
          await tester.pumpAndSettle();

          expect(votedCategory, 'best_book');
          expect(votedWorkId, isNotNull);
          await tester.scrollUntilVisible(
            find.text('Livro Comunidade'),
            200,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.pumpAndSettle();
          expect(find.text('Livro Comunidade'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text(
              'Recibo: voto registrado. A escolha aparece marcada abaixo.',
            ),
            -250,
            scrollable: find.byType(Scrollable).last,
          );
          await tester.pumpAndSettle();
          expect(
            find.text(
              'Recibo: voto registrado. A escolha aparece marcada abaixo.',
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);

          // Navigate back and confirm Pior Livro also renders on the main page.
          await tester.pageBack();
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.text('Pior Livro'),
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(find.text('Pior Livro'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'AwardSuggestionPage exposes book categories only when booksEnabled',
      (tester) async {
        final client = MockClient((_) async => http.Response('[]', 200));
        addTearDown(client.close);
        final service = MiauAwardService(
          _TestAwardCloud(client, signedUser: 'user-1'),
        );

        await tester.pumpWidget(
          themedApp(
            AwardSuggestionPage(
              service: service,
              year: 2026,
              booksEnabled: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButtonFormField<AwardCategory>));
        await tester.pumpAndSettle();
        expect(find.text('Miau de Ouro · Melhor Livro'), findsWidgets);
        expect(find.text('Bola de Pelo de Ouro · Pior Livro'), findsWidgets);
      },
    );
  });

  group('Admin moderation drawer and access control', () {
    testWidgets(
      'non-admin and 404 fallback never render moderation drawer or call pending queue',
      (tester) async {
        var pendingCalled = false;
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/rpc/miauboxd_award_current_v3')) {
            return http.Response(jsonEncode(_bookEnabledEditionJson()), 200);
          }
          if (request.url.path.endsWith('/rpc/miauboxd_award_is_admin')) {
            return http.Response('Not found', 404);
          }
          if (request.url.path.endsWith(
            '/rpc/miauboxd_award_pending_suggestions',
          )) {
            pendingCalled = true;
            return http.Response('Forbidden', 403);
          }
          return http.Response('Not found', 404);
        });
        addTearDown(client.close);
        final service = MiauAwardService(
          _TestAwardCloud(client, signedUser: 'common-user'),
        );

        await tester.pumpWidget(
          themedApp(MiauAwardsPage(enabled: true, service: service)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Indicações pendentes'), findsNothing);
        expect(find.byTooltip('Indicações pendentes'), findsNothing);
        expect(pendingCalled, isFalse);
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(scaffold.endDrawer, isNull);
      },
    );

    testWidgets('account switch revokes admin drawer immediately', (
      tester,
    ) async {
      var isAdminResponse = true;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/rpc/miauboxd_award_current_v3')) {
          return http.Response(jsonEncode(_bookEnabledEditionJson()), 200);
        }
        if (request.url.path.endsWith('/rpc/miauboxd_award_is_admin')) {
          return http.Response(jsonEncode(isAdminResponse), 200);
        }
        return http.Response('Not found', 404);
      });
      addTearDown(client.close);
      final cloud = _TestAwardCloud(client, signedUser: 'admin-user');
      final service = MiauAwardService(cloud);

      await tester.pumpWidget(
        themedApp(MiauAwardsPage(enabled: true, service: service)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Indicações pendentes'), findsOneWidget);

      isAdminResponse = false;
      cloud.signedUser = 'common-user';
      MiauCloud.localAccountRevision.value++;
      await tester.pumpAndSettle();

      expect(find.text('Indicações pendentes'), findsNothing);
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.endDrawer, isNull);
    });

    for (final (label, width, scale) in [
      ('320 dp with enlarged text', 320.0, 2.0),
      ('desktop 1280 dp', 1280.0, 1.0),
    ]) {
      testWidgets(
        'authorized admin approves with deduplication and rejects suggestions ($label)',
        (tester) async {
          useWindow(tester, width, scale);
          final moderationCalls = <Map<String, dynamic>>[];
          final pendingItems = <Map<String, dynamic>>[
            {
              'year': 2027,
              'category': 'best_film',
              'kind': 'film',
              'catalog_id': 'imdb:tt0000077',
              'title': 'Filme Comunidade',
              'suggestion_count': 2,
              'matched_work_id': null,
              'matched_title': null,
              'matched_poster': null,
              'matched_release_year': null,
              'already_in_category': false,
              'existing_aliases': <String>[],
            },
            {
              'year': 2027,
              'category': 'best_book',
              'kind': 'book',
              'catalog_id': 'isbn:9786555657630',
              'title': 'Livro Indesejado',
              'suggestion_count': 1,
              'matched_work_id': null,
              'matched_title': null,
              'matched_poster': null,
              'matched_release_year': null,
              'already_in_category': false,
              'existing_aliases': <String>[],
            },
          ];

          final client = MockClient((request) async {
            if (request.url.path.endsWith('/rpc/miauboxd_award_current_v3')) {
              return http.Response(
                jsonEncode(
                  _bookEnabledEditionJson(isOpen: false, nominationsOpen: true),
                ),
                200,
              );
            }
            if (request.url.path.endsWith('/rpc/miauboxd_award_is_admin')) {
              return http.Response('true', 200);
            }
            if (request.url.path.endsWith(
              '/rpc/miauboxd_award_pending_suggestions',
            )) {
              return http.Response(
                jsonEncode({
                  'year': 2027,
                  'published': false,
                  'can_moderate': true,
                  'items': pendingItems,
                  'existing_works': [
                    {
                      'work_id': 'w-film-1',
                      'kind': 'film',
                      'title': 'Filme Comunidade',
                      'release_year': 2027,
                      'poster': null,
                      'catalog_ids': ['tmdb:movie:77'],
                    },
                  ],
                }),
                200,
              );
            }
            if (request.url.path.endsWith(
              '/rpc/miauboxd_award_moderate_suggestion',
            )) {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              moderationCalls.add(body);
              pendingItems.removeWhere(
                (i) =>
                    i['category'] == body['p_category'] &&
                    i['catalog_id'] == body['p_catalog_id'],
              );
              final dedup = body['p_work_id'] != null;
              return http.Response(
                jsonEncode({
                  'decision': body['p_decision'],
                  'work_id': body['p_decision'] == 'approved'
                      ? (body['p_work_id'] ?? 'w-new')
                      : null,
                  'updated_suggestions': 2,
                  'deduplicated': dedup,
                }),
                200,
              );
            }
            return http.Response('Not found', 404);
          });
          addTearDown(client.close);
          final service = MiauAwardService(_TestAwardCloud(client));

          await tester.pumpWidget(
            themedApp(MiauAwardsPage(enabled: true, service: service)),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byTooltip('Indicações pendentes'));
          await tester.pumpAndSettle();

          expect(find.text('Indicações pendentes'), findsWidgets);
          expect(find.text('Filme Comunidade'), findsOneWidget);
          expect(find.text('imdb:tt0000077 · 2 indicações'), findsOneWidget);
          expect(
            find.textContaining('Possível duplicata de Filme Comunidade'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);

          // Verify 48 dp touch target and 8 dp gap between Aprovar and Rejeitar.
          final approveBtn = find
              .ancestor(
                of: find.text('Aprovar').first,
                matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
              )
              .first;
          final rejectBtn = find
              .ancestor(
                of: find.text('Rejeitar').first,
                matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
              )
              .first;
          final approveRect = tester.getRect(approveBtn);
          final rejectRect = tester.getRect(rejectBtn);
          expect(approveRect.height, greaterThanOrEqualTo(48));
          expect(rejectRect.height, greaterThanOrEqualTo(48));
          if (rejectRect.left >= approveRect.right) {
            expect(rejectRect.left - approveRect.right, closeTo(8, .5));
          } else {
            expect(rejectRect.top - approveRect.bottom, closeTo(8, .5));
          }

          // Approve first item: auto-preselects existing canonical work for deduplication.
          await tester.ensureVisible(find.text('Aprovar').first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Aprovar').first);
          await tester.pumpAndSettle();
          expect(find.text('Aprovar indicação'), findsOneWidget);
          await tester.ensureVisible(find.text('Confirmar aprovação'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Confirmar aprovação'));
          await tester.pumpAndSettle();

          expect(moderationCalls.length, 1);
          expect(moderationCalls.first['p_decision'], 'approved');
          expect(moderationCalls.first['p_catalog_id'], 'imdb:tt0000077');
          expect(moderationCalls.first['p_work_id'], 'w-film-1');
          expect(
            find.text('Indicação aprovada e vinculada à obra existente.'),
            findsOneWidget,
          );

          // Reject remaining book suggestion (now visible at top of queue).
          expect(find.text('Livro Indesejado'), findsOneWidget);
          await tester.ensureVisible(find.text('Rejeitar').first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Rejeitar').first);
          await tester.pumpAndSettle();
          expect(find.text('Rejeitar indicação?'), findsOneWidget);
          await tester.ensureVisible(find.text('Confirmar rejeição'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Confirmar rejeição'));
          await tester.pumpAndSettle();

          expect(moderationCalls.length, 2);
          expect(moderationCalls[1]['p_decision'], 'rejected');
          expect(moderationCalls[1]['p_category'], 'best_book');
          expect(
            find.text('Nenhuma indicação pendente no momento.'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'published open ballot blocks Approve while allowing safe Reject and disabling alias link without approved nominees',
      (tester) async {
        final client = MockClient((request) async {
          if (request.url.path.endsWith(
            '/rpc/miauboxd_award_pending_suggestions',
          )) {
            return http.Response(
              jsonEncode({
                'year': 2026,
                'published': true,
                'can_moderate': false,
                'items': [
                  {
                    'year': 2026,
                    'category': 'best_book',
                    'kind': 'book',
                    'catalog_id': 'isbn:9786555657630',
                    'title': 'Livro Tardio',
                    'suggestion_count': 1,
                  },
                ],
                'existing_works': const [],
              }),
              200,
            );
          }
          return http.Response('Not found', 404);
        });
        addTearDown(client.close);
        final service = MiauAwardService(_TestAwardCloud(client));

        await tester.pumpWidget(
          themedApp(Scaffold(body: AwardModerationDrawer(service: service))),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('A cédula já está publicada e congelada'),
          findsOneWidget,
        );
        expect(find.text('Aprovar'), findsNothing);
        final linkAlias = tester.widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text('Vincular alias'),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        );
        final reject = tester.widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text('Rejeitar'),
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          ),
        );
        expect(linkAlias.onPressed, isNull);
        expect(reject.onPressed, isNotNull);
      },
    );
  });
}
