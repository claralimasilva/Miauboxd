import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/miau_awards.dart';
import 'package:miauboxd/miau_award_service.dart';

void main() {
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

  test(
    'approved slate is synchronously available on re-entry and reused without HTTP',
    () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.url.path, endsWith('/rpc/miauboxd_award_current_v2'));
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
    },
  );
}
