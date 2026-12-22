import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/miau_awards.dart';
import 'package:miauboxd/miau_award_service.dart';

class _AwardCloud extends MiauCloud {
  _AwardCloud(super.client);
  @override
  String? get userId => 'owner';
  @override
  Future<void> readSession() async {}
  @override
  Future<Map<String, String>> headers({String? expectedUser}) async {
    expect(expectedUser, 'owner');
    return {'authorization': 'Bearer fake'};
  }

  @override
  Future<String> requireAccount({String? expectedUser}) async {
    expect(expectedUser, 'owner');
    return 'owner';
  }
}

void main() {
  test(
    'private suggestions require current owner and never survive a switch',
    () async {
      var changeAccount = false;
      final client = MockClient((request) async {
        expect(request.url.path, endsWith('/miauboxd_award_suggestions'));
        expect(request.url.queryParameters['user_id'], 'eq.owner');
        expect(request.url.queryParameters['category_key'], 'eq.best_film');
        expect(request.url.queryParameters['year'], 'eq.2026');
        expect(request.headers['authorization'], 'Bearer fake');
        if (changeAccount) MiauCloud.localAccountRevision.value++;
        return http.Response(
          '[{"suggested_title":"My film","moderation":"pending"}]',
          200,
        );
      });
      addTearDown(client.close);
      final service = MiauAwardService(_AwardCloud(client));
      final rows = await service.ownSuggestions(2026, AwardCategory.bestFilm);
      expect(rows.single.label, 'Em avaliação');
      changeAccount = true;
      expect(
        await service.ownSuggestions(2026, AwardCategory.bestFilm),
        isEmpty,
      );
    },
  );

  test('server status is authoritative, approved nominee parsed', () {
    final edition = AwardEdition.fromJson({
      'year': 2027,
      'rules': 'Regras',
      'opens_at': '2027-11-01T03:00:00Z',
      'closes_at': '2027-12-16T03:00:00Z',
      'is_open': false,
      'nominees': [
        {
          'work_id': 'a',
          'title': 'A',
          'category': 'best_film',
          'release_year': 2027,
          'poster': null,
        },
      ],
    });
    expect(edition.isOpen, isFalse);
    expect(edition.approvedFor(AwardCategory.bestFilm).single.workId, 'a');
  });
  test('abstention is represented by null, not fabricated nominee', () {
    final receipt = AwardReceipt.fromJson({
      'work_id': null,
      'updated_at': '2027-11-01T03:00:00Z',
    });
    expect(receipt.workId, isNull);
  });

  test('approved slate is synchronously available on re-entry and reused without HTTP', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      expect(request.url.path, endsWith('/rpc/miauboxd_award_current_v3'));
      return http.Response(
        jsonEncode({
          'year': 2027,
          'rules': 'Regras',
          'opens_at': '2027-11-01T03:00:00Z',
          'closes_at': '2027-12-16T03:00:00Z',
          'is_open': false,
          'nominees': [],
        }),
        200,
      );
    });
    addTearDown(client.close);
    final first = MiauAwardService(MiauCloud(client));
    final edition = await first.current(force: true);
    expect(MiauAwardService.cachedEdition, same(edition));
    expect(MiauAwardService.hasFreshEdition, isTrue);
    final second = MiauAwardService(MiauCloud(client));
    expect(await second.current(), same(edition));
    expect(requests, 1);
    await second.current(force: true);
    expect(requests, 2);
  });
}
