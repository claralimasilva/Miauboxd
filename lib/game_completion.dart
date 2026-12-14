import 'library.dart';

bool hasSyncedPlatinum(MediaEntry entry) =>
    entry.playStation.values.any((game) => (game.platinum ?? 0) > 0);

int? gameAchievementPercent(MediaEntry entry) {
  if (entry.kind != MediaKind.game) return null;
  final total = entry.steamAchievements;
  final unlocked = entry.steamUnlocked;
  if (total != null && total > 0 && unlocked != null) {
    return (100 * unlocked / total).round().clamp(0, 100).toInt();
  }
  final progress = entry.playStation.values
      .map((game) => game.progress)
      .whereType<int>()
      .toList();
  if (progress.isEmpty) return null;
  // Multiple trophy sets must not be treated as a single completed set.
  return (progress.reduce((a, b) => a < b ? a : b)).clamp(0, 100).toInt();
}

double? achievementRarity(String detail) {
  final match = RegExp(
    r'Raridade: ([0-9]+(?:[.,][0-9]+)?)%',
  ).firstMatch(detail);
  if (match == null) return null;
  final value = double.tryParse(match[1]!.replaceAll(',', '.'));
  return value != null && value >= 0 && value <= 100 ? value : null;
}
