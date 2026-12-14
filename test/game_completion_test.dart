import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/game_completion.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('manual completion is independent of achievement progress', () {
    final entry = MediaEntry(
      id: 'g',
      title: 'Game',
      kind: MediaKind.game,
      status: MediaStatus.completed,
      gameHundredPercent: true,
      steamAchievements: 10,
      steamUnlocked: 4,
    );
    final restored = MediaEntry.fromJson(entry.toJson());
    expect(restored.gameHundredPercent, isTrue);
    expect(restored.gamePlatinum, isFalse);
    expect(gameAchievementPercent(restored), 40);
  });

  test('platinum does not imply all trophy sets are complete', () {
    final entry = MediaEntry(
      id: 'p',
      title: 'Game',
      kind: MediaKind.game,
      playStation: {
        'a': const PlayStationGame(
          id: 'a',
          platform: 'PS5',
          platinum: 1,
          progress: 100,
        ),
        'b': const PlayStationGame(id: 'b', platform: 'PS5', progress: 50),
      },
    );
    expect(hasSyncedPlatinum(entry), isTrue);
    expect(gameAchievementPercent(entry), 50);
    expect(entry.status, MediaStatus.planned);
    expect(achievementRarity('Raridade: 2.5% dos jogadores'), 2.5);
    expect(achievementRarity('Oculto'), isNull);
  });
}
