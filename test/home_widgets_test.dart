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
  test('reading widget uses the most recently active non-private book', () {
    final olderBook = MediaEntry(
      id: 'older',
      title: 'Outro livro',
      kind: MediaKind.book,
      status: MediaStatus.active,
      bookPercent: 31,
      history: [ActivityRecord(DateTime.utc(2026, 12, 12), null, 'Leitura')],
    );
    final privateBook = MediaEntry(
      id: 'private',
      title: 'Não mostrar',
      kind: MediaKind.book,
      status: MediaStatus.active,
      privateReview: true,
      history: [ActivityRecord(DateTime.utc(2026, 12, 20), null, 'Leitura')],
    );
    final book = MediaEntry(
      id: 'latest',
      title: 'Páginas abertas',
      kind: MediaKind.book,
      status: MediaStatus.active,
      bookAuthor: 'Uma autora',
      progress: 62,
      total: 200,
      history: [ActivityRecord(DateTime.utc(2026, 12, 19), null, 'Leitura')],
    );

    final snapshot = homeWidgetSnapshot(
      [olderBook, privateBook, book],
      [],
      theme: 'rose',
    );
    expect(snapshot['reading'], {
      'id': 'latest',
      'title': 'Páginas abertas',
      'author': 'Uma autora',
      'image': '',
      'detail': '31% lido · 62 de 200 páginas',
      'percent': 31,
    });
  });

  test('reading widget does not invent pages or unknown progress', () {
    final book = MediaEntry(
      id: 'book',
      title: 'Sem páginas cadastradas',
      kind: MediaKind.book,
      status: MediaStatus.active,
      bookPercent: 42,
    );
    final unknown = MediaEntry(
      id: 'unknown',
      title: 'Sem progresso conhecido',
      kind: MediaKind.book,
      status: MediaStatus.active,
    );
    final reading =
        homeWidgetSnapshot([book], [], theme: 'rose')['reading'] as Map;
    expect(reading['detail'], '42% lido');
    expect(reading['percent'], 42);
    final open =
        homeWidgetSnapshot([unknown], [], theme: 'rose')['reading'] as Map;
    expect(open['detail'], 'Progresso não registrado');
    expect(open.containsKey('percent'), isFalse);
    expect(homeWidgetSnapshot([], [], theme: 'rose')['reading'], isNull);
  });
}
