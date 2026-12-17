import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/statistics.dart';
import 'package:miauboxd/profile_summary.dart';
import 'package:miauboxd/miau_rewards.dart';
import 'package:miauboxd/social_library.dart';
import 'package:miauboxd/steam.dart';

void main() {
  test('software preserves its data and status without counting as a game', () {
    final date = DateTime(2026, 12, 16);
    final app = MediaEntry(
      id: 'steam:123',
      title: 'Software',
      kind: MediaKind.game,
      status: MediaStatus.notGame,
      steamAppId: 123,
      steamMinutes: 120,
      history: [ActivityRecord(date, null, 'Jogou', minutes: 120)],
    );
    final restored = decodeLibrary(encodeLibrary([app])).single;
    expect(restored.status, MediaStatus.notGame);
    expect(statusLabel(restored.kind, restored.status), 'Não é um jogo');
    expect(restored.steamMinutes, 120);
    restored.recordActivity(date, gameSession: true);
    expect(restored.status, MediaStatus.notGame);
    expect(restored.history, hasLength(1));
    final updated = mergeSteam(
      [restored],
      [
        MediaEntry(
          id: 'steam:123',
          title: 'Software',
          kind: MediaKind.game,
          status: MediaStatus.active,
          steamAppId: 123,
          steamMinutes: 180,
        ),
      ],
    ).single;
    expect(updated.status, MediaStatus.notGame);
    expect(updated.steamMinutes, 180);
    expect(LibraryStatistics([updated], 2026).playedMinutes, 0);
    expect(StatisticsCache([updated]).forPeriod(2026).playedMinutes, 0);
    expect(ProfileSummary([updated]).manualGameMinutes, 0);
    expect(rewardProgress([updated])[RewardMetric.playedHours], 0);
    expect(socialProjection([updated], {}), isEmpty);
  });
}
