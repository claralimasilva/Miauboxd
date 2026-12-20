import 'package:flutter_test/flutter_test.dart';

import 'package:miauboxd/artist_catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miau_year.dart';
import 'package:miauboxd/statistics.dart';

void main() {
  test('counts dated book completions once and excludes private fanfics', () {
    final completed = ActivityRecord(DateTime(2026, 11, 3), null, 'Livro lido');
    final book = MediaEntry(
      id: 'book',
      title: 'Livro teste',
      kind: MediaKind.book,
      history: [
        completed,
        completed,
        ActivityRecord(
          DateTime(2026, 11, 8),
          null,
          'Progresso de leitura',
          minutes: 25,
        ),
      ],
    );
    final inProgress = MediaEntry(
      id: 'in-progress',
      title: 'Em andamento',
      kind: MediaKind.book,
      status: MediaStatus.completed,
      history: [
        ActivityRecord(DateTime(2026, 11, 4), null, 'Progresso de leitura'),
      ],
    );
    final fanfic = MediaEntry(
      id: 'private',
      title: 'Segredo fictício',
      kind: MediaKind.book,
      bookFanfic: true,
      rating: 5,
      favorite: true,
      history: [completed],
    );
    final entries = [book, inProgress, fanfic];
    final data = MiauYear(entries, 2026, now: DateTime(2027));
    expect(data.worksByKind[MediaKind.book], 2);
    expect(data.stats.completedBooks, 1);
    expect(data.stats.completedBooksLabel, '1 livro lido');
    expect(data.stats.readingMinutes, 25);
    expect(data.stats.watchedMinutes, 0);
    expect(data.favorites, isEmpty);
    expect(data.topRated, isEmpty);
    final november = StatisticsCache(entries).forPeriod(2026, month: 11);
    expect(november.totalWorks, 2);
    expect(november.completedBooks, 1);
  });

  test('partial edition excludes future dates and compares same dates', () {
    final item = MediaEntry(
      id: 'movie',
      title: 'Filme',
      kind: MediaKind.film,
      history: [
        ActivityRecord(DateTime(2026, 12, 10), null, 'Assistiu', minutes: 90),
        ActivityRecord(DateTime(2026, 12, 18), null, 'Assistiu', minutes: 90),
        ActivityRecord(DateTime(2025, 12, 10), null, 'Assistiu'),
        ActivityRecord(DateTime(2025, 12, 18), null, 'Assistiu'),
      ],
    );
    final data = MiauYear([item], 2026, now: DateTime(2026, 12, 17));
    expect(data.partial, isTrue);
    expect(data.stats.activities, 1);
    expect(data.stats.watchedMinutes, 90);
    expect(data.previous.activities, 1);
    expect(data.totalWorks, 1);
  });

  test('annual streak stays in year and duplicate events count once', () {
    final record = ActivityRecord(DateTime(2026, 1, 1), 1, 'Episódio');
    final item = MediaEntry(
      id: 'series',
      title: 'Série',
      kind: MediaKind.series,
      history: [
        ActivityRecord(DateTime(2025, 12, 31), 1, 'Episódio'),
        record,
        record,
        ActivityRecord(DateTime(2026, 1, 2), 2, 'Episódio'),
      ],
    );
    final data = MiauYear([item], 2026, now: DateTime(2027));
    expect(data.partial, isFalse);
    expect(data.longestStreak, 2);
    expect(data.activeDays, 2);
    expect(data.stats.episodes, 2);
    expect(data.stats.unknownDuration, 2);
  });

  test('manual and synchronized hours remain separate; software excluded', () {
    final game = MediaEntry(
      id: 'game',
      title: 'Jogo',
      kind: MediaKind.game,
      history: [
        ActivityRecord(DateTime(2026, 3, 2), null, 'Jogou', minutes: 30),
      ],
      playtimeSnapshots: [
        PlaytimeSnapshot('Steam:1', DateTime(2026, 3, 1), 100),
        PlaytimeSnapshot('Steam:1', DateTime(2026, 3, 3), 160),
      ],
    );
    final software = MediaEntry(
      id: 'software',
      title: 'Editor',
      kind: MediaKind.game,
      status: MediaStatus.notGame,
      history: [
        ActivityRecord(DateTime(2026, 3, 2), null, 'Jogou', minutes: 500),
      ],
    );
    final data = MiauYear([game, software], 2026, now: DateTime(2027));
    expect(data.stats.playedMinutes, 30);
    expect(data.stats.syncedPlayedMinutes, 60);
    expect(data.totalWorks, 1);
    expect(data.hasPrevious, isFalse);
  });

  test('empty library has an available current edition', () {
    final now = DateTime(2026, 12, 17);
    expect(MiauYear.availableYears([], now), [2026]);
    final data = MiauYear([], 2026, now: now);
    expect(data.busiestMonth, isNull);
    expect(data.longestStreak, 0);
    expect(data.totalWorks, 0);
  });

  test('artist coverage and rewards use only local dated data', () {
    final film = MediaEntry(
      id: 'tmdb:movie:1',
      title: 'Filme',
      kind: MediaKind.film,
      status: MediaStatus.completed,
      history: [ActivityRecord(DateTime(2026, 5, 1), null, 'Assistiu')],
    );
    final future = MediaEntry(
      id: 'tmdb:movie:2',
      title: 'Futuro',
      kind: MediaKind.film,
      status: MediaStatus.completed,
      history: [ActivityRecord(DateTime(2026, 12, 31), null, 'Assistiu')],
    );
    const artist = ArtistCredit(
      id: 'tmdb:person:1',
      name: 'Artista',
      role: ArtistRole.actor,
    );
    final data = MiauYear(
      [film, future],
      2026,
      now: DateTime(2026, 12, 17),
      credits: {
        'film:tmdb:movie:1': [artist],
      },
      unlockedRewards: {
        'film1': DateTime(2026, 5, 1).toIso8601String(),
        'anime1': DateTime(2025, 5, 1).toIso8601String(),
        'game1': DateTime(2026, 12, 31).toIso8601String(),
        'series1': 'invalid',
      },
    );
    expect(data.artists.total, 1);
    expect(data.artists.covered, 1);
    expect(data.artists.rows.single.artist.id, artist.id);
    expect(data.medals.map((r) => r.id), ['film1']);
  });

  test('2026 pilot preview closes on 28 December and final reveals on 30', () {
    final item = MediaEntry(
      id: 'pilot',
      title: 'Filme',
      kind: MediaKind.film,
      history: [
        ActivityRecord(DateTime(2026, 12, 28, 23, 59), null, 'Assistiu'),
        ActivityRecord(DateTime(2026, 12, 29), null, 'Assistiu'),
        ActivityRecord(DateTime(2026, 12, 31), null, 'Assistiu'),
        ActivityRecord(DateTime(2025, 12, 28), null, 'Assistiu'),
        ActivityRecord(DateTime(2025, 12, 29), null, 'Assistiu'),
      ],
    );
    MiauYear data(DateTime now) => MiauYear(
      [item],
      2026,
      now: now,
      unlockedRewards: {
        'film1': DateTime(2026, 12, 28, 23, 59).toIso8601String(),
        'game1': DateTime(2026, 12, 29).toIso8601String(),
      },
    );
    expect(data(DateTime(2026, 12, 28, 23, 59)).partial, isTrue);
    final waiting = data(DateTime(2026, 12, 29));
    expect(waiting.partial, isTrue);
    expect(waiting.awaitingReveal, isTrue);
    expect(waiting.stats.activities, 1);
    final revealed = data(DateTime(2026, 12, 30));
    expect(revealed.partial, isFalse);
    expect(revealed.awaitingReveal, isFalse);
    expect(revealed.stats.activities, 1);
    expect(revealed.previous.activities, 1);
    expect(revealed.medals.map((r) => r.id), ['film1']);
    expect(data(DateTime(2027, 1, 1)).stats.activities, 1);
  });

  test('regular 2027 edition still closes on January 1', () {
    final item = MediaEntry(
      id: 'regular',
      title: 'Filme',
      kind: MediaKind.film,
      history: [
        ActivityRecord(DateTime(2027, 12, 31, 23, 59), null, 'Assistiu'),
      ],
    );
    final partial = MiauYear([item], 2027, now: DateTime(2027, 12, 30));
    expect(partial.partial, isTrue);
    expect(partial.stats.activities, 0);
    final finalEdition = MiauYear([item], 2027, now: DateTime(2028));
    expect(finalEdition.partial, isFalse);
    expect(finalEdition.stats.activities, 1);
  });
}
