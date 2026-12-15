part of 'library.dart';

extension _MediaPlaytime on MediaEntry {
  int get manualGameMinutes => kind != MediaKind.game
      ? 0
      : history.fold(0, (sum, record) => sum + (record.minutes ?? 0));

  void capturePlaytime(DateTime at) {
    if (kind != MediaKind.game) return;
    // Index the last record for each source once instead of scanning the
    // entire playtime history separately for every linked platform.
    final latest = <String, PlaytimeSnapshot>{
      for (final row in playtimeSnapshots) row.source: row,
    };
    void capture(String source, int? minutes) {
      if (minutes == null || minutes < 0) return;
      final previous = latest[source];
      if (previous != null && !at.isAfter(previous.at)) return;
      if (previous != null &&
          previous.minutes == minutes &&
          previous.at.toLocal().year == at.toLocal().year &&
          previous.at.toLocal().month == at.toLocal().month &&
          previous.at.toLocal().day == at.toLocal().day) {
        return;
      }
      final snapshot = PlaytimeSnapshot(source, at, minutes);
      playtimeSnapshots.add(snapshot);
      latest[source] = snapshot;
    }

    if (steamAppId != null) capture('Steam:$steamAppId', steamMinutes);
    for (final game in playStation.values) {
      capture('${game.platform}:${game.id}', game.minutes);
    }
  }

}
