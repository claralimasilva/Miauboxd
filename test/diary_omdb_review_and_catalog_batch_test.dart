import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miau_core/miau_core.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:miauboxd/cache_rules.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/personal_book_catalog.dart';
import 'package:miauboxd/social_review_widgets.dart';
import 'package:miauboxd/social_search_results.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('boxd-omdb-id: OMDb missing/invalid IMDb ID handling', () {
    test('isValidImdbId accepts only tt followed by 1..12 digits', () {
      expect(isValidImdbId('tt0133093'), isTrue);
      expect(isValidImdbId(' tt12345678 '), isTrue);
      expect(isValidImdbId(''), isFalse);
      expect(isValidImdbId(null), isFalse);
      expect(isValidImdbId('null'), isFalse);
      expect(isValidImdbId('N/A'), isFalse);
      expect(isValidImdbId('tt'), isFalse);
      expect(isValidImdbId('tt1234567890123'), isFalse);
    });

    test('Incorrect IMDb ID classifies as notFound and never trips circuit breaker', () async {
      expect(
        catalogOutcome(200, {
          'Response': 'False',
          'Error': 'Incorrect IMDb ID.',
        }),
        ResponseOutcome.notFound,
      );
      expect(
        catalogOutcome(200, {
          'Response': 'False',
          'Error': 'Request limit reached!',
        }),
        ResponseOutcome.rateLimited,
      );

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var calls = 0;
      final cache = ApiCacheClient(
        MockClient((request) async {
          calls++;
          if (request.url.queryParameters['i'] == 'tt0133093') {
            return http.Response(
              '{"Response":"True","Title":"Matrix","imdbRating":"8.7"}',
              200,
            );
          }
          return http.Response(
            '{"Response":"False","Error":"Incorrect IMDb ID."}',
            200,
          );
        }),
        prefs,
        allowSharedFallback: false,
        wait: (_) async {},
      );
      addTearDown(cache.close);

      for (var i = 1; i <= 5; i++) {
        final resp = await cache.get(
          Uri.https('www.omdbapi.com', '/', {
            'apikey': 'personal',
            'i': 'tt9999990$i',
          }),
        );
        expect(resp.statusCode, 200);
      }
      // Provider is NOT paused after 5 Incorrect IMDb ID answers.
      final valid = await cache.get(
        Uri.https('www.omdbapi.com', '/', {
          'apikey': 'personal',
          'i': 'tt0133093',
        }),
      );
      expect(calls, 6);
      expect(jsonDecode(valid.body)['Title'], 'Matrix');
    });

    test(
      'Catalog skips OMDb request when TVmaze returns invalid/empty IMDb ID',
      () async {
        var omdbCalls = 0;
        final client = MockClient((request) async {
          if (request.url.host == 'www.omdbapi.com') {
            omdbCalls++;
            return http.Response('{"Response":"False"}', 200);
          }
          if (request.url.path.endsWith('/episodes')) {
            return http.Response('[{"id":1,"season":1,"number":1}]', 200);
          }
          return http.Response(
            jsonEncode({
              'id': 42,
              'name': 'Sem IMDb',
              'summary': '<p>Sinopse</p>',
              'externals': {'imdb': 'invalid-id'},
            }),
            200,
          );
        });
        addTearDown(client.close);

        final entry = MediaEntry(
          id: 'tvmaze:42',
          title: 'Sem IMDb',
          kind: MediaKind.series,
        );
        await Catalog(client).details(entry, omdb: 'test-key');
        expect(omdbCalls, 0);
      },
    );
  });

  group(
    'boxd-resenha-confirmacao: publish popup, error preservation, dedupe',
    () {
      setUp(() {
        FlutterSecureStorage.setMockInitialValues({
          MiauCloud.sessionKey: jsonEncode({
            'user': {'id': 'owner'},
            'access_token': 'access',
            'refresh_token': 'refresh',
            'local_expiry': DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
          }),
        });
      });

      testWidgets(
        'shows confirmation popup and returns to work card on public publish; keeps draft on error and prevents duplicate send',
        (tester) async {
          final entry = MediaEntry(
            id: 'mal:7',
            title: 'Anime Teste',
            kind: MediaKind.anime,
          );
          var saveCalls = 0;
          var shouldSucceed = false;
          final gate = Completer<bool>();

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => openCommunityReviewComposer(
                      context,
                      entry,
                      onSaveReview: (_, text, private) async {
                        saveCalls++;
                        if (!shouldSucceed) return false;
                        return gate.future;
                      },
                      onSyncReview: (_) async => true,
                      allowReviewAttachments: false,
                      clientFactory: () => MockClient((request) async {
                        if (request.url.path.endsWith(
                          '/miauboxd_social_review_summary',
                        )) {
                          return http.Response(
                            '[{"average_rating":4.0,"rating_count":1}]',
                            200,
                          );
                        }
                        if (request.url.path.endsWith(
                          '/miauboxd_social_reviews',
                        )) {
                          return http.Response(
                            jsonEncode([
                              {
                                'id': 'rev-1',
                                'user_id': 'owner',
                                'rating': 8,
                                'review': 'Resenha muito boa',
                                'work': {
                                  'author': {
                                    'username': 'owner',
                                    'display_name': 'Owner',
                                    'avatar': 1,
                                  },
                                },
                              },
                            ]),
                            200,
                          );
                        }
                        return http.Response('[]', 200);
                      }),
                    ),
                    child: const Text('Card da obra'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Card da obra'));
          await tester.pumpAndSettle();

          await tester.enterText(find.byType(TextField), 'Resenha muito boa');
          await tester.pumpAndSettle();

          // First attempt fails: modal stays open and preserves draft text.
          await tester.tap(find.widgetWithText(FilledButton, 'Salvar resenha'));
          await tester.pumpAndSettle();
          expect(saveCalls, 1);
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(find.text('Resenha muito boa'), findsOneWidget);
          expect(
            find.text('Não foi possível salvar. Seu texto foi preservado.'),
            findsOneWidget,
          );

          // Second attempt succeeds; while saving, button switches to disabled
          // "Salvando…" so duplicate taps cannot trigger a second send.
          shouldSucceed = true;
          await tester.tap(find.widgetWithText(FilledButton, 'Salvar resenha'));
          await tester.pump();
          final savingBtn = find.widgetWithText(FilledButton, 'Salvando…');
          expect(savingBtn, findsOneWidget);
          expect(tester.widget<FilledButton>(savingBtn).onPressed, isNull);
          await tester.tap(savingBtn, warnIfMissed: false);
          await tester.pump();
          expect(saveCalls, 2);

          gate.complete(true);
          await tester.pumpAndSettle();

          expect(find.text('Resenha publicada'), findsOneWidget);
          expect(find.text('Resenha publicada.'), findsOneWidget);
          await tester.tap(find.widgetWithText(FilledButton, 'OK'));
          await tester.pumpAndSettle();

          expect(find.byType(AlertDialog), findsNothing);
          expect(find.text('Card da obra'), findsOneWidget);
        },
      );
    },
  );

  group('boxd-diario-filtro-layout: Diary status filters and MiauCategorySelect', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'MiauCategorySelect matches trigger width, clips rounded corners, and selects cleanly (${brightness.name})',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          var selected = 'history';
          await tester.pumpWidget(
            MaterialApp(
              theme: MiauboxdApp(prefs: prefs).theme(brightness),
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) => Padding(
                    padding: const EdgeInsets.all(16),
                    child: SizedBox(
                      width: 260,
                      child: MiauCategorySelect<String>(
                        selected: selected,
                        options: const {
                          'history': 'Histórico',
                          'active': 'Em progresso',
                          'completed': 'Concluído',
                          'planned': 'Quero começar',
                          'paused': 'Pausado',
                          'dropped': 'Abandonado',
                          'favorites': 'Favoritos',
                          'notGame': 'Não é um jogo',
                        },
                        icons: const {
                          'history': Icons.history_rounded,
                          'active': Icons.play_circle_outline_rounded,
                          'completed': Icons.check_circle_outline_rounded,
                          'planned': Icons.bookmark_border_rounded,
                          'paused': Icons.pause_circle_outline_rounded,
                          'dropped': Icons.remove_circle_outline_rounded,
                          'favorites': Icons.favorite_border_rounded,
                          'notGame': Icons.apps_rounded,
                        },
                        onChanged: (v) => setState(() => selected = v),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );

          final triggerSize = tester.getSize(
            find.byType(MiauCategorySelect<String>),
          );
          expect(triggerSize.width, closeTo(260, 0.5));
          expect(triggerSize.height, greaterThanOrEqualTo(48));

          final popup = tester.widget<PopupMenuButton<String>>(
            find.byType(PopupMenuButton<String>),
          );
          expect(popup.clipBehavior, Clip.antiAlias);
          expect(popup.constraints?.minWidth, closeTo(260, 0.5));
          expect(popup.constraints?.maxWidth, closeTo(260, 0.5));

          await tester.tap(find.text('Histórico'));
          await tester.pumpAndSettle();
          expect(find.text('Em progresso'), findsOneWidget);
          expect(find.text('Quero começar'), findsOneWidget);
          expect(find.text('Concluído'), findsOneWidget);

          await tester.tap(find.text('Em progresso'));
          await tester.pumpAndSettle();
          expect(selected, 'active');
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'Diary filters mirror library statuses including active/planned works without history records',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 900);
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final activeBook = MediaEntry(
          id: 'isbn:9786555657630',
          title: 'Livro Sem Histórico',
          kind: MediaKind.book,
          status: MediaStatus.active,
        );
        final plannedSeries = MediaEntry(
          id: 'tmdb:tv:101',
          title: 'Série Planejada',
          kind: MediaKind.series,
          status: MediaStatus.planned,
        );
        SharedPreferences.setMockInitialValues({
          'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
          'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
          'library_v1': encodeLibrary([activeBook, plannedSeries]),
        });
        final prefs = await SharedPreferences.getInstance();

        await tester.pumpWidget(MiauboxdApp(prefs: prefs));
        await tester.pumpAndSettle();

        // Open Diário tab via NavigationDestination (center stays inside 320 dp viewport at 2x text).
        await tester.tap(
          find.ancestor(
            of: find.text('Diário'),
            matching: find.byType(NavigationDestination),
          ),
        );
        await tester.pumpAndSettle();

        // Switch from Histórico to Em progresso (active work without history).
        await tester.tap(find.text('Histórico'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Em progresso'));
        await tester.pumpAndSettle();

        expect(find.text('Livro Sem Histórico'), findsOneWidget);
        expect(find.text('Série Planejada'), findsNothing);
        expect(activeBook.history, isEmpty);

        // Switch to Quero começar (planned work without history).
        await tester.tap(find.text('Em progresso'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Quero começar'));
        await tester.pumpAndSettle();

        expect(find.text('Série Planejada'), findsOneWidget);
        expect(find.text('Livro Sem Histórico'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group(
    'boxd-catalogo-link-pesquisa-titulo: parameterized catalog search URL',
    () {
      test('builds /search?q={titulo} from base address and encodes accents and spaces', () {
        expect(
          personalBookCatalogSearchTemplate('https://meucatalogo.example/'),
          'https://meucatalogo.example/search?q={titulo}',
        );
        expect(
          personalBookCatalogSearchTemplate('http://192.168.1.10:8743/opds/'),
          'http://192.168.1.10:8743/opds/search?q={titulo}',
        );
        expect(
          personalBookCatalogSearchTemplate('javascript:alert(1)'),
          isNull,
        );

        final uri = personalBookCatalogUri(
          'https://meucatalogo.example/search?q={titulo}',
          '  Coração de Aço  ',
        );
        expect(
          uri.toString(),
          'https://meucatalogo.example/search?q=Cora%C3%A7%C3%A3o+de+A%C3%A7o',
        );
        expect(uri?.queryParameters['q'], 'Coração de Aço');

        // Also accepts {title} placeholder alias.
        final english = personalBookCatalogUri(
          'https://meucatalogo.example/search?q={title}',
          'Duna: Messias',
        );
        expect(english?.queryParameters['q'], 'Duna: Messias');
      });

      testWidgets(
        'form offers /search?q={titulo} shortcut and shows encoded preview',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(body: PersonalBookCatalogSettings(prefs: prefs)),
            ),
          );
          await tester.tap(find.text('Meu catálogo de livros'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byType(TextFormField),
            'https://meucatalogo.example/',
          );
          await tester.pumpAndSettle();

          expect(find.text('Usar /search?q={titulo}'), findsOneWidget);
          await tester.tap(find.text('Usar /search?q={titulo}'));
          await tester.pumpAndSettle();

          expect(
            find.textContaining('Cora%C3%A7%C3%A3o+de+A%C3%A7o'),
            findsOneWidget,
          );
          await tester.tap(find.text('Salvar'));
          await tester.pumpAndSettle();

          expect(
            prefs.getString(personalBookCatalogKey),
            'https://meucatalogo.example/search?q={titulo}',
          );
        },
      );
    },
  );
}
