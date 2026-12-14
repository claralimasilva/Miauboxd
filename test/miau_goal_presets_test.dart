import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/miau_rewards.dart';

void main() {
  test(
    'goal suggestions are distinct, positive and supported by the editor',
    () {
      for (final presets in [annualGoalPresets, personalChallengePresets]) {
        expect(presets.length, greaterThanOrEqualTo(5));
        expect(
          presets.map((preset) => preset.title).toSet().length,
          presets.length,
        );
        for (final preset in presets) {
          expect(preset.target, greaterThan(0));
          expect(preset.metric, isNot(RewardMetric.platinum));
          expect([7, 14, 30, 60, 90], contains(preset.days));
        }
      }
    },
  );
}
