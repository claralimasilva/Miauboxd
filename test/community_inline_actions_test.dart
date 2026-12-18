// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/community_inline_actions.dart';
import 'package:miauboxd/community_posts.dart';
import 'package:miauboxd/rating_stars.dart';
import 'package:miauboxd/emotions.dart';
import 'package:miauboxd/social_review_interactions.dart';

void main() {
  testWidgets('evaluation shows stars, emotion or an explicit empty state', (
    tester,
  ) async {
    Future<void> show(CommunityEvaluation widget) =>
        tester.pumpWidget(MaterialApp(home: Scaffold(body: widget)));
    await show(const CommunityEvaluation(rating: 4.5, emotion: 1));
    expect(find.byType(RatingStars), findsOneWidget);
    expect(find.byType(EmotionCat), findsOneWidget);
    expect(find.text('Não avaliou'), findsNothing);
    await show(const CommunityEvaluation(emotion: 1));
    expect(find.byType(RatingStars), findsNothing);
    expect(find.byType(EmotionCat), findsOneWidget);
    expect(find.text('Não avaliou'), findsNothing);
    await show(const CommunityEvaluation());
    expect(find.text('Não avaliou'), findsOneWidget);
    await show(const CommunityEvaluation(available: false));
    expect(find.text('Avaliação indisponível'), findsOneWidget);
  });

  testWidgets(
    'inline actions refresh only after a write and preserve failed draft ID',
    (tester) async {
      var likes = 3, replies = 2, refreshes = 0;
      var liked = false, failSend = true;
      final ids = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommunityInlineActions(
              interaction: const CommunityInteraction(3, false, 2),
              enabled: true,
              refresh: () async {
                refreshes++;
                return CommunityInteraction(likes, liked, replies);
              },
              setLike: (wanted) async {
                liked = wanted;
                likes += wanted ? 1 : -1;
              },
              sendReply: (id, body) async {
                ids.add(id);
                expect(body, 'Resposta');
                if (failSend) throw StateError('offline');
                replies++;
              },
              openReplies: () async => false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(refreshes, 0);
      final heart = tester.getCenter(
        find.byIcon(Icons.favorite_border_rounded),
      );
      final comment = tester.getCenter(
        find.byIcon(Icons.chat_bubble_outline_rounded),
      );
      expect(heart.dy, closeTo(comment.dy, 1));
      expect(comment.dx, greaterThan(heart.dx));
      await tester.tap(find.byIcon(Icons.favorite_border_rounded));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
      expect(refreshes, 1);
      await tester.tap(find.byIcon(Icons.chat_bubble_outline_rounded));
      await tester.pumpAndSettle();
      expect(refreshes, 1);
      await tester.enterText(find.byType(TextField), 'Resposta');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Enviar comentário'));
      await tester.pumpAndSettle();
      expect(find.text('Resposta'), findsOneWidget);
      expect(refreshes, 1);
      expect(ids, hasLength(1));
      failSend = false;
      await tester.tap(find.byTooltip('Enviar comentário'));
      await tester.pumpAndSettle();
      expect(ids.length, 2);
      expect(ids.first, ids.last);
      expect(find.text('Resposta'), findsNothing);
      expect(find.text('3'), findsOneWidget);
      expect(refreshes, 2);
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('confirmed send clears draft even when refreshing counts fails', (
    tester,
  ) async {
    var sends = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityInlineActions(
            interaction: const CommunityInteraction(0, false, 0),
            enabled: true,
            refresh: () async => throw StateError('offline'),
            setLike: (_) async {},
            sendReply: (_, _) async {
              sends++;
            },
            openReplies: () async => false,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'Texto');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Enviar comentário'));
    await tester.pumpAndSettle();
    expect(sends, 1);
    expect(find.text('Texto'), findsNothing);
    expect(find.text('Atualizar contadores'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(2));
    await tester.tap(find.text('Atualizar contadores'));
    await tester.pumpAndSettle();
    expect(sends, 1);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('reply preview expands in place only on demand', (tester) async {
    const first = CommunityReplyPreview(
      id: '1',
      author: 'a',
      username: 'ana',
      name: 'Ana',
      avatar: 0,
      body: 'Mais recente',
    );
    const second = CommunityReplyPreview(
      id: '2',
      author: 'b',
      username: 'bia',
      name: 'Bia',
      avatar: 1,
      body: 'Outra resposta',
    );
    var loads = 0;
    var popups = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CommunityInlineActions(
              interaction: const CommunityInteraction(
                0,
                false,
                2,
                preview: first,
              ),
              enabled: true,
              refresh: () async =>
                  const CommunityInteraction(0, false, 2, preview: first),
              setLike: (_) async {},
              sendReply: (_, _) async {},
              openReplies: () async {
                popups++;
                return false;
              },
              loadInlineReplies: (offset) async {
                loads++;
                return [first, second];
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mais recente'), findsOneWidget);
    expect(find.text('Outra resposta'), findsNothing);
    expect(loads, 0);
    await tester.tap(find.text('Ver mais'));
    await tester.pumpAndSettle();
    expect(find.text('Outra resposta'), findsOneWidget);
    expect(loads, 1);
    expect(popups, 0);
    await tester.tap(find.text('Ver menos'));
    await tester.pumpAndSettle();
    expect(find.text('Outra resposta'), findsNothing);
    expect(find.text('Mais recente'), findsOneWidget);
  });
  testWidgets('reply heart updates independently without reloading the card', (
    tester,
  ) async {
    const reply = CommunityReplyPreview(
      id: 'reply',
      author: 'a',
      username: 'ana',
      name: 'Ana',
      avatar: 0,
      body: 'Resposta',
      likes: 2,
    );
    var writes = 0;
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityInlineActions(
            interaction: const CommunityInteraction(
              7,
              false,
              1,
              preview: reply,
            ),
            enabled: true,
            refresh: () async {
              refreshes++;
              return const CommunityInteraction(7, false, 1, preview: reply);
            },
            setLike: (_) async => fail('Root like called'),
            sendReply: (_, _) async {},
            openReplies: () async => false,
            loadInlineReplies: (_) async => [reply],
            setReplyLike: (id, wanted) async {
              expect(id, 'reply');
              expect(wanted, writes == 0);
              writes++;
              return ReviewReaction(wanted ? 3 : 2, wanted);
            },
          ),
        ),
      ),
    );
    final heart = find.byKey(const ValueKey('reply-like:reply'));
    await tester.tap(heart);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: heart, matching: find.text('3')),
      findsOneWidget,
    );
    expect(find.text('7'), findsOneWidget);
    await tester.tap(heart);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: heart, matching: find.text('2')),
      findsOneWidget,
    );
    expect(writes, 2);
    expect(refreshes, 0);
  });

  testWidgets('canceling an inline edit restores the reply draft', (
    tester,
  ) async {
    const reply = CommunityReplyPreview(
      id: 'reply',
      author: 'me',
      username: 'ana',
      name: 'Ana',
      avatar: 0,
      body: 'Resposta publicada',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityInlineActions(
            interaction: const CommunityInteraction(
              0,
              false,
              1,
              preview: reply,
            ),
            enabled: true,
            refresh: () async =>
                const CommunityInteraction(0, false, 1, preview: reply),
            setLike: (_) async {},
            sendReply: (_, _) async => fail('Unexpected reply'),
            openReplies: () async => false,
            loadInlineReplies: (_) async => [reply],
            currentUser: 'me',
            editInlineReply: (_, _) async => fail('Unexpected edit'),
          ),
        ),
      ),
    );
    final composer = find.byType(TextField);
    String draft() => tester.widget<TextField>(composer).controller!.text;
    await tester.enterText(composer, 'Meu rascunho');
    await tester.tap(find.text('Editar'));
    await tester.pump();
    expect(draft(), 'Resposta publicada');
    await tester.enterText(composer, 'Edição não salva');
    await tester.tap(find.byTooltip('Cancelar resposta direcionada'));
    await tester.pump();
    expect(draft(), 'Meu rascunho');
    expect(find.text('Editando resposta'), findsNothing);
  });
}
