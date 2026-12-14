import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/home_widgets.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/releases.dart';

void main() {
  test('widget snapshot separates active episodes and game achievements', () {
    final series = MediaEntry(
      id: 's',
      title: 'Series',
      kind: MediaKind.series,
      status: MediaStatus.active,
      total: 10,
      progress: 3,
    );
    final game = MediaEntry(
      id: 'g',
      title: 'Game',
      kind: MediaKind.game,
      steamUnlocked: 4,
      steamAchievements: 10,
    );
    final release = EpisodeRelease(
      entryId: 's',
      title: 'Series',
      episode: 'Episode 4',
      at: DateTime.utc(2026, 12, 15),
      exactTime: true,
    );
    final snapshot = homeWidgetSnapshot(
      [series, game],
      [release],
      theme: 'mint',
    );
    expect(snapshot['theme'], 'mint');
    expect((snapshot['episode'] as List).single['detail'], 'Episódio 4');
    expect((snapshot['week'] as List).single['id'], 's');
    expect((snapshot['progress'] as List).first['percent'], 30);
    expect((snapshot['achievements'] as List).single['percent'], 40);
  });
}
