import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_review_widgets.dart';

void main() {
  testWidgets(
    'community tabs load posts lazily and keep draft without refetching',
    (tester) async {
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
      var summaries = 0, comments = 0, posts = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommunityReviewButton(
              entry: MediaEntry(
                id: 'mal:1',
                title: 'Anime',
                kind: MediaKind.anime,
              ),
              alreadyWatched: true,
              clientFactory: () => MockClient((request) async {
                if (request.url.path.endsWith(
                  '/miauboxd_social_review_summary',
                )) {
                  summaries++;
                  return http.Response(
                    '[{"average_rating":4.5,"rating_count":1}]',
                    200,
                  );
                }
                if (request.url.path.endsWith(
                  '/miauboxd_social_review_interaction_summary',
                )) {
                  return http.Response(
                    '[{"review_id":"review","likes":0,"liked":false,"replies":0}]',
                    200,
                  );
                }
                if (request.url.path.endsWith('/miauboxd_community_posts')) {
                  posts++;
                  return http.Response('[]', 200);
                }
                comments++;
                return http.Response('[]', 200);
              }),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Avaliações da comunidade'));
      await tester.pumpAndSettle();
      expect(summaries, 1);
      expect(comments, 1);
      expect(posts, 0);
      await tester.tap(find.text('Publicações'));
      await tester.pumpAndSettle();
      expect(posts, 1);
      await tester.enterText(
        find.byType(TextField).hitTestable(),
        'Meu rascunho',
      );
      await tester.tap(find.text('Comentários'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Publicações'));
      await tester.pumpAndSettle();
      expect(find.text('Meu rascunho').hitTestable(), findsOneWidget);
      expect(posts, 1);
      expect(summaries, 1);
      expect(comments, 1);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('publications are reachable even if review summary fails', (
    tester,
  ) async {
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
    var posts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityReviewButton(
            entry: MediaEntry(
              id: 'mal:1',
              title: 'Anime',
              kind: MediaKind.anime,
            ),
            alreadyWatched: true,
            clientFactory: () => MockClient((request) async {
              if (request.url.path.endsWith('/miauboxd_community_posts')) {
                posts++;
                return http.Response('[]', 200);
              }
              return http.Response('{}', 503);
            }),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Avaliações da comunidade'));
    await tester.pumpAndSettle();
    expect(find.text('Nota geral indisponível'), findsOneWidget);
    await tester.tap(find.text('Publicações'));
    await tester.pumpAndSettle();
    expect(
      find.text('Ainda não há publicações.').hitTestable(),
      findsOneWidget,
    );
    expect(posts, 1);
  });

  testWidgets('community does not open when saving evaluation fails', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityReviewButton(
            entry: MediaEntry(
              id: 'mal:1',
              title: 'Anime',
              kind: MediaKind.anime,
            ),
            beforeOpen: () async {
              attempts++;
              return false;
            },
            clientFactory: () => throw StateError('Unexpected network call'),
          ),
        ),
      ),
    );
    final open = find.text('Avaliações da comunidade');
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(attempts, 1);
    expect(find.text('Fechar'), findsNothing);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(attempts, 2);
  });

  testWidgets('unwatched episode warns before opening community', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityReviewButton(
            entry: MediaEntry(
              id: 'mal:1',
              title: 'Anime',
              kind: MediaKind.anime,
            ),
            episode: 2,
            alreadyWatched: false,
            clientFactory: () => throw StateError('No network before consent'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Avaliações da comunidade'));
    await tester.pumpAndSettle();
    expect(find.text('Atenção: spoilers'), findsOneWidget);
    expect(find.text('Continuar mesmo assim'), findsOneWidget);
    await tester.tap(find.text('Voltar'));
    await tester.pumpAndSettle();
    expect(find.text('Atenção: spoilers'), findsNothing);
    expect(find.text('Fechar'), findsNothing);
  });

  testWidgets('community reviews reopen with cached data and no loading bar', (
    tester,
  ) async {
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
    final pending = Completer<void>();
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityReviewButton(
            entry: MediaEntry(
              id: 'mal:1',
              title: 'Anime',
              kind: MediaKind.anime,
            ),
            alreadyWatched: true,
            clientFactory: () => MockClient((request) async {
              if (request.url.path.endsWith(
                '/miauboxd_social_review_summary',
              )) {
                reads++;
                if (reads == 2) await pending.future;
                return http.Response(
                  '[{"average_rating":4.5,"rating_count":1}]',
                  200,
                );
              }
              if (request.url.path.endsWith('/miauboxd_community_posts')) {
                return http.Response('[]', 200);
              }
              return http.Response(
                jsonEncode([
                  {
                    'id': 'review',
                    'user_id': 'owner',
                    'rating': 9,
                    'review': 'Great',
                    'emotion': null,
                    'work': {
                      'author': {
                        'username': 'miau',
                        'display_name': 'Miau',
                        'avatar': 1,
                      },
                    },
                  },
                ]),
                200,
              );
            }),
          ),
        ),
      ),
    );
    final open = find.text('Avaliações da comunidade');
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Miau'), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('Anime'), findsOneWidget);
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(reads, 2);
    expect(find.text('Miau'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    pending.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    await const FlutterSecureStorage().delete(key: MiauCloud.sessionKey);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Miau'), findsNothing);
    expect(find.textContaining('Entre na Conta Miau'), findsOneWidget);
    expect(reads, 2);
  });

  testWidgets('only the author can write and edit a community review', (
    tester,
  ) async {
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
    String? saved;
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityReviewButton(
            entry: MediaEntry(
              id: 'mal:1',
              title: 'Anime',
              kind: MediaKind.anime,
            ),
            alreadyWatched: true,
            onEditReview: (previous, text) async {
              expect(previous, '');
              saved = text;
              return true;
            },
            clientFactory: () => MockClient((request) async {
              if (request.url.path.endsWith(
                '/miauboxd_social_review_summary',
              )) {
                reads++;
                return http.Response(
                  '[{"average_rating":4,"rating_count":2}]',
                  200,
                );
              }
              if (request.url.path.endsWith('/miauboxd_social_reviews')) {
                return http.Response(
                  jsonEncode([
                    for (final user in ['owner', 'other'])
                      {
                        'id': user,
                        'user_id': user,
                        'rating': 8,
                        'review': '',
                        'emotion': null,
                        'work': {
                          'author': {
                            'username': user,
                            'display_name': user,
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
        ),
      ),
    );
    await tester.tap(find.text('Avaliações da comunidade'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Editar resenha'), findsOneWidget);
    await tester.tap(find.byTooltip('Editar resenha'));
    await tester.pumpAndSettle();
    expect(find.text('Editar resenha'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Minha resenha',
    );
    await tester.pumpAndSettle();
    final saveButton = find.widgetWithText(FilledButton, 'Salvar');
    expect(tester.widget<FilledButton>(saveButton).onPressed, isNotNull);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();
    expect(saved, 'Minha resenha');
    expect(find.byType(AlertDialog), findsNothing);
    expect(reads, 1);
  });
}
