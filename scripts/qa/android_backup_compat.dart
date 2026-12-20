import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

const actorId = 'cafe0000-0000-4000-8000-000000000001';
const stage = String.fromEnvironment('COMPAT_STAGE');
const jwt = String.fromEnvironment('COMPAT_JWT');

class FixtureClient extends http.BaseClient {
  final _http = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    const allowed = {
      '/rest/v1/miau_backups',
      '/rest/v1/rpc/miauboxd_books_backup_fetch',
      '/rest/v1/rpc/miauboxd_books_backup_upload',
    };
    if (!allowed.contains(path)) {
      throw StateError('Unexpected route in isolated backup test: $path');
    }
    final route = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: 13000,
      path: path.substring('/rest/v1'.length),
      query: request.url.hasQuery ? request.url.query : null,
    );
    final redirected = http.Request(request.method, route)
      ..followRedirects = false
      ..headers.addAll(request.headers)
      ..bodyBytes = await request.finalize().toBytes();
    redirected.headers.removeWhere((key, _) => key.toLowerCase() == 'apikey');
    return _http.send(redirected);
  }

  @override
  void close() => _http.close();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('backup compatibility on Android: $stage', (tester) async {
    expect(jwt, isNotEmpty);
    final client = FixtureClient();
    addTearDown(client.close);
    final cloud = MiauCloud(client);
    final prefs = await SharedPreferences.getInstance();
    const storage = FlutterSecureStorage();
    await storage.write(
      key: MiauCloud.sessionKey,
      value: jsonEncode({
        'user': {'id': actorId},
        'access_token': jwt,
        'refresh_token': 'isolated-fixture-only',
        'local_expiry': DateTime.now()
            .add(const Duration(minutes: 30))
            .millisecondsSinceEpoch,
      }),
    );

    if (stage == 'new-write') {
      expect(await cloud.fetch(expectedUser: actorId), isNull);
      final book = MediaEntry(
        id: 'synthetic-book',
        title: 'Livro fictício',
        kind: MediaKind.values.byName('book'),
        progress: 42,
        total: 120,
      );
      final film = MediaEntry(
        id: 'synthetic-film',
        title: 'Filme antes',
        kind: MediaKind.film,
      );
      await cloud.upload(
        cloudPayload([film, book], prefs),
        expectedRevision: null,
        expectedUser: actorId,
      );
    } else if (stage == 'old-sync') {
      final snapshot = (await cloud.fetch(expectedUser: actorId))!;
      final entries = validateCloudPayload(snapshot.payload);
      expect(entries.map((entry) => entry.id), ['synthetic-film']);
      final film = MediaEntry(
        id: 'synthetic-film',
        title: 'Filme alterado pelo APK antigo',
        kind: MediaKind.film,
      );
      await cloud.upload(
        cloudPayload([film], prefs),
        expectedRevision: snapshot.revision,
        expectedUser: actorId,
      );
    } else if (stage == 'new-read') {
      final snapshot = (await cloud.fetch(expectedUser: actorId))!;
      final entries = validateCloudPayload(snapshot.payload);
      final book = entries.singleWhere((entry) => entry.id == 'synthetic-book');
      final film = entries.singleWhere((entry) => entry.id == 'synthetic-film');
      expect(book.kind.name, 'book');
      expect(book.title, 'Livro fictício');
      expect(book.progress, 42);
      expect(book.total, 120);
      expect(film.title, 'Filme alterado pelo APK antigo');
    } else {
      fail('Unknown compatibility stage: $stage');
    }
  });
}
