import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/miau_award_result_model.dart';
import 'package:miauboxd/miau_awards.dart';

void main() {
  test('published results preserve ties and empty categories', () {
    final data = AwardPublishedResults.fromJson({
      'year': 2027,
      'published_at': '2027-12-16T03:00:00Z',
      'categories': [
        for (final category in AwardCategory.values.where(
          (c) => c != AwardCategory.bestBook && c != AwardCategory.worstBook,
        ))
          {
            'category': category.key,
            'total': category == AwardCategory.bestFilm ? 2 : 0,
            'nominees': [
              if (category == AwardCategory.bestFilm)
                for (final id in ['a', 'b'])
                  {
                    'work_id': id,
                    'title': id,
                    'votes': 1,
                    'percent': 50,
                    'winner': true,
                  },
            ],
          },
      ],
    });
    expect(data.categories.first.winners.length, 2);
    expect(data.categories.last.winners, isEmpty);
    expect(data.categories.last.total, 0);
  });
}
