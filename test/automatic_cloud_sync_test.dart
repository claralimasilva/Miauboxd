import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/cloud_foreground_refresh.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const uid = 'sync-fixture';
  MediaEntry film(String id, {MediaStatus status = MediaStatus.planned}) =>
      MediaEntry(id: id, title: id, kind: MediaKind.film, status: status);

  Future<SharedPreferences> device() async {
    SharedPreferences.setMockInitialValues({
      cloudAutoKey: true,
      cloudLocalOwnerKey: uid,
    });
    final prefs = await SharedPreferences.getInstance();
    return prefs;
  }

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': uid},
        'access_token': 'fictional-access',
        'refresh_token': 'fictional-refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    });
  });

  test(
    'mobile save with editor open uploads and browser receives latest revision',
    () async {
      var prefs = await device();
      final old = [film('movie')];
      final changed = [film('movie', status: MediaStatus.completed)];
      var revision = 7;
      var server = cloudPayload(old, prefs);
      final baseline = server;
      var uploads = 0;
      final client = MockClient((request) async {
        switch (request.url.path) {
          case '/rest/v1/rpc/miauboxd_books_backup_fetch':
            return http.Response(
              jsonEncode([
                {'revision': revision, 'payload': server},
              ]),
              200,
            );
          case '/rest/v1/rpc/miauboxd_books_backup_upload':
            expect(request.method, 'POST');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['expected_revision'], revision);
            uploads++;
            revision++;
            server = Map<String, dynamic>.from(body['snapshot'] as Map);
            return http.Response(
              jsonEncode([
                {'revision': revision},
              ]),
              200,
            );
          case '/rest/v1/miauboxd_credential_backups':
            expect(request.method, 'GET');
            return http.Response('[]', 200);
          default:
            fail('Unexpected request: ${request.url.path}');
        }
      });
      addTearDown(client.close);
      await recordCloudSync(prefs, uid, revision, baseline);
      await automaticCloudBackup(
        changed,
        prefs,
        client: client,
        deferRemoteApply: true,
      );
      expect(uploads, 1);
      expect(revision, 8);
      expect(validateCloudPayload(server).single.status, MediaStatus.completed);
      expect(prefs.getInt(cloudRevisionKey(uid)), 8);

      // The browser knows the previous revision and has no unsynced changes.
      prefs = await device();
      await recordCloudSync(prefs, uid, 7, baseline);
      List<MediaEntry>? received;
      await automaticCloudBackup(
        old,
        prefs,
        client: client,
        applyRemote: (payload, expectedDigest) async {
          expect(expectedDigest, cloudDigest(baseline));
          received = validateCloudPayload(payload);
          return true;
        },
      );
      expect(received?.single.status, MediaStatus.completed);
      expect(prefs.getInt(cloudRevisionKey(uid)), 8);
      expect(uploads, 1, reason: 'Receiving never overwrites the cloud');
    },
  );

  test(
    'manual sync can recover an identical remote revision without upload',
    () async {
      final prefs = await device();
      await prefs.setBool(cloudAutoKey, false);
      final entries = [film('same')];
      final remote = cloudPayload(entries, prefs);
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.method, 'GET');
        if (request.url.path.endsWith('miauboxd_books_backup_fetch')) {
          return http.Response(
            jsonEncode([
              {'revision': 9, 'payload': remote},
            ]),
            200,
          );
        }
        expect(request.url.path, '/rest/v1/miauboxd_credential_backups');
        return http.Response('[]', 200);
      });
      addTearDown(client.close);
      await automaticCloudBackup(entries, prefs, client: client);
      expect(requests, 0);
      await automaticCloudBackup(entries, prefs, client: client, force: true);
      expect(prefs.getInt(cloudRevisionKey(uid)), 9);
      expect(prefs.getBool(cloudAutoKey), isFalse);
      expect(prefs.getString(cloudStatusKey), 'Biblioteca sincronizada.');
    },
  );

  test(
    'divergent browser and cloud never upload or restore automatically',
    () async {
      final prefs = await device();
      final base = cloudPayload([film('base')], prefs);
      await recordCloudSync(prefs, uid, 7, base);
      final remote = cloudPayload([
        film('base', status: MediaStatus.completed),
      ], prefs);
      var applies = 0;
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.url.path, '/rest/v1/rpc/miauboxd_books_backup_fetch');
        expect(request.method, 'GET');
        return http.Response(
          jsonEncode([
            {'revision': 8, 'payload': remote},
          ]),
          200,
        );
      });
      addTearDown(client.close);
      await automaticCloudBackup(
        [film('base', status: MediaStatus.active)],
        prefs,
        client: client,
        force: true,
        applyRemote: (_, _) async {
          applies++;
          return true;
        },
      );
      expect(applies, 0);
      expect(requests, 1);
      expect(prefs.getInt(cloudRevisionKey(uid)), 7);
      expect(prefs.getString(cloudStatusKey), contains('Mesclar dispositivos'));
    },
  );

  test(
    'different works changed on two devices merge using the confirmed base',
    () async {
      final prefs = await device();
      final base = cloudPayload([film('a'), film('b')], prefs);
      await recordCloudSync(prefs, uid, 7, base);
      final remote = cloudPayload([
        film('a'),
        film('b', status: MediaStatus.completed),
      ], prefs);
      var uploads = 0;
      List<MediaEntry>? received;
      final client = MockClient((request) async {
        switch (request.url.path) {
          case '/rest/v1/rpc/miauboxd_books_backup_fetch':
            return http.Response(
              jsonEncode([
                {'revision': 8, 'payload': remote},
              ]),
              200,
            );
          case '/rest/v1/rpc/miauboxd_books_backup_upload':
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['expected_revision'], 8);
            final merged = validateCloudPayload(
              Map<String, dynamic>.from(body['snapshot'] as Map),
            );
            expect(merged.map((e) => e.status).toList(), [
              MediaStatus.completed,
              MediaStatus.completed,
            ]);
            uploads++;
            return http.Response('[{"revision":9}]', 200);
          case '/rest/v1/miauboxd_credential_backups':
            return http.Response('[]', 200);
          default:
            fail('Unexpected request: ${request.url.path}');
        }
      });
      addTearDown(client.close);
      final local = [film('a', status: MediaStatus.completed), film('b')];
      await automaticCloudBackup(
        local,
        prefs,
        client: client,
        deferRemoteApply: true,
        applyRemote: (_, _) async {
          fail('An open editor must not receive remote changes');
        },
      );
      expect(uploads, 0);
      expect(prefs.getInt(cloudRevisionKey(uid)), 7);
      expect(prefs.getString(cloudStatusKey), contains('feche a ficha'));
      await automaticCloudBackup(
        local,
        prefs,
        client: client,
        applyRemote: (payload, digest) async {
          expect(digest, cloudDigest(cloudPayload(local, prefs)));
          received = validateCloudPayload(payload);
          return true;
        },
      );
      expect(uploads, 1);
      expect(received?.map((e) => e.status).toList(), [
        MediaStatus.completed,
        MediaStatus.completed,
      ]);
      expect(prefs.getInt(cloudRevisionKey(uid)), 9);
    },
  );

  test('idle checks use only the small owner-scoped revision row', () async {
    final prefs = await device();
    final entries = [film('same')];
    await recordCloudSync(prefs, uid, 7, cloudPayload(entries, prefs));
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      expect(request.method, 'GET');
      expect(request.url.path, '/rest/v1/miau_backups');
      expect(request.url.queryParameters, {
        'user_id': 'eq.$uid',
        'app_id': 'eq.miauboxd',
        'select': 'revision',
      });
      return http.Response('[{"revision":7}]', 200);
    });
    addTearDown(client.close);
    await automaticCloudBackup(
      entries,
      prefs,
      client: client,
      revisionCheckFirst: true,
    );
    expect(requests, 1);
    expect(prefs.getInt(cloudRevisionKey(uid)), 7);
  });

  test(
    'foreground receives a new comic before game integration starts',
    () async {
      final prefs = await device();
      final entries = [film('same')];
      await recordCloudSync(prefs, uid, 7, cloudPayload(entries, prefs));
      final newWork = MediaEntry(
        id: 'native-new-comic',
        incarnationId: '40000000-0000-4000-8000-000000000001',
        title: 'Quadrinho vinculado',
        kind: MediaKind.book,
        platforms: const ['Quadrinhos'],
        status: MediaStatus.active,
      );
      final remote = cloudPayload([...entries, newWork], prefs);
      final calls = <String>[];
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        if (request.url.path == '/rest/v1/miau_backups') {
          calls.add('revision');
          expect(request.url.queryParameters, {
            'user_id': 'eq.$uid',
            'app_id': 'eq.miauboxd',
            'select': 'revision',
          });
          return http.Response('[{"revision":8}]', 200);
        }
        if (request.url.path == '/rest/v1/rpc/miauboxd_books_backup_fetch') {
          calls.add('snapshot');
          return http.Response(
            jsonEncode([
              {'revision': 8, 'payload': remote},
            ]),
            200,
          );
        }
        if (request.url.path.endsWith('miauboxd_credential_backups')) {
          return http.Response('[]', 200);
        }
        fail('Unexpected request: ${request.url.path}');
      });
      addTearDown(client.close);
      final foreground = ForegroundCloudRefresh();
      List<MediaEntry>? received;
      Future<void> request() => foreground.request(
        key: (1, 1),
        current: () => true,
        canCheck: () => !cloudOperationBusy,
        check: () => automaticCloudBackup(
          entries,
          prefs,
          client: client,
          revisionCheckFirst: true,
          applyRemote: (payload, _) async {
            calls.add('apply');
            received = validateCloudPayload(payload);
            return true;
          },
        ),
        defer: () => fail('Unexpected deferral'),
        startIntegrations: () {
          expect(received?.any((entry) => entry.id == newWork.id), isTrue);
          calls.add('games');
        },
      );
      await Future.wait([request(), request()]);
      expect(calls, ['revision', 'snapshot', 'apply', 'games']);
      expect(prefs.getInt(cloudRevisionKey(uid)), 8);
    },
  );

  test(
    'stale foreground account generation cannot apply a new snapshot',
    () async {
      final prefs = await device();
      final entries = [film('same')];
      await recordCloudSync(prefs, uid, 7, cloudPayload(entries, prefs));
      final requested = Completer<void>();
      final response = Completer<http.Response>();
      final client = MockClient((request) async {
        expect(request.url.path, '/rest/v1/miau_backups');
        requested.complete();
        return response.future;
      });
      addTearDown(client.close);
      final foreground = ForegroundCloudRefresh();
      final revision = MiauCloud.localAccountRevision.value;
      bool current() => MiauCloud.localAccountRevision.value == revision;
      final sync = foreground.request(
        key: (1, revision),
        current: current,
        canCheck: () => true,
        check: () => automaticCloudBackup(
          entries,
          prefs,
          client: client,
          revisionCheckFirst: true,
          canContinue: current,
          applyRemote: (_, _) async => fail('Stale account must not apply'),
        ),
        defer: () => fail('Unexpected deferral'),
        startIntegrations: () =>
            fail('Stale account must not start integrations'),
      );
      await requested.future;
      MiauCloud.localAccountRevision.value++;
      response.complete(http.Response('[{"revision":8}]', 200));
      await sync;
      expect(prefs.getInt(cloudRevisionKey(uid)), 7);
    },
  );

  test(
    'confirmed existing accounts default to sync; explicit opt-out wins',
    () async {
      final prefs = await device();
      await prefs.remove(cloudAutoKey);
      expect(cloudAutomaticEnabled(prefs), isFalse);
      await recordCloudSync(prefs, uid, 7, cloudPayload([film('same')], prefs));
      expect(cloudAutomaticEnabled(prefs), isTrue);
      await prefs.setBool(cloudAutoKey, false);
      expect(cloudAutomaticEnabled(prefs), isFalse);
    },
  );

  test(
    'a clean device can defer incoming changes and retry after closing details',
    () async {
      final prefs = await device();
      final local = [film('movie')];
      final old = cloudPayload(local, prefs);
      await recordCloudSync(prefs, uid, 7, old);
      final remote = cloudPayload([
        film('movie', status: MediaStatus.completed),
      ], prefs);
      var requests = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('miauboxd_credential_backups')) {
          return http.Response('[]', 200);
        }
        expect(request.method, 'GET');
        expect(request.url.path, '/rest/v1/rpc/miauboxd_books_backup_fetch');
        requests++;
        return http.Response(
          jsonEncode([
            {'revision': 8, 'payload': remote},
          ]),
          200,
        );
      });
      addTearDown(client.close);
      await automaticCloudBackup(
        local,
        prefs,
        client: client,
        applyRemote: (_, _) async => false,
      );
      expect(prefs.getInt(cloudRevisionKey(uid)), 7);
      expect(
        prefs.getString(cloudStatusKey),
        startsWith('Sincronização pendente'),
      );
      await automaticCloudBackup(
        local,
        prefs,
        client: client,
        applyRemote: (payload, digest) async {
          expect(digest, cloudDigest(old));
          expect(
            validateCloudPayload(payload).single.status,
            MediaStatus.completed,
          );
          return true;
        },
      );
      expect(requests, 2);
      expect(prefs.getInt(cloudRevisionKey(uid)), 8);
    },
  );
  test('explicit first login retries create-only after transport failure; opt-out and conflict stop it', () async {
    final prefs = await device();
    await prefs.remove(cloudAutoKey);
    expect(cloudAutomaticEnabled(prefs), isFalse);
    expect(await markFirstCloudBackupPending(prefs, uid), isTrue);
    expect(cloudAutomaticEnabled(prefs), isTrue);
    final entries = [film('first')];
    var failTransport = true, fetches = 0, uploads = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('miauboxd_books_backup_fetch')) {
        fetches++;
        return http.Response(
          failTransport ? '{}' : '[]',
          failTransport ? 503 : 200,
        );
      }
      if (request.url.path.endsWith('miauboxd_books_backup_upload')) {
        uploads++;
        final body = jsonDecode(request.body) as Map;
        expect(body['expected_revision'], isNull);
        expect(
          cloudDigest(Map<String, dynamic>.from(body['snapshot'] as Map)),
          cloudDigest(cloudPayload(entries, prefs)),
        );
        return http.Response('[{"revision":1}]', 200);
      }
      if (request.url.path.endsWith('miauboxd_credential_backups')) {
        return http.Response('[]', 200);
      }
      fail('unexpected request');
    });
    addTearDown(client.close);
    await automaticCloudBackup(entries, prefs, client: client);
    expect(fetches, 1);
    expect(uploads, 0);
    expect(prefs.getBool(cloudFirstPendingKey(uid)), isTrue);
    expect(cloudRetryDue(prefs, uid), isFalse);
    failTransport = false;
    await automaticCloudBackup(entries, prefs, client: client);
    expect(fetches, 1, reason: 'No retry before backoff');
    await prefs.setInt(cloudRetryAtKey(uid), 0);
    await prefs.setBool(cloudAutoKey, false);
    await automaticCloudBackup(entries, prefs, client: client);
    expect(fetches, 1, reason: 'Opt-out wins');
    await prefs.remove(cloudAutoKey);
    await automaticCloudBackup(entries, prefs, client: client);
    expect(uploads, 1);
    expect(prefs.getInt(cloudRevisionKey(uid)), 1);
    expect(prefs.getBool(cloudFirstPendingKey(uid)), isNull);
    expect(prefs.getInt(cloudRetryAtKey(uid)), isNull);
  });

  test('first-backup retry never overwrites a divergent remote or copies another owner', () async {
    final prefs = await device();
    final local = [film('local')],
        remote = cloudPayload([film('remote')], prefs);
    await markFirstCloudBackupPending(prefs, uid);
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.method, 'GET');
      expect(request.url.path, '/rest/v1/rpc/miauboxd_books_backup_fetch');
      return http.Response(
        jsonEncode([
          {'revision': 2, 'payload': remote},
        ]),
        200,
      );
    });
    addTearDown(client.close);
    await automaticCloudBackup(local, prefs, client: client);
    expect(cloudNeedsDecision(prefs, uid), isTrue);
    await automaticCloudBackup(local, prefs, client: client);
    expect(calls, 1, reason: 'Conflict requires explicit choice');
    await prefs.setString(cloudLocalOwnerKey, 'another-owner');
    expect(await markFirstCloudBackupPending(prefs, uid), isFalse);
    await automaticCloudBackup(local, prefs, client: client, force: true);
    expect(calls, 1);
  });

  test('credential failure does not invalidate confirmed library; retries only after backoff', () async {
    final prefs = await device();
    final entries = [film('same')];
    final remote = cloudPayload(entries, prefs);
    var credentialFetches = 0, libraryFetches = 0, revisionFetches = 0;
    var credentialFail = true;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('miauboxd_books_backup_fetch')) {
        libraryFetches++;
        return http.Response(
          jsonEncode([
            {'revision': 7, 'payload': remote},
          ]),
          200,
        );
      }
      if (request.url.path == '/rest/v1/miau_backups') {
        revisionFetches++;
        return http.Response('[{"revision":7}]', 200);
      }
      if (request.url.path.endsWith('miauboxd_credential_backups')) {
        credentialFetches++;
        return http.Response(
          credentialFail ? '{}' : '[]',
          credentialFail ? 503 : 200,
        );
      }
      fail('unexpected request');
    });
    addTearDown(client.close);
    await automaticCloudBackup(entries, prefs, client: client);
    expect(prefs.getInt(cloudRevisionKey(uid)), 7);
    expect(prefs.getString(cloudStatusKey), 'Biblioteca sincronizada.');
    expect(
      prefs.getString(cloudCredentialStatusKey(uid)),
      contains('pendentes'),
    );
    expect(cloudRetryDue(prefs, uid, credentials: true), isFalse);
    await automaticCloudBackup(
      entries,
      prefs,
      client: client,
      revisionCheckFirst: true,
    );
    expect(credentialFetches, 1);
    await prefs.setInt(cloudRetryAtKey(uid, credentials: true), 0);
    credentialFail = false;
    await automaticCloudBackup(
      entries,
      prefs,
      client: client,
      revisionCheckFirst: true,
    );
    expect(credentialFetches, 2);
    expect(libraryFetches, 1);
    expect(revisionFetches, 2);
    expect(prefs.getString(cloudCredentialStatusKey(uid)), isNull);
    expect(prefs.getString(cloudStatusKey), 'Biblioteca sincronizada.');
  });

  test(
    'background or opt-out during first fetch does not begin upload',
    () async {
      final prefs = await device();
      await markFirstCloudBackupPending(prefs, uid);
      bool active = true;
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.method, 'GET');
        active = false;
        return http.Response('[]', 200);
      });
      addTearDown(client.close);
      await automaticCloudBackup(
        [film('first')],
        prefs,
        client: client,
        canContinue: () => active,
      );
      expect(calls, 1);
      expect(prefs.getBool(cloudFirstPendingKey(uid)), isTrue);
      expect(prefs.getInt(cloudRevisionKey(uid)), isNull);
    },
  );
}
