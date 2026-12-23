import 'package:miauboxd/community_reply_page.dart';

import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/community_posts.dart';
import 'package:miauboxd/community_posts_panel.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_attachment_picker.dart';
import 'package:miauboxd/social_media_client.dart';
import 'package:miauboxd/social_media_widgets.dart';

void main() {
  const owner = '00000000-0000-0000-0000-000000000001';
  const id = '20000000-0000-0000-0000-000000000001';
  final workKey = List.filled(64, 'a').join();

  Map<String, Object?> post(String postId, String body) => {
    'id': postId,
    'author_id': owner,
    'body': body,
    'created_at': '2026-12-16T21:00:00Z',
    'edited_at': null,
    'author': {'username': 'miau', 'display_name': 'Miau', 'avatar': 1},
  };

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': owner},
        'access_token': 'access',
        'refresh_token': 'refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    });
  });

  testWidgets('paperclip posts media and retries without another publication', (
    tester,
  ) async {
    var publishes = 0;
    final fixture = _PostingMedia();
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/miauboxd_social_works')) {
        return http.Response(
          jsonEncode([
            {'work_key': workKey},
          ]),
          200,
        );
      }
      if (request.method == 'POST' &&
          request.url.path.endsWith('/miauboxd_community_posts')) {
        publishes++;
        final data = jsonDecode(request.body) as Map;
        return http.Response(
          jsonEncode([post(data['id'] as String, data['body'] as String)]),
          201,
        );
      }
      return http.Response('[]', 200);
    });
    addTearDown(client.close);
    final gif = SocialAttachmentDraft(
      base64Decode(
        'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAICRAEAOw==',
      ),
      'image/gif',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CommunityPostsPanel(
              service: CommunityPosts(MiauCloud(client)),
              user: owner,
              kind: MediaKind.anime,
              catalog: 'mal:1',
              episode: 0,
              workKey: workKey,
              showHeading: false,
              socialMedia: fixture,
              pickOnlineGif: (_) async => gif,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Texto da publicação');
    await tester.tap(find.byTooltip('Anexar imagem ou GIF'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Buscar GIF'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Postar'));
    await tester.pumpAndSettle();
    expect(publishes, 1);
    expect(fixture.attempts, hasLength(1));
    expect(find.textContaining('anexo não foi confirmado'), findsOneWidget);

    await tester.ensureVisible(find.text('Concluir'));
    await tester.tap(find.text('Concluir'));
    await tester.pumpAndSettle();
    expect(publishes, 1);
    expect(fixture.attempts, [fixture.attempts.first, fixture.attempts.first]);
    expect(find.byType(SocialMediaInline), findsOneWidget);
    expect(find.text('Ver GIF'), findsNothing);
  });

  test('missing shared work triggers a single recovery, already shared works do not', () async {
    var finds = 0, flushes = 0, sends = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/miauboxd_social_works')) {
        finds++;
        return http.Response(
          finds == 1
              ? '[]'
              : jsonEncode([
                  {'work_key': workKey},
                ]),
          200,
        );
      }
      if (request.url.path.endsWith('/miauboxd_social_reviews')) {
        return http.Response('[]', 200);
      }
      sends++;
      return http.Response(jsonEncode([post(id, 'Review')]), 201);
    });
    addTearDown(client.close);
    final service = CommunityPosts(MiauCloud(client));
    Future<bool> flush(String user) async {
      expect(user, owner);
      flushes++;
      return true;
    }

    await service.publish(
      MediaKind.anime,
      'mal:1',
      2,
      id,
      'Review',
      user: owner,
      preferredWorkKey: workKey,
      onMissingWork: flush,
    );
    expect(finds, 2);
    expect(flushes, 1);
    expect(sends, 1);
    await service.publish(
      MediaKind.anime,
      'mal:1',
      2,
      id,
      'Review',
      user: owner,
      preferredWorkKey: workKey,
      onMissingWork: flush,
    );
    expect(finds, 3);
    expect(flushes, 1);
    expect(sends, 2);
  });

  test('empty feed uses explicit author FK without extra requests', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, endsWith('/miauboxd_community_posts'));
      expect(
        request.url.queryParameters['select'],
        contains('!miauboxd_community_posts_author_id_fkey!inner'),
      );
      return http.Response('[]', 200);
    });
    addTearDown(client.close);
    final page = await CommunityPosts(MiauCloud(client))
        .read(MediaKind.anime, 'mal:1', 0, user: owner);
    expect(page.posts, isEmpty);
    expect(page.more, isFalse);
    expect(calls, 1);
  });

  test('replies use the explicit author FK in one request', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, endsWith('/miauboxd_community_replies'));
      expect(
        request.url.queryParameters['select'],
        contains('!miauboxd_community_replies_author_id_fkey!inner'),
      );
      return http.Response('[]', 200);
    });
    addTearDown(client.close);
    final replies = await CommunityPosts(MiauCloud(client))
        .replies(id, user: owner);
    expect(replies, isEmpty);
    expect(calls, 1);
  });

  test('missing schema is not mistaken for an empty feed', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response(
        '{"code":"PGRST200","message":"internal details"}',
        400,
      );
    });
    addTearDown(client.close);
    await expectLater(
      CommunityPosts(MiauCloud(client))
          .read(MediaKind.anime, 'mal:1', 0, user: owner),
      throwsA(
        isA<CloudFailure>().having(
          (e) => e.message,
          'message',
          contains('sendo atualizado'),
        ),
      ),
    );
    expect(calls, 1);
  });

  test(
    'ambiguous relation is reported distinctly from an empty feed',
    () async {
      final client = MockClient((_) async => http.Response('{}', 300));
      addTearDown(client.close);
      final service = CommunityPosts(MiauCloud(client));
      await expectLater(
        service.read(MediaKind.anime, 'mal:1', 0, user: owner),
        throwsA(
          isA<CloudFailure>().having(
            (e) => e.message,
            'message',
            contains('ambígua'),
          ),
        ),
      );
    },
  );

  test(
    'post retries resolve the same ID without overwriting content',
    () async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/miauboxd_social_reviews')) {
          return http.Response('[]', 200);
        }
        if (request.url.path.endsWith('/miauboxd_social_works')) {
          expect(request.url.queryParameters['user_id'], 'eq.$owner');
          expect(request.url.queryParameters['catalog_id'], 'eq.mal:1');
          return http.Response(
            jsonEncode([
              {'work_key': workKey},
            ]),
            200,
          );
        }
        if (request.method == 'POST') {
          final body = jsonDecode(request.body);
          expect(body['id'], id);
          expect(body['body'], 'Review');
          expect(body.containsKey('author_id'), isFalse);
          return http.Response('{}', 409);
        }
        expect(request.url.queryParameters['id'], 'eq.$id');
        expect(request.url.queryParameters['episode'], 'eq.2');
        return http.Response(jsonEncode([post(id, 'Review')]), 200);
      });
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final result = await CommunityPosts(cloud).publish(
        MediaKind.anime,
        'mal:1',
        2,
        id,
        'Review',
        user: owner,
        preferredWorkKey: workKey,
      );
      expect(result.id, id);
      client.close();
    },
  );

  test('feed requests deterministic chronological order and cursor', () async {
    var calls = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/miauboxd_social_reviews')) {
        return http.Response('[]', 200);
      }
      calls++;
      expect(request.url.queryParameters['order'], 'created_at.desc,id.desc');
      expect(request.url.queryParameters['episode'], 'eq.0');
      if (calls == 2) {
        expect(request.url.queryParameters['or'], contains('id.lt.$id'));
      }
      return http.Response(jsonEncode([post(id, 'Review')]), 200);
    });
    final cloud = MiauCloud(client);
    await cloud.readSession();
    final service = CommunityPosts(cloud);
    final first = await service.read(MediaKind.anime, 'mal:1', 0, user: owner);
    await service.read(
      MediaKind.anime,
      'mal:1',
      0,
      user: owner,
      after: first.posts.single,
    );
    expect(calls, 2);
    client.close();
  });

  test(
    'posts attach only visible evaluation metadata and query authors once',
    () async {
      const other = '00000000-0000-0000-0000-000000000002';
      var evaluationRequests = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/miauboxd_social_reviews')) {
          evaluationRequests++;
          final query = request.url.queryParameters;
          expect(query['select'], 'user_id,rating,emotion');
          expect(query['user_id'], 'in.($owner,$other)');
          expect(query['episode'], 'eq.2');
          return http.Response(
            jsonEncode([
              {'user_id': owner, 'rating': 9, 'emotion': 1},
            ]),
            200,
          );
        }
        return http.Response(
          jsonEncode([
            post(id, 'First'),
            post('20000000-0000-0000-0000-000000000002', 'Second'),
            {
              ...post('20000000-0000-0000-0000-000000000003', 'Private rating'),
              'author_id': other,
            },
          ]),
          200,
        );
      });
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final result = await CommunityPosts(cloud)
          .read(MediaKind.anime, 'mal:1', 2, user: owner);
      expect(evaluationRequests, 1);
      expect(result.posts.map((p) => p.rating), [4.5, 4.5, null]);
      expect(result.posts.map((p) => p.emotion), [1, 1, null]);
      expect(result.posts.last.evaluationAvailable, isTrue);
      client.close();
    },
  );

  test(
    'post edit preserves identity and evaluation and only sends body',
    () async {
      final original = CommunityPost.fromJson(
        Map<String, dynamic>.from(post(id, 'First')),
      ).withEvaluation(rating: 4.5, emotion: 1);
      final client = MockClient((request) async {
        expect(request.method, 'PATCH');
        expect(request.url.queryParameters['id'], 'eq.$id');
        expect(request.url.queryParameters['author_id'], 'eq.$owner');
        expect(jsonDecode(request.body), {'body': 'Edited'});
        return http.Response(
          jsonEncode([
            {...post(id, 'Edited'), 'edited_at': '2026-12-16T22:00:00Z'},
          ]),
          200,
        );
      });
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final edited = await CommunityPosts(cloud)
          .editPost(original, 'Edited', user: owner);
      expect(edited.id, original.id);
      expect(edited.createdAt, original.createdAt);
      expect(edited.rating, 4.5);
      expect(edited.emotion, 1);
      expect(edited.editedAt, isNotNull);
      client.close();
    },
  );

  testWidgets('only reported comment is hidden and can be revealed', (
    tester,
  ) async {
    var reports = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const CommunitySpoilerContent(
                reported: true,
                child: Text('Future event'),
              ),
              CommunitySpoilerContent(
                reported: false,
                onReport: () async {
                  reports++;
                },
                child: const Text('Normal comment'),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Future event'), findsNothing);
    expect(find.text('Normal comment'), findsOneWidget);
    expect(
      find.text('Esse comentário foi relatado como spoiler!'),
      findsOneWidget,
    );
    await tester.tap(find.text('Mostrar'));
    await tester.pumpAndSettle();
    expect(find.text('Future event'), findsOneWidget);
    await tester.tap(find.text('Ocultar'));
    await tester.pumpAndSettle();
    expect(find.text('Marcar como spoiler'), findsNothing);
    await tester.tap(find.byTooltip('Opções de moderação'));
    await tester.pumpAndSettle();
    expect(find.text('Denunciar'), findsNothing);
    await tester.tap(find.text('Marcar como spoiler'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Marcar'));
    await tester.pumpAndSettle();
    expect(reports, 1);
    expect(find.text('Normal comment'), findsNothing);
    await tester.tap(find.byTooltip('Opções de moderação'));
    await tester.pumpAndSettle();
    expect(find.text('Marcado como spoiler'), findsOneWidget);
    await tester.tap(find.text('Marcado como spoiler'), warnIfMissed: false);
    expect(reports, 1);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(
      find.text('Esse comentário foi relatado como spoiler!'),
      findsNWidgets(2),
    );
  });

  testWidgets('failed publication preserves draft and retry ID', (
    tester,
  ) async {
    final sent = <String>[];
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/miauboxd_social_works')) {
        return http.Response(
          jsonEncode([
            {'work_key': workKey},
          ]),
          200,
        );
      }
      if (request.url.path.endsWith('/miauboxd_community_posts')) {
        expect(
          request.url.queryParameters['select'],
          contains('!miauboxd_community_posts_author_id_fkey!inner'),
        );
      }
      if (request.method == 'POST' &&
          request.url.path.endsWith('/miauboxd_community_posts')) {
        final body = jsonDecode(request.body);
        sent.add(body['id'] as String);
        if (sent.length == 1) return http.Response('{}', 503);
        return http.Response(
          jsonEncode([post(sent.last, body['body'] as String)]),
          201,
        );
      }
      return http.Response('[]', 200);
    });
    final cloud = MiauCloud(client);
    await cloud.readSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CommunityPostsPanel(
              service: CommunityPosts(cloud),
              user: owner,
              kind: MediaKind.anime,
              catalog: 'mal:1',
              episode: 0,
              workKey: workKey,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Minha publicação');
    // Let onChanged rebuild the initially disabled publication button.
    await tester.pumpAndSettle();
    final publishButton = find.widgetWithText(FilledButton, 'Postar');
    await tester.ensureVisible(publishButton);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(publishButton).onPressed, isNotNull);
    await tester.tap(publishButton);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (sent.length == 1 && find.text('Postar').evaluate().isNotEmpty) break;
    }
    await tester.pumpAndSettle();
    expect(sent.length, 1);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Minha publicação',
    );
    await tester.ensureVisible(publishButton);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(publishButton).onPressed, isNotNull);
    await tester.tap(publishButton);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (sent.length == 2 && find.text('Postar').evaluate().isNotEmpty) break;
    }
    await tester.pumpAndSettle();
    expect(sent.length, 2);
    expect(sent.first, sent.last);
    expect(find.text('Minha publicação'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      '',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    client.close();
  });

  testWidgets('edit dialog grows from one line and shrinks after editing', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityEditDialog(
            initial: 'Curto',
            title: 'Editar resenha',
            save: (_) async {},
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    final initial = tester.getSize(field).height;
    expect(tester.widget<TextField>(field).minLines, 1);
    expect(tester.widget<TextField>(field).maxLines, isNull);
    await tester.enterText(
      field,
      'Primeira linha\nSegunda linha\nTerceira linha',
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(field).height, greaterThan(initial));
    await tester.enterText(field, 'Curto');
    await tester.pumpAndSettle();
    expect(tester.getSize(field).height, closeTo(initial, 1));
    expect(tester.takeException(), isNull);
  });
}

class _PostingMedia implements SocialMediaAccess {
  final attempts = <SocialMediaTarget>[];

  @override
  Future<List<SocialMediaRef?>> presence(
    String user,
    List<SocialMediaTarget> targets,
  ) async => List<SocialMediaRef?>.filled(targets.length, null);

  @override
  Future<SocialMediaRef> upload(
    String user,
    SocialMediaTarget target,
    SocialAttachmentDraft draft,
  ) async {
    attempts.add(target);
    if (attempts.length == 1) throw const CloudFailure('Test failure');
    return (
      id: '30000000-0000-0000-0000-000000000001',
      type: draft.mimeType,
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
  ) async {}
}
