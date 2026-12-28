import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/film_experience_dialog.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_mutations.dart';
import 'package:miauboxd/social_remote_library.dart';
import 'package:miauboxd/social_review_projection.dart';

MediaEntry _entry(MediaKind kind, String catalog) => MediaEntry(
  id: 'work',
  title: 'Obra',
  kind: kind,
  status: MediaStatus.active,
  total: 24,
  rating: 5,
  review: 'Texto da obra',
  externalIds: [catalog],
);

void main() {
  for (final (kind, catalog) in [
    (MediaKind.series, 'tmdb:tv:1'),
    (MediaKind.anime, 'mal:1'),
  ]) {
    test('episode ratings never touch the ${kind.name} rating', () {
      var entry = _entry(kind, catalog);
      entry = LibraryMutations.recordActivity(
        entry,
        DateTime.utc(2026, 12, 20),
        quickRating: 2,
      );
      // Absolute numbers: 14 already belongs to a later season.
      entry.watchedEpisodes.addAll({2, 14});
      entry = LibraryMutations.episodeReaction(entry, 14, 3.5, 'Final', '')!;
      final old = MediaEntry.fromJson(
        jsonDecode(jsonEncode(entry.toJson())) as Map<String, dynamic>,
      );
      for (final item in [entry, old]) {
        expect(item.rating, 5);
        expect(item.review, 'Texto da obra');
        expect(item.subRatings, {'episode:1': 2, 'episode:14': 3.5});
        final rows = {
          for (final row in socialReviewProjection([item], {}))
            row['episode']: (row['rating'], row['review']),
        };
        expect(rows, {0: (10, 'Texto da obra'), 1: (4, ''), 14: (7, 'Final')});
      }
    });

    test('an unrated ${kind.name} does not inherit an episode rating', () {
      final entry = LibraryMutations.recordActivity(
        _entry(kind, catalog)
          ..rating = 0
          ..review = '',
        DateTime.utc(2026, 12, 20),
        quickRating: 4,
      );
      expect(entry.rating, 0);
      expect(socialReviewProjection([entry], {}).map((row) => row['episode']), [
        1,
      ]);
    });
  }

  testWidgets('the quick rating names the episode and fits a narrow screen', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showFilmExperienceDialog(
              context,
              0,
              episode: 14,
              workTitle: 'Uma obra com um título bem comprido mesmo',
            ),
            child: const Text('Abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Como foi o episódio 14?'), findsOneWidget);
    expect(find.textContaining('Uma obra com um título'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('friends feed tells an episode from the whole work', (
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
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 2400);
    addTearDown(tester.view.reset);
    var id = 0;
    Map<String, Object?> event(String type, int? episode) => {
      'id': '${id++}',
      'user_id': 'friend',
      'author': {'username': 'miau'},
      'happened_at': '2026-12-17T10:00:00Z',
      'episode': episode,
      'event_type': type,
      'work': {
        'work_key': 'key',
        'kind': 0,
        'status': 1,
        'favorite': false,
        'title': 'Obra',
        'catalog_id': 'tmdb:tv:1',
        'platform': 0,
        'feed_rating': type == 'post' ? null : 4,
      },
      'body': null,
      'spoiler_reported': false,
    };
    await tester.pumpWidget(
      MaterialApp(
        home: SocialFeedPage(
          user: 'owner',
          clientFactory: () => MockClient(
            (_) async => http.Response.bytes(
              utf8.encode(
                jsonEncode([
                  for (final type in ['rating', 'review', 'post'])
                    for (final episode in [null, 3]) event(type, episode),
                ]),
              ),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in [
      'Avaliou',
      'Avaliou o episódio 3',
      '@miau publicou uma resenha em Obra',
      '@miau publicou uma resenha do episódio 3 de Obra',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('@miau fez uma publicação em Obra'), findsNothing);
    expect(find.text('@miau comentou o episódio 3 de Obra'), findsNothing);
  });
}
