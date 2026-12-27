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
import 'package:miauboxd/rating_stars.dart';
import 'package:miauboxd/social_attachment_picker.dart';
import 'package:miauboxd/social_media_client.dart';
import 'package:miauboxd/social_media_widgets.dart';

class _ReviewMediaFixture implements SocialMediaAccess {
  int uploads = 0;
  SocialMediaRef? present;
  void Function()? onRemove;
  @override
  Future<List<SocialMediaRef?>> presence(
    String user,
    List<SocialMediaTarget> targets,
  ) async => List.filled(targets.length, present);

  @override
  Future<SocialMediaRef> upload(
    String user,
    SocialMediaTarget target,
    SocialAttachmentDraft draft,
  ) async {
    uploads++;
    expect(user, 'owner');
    expect(target.owner, 'owner');
    expect(target.episode, 0);
    expect(draft.mimeType, 'image/png');
    return (
      id: '12345678-1234-1234-1234-123456789abc',
      type: 'image/png',
      giphyId: null,
    );
  }

  @override
  Future<SocialAttachmentDraft?> read(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) async => null;

  @override
  Future<void> remove(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) async => onRemove?.call();
}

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
      var summaries = 0, comments = 0, posts = 0, external = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommunityReviewButton(
              entry: MediaEntry(
                id: 'mal:1',
                title: 'Anime',
                kind: MediaKind.anime,
                externalIds: const ['anilist:987654321'],
              ),
              alreadyWatched: true,
              clientFactory: () => MockClient((request) async {
                if (request.url.host == 'graphql.anilist.co') {
                  external++;
                  return http.Response('{}', 503);
                }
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
      expect(external, 0);
      expect(find.text('Críticos'), findsNothing);
      await tester.tap(find.text('Publicações'));
      await tester.pumpAndSettle();
      expect(posts, 1);
      await tester.enterText(
        find.byType(TextField).hitTestable(),
        'Meu rascunho',
      );
      await tester.tap(find.text('Resenhas'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Publicações'));
      await tester.pumpAndSettle();
      expect(find.text('Meu rascunho').hitTestable(), findsOneWidget);
      expect(posts, 1);
      expect(summaries, 1);
      expect(comments, 1);
      expect(external, 0);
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

  testWidgets('community lists show own reviews without the editor', (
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
    expect(find.byTooltip('Editar resenha'), findsNothing);
    expect(find.text('Minha resenha'), findsNothing);
    expect(find.text('owner'), findsOneWidget);
    expect(find.text('other'), findsOneWidget);
    expect(reads, 1);
  });

  testWidgets(
    'evaluation composer is a single modal with previous review icon',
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
      final entry = MediaEntry(
        id: 'mal:1',
        title: 'Anime',
        kind: MediaKind.anime,
        review: 'Texto anterior',
        privateReview: true,
      );
      final saved = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openCommunityReviewComposer(
                  context,
                  entry,
                  onSaveReview: (_, text, private) async {
                    expect(private, isTrue);
                    saved.add(text);
                    return true;
                  },
                  allowReviewAttachments: false,
                  clientFactory: () => MockClient(
                    (_) async => throw StateError(
                      'A private local edit must not fetch a public review',
                    ),
                  ),
                ),
                child: const Text('Editar avaliação'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Editar avaliação'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      // An existing review is read first: no field, no keyboard.
      expect(find.byType(TextField), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('Texto anterior'), findsOneWidget);
      await tester.tap(find.byTooltip('Editar resenha'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.byTooltip('Ver resenha anterior'), findsOneWidget);
      expect(find.text('Minha resenha'), findsNothing);
      final save = find.widgetWithText(FilledButton, 'Salvar resenha');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'Texto atualizado');
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saved, ['Texto atualizado']);
      expect(find.byType(AlertDialog), findsOneWidget);
      // Saving goes back to reading.
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Texto atualizado'), findsOneWidget);
      expect(save, findsNothing);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'deleting a review asks first, keeps stars and its attachment goes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.reset);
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
      final media = _ReviewMediaFixture()
        ..present = (id: 'attachment', type: 'image/png', giphyId: null);
      final entry = MediaEntry(
        id: 'mal:1',
        title: 'Anime',
        kind: MediaKind.anime,
        review: 'Texto publicado',
        rating: 4,
      );
      final calls = <String>[];
      media.onRemove = () => calls.add('remove');
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openCommunityReviewComposer(
                  context,
                  entry,
                  initialRating: 4,
                  mediaAccess: media,
                  onSaveReview: (_, _, _) async =>
                      throw StateError('Use one evaluation save'),
                  onSaveEvaluation: (_, text, private, rating) async {
                    calls.add('save:$text:$private:$rating');
                    return true;
                  },
                  onSyncReview: (_) async {
                    calls.add('sync');
                    return true;
                  },
                  clientFactory: () =>
                      MockClient((_) async => http.Response('[]', 200)),
                ),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Texto publicado'), findsOneWidget);
      final remove = find.byTooltip('Excluir resenha');
      expect(tester.getSize(remove).shortestSide, greaterThanOrEqualTo(48));

      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text('Texto publicado'), findsOneWidget);

      await tester.tap(remove);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
      await tester.pumpAndSettle();
      expect(calls, ['remove', 'save::false:4.0', 'sync']);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Resenha excluída.'), findsOneWidget);
    },
  );

  testWidgets(
    'one evaluation modal saves stars and review before uploading clip',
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
      final media = _ReviewMediaFixture();
      final entry = MediaEntry(
        id: 'mal:1',
        title: 'Anime',
        kind: MediaKind.anime,
      );
      var saves = 0, flushes = 0, reads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => openCommunityReviewComposer(
                  context,
                  entry,
                  initialRating: 2,
                  mediaAccess: media,
                  onSaveReview: (_, _, _) async =>
                      throw StateError('Use one evaluation save'),
                  onSaveEvaluation: (_, text, private, rating) async {
                    expect(text, 'Texto novo');
                    expect(private, isFalse);
                    expect(rating, 4.5);
                    expect(reads, 0);
                    expect(media.uploads, 0);
                    saves++;
                    return true;
                  },
                  onSyncReview: (user) async {
                    expect(user, 'owner');
                    expect(saves, 1);
                    flushes++;
                    return true;
                  },
                  clientFactory: () => MockClient((request) async {
                    if (request.url.path.endsWith(
                      '/miauboxd_social_review_summary',
                    )) {
                      return http.Response(
                        '[{"average_rating":4.5,"rating_count":1}]',
                        200,
                      );
                    }
                    if (request.url.path.endsWith('/miauboxd_social_reviews')) {
                      reads++;
                      expect(flushes, 1);
                      return http.Response(
                        jsonEncode([
                          {
                            'id': 'review',
                            'user_id': 'owner',
                            'rating': 9,
                            'review': 'Texto novo',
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
                child: const Text('Editar avaliação'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Editar avaliação'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byTooltip('Anexar imagem ou GIF'), findsOneWidget);
      expect(media.uploads, 0);
      tester.widget<RatingStars>(find.byType(RatingStars)).onChanged!(4.5);
      await tester.enterText(find.byType(TextField), 'Texto novo');
      final clip = tester.widget<SocialMediaClip>(find.byType(SocialMediaClip));
      clip.onChanged(
        SocialAttachmentDraft(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGP4DwQACfsD/fteaysAAAAASUVORK5CYII=',
          ),
          'image/png',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SocialMediaImage), findsOneWidget);
      final save = find.widgetWithText(FilledButton, 'Salvar avaliação');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saves, 1);
      expect(flushes, 1);
      expect(reads, 1);
      expect(media.uploads, 1);
      // Composer closed and confirmation popup is shown above the work card.
      expect(find.text('Resenha publicada'), findsOneWidget);
      expect(find.text('Resenha publicada com anexo.'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Editar avaliação'), findsOneWidget);
    },
  );
}
