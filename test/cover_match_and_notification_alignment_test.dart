import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miau_award_notices.dart';
import 'package:miauboxd/miau_notification_row.dart';
import 'package:miauboxd/release_inbox.dart';
import 'package:miauboxd/social_notifications_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DelayedMarkAllInbox extends ReleaseInbox {
  _DelayedMarkAllInbox(super.prefs);
  final gate = Completer<void>();
  bool started = false;
  @override
  Future<void> markAll({required String expectedScope}) async {
    started = true;
    await gate.future;
  }
}

MediaEntry _book(
  String id, {
  String title = 'Livro',
  String author = 'Brandon Sanderson',
  String year = '2016',
  String isbn = '',
  String poster = '',
}) => MediaEntry(
  id: id,
  title: title,
  kind: MediaKind.book,
  bookAuthor: author,
  releaseYear: year,
  bookIsbn: isbn,
  poster: poster,
);

const _optA = BookEdition(
  id: 'bau:aleph-2016',
  title: 'Coração de Aço',
  author: 'Brandon Sanderson',
  publisher: 'Aleph',
  provider: 'BAU',
  coverUrl: 'https://books.google.com/books/content?id=steelheart1',
);

const _optB = BookEdition(
  id: 'bau:aleph-alt',
  title: 'Coração de Aço (Nova Edição)',
  author: 'Brandon Sanderson',
  publisher: 'Aleph',
  provider: 'BAU',
  coverUrl: 'https://books.google.com/books/content?id=steelheart2',
);

void main() {
  group(
    'boxd-capas-falso-duplicado: catalogMatchMismatchReason & CatalogScreen',
    () {
      test(
        'separates current book edition from homonymous incompatible book',
        () {
          final current = _book(
            'local-steelheart',
            title: 'Coração de Aço - Livro 1',
            author: 'Brandon Sanderson',
            year: '2016',
          );
          final bauSanderson = _book(
            'isbn:9788576572825',
            title: 'Coração de Aço',
            author: 'Brandon Sanderson',
            year: '2016',
            isbn: '9788576572825',
            poster: _optA.coverUrl,
          );
          final bauDiana = _book(
            'isbn:9788595084445',
            title: 'Coração de Aço',
            author: 'Diana Palmer',
            year: '2019',
            isbn: '9788595084445',
            poster: _optB.coverUrl,
          );

          // Same work/author (another edition ISBN) is selectable for cover/synopsis.
          expect(
            catalogMatchMismatchReason(
              current,
              bauSanderson,
              coverOrSynopsisOnly: true,
            ),
            isNull,
          );

          // Homonymous work by different author & year is explicitly marked incompatible.
          final reason = catalogMatchMismatchReason(
            current,
            bauDiana,
            coverOrSynopsisOnly: true,
          );
          expect(reason, 'Outra obra · autoria e ano diferentes');
        },
      );

      testWidgets(
        'CatalogScreen shows mismatch reason instead of false Já está na biblioteca',
        (tester) async {
          SharedPreferences.setMockInitialValues({});
          FlutterSecureStorage.setMockInitialValues({});
          final current = _book(
            'local-steelheart',
            title: 'Coração de Aço - Livro 1',
            author: 'Brandon Sanderson',
            year: '2016',
          );
          final client = MockClient((request) async {
            if (request.url.host.contains('googleapis.com')) {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'items': [
                      {
                        'id': 'sanderson-2016',
                        'volumeInfo': {
                          'title': 'Coração de Aço',
                          'authors': ['Brandon Sanderson'],
                          'publisher': 'Aleph',
                          'publishedDate': '2016',
                          'industryIdentifiers': [
                            {'type': 'ISBN_13', 'identifier': '9788576572825'},
                          ],
                          'imageLinks': {'thumbnail': _optA.coverUrl},
                        },
                      },
                      {
                        'id': 'palmer-2019',
                        'volumeInfo': {
                          'title': 'Coração de Aço',
                          'authors': ['Diana Palmer'],
                          'publisher': 'HarperCollins',
                          'publishedDate': '2019',
                          'industryIdentifiers': [
                            {'type': 'ISBN_13', 'identifier': '9788595084445'},
                          ],
                          'imageLinks': {'thumbnail': _optB.coverUrl},
                        },
                      },
                    ],
                  }),
                ),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (request.url.host.contains('openlibrary.org')) {
              return http.Response('{"docs":[]}', 200);
            }
            if (request.url.host.contains('apple.com')) {
              return http.Response('{"results":[]}', 200);
            }
            return http.Response('{"items":[]}', 200);
          });
          MediaEntry? picked;
          await http.runWithClient(() async {
            await tester.pumpWidget(
              MaterialApp(
                home: Builder(
                  builder: (context) => Scaffold(
                    body: FilledButton(
                      onPressed: () async {
                        picked = await showDialog<MediaEntry>(
                          context: context,
                          builder: (_) => Dialog(
                            child: SizedBox(
                              width: 500,
                              height: 600,
                              child: CatalogScreen(
                                embedded: true,
                                kind: MediaKind.book,
                                query: 'Coração de Aço',
                                matchMode: true,
                                deferDetails: true,
                                existingWork: current,
                                mismatchReason: (work) =>
                                    catalogMatchMismatchReason(
                                      current,
                                      work,
                                      coverOrSynopsisOnly: true,
                                    ),
                                alreadySaved: (_) => false,
                              ),
                            ),
                          ),
                        );
                      },
                      child: const Text('Abrir'),
                    ),
                  ),
                ),
              ),
            );
            await tester.tap(find.text('Abrir'));
            await tester.pump();
            for (var i = 0; i < 6; i++) {
              await tester.pump(const Duration(milliseconds: 200));
            }
            expect(find.textContaining('Já está na biblioteca'), findsNothing);
            expect(
              find.textContaining('Outra obra · autoria e ano diferentes'),
              findsOneWidget,
            );
            // Tapping Diana Palmer does nothing (incompatible).
            await tester.tap(find.textContaining('Diana Palmer'));
            await tester.pump();
            expect(picked, isNull);
            // Tapping Brandon Sanderson selects the edition for cover/synopsis.
            await tester.tap(
              find.descendant(
                of: find.byType(ListTile),
                matching: find.textContaining('Brandon Sanderson'),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
            expect(picked?.bookAuthor, 'Brandon Sanderson');
          }, () => client);
        },
      );
    },
  );

  group('boxd-capas-aceitar-sugestao & boxd-capas-tentar-novamente', () {
    testWidgets(
      'top X closes review without ignoring; tap cover and Aceitar sugestão share guarded write',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 900);
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final queue = BookCoverReviewQueue()
          ..add(BookCoverReview(_book('A', title: 'Livro A'), [_optA, _optB]))
          ..add(BookCoverReview(_book('B', title: 'Livro B'), [_optA, _optB]));
        final writes = <String>[];
        final gate = Completer<void>();
        await tester.pumpWidget(
          MaterialApp(
            home: SocialNotificationsPage(
              user: null,
              coverReviews: queue,
              onChooseCover: (row, edition) async {
                writes.add('${row.book.id}:${edition?.id ?? 'ignore'}');
                if (row.book.id == 'A' && !gate.isCompleted) {
                  await gate.future;
                }
                if (edition != null) {
                  queue.recordUpdated(
                    _book(
                      row.book.id,
                      title: row.book.title,
                      poster: edition.coverUrl,
                    ),
                  );
                } else {
                  queue.remove(row.book.id);
                }
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Capas para revisar'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'Livro A'));
        await tester.pumpAndSettle();

        // Top X closes without ignoring or altering the work.
        await tester.tap(find.byTooltip('Fechar revisão'));
        await tester.pumpAndSettle();
        expect(queue.contains('A'), isTrue);
        expect(writes, isEmpty);
        expect(find.text('Capas para revisar'), findsOneWidget);

        // Re-open, tap Aceitar sugestão twice while busy -> only one write.
        await tester.tap(find.widgetWithText(ListTile, 'Livro A'));
        await tester.pumpAndSettle();
        final acceptButton = find.text('Aceitar sugestão').first;
        await tester.ensureVisible(acceptButton);
        await tester.pumpAndSettle();
        await tester.tap(acceptButton);
        await tester.pump();
        await tester.tap(acceptButton);
        await tester.pump();
        gate.complete();
        await tester.pumpAndSettle();
        expect(writes, ['A:bau:aleph-2016']);
        expect(find.text('Livro 2 de 2'), findsOneWidget);

        // Tapping cover image directly also applies the candidate.
        final coverImage = find.byType(Image).first;
        await tester.ensureVisible(coverImage);
        await tester.pumpAndSettle();
        await tester.tap(coverImage);
        await tester.pumpAndSettle();
        expect(writes, ['A:bau:aleph-2016', 'B:bau:aleph-2016']);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        queue.dispose();
      },
    );

    testWidgets(
      'Buscar novamente retries only unrecognized list and reports aggregate summary',
      (tester) async {
        final queue = BookCoverReviewQueue()
          ..add(BookCoverReview(_book('U1', title: 'Sem Capa 1'), []))
          ..add(BookCoverReview(_book('U2', title: 'Sem Capa 2'), []))
          ..add(
            BookCoverReview(_book('R1', title: 'Revisar 1'), [_optA, _optB]),
          );
        final retried = <List<String>>[];
        await tester.pumpWidget(
          MaterialApp(
            home: SocialNotificationsPage(
              user: null,
              coverReviews: queue,
              onChooseCover: (_, _) async => true,
              onRetryUnrecognizedCovers: (ids) async {
                retried.add(ids);
                queue.recordUpdated(
                  _book('U1', title: 'Sem Capa 1', poster: _optA.coverUrl),
                );
                return (
                  checked: 2,
                  updated: 1,
                  ambiguous: 0,
                  unrecognized: 1,
                  failed: 0,
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        // Ambiguous list does NOT show Buscar novamente.
        await tester.tap(find.text('Capas para revisar'));
        await tester.pumpAndSettle();
        expect(find.text('Buscar novamente'), findsNothing);
        await tester.pageBack();
        await tester.pumpAndSettle();

        // Unrecognized list shows Buscar novamente and retries only U1/U2.
        await tester.tap(find.text('Capas sem reconhecimento'));
        await tester.pumpAndSettle();
        expect(find.text('Buscar novamente'), findsOneWidget);
        await tester.tap(find.text('Buscar novamente'));
        await tester.pumpAndSettle();
        expect(retried, [
          ['U1', 'U2'],
        ]);
        expect(
          find.textContaining('1 capa encontrada · 1 sem reconhecimento'),
          findsOneWidget,
        );
        expect(queue.ambiguous.single.book.id, 'R1');
        expect(queue.updated.single.id, 'U1');
        await tester.pumpWidget(const SizedBox());
        queue.dispose();
      },
    );
  });

  group('boxd-capas-avisos & boxd-notificacoes-alinhamento', () {
    test('dismissing cover notice hides inbox notice without deleting queue and re-notifies on new result', () {
      final a = _book('A', title: 'Livro A');
      final b = _book('B', title: 'Livro B');
      final queue = BookCoverReviewQueue()
        ..add(BookCoverReview(a, []), at: DateTime.utc(2026, 12, 23, 10));
      expect(queue.isNoticeVisible(BookCoverNoticeKind.unrecognized), isTrue);
      queue.dismissNotice(BookCoverNoticeKind.unrecognized);
      expect(queue.isNoticeVisible(BookCoverNoticeKind.unrecognized), isFalse);
      expect(queue.hasVisibleNotices, isFalse);
      // Queue data itself is intact (accessible from Settings).
      expect(queue.unrecognized.single.book.id, 'A');

      // Survives serialization/restore.
      final restored = BookCoverReviewQueue();
      restored.restore(queue.serialize('owner'), 'owner', [a, b]);
      expect(
        restored.isNoticeVisible(BookCoverNoticeKind.unrecognized),
        isFalse,
      );
      expect(restored.unrecognized.single.book.id, 'A');

      // A new unrecognized result re-activates the notice.
      restored.add(BookCoverReview(b, []), at: DateTime.utc(2026, 12, 23, 11));
      expect(
        restored.isNoticeVisible(BookCoverNoticeKind.unrecognized),
        isTrue,
      );
      expect(restored.hasVisibleNotices, isTrue);
      queue.dispose();
      restored.dispose();
    });

    for (final (label, brightness, width, scale) in [
      ('light 320 dp 2x', Brightness.light, 320.0, 2.0),
      ('dark desktop', Brightness.dark, 1280.0, 1.0),
    ]) {
      testWidgets(
        'cover notices are grouped, dismissible, and aligned with award and social rows ($label)',
        (tester) async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = Size(width, 1800);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          SharedPreferences.setMockInitialValues({});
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
          final queue = BookCoverReviewQueue()
            ..recordUpdated(
              _book('U', title: 'Livro U', poster: _optA.coverUrl),
              at: DateTime.utc(2026, 12, 23, 12, 0),
            );
          final inbox = _DelayedMarkAllInbox(
            await SharedPreferences.getInstance(),
          );
          var markCalls = 0;
          final client = MockClient((request) async {
            final path = request.url.path;
            if (path.endsWith('miauboxd_social_mark_notices_read')) {
              markCalls++;
              return http.Response('null', 200);
            }
            if (path.endsWith('miauboxd_inbox_status')) {
              return http.Response(
                jsonEncode({
                  'social_enabled': true,
                  'unread': true,
                  'weekly_enabled': false,
                  'digest': null,
                }),
                200,
              );
            }
            if (path.endsWith('miauboxd_social_profiles')) {
              return http.Response(
                '[{"notifications_enabled":true,"weekly_digest_enabled":false}]',
                200,
              );
            }
            if (path.endsWith('miauboxd_social_notifications')) {
              return http.Response(
                jsonEncode([
                  {
                    'id': 'newer-social',
                    'kind': 1,
                    'actor': 'u1',
                    'created_at': '2026-12-23T14:00:00Z',
                    'seen': false,
                    'sender': {
                      'username': 'lua',
                      'avatar': 0,
                      'photo_png': null,
                    },
                  },
                  {
                    'id': 'older-social',
                    'kind': 1,
                    'actor': 'u2',
                    'created_at': '2026-12-23T10:00:00Z',
                    'seen': true,
                    'sender': {
                      'username': 'sol',
                      'avatar': 1,
                      'photo_png': null,
                    },
                  },
                  {
                    'id': 'other-social',
                    'kind': 3,
                    'actor': 'u3',
                    'created_at': '2026-12-23T09:00:00Z',
                    'seen': false,
                    'sender': {
                      'username': 'estrela',
                      'avatar': 0,
                      'photo_png': null,
                    },
                  },
                ]),
                200,
              );
            }
            if (path.endsWith('miauboxd_social_follows') ||
                path.endsWith('miauboxd_friendship_inbox')) {
              return http.Response('[]', 200);
            }
            if (path.endsWith('miauboxd_weekly_digest_inbox')) {
              return http.Response('[]', 200);
            }
            return http.Response('[]', 200);
          });

          await http.runWithClient(() async {
            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData(brightness: brightness, useMaterial3: true),
                home: SocialNotificationsPage(
                  user: 'owner',
                  coverReviews: queue,
                  releaseInbox: inbox,
                ),
              ),
            );
            await tester.pumpAndSettle();

            // Friends group (14h newest) stays together ahead of covers (12h).
            final newerRect = tester.getRect(find.textContaining('@lua'));
            final coverRect = tester.getRect(find.text('Capas atualizadas'));
            final olderRect = tester.getRect(find.textContaining('@sol'));
            expect(find.text('Amigos (2)'), findsOneWidget);
            expect(
              find.text('Busca de capas e correspondências (1)'),
              findsOneWidget,
            );
            expect(newerRect.top, lessThan(olderRect.top));
            expect(olderRect.top, lessThan(coverRect.top));
            // The last group can be outside the lazily built list at 320 dp.
            // Compare content coordinates so scrolling does not change order.
            final scrollable = find.descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            );
            final position = tester.state<ScrollableState>(scrollable).position;
            final coverTop = coverRect.top + position.pixels;
            final otherTitle = find.text('Outros avisos (1)');
            await tester.scrollUntilVisible(
              otherTitle,
              250,
              scrollable: scrollable,
            );
            await tester.pumpAndSettle();
            expect(otherTitle, findsOneWidget);
            final otherTop = tester.getRect(otherTitle).top + position.pixels;
            expect(otherTop, greaterThan(coverTop));
            final otherNotice = find.textContaining('@estrela');
            await tester.scrollUntilVisible(
              otherNotice,
              250,
              scrollable: scrollable,
            );
            await tester.pumpAndSettle();
            expect(otherNotice, findsOneWidget);
            expect(
              tester.getRect(otherNotice).top + position.pixels,
              greaterThan(otherTop),
            );
            position.jumpTo(0);
            await tester.pumpAndSettle();

            // Exact horizontal text alignment across icon and avatar rows!
            expect(coverRect.left, closeTo(newerRect.left, 0.5));
            expect(olderRect.left, closeTo(newerRect.left, 0.5));

            // Dismiss hides the inbox notice without deleting queue.updated.
            final dismissCover = find.byTooltip('Dispensar Capas atualizadas');
            await tester.scrollUntilVisible(
              dismissCover,
              250,
              scrollable: scrollable,
            );
            await tester.pumpAndSettle();
            expect(dismissCover.hitTestable(), findsOneWidget);
            await tester.tap(dismissCover.hitTestable());
            await tester.pumpAndSettle();
            expect(find.text('Capas atualizadas'), findsNothing);
            expect(queue.isNoticeVisible(BookCoverNoticeKind.updated), isFalse);
            expect(queue.updated.single.id, 'U');
            expect(tester.takeException(), isNull);
            // The mark-all button is in the fixed app bar.
            final markAll = find.byTooltip('Marcar todas como lidas');
            expect(markAll.hitTestable(), findsOneWidget);
            await tester.tap(markAll.hitTestable());
            await tester.pump();
            expect(inbox.started, isTrue);
            MiauCloud.localAccountRevision.value++;
            await tester.pump();
            inbox.gate.complete();
            await tester.pumpAndSettle();
            expect(markCalls, 0);
            expect(
              find.text('A Conta Miau mudou. Reabra as notificações.'),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
            inbox.dispose();
          }, () => client);

          // Also verify AwardInboxTile aligns to the exact same left column as MiauNotificationRow.
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness, useMaterial3: true),
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.all(12),
                  children: const [
                    MiauNotificationRow(
                      leading: Icon(Icons.check_circle_outline_rounded),
                      title: Text('Capas atualizadas'),
                      subtitle: Text('1 livro'),
                    ),
                    MiauNotificationRow(
                      leading: Icon(Icons.emoji_events_outlined),
                      title: Text('A votação das premiações começou!'),
                      subtitle: Text('Edição 2026'),
                    ),
                    MiauNotificationRow(
                      leading: CircleAvatar(radius: 20, child: Text('L')),
                      title: Text('@lua começou a seguir você'),
                      subtitle: Text('23/12'),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final a = tester.getRect(find.text('Capas atualizadas')).left;
          final b = tester
              .getRect(find.text('A votação das premiações começou!'))
              .left;
          final c = tester
              .getRect(find.text('@lua começou a seguir você'))
              .left;
          expect(b, closeTo(a, 0.5));
          expect(c, closeTo(a, 0.5));
          expect(
            AwardNotice.parse({'year': 2026, 'phase': 'open'})?.title,
            isNotNull,
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          queue.dispose();
        },
      );
    }
  });
}
