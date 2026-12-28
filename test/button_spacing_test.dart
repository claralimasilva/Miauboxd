import 'dart:convert';
import 'dart:io';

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
import 'package:miauboxd/episode_preview.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/miau_year_page.dart';
import 'package:miauboxd/personal_book_catalog.dart';
import 'package:miauboxd/social_connections_page.dart';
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

      testWidgets('episode preview header and actions', (tester) async {
        await prepare();
        useWindow(tester, width, scale);
        final entry = MediaEntry(
          id: 'tmdb:tv:1',
          title: 'Série de Teste',
          kind: MediaKind.series,
          total: 10,
          progress: 2,
          watchedEpisodes: {1, 2},
          status: MediaStatus.active,
        );
        await tester.pumpWidget(
          app(
            Scaffold(
              body: EpisodeDetailsCard(
                entry: entry,
                number: 2,
                prefs: prefs,
                future: Future.value(
                  const EpisodeInfo(
                    'T1 E2',
                    'Título do episódio',
                    'Sinopse curta.',
                    minutes: 42,
                  ),
                ),
                loadEpisode: (_) async => null,
                canOpenDetails: true,
                onWatched: (_, _, _) async => true,
                onReaction: (_, _, _, _, _) async => true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Rect iconBox(String tooltip) => tester.getRect(
          find.ancestor(
            of: find.byTooltip(tooltip),
            matching: find.byType(IconButton),
          ),
        );
        final prevRect = iconBox('Episódio anterior');
        final nextRect = iconBox('Próximo episódio');
        final watchRect = iconBox('Desmarcar assistido');
        final communityRect = tester.getRect(
          find.byKey(const ValueKey('community-2')),
        );
        expect(prevRect.height, greaterThanOrEqualTo(48));
        expect(nextRect.height, greaterThanOrEqualTo(48));
        expect(watchRect.height, greaterThanOrEqualTo(48));
        expect(communityRect.height, greaterThanOrEqualTo(48));
        expect(watchRect.left - nextRect.right, greaterThanOrEqualTo(7.9));
        expect(communityRect.left - watchRect.right, greaterThanOrEqualTo(7.9));
        if (width <= 320) {
          expectButtonGap(
            tester,
            find.byTooltip('Episódio anterior'),
            count: 4,
          );
          final labelRect = tester.getRect(find.text('T1 E2'));
          expect(labelRect.width, greaterThan(100));
          expect(labelRect.bottom, lessThanOrEqualTo(prevRect.top));
        }
        expectButtonGap(tester, find.text('Detalhes da obra'), count: 2);
        expect(find.text('Salvar avaliação'), findsNothing);
        expect(find.byTooltip('Visibilidade: pública'), findsNothing);
        expect(find.byTooltip('Visibilidade: privada'), findsNothing);
        final remove = find.widgetWithText(TextButton, 'Remover nota');
        expect(remove, findsOneWidget);
        expect(
          find.ancestor(of: remove, matching: find.byType(Center)),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('miau year share navigation', (tester) async {
        await prepare();
        useWindow(tester, width, scale);
        final today = DateTime.now();
        await tester.pumpWidget(
          app(
            MiauYearPage(
              entries: [
                MediaEntry(
                  id: 'book-1',
                  title: 'Livro Fictício',
                  kind: MediaKind.book,
                  history: [
                    ActivityRecord(DateTime(today.year, 1, 1), null, 'Lido'),
                  ],
                ),
              ],
              prefs: prefs,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expectButtonGap(tester, find.text('Compartilhar card'), count: 3);
        expect(tester.takeException(), isNull);
      });

      testWidgets('home category settings', (tester) async {
        await prepare();
        useWindow(tester, width, scale);
        await tester.pumpWidget(MiauboxdApp(prefs: prefs));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Ajustes'));
        await tester.pumpAndSettle();
        final firstCategory = find.byKey(
          const ValueKey('home-category-series'),
        );
        await tester.scrollUntilVisible(
          firstCategory,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expectButtonGap(tester, find.byTooltip('Subir Séries'), count: 2);
        final saveBtn = find.text('Salvar categorias');
        await tester.scrollUntilVisible(
          saveBtn,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expectButtonGap(tester, saveBtn, count: 2);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      });

      testWidgets('friend requests accept and decline', (tester) async {
        await prepare();
        useWindow(tester, width, scale);
        final client = MockClient((request) async {
          final path = request.url.pathSegments.last;
          if (path == 'miauboxd_my_friends') return http.Response('[]', 200);
          if (path == 'miauboxd_friendship_inbox') {
            return http.Response(
              jsonEncode([
                {
                  'request_id': 'req-1',
                  'sender_id': 'other',
                  'username': 'nuvem',
                  'display_name': 'Nuvem',
                  'requested_at': '2026-12-20T00:00:00Z',
                },
              ]),
              200,
            );
          }
          return http.Response('[]', 200);
        });
        await tester.pumpWidget(
          app(
            SocialConnectionsPage(
              expectedUser: 'owner',
              clientFactory: () => client,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pedidos'));
        await tester.pumpAndSettle();
        expectButtonGap(tester, find.text('Aceitar'), count: 2);
        expect(
          find.ancestor(
            of: find.text('Aceitar'),
            matching: find.byType(FilledButton),
          ),
          findsOneWidget,
        );
        expect(
          find.ancestor(
            of: find.text('Recusar'),
            matching: find.byType(OutlinedButton),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    });
  }

  group('source guard against unspaced button groups', () {
    final files =
        Directory('lib')
            .listSync()
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    test('multi-action AlertDialogs define actionsOverflowButtonSpacing', () {
      final violations = <String>[];
      for (final file in files) {
        final src = file.readAsStringSync();
        for (final call in _findCalls(src, 'AlertDialog')) {
          final actions = _extractNamedList(call.args, 'actions');
          if (actions == null) continue;
          final items = _splitTopLevel(actions);
          if (items.length < 2) continue;
          if (!RegExp(r'\bactionsOverflowButtonSpacing\s*:')
              .hasMatch(call.args)) {
            violations.add('${file.path}:${call.line}');
          }
        }
      }
      expect(violations, isEmpty);
    });

    test(
      'Wraps with two or more buttons define spacing and runSpacing >= 8',
      () {
        final buttonRe = RegExp(
          r'\b(FilledButton|OutlinedButton|TextButton|ElevatedButton|IconButton|PopupMenuButton)\b',
        );
        final violations = <String>[];
        for (final file in files) {
          final src = file.readAsStringSync();
          for (final call in _findCalls(src, 'Wrap')) {
            final children = _extractNamedList(call.args, 'children');
            if (children == null) continue;
            if (buttonRe.allMatches(children).length < 2) continue;
            final topArgs = _splitTopLevel(call.args);
            final spacing = _findNamedArg(topArgs, 'spacing');
            final runSpacing = _findNamedArg(topArgs, 'runSpacing');
            if (spacing == null ||
                runSpacing == null ||
                _isSmallLiteral(spacing) ||
                _isSmallLiteral(runSpacing)) {
              violations.add('${file.path}:${call.line}');
            }
          }
        }
        expect(violations, isEmpty);
      },
    );

    test(
      'Row and Column never stack adjacent buttons without spacing >= 8',
      () {
        final violations = <String>[];
        for (final file in files) {
          final src = file.readAsStringSync();
          for (final kind in const ['Row', 'Column']) {
            for (final call in _findCalls(src, kind)) {
              final topArgs = _splitTopLevel(call.args);
              final spacing = _findNamedArg(topArgs, 'spacing');
              final children = _extractNamedList(call.args, 'children');
              if (children == null) continue;
              final items = _splitTopLevel(children);
              if (spacing != null) {
                if (_isSmallLiteral(spacing) &&
                    items.where(_isDirectButtonExpr).length >= 2) {
                  violations.add(
                    '${file.path}:${call.line} ($kind spacing < 8)',
                  );
                }
                continue;
              }
              for (var i = 0; i + 1 < items.length; i++) {
                if (_isUnconditionalButtonExpr(items[i]) &&
                    _isUnconditionalButtonExpr(items[i + 1])) {
                  violations.add('${file.path}:${call.line} ($kind)');
                  break;
                }
              }
            }
          }
        }
        expect(violations, isEmpty);
      },
    );

    test('Accept/Decline buttons are unified in MiauAcceptDecline', () {
      final otherFiles = <String>[];
      for (final file in files) {
        if (file.path.endsWith('miau_accept_decline.dart')) continue;
        final src = file.readAsStringSync();
        if (src.contains("'Aceitar'") && src.contains("'Recusar'")) {
          otherFiles.add(file.path);
        }
      }
      expect(otherFiles, isEmpty);
    });

    test('theme keeps 48 dp minimum touch target on all button themes', () {
      final mainSource = File('lib/main.dart').readAsStringSync();
      expect(
        mainSource,
        contains('FilledButton.styleFrom(minimumSize: const Size(48, 48))'),
      );
      expect(
        mainSource,
        contains('TextButton.styleFrom(minimumSize: const Size(48, 48))'),
      );
      expect(
        mainSource,
        contains('OutlinedButton.styleFrom(minimumSize: const Size(48, 48))'),
      );
    });
  });
}

int _skipString(String src, int index) {
  final raw =
      index > 0 &&
      src[index - 1] == 'r' &&
      (index == 1 || !RegExp(r'[A-Za-z0-9_$]').hasMatch(src[index - 2]));
  final quote = src[index];
  if (index + 2 < src.length && src.substring(index, index + 3) == quote * 3) {
    final end = src.indexOf(quote * 3, index + 3);
    return end < 0 ? src.length : end + 3;
  }
  var i = index + 1;
  while (i < src.length) {
    if (!raw && src[i] == r'\') {
      i += 2;
      continue;
    }
    if (src[i] == quote) return i + 1;
    i++;
  }
  return src.length;
}

int _skipTrivia(String src, int i) {
  if (i + 1 < src.length && src[i] == '/' && src[i + 1] == '/') {
    final nl = src.indexOf('\n', i + 2);
    return nl < 0 ? src.length : nl + 1;
  }
  if (i + 1 < src.length && src[i] == '/' && src[i + 1] == '*') {
    final end = src.indexOf('*/', i + 2);
    return end < 0 ? src.length : end + 2;
  }
  if (src[i] == "'" || src[i] == '"') return _skipString(src, i);
  return -1;
}

List<({int line, String args})> _findCalls(String src, String name) {
  final out = <({int line, String args})>[];
  final pat = RegExp('\\b$name\\s*\\(');
  var i = 0;
  while (i < src.length) {
    final next = _skipTrivia(src, i);
    if (next >= 0) {
      i = next;
      continue;
    }
    final match = pat.matchAsPrefix(src, i);
    if (match != null &&
        (i == 0 || !RegExp(r'[A-Za-z0-9_$.]').hasMatch(src[i - 1]))) {
      var j = match.end;
      var depth = 1;
      while (j < src.length && depth > 0) {
        final skipped = _skipTrivia(src, j);
        if (skipped >= 0) {
          j = skipped;
          continue;
        }
        if (src[j] == '(') {
          depth++;
        } else if (src[j] == ')') {
          depth--;
        }
        j++;
      }
      final line = '\n'.allMatches(src.substring(0, i)).length + 1;
      out.add((line: line, args: src.substring(match.end, j - 1)));
      i = match.end;
      continue;
    }
    i++;
  }
  return out;
}

List<String> _splitTopLevel(String src) {
  final items = <String>[];
  final buf = StringBuffer();
  var depth = 0;
  var i = 0;
  while (i < src.length) {
    final skipped = _skipTrivia(src, i);
    if (skipped >= 0) {
      if (src[i] == "'" || src[i] == '"') {
        buf.write(src.substring(i, skipped));
      }
      i = skipped;
      continue;
    }
    final c = src[i];
    if (c == '(' || c == '[' || c == '{') {
      depth++;
    } else if (c == ')' || c == ']' || c == '}') {
      depth--;
    } else if (c == ',' && depth == 0) {
      final text = buf.toString().trim();
      if (text.isNotEmpty) items.add(text);
      buf.clear();
      i++;
      continue;
    }
    buf.write(c);
    i++;
  }
  final text = buf.toString().trim();
  if (text.isNotEmpty) items.add(text);
  return items;
}

String? _findNamedArg(List<String> args, String name) {
  final re = RegExp('^$name\\s*:\\s*');
  for (final arg in args) {
    final match = re.firstMatch(arg);
    if (match != null) return arg.substring(match.end).trim();
  }
  return null;
}

String? _extractNamedList(String callArgs, String name) {
  final value = _findNamedArg(_splitTopLevel(callArgs), name);
  if (value == null) return null;
  final start = value.indexOf('[');
  final end = value.lastIndexOf(']');
  if (start < 0 || end <= start) return null;
  return value.substring(start + 1, end);
}

bool _isSmallLiteral(String value) {
  final parsed = double.tryParse(value);
  return parsed != null && parsed < 8;
}

final _buttonCtorRe = RegExp(
  r'^(?:const\s+)?(?:FilledButton|OutlinedButton|TextButton|ElevatedButton|IconButton|PopupMenuButton)(?:\.[A-Za-z0-9_]+)?\s*\(',
);

bool _isDirectButtonExpr(String expr) {
  var s = expr.trim();
  while (true) {
    final m = RegExp(r'^(?:if|for)\s*\(').firstMatch(s);
    if (m == null) break;
    var j = m.end;
    var depth = 1;
    while (j < s.length && depth > 0) {
      final skipped = _skipTrivia(s, j);
      if (skipped >= 0) {
        j = skipped;
        continue;
      }
      if (s[j] == '(') {
        depth++;
      } else if (s[j] == ')') {
        depth--;
      }
      j++;
    }
    s = s.substring(j).trim();
  }
  return _isUnconditionalButtonExpr(s);
}

bool _isUnconditionalButtonExpr(String expr) {
  final s = expr.trim();
  if (s.startsWith('if ') ||
      s.startsWith('if(') ||
      s.startsWith('for ') ||
      s.startsWith('for(') ||
      s.startsWith('...')) {
    return false;
  }
  if (_buttonCtorRe.hasMatch(s)) return true;
  if (RegExp(r'^(?:Expanded|Flexible|Tooltip)\s*\(').hasMatch(s)) {
    final args = s.substring(s.indexOf('(') + 1, s.lastIndexOf(')'));
    final child = _findNamedArg(_splitTopLevel(args), 'child');
    if (child != null) return _isUnconditionalButtonExpr(child);
  }
  return false;
}
