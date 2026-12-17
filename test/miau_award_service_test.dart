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
}
