import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_backup.dart';

void main() {
  final date = DateTime.utc(2026, 12, 12);

  test('each watched episode is recorded and survives backup', () {
    final entry = MediaEntry(
      id: 'series',
      title: 'Series',
      kind: MediaKind.series,
      status: MediaStatus.active,
      total: 2,
    );
    entry.recordActivity(date);
    entry.recordActivity(date.add(const Duration(days: 1)));
    entry.recordActivity(date);
    expect(entry.history.map((record) => record.episode), [1, 2]);
    expect(entry.status, MediaStatus.completed);
    final restored = LibraryBackup.decode(LibraryBackup.encode([entry])).single;
    expect(restored.history.length, 2);
    expect(restored.history.first.at, date);
  });

  test('playing does not complete a game; completion is a separate event', () {
    final entry = MediaEntry(
      id: 'game',
      title: 'Game',
      kind: MediaKind.game,
      status: MediaStatus.active,
    );
    entry.recordActivity(date, gameSession: true);
    expect(entry.status, MediaStatus.active);
    expect(entry.history.single.label, 'Jogou');
    entry.recordActivity(date);
    expect(entry.status, MediaStatus.completed);
    expect(entry.history.last.label, 'Jogo concluído');
  });

  test('legacy progress does not invent historical viewing dates', () {
    final entry = MediaEntry(
      id: 'old',
      title: 'Old',
      kind: MediaKind.anime,
      progress: 5,
      total: 10,
    );
    final json = entry.toJson()..remove('history');
    final restored = MediaEntry.fromJson(json);
    expect(restored.progress, 5);
    expect(restored.history, isEmpty);
    restored.recordActivity(date);
    expect(restored.history.single.episode, 6);
  });
}
