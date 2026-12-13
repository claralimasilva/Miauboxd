import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_backup.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/psn_auth.dart';
import 'package:miauboxd/psn_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('verified aliases survive backup and do not merge remakes', () {
    final first = MediaEntry(
      id: 'tmdb:movie:1',
      title: 'Film',
      kind: MediaKind.film,
      externalIds: ['imdb:tt123'],
    );
    final alias = MediaEntry(
      id: 'imdb:tt123',
      title: 'Film',
      kind: MediaKind.film,
    );
    final remake = MediaEntry(
      id: 'imdb:tt456',
      title: 'Film',
      kind: MediaKind.film,
    );
    final restored = LibraryBackup.decode(LibraryBackup.encode([first])).single;
    expect(sameCatalogWork(restored, alias), isTrue);
    expect(sameCatalogWork(restored, remake), isFalse);
    expect(uniqueCatalogWorks([restored, alias, remake]).length, 2);
  });

  test('batch completion preserves history and avoids duplicate dates', () {
    final entry = MediaEntry(
      id: 'mal:12',
      title: 'Anime',
      kind: MediaKind.anime,
      total: 4,
    );
    final date = DateTime.utc(2026, 12, 1);
    entry.setEpisodeWatched(3, true, at: date);
    entry.markEpisodes([1, 2, 3, 4, 4]);
    expect(entry.status, MediaStatus.completed);
    expect(entry.progress, 4);
    expect(entry.history.single.at, date);
    expect(entry.history.single.episode, 3);
    final restored = LibraryBackup.decode(LibraryBackup.encode([entry])).single;
    expect(restored.watchedEpisodes, {1, 2, 3, 4});
    expect(restored.history.single.at, date);
  });

  test('disconnect invalidates in-flight refresh', () async {
    FlutterSecureStorage.setMockInitialValues({});
    await PsnSession.connect(
      PsnAuthorization('old', 'refresh', DateTime.utc(2000)),
    );
    final started = Completer<void>();
    final response = Completer<http.Response>();
    final client = MockClient((_) {
      started.complete();
      return response.future;
    });
    final pending = PsnSession.access(client);
    await started.future;
    await PsnSession.disconnect();
    response.complete(
      http.Response(
        jsonEncode({
          'access_token': 'new',
          'refresh_token': 'new-refresh',
          'expires_in': 3600,
        }),
        200,
      ),
    );
    expect(await pending, isNull);
    expect(await PsnSession.access(client), isNull);
    client.close();
  });

  testWidgets('achievement filter shows only selected status', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AchievementRows(
            rows: [
              (name: 'First win', unlocked: true, detail: ''),
              (name: 'Final win', unlocked: false, detail: 'Platina'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('First win'), findsOneWidget);
    expect(find.text('Final win'), findsOneWidget);
    await tester.tap(find.text('Bloqueados'));
    await tester.pump();
    expect(find.text('First win'), findsNothing);
    expect(find.text('Final win'), findsOneWidget);
    await tester.tap(find.text('Obtidos'));
    await tester.pump();
    expect(find.text('First win'), findsOneWidget);
    expect(find.text('Final win'), findsNothing);
  });
}
