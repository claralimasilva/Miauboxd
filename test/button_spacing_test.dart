import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/collections.dart';
import 'package:miauboxd/collections_page.dart';
import 'package:miauboxd/community_inline_actions.dart';
import 'package:miauboxd/community_posts.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/personal_book_catalog.dart';
import 'package:miauboxd/social_review_interactions.dart';
import 'package:miauboxd/social_review_thread.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Checks the laid out distance between the controls of the group that holds
/// [label], in both directions, and that every control keeps its touch area.
void expectButtonGap(
  WidgetTester tester,
  Finder label, {
  required int count,
  double minHeight = 48,
}) {
  final group = tester.renderObject<RenderWrap>(
    find.ancestor(of: label, matching: find.byType(Wrap)).first,
  );
  final rects = <Rect>[];
  group.visitChildren((child) {
    final offset = (child.parentData! as WrapParentData).offset;
    rects.add(offset & (child as RenderBox).size);
  });
  expect(rects.length, count);
  for (final rect in rects) {
    expect(rect.height, greaterThanOrEqualTo(minHeight));
    expect(rect.right, lessThanOrEqualTo(group.size.width + .01));
  }
  for (var i = 1; i < rects.length; i++) {
    final before = rects[i - 1], after = rects[i];
    if (after.left >= before.right) {
      expect(after.left - before.right, closeTo(8, .01), reason: 'spacing');
    } else {
      final line = rects
          .take(i)
          .map((rect) => rect.bottom)
          .reduce((a, b) => a > b ? a : b);
      expect(after.top - line, closeTo(8, .01), reason: 'runSpacing');
    }
  }
}

void main() {
  const signedIn = {'id': 'owner'};
  late SharedPreferences prefs;

  Future<void> prepare([Map<String, Object> values = const {}]) async {
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      ...values,
    });
    prefs = await SharedPreferences.getInstance();
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': signedIn,
        'access_token': 'access',
        'refresh_token': 'refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    });
  }

  void useWindow(WidgetTester tester, double width, double textScale) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, 900);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Widget app(Widget home) => MaterialApp(
    theme: MiauboxdApp(prefs: prefs).theme(Brightness.light),
    home: home,
  );

  for (final (name, width, scale) in [
    ('320 dp with enlarged text', 320.0, 2.0),
    ('desktop', 1280.0, 1.0),
  ]) {
    group(name, () {
      testWidgets('collection list and editor', (tester) async {
        final film = MediaEntry(id: 'f', title: 'Filme', kind: MediaKind.film);
        await prepare({
          'media_collections_v1': encodeCollections([
            MediaCollection(
              id: '1',
              title: 'Franquia',
              // Any non-empty cover shows the remove action.
              cover: base64Encode(const [0]),
              ids: ['f'],
            ),
          ]),
        });
        useWindow(tester, width, scale);
        await tester.pumpWidget(
          app(
            CollectionsPage(
              prefs: prefs,
              entries: () => [film],
              onOpen: (_) async {},
            ),
          ),
        );
        await tester.tap(find.text('Franquia'));
        await tester.pumpAndSettle();
        expectButtonGap(tester, find.text('Compartilhar'), count: 3);

        await tester.tap(find.text('Editar'));
        await tester.pumpAndSettle();
        expectButtonGap(tester, find.text('Remover capa'), count: 2);
        expect(tester.takeException(), isNull);
      });

      testWidgets('community reply', (tester) async {
        await prepare();
        useWindow(tester, width, scale);
        const reply = CommunityReplyPreview(
          id: 'reply',
          author: 'owner',
          username: 'exemplo',
          name: 'Exemplo',
          avatar: 0,
          body: 'Resposta',
          likes: 2,
        );
        const interaction = CommunityInteraction(7, false, 1, preview: reply);
        await tester.pumpWidget(
          app(
            Scaffold(
              body: SingleChildScrollView(
                child: CommunityInlineActions(
                  interaction: interaction,
                  enabled: true,
                  currentUser: 'owner',
                  refresh: () async => interaction,
                  setLike: (_) async {},
                  sendReply: (_, _) async {},
                  openReplies: () async => false,
                  loadInlineReplies: (_) async => [reply],
                  sendMentionReply: (_, _, _) async {},
                  editInlineReply: (_, _) async {},
                  deleteInlineReply: (_) async {},
                  setReplyLike: (_, _) async => const ReviewReaction(3, true),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expectButtonGap(tester, find.text('Responder'), count: 4);
        expect(tester.takeException(), isNull);
      });

      testWidgets('library search and selection', (tester) async {
        await prepare();
        useWindow(tester, width, scale);
        await tester.pumpWidget(MiauboxdApp(prefs: prefs));
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.byTooltip('Buscar na biblioteca'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expectButtonGap(tester, find.byIcon(Icons.shuffle_rounded), count: 3);

        await tester.tap(find.byTooltip('Selecionar obras'));
        await tester.pump();
        expectButtonGap(tester, find.text('Desafixar'), count: 5);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      });

      testWidgets('personal book catalog', (tester) async {
        await prepare({personalBookCatalogKey: 'https://catalogo.example/'});
        useWindow(tester, width, scale);
        await tester.pumpWidget(
          app(
            Scaffold(
              body: PersonalBookCatalogActions(prefs: prefs, title: 'Livro'),
            ),
          ),
        );
        expectButtonGap(tester, find.byIcon(Icons.copy_rounded), count: 2);
        expect(tester.takeException(), isNull);
      });

      testWidgets('review thread reply', (tester) async {
        await prepare();
        useWindow(tester, width, scale);
        final client = MockClient((request) async {
          final path = request.url.path;
          return http.Response(
            jsonEncode(
              path.contains('/rpc/')
                  ? const []
                  : path.endsWith('miauboxd_social_replies')
                  ? [
                      {
                        'id': 'reply',
                        'author_id': 'other',
                        'reply_to': null,
                        'body': 'Resposta',
                        'author': {
                          'username': 'exemplo',
                          'display_name': 'Exemplo',
                          'avatar': 0,
                          'photo_png': null,
                        },
                        'recipient': null,
                      },
                    ]
                  : [
                      {'id': 'root'},
                    ],
            ),
            200,
          );
        });
        await http.runWithClient(
          () => tester.pumpWidget(
            app(
              const Scaffold(
                body: SocialReviewThreadDialog.fromNotice(
                  root: 'root',
                  author: 'owner',
                  handle: 'dona',
                  user: 'owner',
                  activity: false,
                ),
              ),
            ),
          ),
          () => client,
        );
        await tester.pumpAndSettle();
        // The report button was already 40 dp high.
        expectButtonGap(
          tester,
          find.text('Responder'),
          count: 3,
          minHeight: 40,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('fanfic cover', (tester) async {
        await prepare();
        useWindow(tester, width, scale);
        await tester.pumpWidget(
          app(
            const AlertDialog(
              scrollable: true,
              content: FanficLocalCoverActions(bookId: 'fanfic'),
            ),
          ),
        );
        expectButtonGap(
          tester,
          find.text('Remover capa personalizada'),
          count: 2,
        );
        expect(tester.takeException(), isNull);
      });
    });
  }
}
