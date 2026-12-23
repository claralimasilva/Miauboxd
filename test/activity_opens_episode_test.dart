import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/discover_community.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_library.dart';
import 'package:miauboxd/social_remote_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _owner = '00000000-0000-0000-0000-000000000001';

MediaEntry _entry(
  String id,
  String catalog, {
  MediaKind kind = MediaKind.series,
}) => MediaEntry(
  id: id,
  title: 'Local $id',
  kind: kind,
  status: MediaStatus.active,
  total: 24,
  externalIds: [catalog],
);

Map<String, Object?> _row(int n, int? episode, String catalog) => {
  'id': '00000000-0000-0000-0000-${'$n'.padLeft(12, '0')}',
  'user_id': '00000000-0000-0000-0000-000000000900',
  'happened_at': '2026-01-01T10:00:00.123456+00:00',
  'episode': episode,
  'event_type': 'rating',
  'work': {
    'work_key': 'a' * 64,
    'kind': 0,
    'status': 1,
    'favorite': false,
    'title': 'Obra $n',
    'catalog_id': catalog,
    'platform': 0,
    'feed_rating': 4,
    'feed_emotion': null,
  },
  'author': {'username': 'gata', 'avatar': 0},
  'body': null,
  'spoiler_reported': false,
};

void main() {
  final library = [
    _entry('outra', 'tmdb:tv:2'),
    // Same number in another category must never match a series.
    _entry('filme', 'tmdb:tv:1', kind: MediaKind.film),
    _entry('certa', 'tmdb:tv:1'),
  ];
  final opened = <String>[];

  setUp(() {
    opened.clear();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'access_token': 'test',
        'refresh_token': 'test',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        'user': {'id': _owner, 'email': 'user@example.com'},
      }),
    });
  });

  http.Client client() => MockClient((request) async {
    final path = request.url.path;
    final rows = path.endsWith('_feed_v1')
        ? [
            _row(1, 14, 'tmdb:tv:1'),
            _row(2, 3, 'tmdb:tv:1'),
            _row(3, null, 'tmdb:tv:1'),
          ]
        : const <Object?>[];
    // Opening asks again for that single event.
    final single = [
      for (final row in rows)
        if (request.body.contains((row! as Map)['id'] as String)) row,
    ];
    return http.Response.bytes(
      utf8.encode(jsonEncode(single.isEmpty ? rows : single)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
  Future<void> openWork(MediaEntry entry) async => opened.add(entry.id);
  Future<void> openEpisode(MediaEntry entry, int episode) async =>
      opened.add('${entry.id}:$episode');

  void large(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 2000);
    addTearDown(tester.view.reset);
  }

  test('a saved work needs the same category and catalog', () {
    SharedWork work(String catalog) => SharedWork.fromJson(
      _row(1, 1, catalog)['work']! as Map<String, dynamic>,
    );
    expect(savedSharedWork(library, work('tmdb:tv:1'))?.id, 'certa');
    expect(savedSharedWork(library, work('tmdb:tv:9')), isNull);
    expect(savedSharedWork(library, work('')), isNull);
  });

  testWidgets('community opens the episode, or the work without one', (
    tester,
  ) async {
    large(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverCommunity(
            active: true,
            header: const SizedBox.shrink(),
            onOpen: openWork,
            onOpenEpisode: openEpisode,
            library: library,
            clientFactory: client,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final n in [1, 2, 3]) {
      await tester.tap(find.text('Obra $n'));
      await tester.pumpAndSettle();
    }
    expect(opened, ['certa:14', 'certa:3', 'certa']);
  });

  testWidgets('friends feed opens the episode of the saved work', (
    tester,
  ) async {
    large(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: SocialFeedPage(
          user: _owner,
          onOpen: openWork,
          onOpenEpisode: openEpisode,
          library: library,
          clientFactory: client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final (n, episode) in [(1, 14), (2, 3)]) {
      expect(
        find.text('Avaliou o episódio $episode · Obra $n'),
        findsOneWidget,
      );
      await tester.tap(find.text('Obra $n'));
      await tester.pumpAndSettle();
    }
    expect(opened, ['certa:14', 'certa:3']);
  });
}
