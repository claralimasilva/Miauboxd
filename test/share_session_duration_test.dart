import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/share_card.dart';

void main() {
  test('formats manually recorded game duration independently of Steam', () {
    final game = MediaEntry(
      id: 'game',
      title: 'Game',
      kind: MediaKind.game,
      steamMinutes: 600,
    );
    final date = DateTime(2026, 12, 12);
    expect(
      gameSessionDuration(
        game,
        ActivityRecord(date, null, 'Jogou', minutes: 45),
      ),
      '45 min',
    );
    expect(
      gameSessionDuration(
        game,
        ActivityRecord(date, null, 'Jogou', minutes: 90),
      ),
      '1h 30min',
    );
    expect(
      gameSessionDuration(
        game,
        ActivityRecord(date, null, 'Jogou', minutes: 120),
      ),
      '2h',
    );
    expect(
      gameSessionDuration(game, ActivityRecord(date, null, 'Jogou')),
      isNull,
    );
    expect(gameSessionDuration(game, null), isNull);
  });
}
