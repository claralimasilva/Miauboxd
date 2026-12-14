import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miau_rewards.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('medals unlock once and persist across store instances', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final film = MediaEntry(
      id: 'f',
      title: 'Film',
      kind: MediaKind.film,
      status: MediaStatus.completed,
    );
    expect(
      (await MiauRewardStore(prefs).unlock([film])).map((reward) => reward.id),
      contains('film1'),
    );
    expect(await MiauRewardStore(prefs).unlock([film]), isEmpty);
    expect(MiauRewardStore(prefs).read(), contains('film1'));
  });
  test('annual metrics count only dated records within the period', () {
    final film = MediaEntry(
      id: 'f',
      title: 'Film',
      kind: MediaKind.film,
      status: MediaStatus.completed,
      history: [
        ActivityRecord(
          DateTime(2026, 1, 2),
          null,
          'Filme assistido',
          minutes: 120,
        ),
      ],
    );
    final progress = rewardProgress(
      [film],
      from: DateTime(2026),
      through: DateTime(2027),
    );
    expect(progress[RewardMetric.films], 1);
    expect(progress[RewardMetric.watchedHours], 2);
    expect(progress[RewardMetric.activeDays], 1);
    expect(rewardProgress([film], from: DateTime(2027))[RewardMetric.films], 0);
  });
}
