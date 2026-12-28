import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/artist_catalog.dart';
import 'package:miauboxd/artist_favorites.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/cloud_digest_cache.dart';
import 'package:miauboxd/cloud_sync_store.dart';
import 'package:miauboxd/discover_hidden.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/personal_book_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const uid = 'digest-fixture';

MediaEntry work(String id, {MediaKind kind = MediaKind.film}) => MediaEntry(
  id: id,
  title: id,
  kind: kind,
  total: kind == MediaKind.film ? 1 : 10,
  // Growable copies: the defaults are constants.
  externalIds: ['x'],
  comicCatalogTitles: ['Título original'],
  genres: ['Drama'],
  platforms: ['Fictícia'],
  bookCharacters: ['Personagem'],
  bookImportDetails: {'a': 'b'},
);

/// Every value of a work that can change without replacing the object.
final edits = <String, void Function(MediaEntry)>{
  'incarnationId': (e) => e.ensureIncarnationId(),
  'status': (e) => e.status = MediaStatus.dropped,
  'total': (e) => e.total++,
  'progress': (e) => e.progress++,
  'bookPercent': (e) => e.setBookProgressPercent(40),
  'rating': (e) => e.rating = 4,
  'review': (e) => e.review = 'texto',
  'privateReview': (e) => e.privateReview = true,
  'privateEpisodeReviews': (e) => e.privateEpisodeReviews.add(1),
  'favorite': (e) => e.favorite = true,
  'gameStoryPercent': (e) => e.gameStoryPercent = 10,
  'gameHundredPercent': (e) => e.gameHundredPercent = true,
  'gamePlatinum': (e) => e.gamePlatinum = true,
  'steamAppId': (e) => e.steamAppId = 1,
  'steamMinutes': (e) => e.steamMinutes = 1,
  'steamUnlocked': (e) => e.steamUnlocked = 1,
  'steamAchievements': (e) => e.steamAchievements = 1,
  'steamLastPlayed': (e) => e.steamLastPlayed = DateTime.utc(2026),
  'externalIds': (e) => e.externalIds.add('y'),
  'comicCatalogTitles': (e) => e.comicCatalogTitles.add('Outro título'),
  'genres': (e) => e.genres[0] = 'Comédia',
  'platforms': (e) => e.platforms.clear(),
  'bookCharacters': (e) => e.bookCharacters.add('Outro'),
  'bookImportDetails': (e) => e.bookImportDetails['a'] = 'c',
  'history': (e) =>
      e.history.add(ActivityRecord(DateTime.utc(2026), null, 'Visto')),
  'playtimeSnapshots': (e) =>
      e.playtimeSnapshots.add(PlaytimeSnapshot('steam', DateTime.utc(2026), 5)),
  'watchedEpisodes': (e) => e.watchedEpisodes.add(7),
  'favoriteEpisodes': (e) => e.favoriteEpisodes.add(2),
  'playStation': (e) =>
      e.playStation['p'] = const PlayStationGame(id: 'p', platform: 'PS5'),
  'subRatings': (e) => e.subRatings['episode:1'] = 3,
  'subReviews': (e) => e.subReviews['episode:1'] = 'texto',
  'subEmotions': (e) => e.subEmotions['episode:1'] = 'feliz',
};

class Server {
  Map<String, dynamic>? payload;
  int revision = 0, uploads = 0, checks = 0;
  Future<void> Function()? onCheck;

  late final client = MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('backup_fetch')) {
      return http.Response(
        jsonEncode([
          {'revision': revision, 'payload': payload},
        ]),
        200,
      );
    }
    if (path.endsWith('backup_upload')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (body['expected_revision'] != revision) {
        return http.Response('{}', 409);
      }
      payload = body['snapshot'] as Map<String, dynamic>;
      revision++;
      uploads++;
      return http.Response('[{"revision":$revision}]', 200);
    }
    if (path == '/rest/v1/miau_backups') {
      checks++;
      await onCheck?.call();
      return http.Response('[{"revision":$revision}]', 200);
    }
    return http.Response('[]', 200);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory temp;

  setUp(() async {
    CloudDigestCache.clear();
    CloudDigestCache.calculations = 0;
    temp = await Directory.systemTemp.createTemp('miau-digest');
    await CloudSyncStore.configure(
      factory: databaseFactoryFfi,
      path: '${temp.path}/sync.db',
    );
  });
  tearDown(() async {
    await CloudSyncStore.configure();
    await temp.delete(recursive: true);
  });

  String read(List<MediaEntry> entries, [Map<String, dynamic>? preferences]) {
    final payload = {
      'library': {'entries': entries.map((e) => e.toJson()).toList()},
      'preferences': preferences ?? <String, dynamic>{},
    };
    return CloudDigestCache.read(
      entries,
      preferences ?? {},
      () => cloudDigest(payload),
    );
  }

  /// The digest must always be the one a new calculation gives.
  String fresh(List<MediaEntry> entries) => cloudDigest({
    'library': {'entries': entries.map((e) => e.toJson()).toList()},
    'preferences': <String, dynamic>{},
  });

  test('editing any value in place is noticed', () {
    for (final kind in [MediaKind.book, MediaKind.game, MediaKind.series]) {
      for (final MapEntry(key: name, value: edit) in edits.entries) {
        final entries = [work('a'), work('b', kind: kind), work('c')];
        read(entries);
        edit(entries[1]);
        expect(read(entries), fresh(entries), reason: '$kind $name');
        final before = CloudDigestCache.calculations;
        expect(read(List.of(entries)), fresh(entries));
        expect(CloudDigestCache.calculations, before, reason: 'sem mudança');
      }
    }
  });

  test('persisting an incarnation invalidates the cached legacy digest', () {
    final entry = work('a');
    final before = read([entry]);
    expect(entry.toJson(), isNot(contains(incarnationIdKey)));
    final count = CloudDigestCache.calculations;

    entry.ensureIncarnationId();
    final identity = entry.incarnationId;
    expect(identity, isNotNull);
    expect(entry.toJson()[incarnationIdKey], identity);
    final after = read([entry]);
    expect(after, fresh([entry]));
    expect(after, isNot(before));
    expect(CloudDigestCache.calculations, count + 1);

    entry.ensureIncarnationId();
    expect(entry.incarnationId, identity);
    expect(read([entry]), after);
    expect(CloudDigestCache.calculations, count + 1);
  });

  test('every mutable field of a work is covered', () {
    // A new field must be compared too, or an edit would never be sent.
    final source = File('lib/library.dart').readAsStringSync();
    final body = source.substring(
      source.indexOf('  final String id;'),
      source.indexOf('  int get manualGameMinutes'),
    );
    final mutable = {
      for (final match in RegExp(
        r'^  (final )?([A-Za-z]+(?:<[^;=]*>)?\??) (_?\w+);',
        multiLine: true,
      ).allMatches(body))
        if (match[1] == null || RegExp('^(List|Set|Map)<').hasMatch(match[2]!))
          match[3]!.replaceFirst('_', ''),
    };
    expect(mutable, edits.keys.toSet());
  });

  test('replacing, adding, removing and reordering works is noticed', () {
    final a = work('a'), b = work('b');
    for (final (before, after) in [
      ([a, b], [a]),
      ([a], [a, b]),
      ([a, b], [b, a]),
      ([a], [MediaEntry.fromJson(a.toJson()..['title'] = 'novo')]),
      ([a], <MediaEntry>[]),
    ]) {
      read(before);
      expect(read(after), fresh(after));
    }
  });

  group('automatic sync', () {
    late SharedPreferences prefs;
    late Server server;
    late List<MediaEntry> items;

    void signIn(String user) => FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': user},
        'access_token': 'fictional-access',
        'refresh_token': 'fictional-refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    });

    setUp(() async {
      signIn(uid);
      SharedPreferences.setMockInitialValues({
        cloudAutoKey: true,
        cloudLocalOwnerKey: uid,
      });
      prefs = await SharedPreferences.getInstance();
      items = [work('a'), work('b')];
      server = Server()
        ..payload = cloudPayload(items, prefs)
        ..revision = 1;
      await recordCloudSync(prefs, uid, 1, server.payload!);
    });

    /// What the 30-second timer runs, with a new list each time.
    Future<void> poll() => automaticCloudBackup(
      List.of(items),
      prefs,
      client: server.client,
      revisionCheckFirst: true,
      applyRemote: (payload, digest) async {
        if (cloudDigest(cloudPayload(items, prefs)) != digest) return false;
        items = validateCloudPayload(payload);
        await restoreCloudExtras(payload, prefs);
        return true;
      },
    );

    Future<void> expectSent(String reason) async {
      final uploads = server.uploads;
      await poll();
      expect(server.uploads, uploads + 1, reason: reason);
      expect(
        cloudDigest(server.payload!),
        cloudDigest(cloudPayload(items, prefs)),
        reason: reason,
      );
    }

    test('checks without changes calculate nothing again', () async {
      await poll();
      expect(CloudDigestCache.calculations, 1);
      for (var i = 0; i < 20; i++) {
        await poll();
      }
      expect(server.checks, 21);
      expect(CloudDigestCache.calculations, 1);
      expect(server.uploads, 0);
    });

    test('an edit right after a check is sent, in place or not', () async {
      await poll();
      items = [MediaEntry.fromJson(items[0].toJson())..rating = 4, items[1]];
      await expectSent('obra trocada');
      await poll();
      items[1].review = 'texto';
      await expectSent('obra editada');
      items = [...items, work('c')];
      await expectSent('obra nova');
      items = items.sublist(1);
      await expectSent('obra excluída');
    });

    test('each synced preference is noticed', () async {
      const day = '2026-01-01T00:00:00.000Z';
      final values = <String, Object>{
        'media_collections_v1': jsonEncode([
          {'id': 'c', 'title': 'Coleção', 'ids': <String>[]},
        ]),
        'miau_goals_v1': '[]',
        'miau_rewards_unlocked_v1': jsonEncode({'first': day}),
        discoverHiddenKey: jsonEncode([
          HiddenDiscoverWork.fromEntry(work('tmdb:movie:1')).toJson(),
        ]),
        artistFavoritesKey: jsonEncode([
          const ArtistFavorite(
            ArtistCredit(
              id: 'tmdb:person:1',
              name: 'Artista',
              role: ArtistRole.actor,
            ),
          ).toJson(),
        ]),
        'miau_completed_goals_v1': ['meta'],
        'library_pinned_ids': ['a'],
        personalBookCatalogKey: 'https://example.com/opds',
      };
      expect(values.keys.toSet(), cloudPreferenceKeys.toSet());
      for (final MapEntry(:key, :value) in values.entries) {
        await poll();
        if (value is String) {
          await prefs.setString(key, value);
        } else {
          await prefs.setStringList(key, value as List<String>);
        }
        await expectSent(key);
      }
      await prefs.setStringList('library_pinned_ids', ['b']);
      await expectSent('mesma quantidade, outro item');
    });

    test('a change during the check is sent by the next one', () async {
      await poll();
      server.onCheck = () async {
        server.onCheck = null;
        items[0].rating = 5;
        await prefs.setStringList('library_pinned_ids', ['a']);
      };
      await poll();
      expect(server.uploads, 0);
      await expectSent('gravação durante a verificação');
    });

    test('a change by another tab is noticed once it is read', () async {
      await poll();
      // Another tab writes to the browser storage behind this instance.
      SharedPreferences.setMockInitialValues({
        for (final key in prefs.getKeys()) key: prefs.get(key)!,
        'library_pinned_ids': ['b'],
      });
      await prefs.reload();
      final calculations = CloudDigestCache.calculations;
      prefs = await SharedPreferences.getInstance();
      await expectSent('outra aba');
      expect(CloudDigestCache.calculations, greaterThan(calculations));
    });

    test('a received copy replaces the saved digest', () async {
      await poll();
      final other = MediaEntry.fromJson(items[0].toJson())..rating = 3;
      server.payload = jsonDecode(
        jsonEncode(cloudPayload([other, items[1]], prefs)),
      ) as Map<String, dynamic>;
      server.revision++;
      await poll();
      expect(items.first.rating, 3);
      await poll();
      final calculations = CloudDigestCache.calculations;
      await poll();
      expect(CloudDigestCache.calculations, calculations);
      expect(server.uploads, 0);
      items[0].rating = 2;
      await expectSent('edição depois de receber');
    });

    test('signing out forgets it, and another account is not sent', () async {
      await poll();
      await clearAccountPreferences(prefs);
      items = [];
      signIn('other-fixture');
      await prefs.setBool(cloudAutoKey, true);
      await prefs.setString(cloudLocalOwnerKey, 'other-fixture');
      final uploads = server.uploads, before = CloudDigestCache.calculations;
      await poll();
      expect(CloudDigestCache.calculations, before + 1);
      expect(server.uploads, uploads);
    });
  });
}
