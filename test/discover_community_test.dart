import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/discover_community.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_connections.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _id(int n) => '00000000-0000-0000-0000-${'$n'.padLeft(12, '0')}';

Map<String, Object?> _row(
  int n, {
  String type = 'review',
  int kind = 1,
  String? title,
  String? body,
  String at = '2026-01-01T10:00:00.123456+00:00',
}) => {
  'id': _id(n),
  'user_id': _id(900),
  'happened_at': at,
  'episode': null,
  'event_type': type,
  'work': {
    'work_key': 'a' * 64,
    'kind': kind,
    'status': 2,
    'favorite': false,
    'title': title ?? 'Obra $n',
    'catalog_id': 'tmdb:movie:$n',
    'platform': 0,
    'feed_rating': type == 'post' ? null : 4,
    'feed_emotion': null,
  },
  'author': {'username': 'gata', 'avatar': 0},
  'body': body,
  'spoiler_reported': false,
};

void _session(String? user) => FlutterSecureStorage.setMockInitialValues({
  if (user != null)
    MiauCloud.sessionKey: jsonEncode({
      'access_token': 'test',
      'refresh_token': 'test',
      'local_expiry': DateTime.now()
          .add(const Duration(hours: 1))
          .millisecondsSinceEpoch,
      'user': {'id': user, 'email': 'user@example.com'},
    }),
});

class _Server {
  final bodies = <Map<String, dynamic>>[];
  FutureOr<http.Response> Function(Map<String, dynamic> body) answer = (_) =>
      http.Response('[]', 200);
  http.Client client() => MockClient((request) async {
    if (!request.url.path.endsWith('/rpc/miauboxd_public_feed_v1')) {
      return http.Response('[]', 200);
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    bodies.add(body);
    return answer(body);
  });
}

http.Response _json(List<Object?> rows) => http.Response.bytes(
  utf8.encode(jsonEncode(rows)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Widget _app(
  _Server server, {
  bool active = true,
  List<MediaEntry> library = const [],
  VoidCallback? onAccount,
}) => MaterialApp(
  home: Scaffold(
    body: DiscoverCommunity(
      active: active,
      header: DiscoverHeader(community: true, onChanged: (_) {}),
      onOpen: (_) async {},
      onAccount: onAccount,
      library: library,
      clientFactory: server.client,
    ),
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _session(_id(1));
  });

  testWidgets('lists reviews, posts and ratings without their text', (
    tester,
  ) async {
    final server = _Server()
      ..answer = (_) =>
          _json([_row(1), _row(2, type: 'post'), _row(3, type: 'rating')]);
    await tester.pumpWidget(_app(server));
    await tester.pumpAndSettle();
    expect(find.textContaining('Escreveu uma resenha'), findsOneWidget);
    expect(find.textContaining('Fez uma publicação'), findsOneWidget);
    expect(find.textContaining('Avaliou'), findsOneWidget);
    expect(find.text('Ler · possível spoiler'), findsNWidgets(2));
    expect(find.text('Carregar mais'), findsNothing);
    expect(server.bodies.single, {
      'page_limit': 20,
      'include_milestones': true,
    });
  });

  testWidgets('started and finished use the verb of each category', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 2000);
    addTearDown(tester.view.reset);
    final verbs = {
      ('started', MediaKind.series): 'Começou',
      ('completed', MediaKind.series): 'Concluiu',
      ('started', MediaKind.anime): 'Começou',
      ('completed', MediaKind.anime): 'Concluiu',
      ('started', MediaKind.game): 'Começou',
      ('completed', MediaKind.game): 'Concluiu',
      ('completed', MediaKind.film): 'Assistiu',
      ('completed', MediaKind.book): 'Leu',
    };
    final server = _Server()
      ..answer = (_) => _json([
        for (final (n, key) in verbs.keys.indexed)
          _row(n + 1, type: key.$1, kind: key.$2.index)
            ..update('work', (work) => {...work! as Map, 'feed_rating': null}),
      ]);
    await tester.pumpWidget(_app(server));
    await tester.pumpAndSettle();
    for (final (n, verb) in verbs.values.indexed) {
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Obra ${n + 1}'),
            matching: find.byType(Card),
          ),
          matching: find.textContaining('$verb · '),
        ),
        findsOneWidget,
        reason: '$verb ${n + 1}',
      );
    }
    expect(find.textContaining('Ler'), findsNothing);
    expect(find.textContaining('emoção'), findsNothing);
  });

  testWidgets('next page sends the exact cursor and drops repeated rows', (
    tester,
  ) async {
    final server = _Server();
    server.answer = (body) => body['before_id'] == null
        ? _json([
            for (var n = 1; n <= 20; n++)
              _row(n, at: '2026-01-01T10:00:00.1234${40 - n}+00:00'),
          ])
        : _json([_row(20), _row(21)]);
    await tester.pumpWidget(_app(server));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Carregar mais'),
      600,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Carregar mais'));
    await tester.pumpAndSettle();
    expect(server.bodies.last, {
      'page_limit': 20,
      'include_milestones': true,
      'before_at': '2026-01-01T10:00:00.123420+00:00',
      'before_id': _id(20),
    });
    await tester.scrollUntilVisible(
      find.text('Obra 21'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Obra 20').evaluate().length, lessThan(2));
    expect(find.text('Carregar mais'), findsNothing);
  });

  testWidgets('filters keep their own list and reuse it', (tester) async {
    final server = _Server()
      ..answer = (body) => _json([
        body['work_kind'] == 4 ? _row(8, kind: 4, title: 'Livro') : _row(1),
      ]);
    await tester.pumpWidget(_app(server));
    await tester.pumpAndSettle();
    Future<void> pick(String from, String to) async {
      await tester.tap(find.text(from));
      await tester.pumpAndSettle();
      await tester.tap(find.text(to).last);
      await tester.pumpAndSettle();
    }

    await pick('Todos', 'Livros');
    expect(find.text('Livro'), findsOneWidget);
    expect(find.text('Obra 1'), findsNothing);
    await pick('Livros', 'Todos');
    expect(find.text('Obra 1'), findsOneWidget);
    expect(server.bodies, hasLength(2));
  });

  testWidgets('a failed refresh keeps the list and says so', (tester) async {
    final server = _Server()..answer = (_) => _json([_row(1)]);
    await tester.pumpWidget(_app(server));
    await tester.pumpAndSettle();
    server.answer = (_) => throw http.ClientException('offline');
    await tester.fling(find.text('Obra 1'), const Offset(0, 400), 1200);
    await tester.pumpAndSettle();
    expect(server.bodies, hasLength(2));
    expect(find.text('Obra 1'), findsOneWidget);
    expect(find.textContaining('Não foi possível atualizar'), findsOneWidget);
  });

  testWidgets('another account never sees the previous rows', (tester) async {
    final late = Completer<http.Response>();
    final server = _Server()..answer = (_) => late.future;
    await tester.pumpWidget(_app(server));
    await tester.pump();
    await tester.pump();
    _session(null);
    MiauCloud.localAccountRevision.value++;
    late.complete(_json([_row(1)]));
    await tester.pumpAndSettle();
    expect(find.text('Obra 1'), findsNothing);
    expect(find.textContaining('Entre na Conta Miau'), findsOneWidget);
  });

  testWidgets('a block made in another tab reloads the list', (tester) async {
    final server = _Server()..answer = (_) => _json([_row(1)]);
    await tester.pumpWidget(_app(server));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_app(server, active: false));
    await tester.pumpWidget(_app(server));
    await tester.pumpAndSettle();
    expect(server.bodies, hasLength(1), reason: 'still fresh');
    SocialConnections.revision++;
    server.answer = (_) => _json([]);
    await tester.pumpWidget(_app(server, active: false));
    await tester.pumpWidget(_app(server));
    await tester.pumpAndSettle();
    expect(find.text('Obra 1'), findsNothing);
    expect(find.textContaining('Ainda não há publicações'), findsOneWidget);
  });

  testWidgets('a review asks about spoilers and leaves the list when removed', (
    tester,
  ) async {
    final server = _Server()
      ..answer = (body) => _json([
        if (body['target_id'] == null || body['target_type'] == 'review')
          _row(1, body: body['target_id'] == null ? null : 'Texto da resenha'),
      ]);
    await tester.pumpWidget(_app(server));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ler · possível spoiler'));
    await tester.pumpAndSettle();
    expect(server.bodies, hasLength(1), reason: 'asks before requesting');
    await tester.tap(find.text('Revelar'));
    await tester.pumpAndSettle();
    expect(find.text('Texto da resenha'), findsOneWidget);
    expect(find.text('Curtidas e respostas'), findsOneWidget);
    expect(server.bodies.last, {
      'page_limit': 1,
      'target_id': _id(1),
      'target_type': 'review',
    });
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();

    server.answer = (_) => _json([]);
    await tester.tap(find.text('Ler · possível spoiler'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Revelar'));
    await tester.pumpAndSettle();
    expect(find.text('Obra 1'), findsNothing);
  });

  testWidgets('header and cards fit every width, theme and text size', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    final server = _Server()
      ..answer = (_) => _json([
        _row(1, title: 'Um título muito comprido para caber em uma linha só'),
        _row(2, type: 'rating'),
      ]);
    for (final width in [320.0, 360.0, 390.0, 1200.0]) {
      for (final scale in [1.0, 2.0]) {
        for (final brightness in Brightness.values) {
          tester.view.physicalSize = Size(width, 800);
          await tester.pumpWidget(
            MaterialApp(
              key: UniqueKey(),
              theme: ThemeData(brightness: brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: _app(server).let((app) => (app as MaterialApp).home!),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$width × $scale');
          final title = tester.getRect(find.text('Descobrir'));
          final icons = tester.getRect(find.byIcon(Icons.groups_outlined));
          expect(icons.left, greaterThan(title.left));
          expect(title.overlaps(icons), isFalse);
          expect((title.center.dy - icons.center.dy).abs(), lessThan(2));
        }
      }
    }
  });

  testWidgets('Discover asks for the feed only when opened and keeps search', (
    tester,
  ) async {
    final server = _Server()..answer = (_) => _json([_row(1)]);
    final catalog = Catalog(
      MockClient(
        (_) async => http.Response('{"data":{"Page":{"media":[]}}}', 200),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            catalogOverride: catalog,
            savedIds: const {},
            onSelect: (_) async {},
            communityClientFactory: server.client,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(server.bodies, isEmpty);
    await tester.enterText(find.byType(TextField).first, 'Duna');
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Pesquisa'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Comunidade'));
    await tester.pumpAndSettle();
    expect(find.text('Obra 1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Pesquisa'));
    await tester.pumpAndSettle();
    expect(find.text('Duna'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Comunidade'));
    await tester.pumpAndSettle();
    expect(server.bodies, hasLength(1), reason: 'reused while fresh');
    semantics.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
    catalog.client.close();
  });
}

extension<T> on T {
  R let<R>(R Function(T value) use) => use(this);
}
