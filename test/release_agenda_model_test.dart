import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/release_agenda_model.dart';
import 'package:miauboxd/releases.dart';

void main() {
  test('month includes leap day, complete weeks and year boundary', () {
    final days = agendaVisibleDays(DateTime(2028, 2, 29), week: false);
    expect(days.length % 7, 0);
    expect(days.first.weekday, DateTime.monday);
    expect(days.last.weekday, DateTime.sunday);
    expect(days, contains(DateTime(2028, 2, 29)));
    final week = agendaVisibleDays(DateTime(2027, 1, 1), week: true);
    expect(week.first, DateTime(2026, 12, 28));
    expect(week.last, DateTime(2027, 1, 3));
  });

  test('only known release dates and eligible recurring local reminders', () {
    final active = MediaEntry(
      id: 'tmdb:tv:1',
      title: 'Series',
      kind: MediaKind.series,
      status: MediaStatus.active,
      reminder: WorkReminder(hour: 19, minute: 30, weekdays: [4]),
    );
    final done = MediaEntry(
      id: 'tmdb:tv:2',
      title: 'Done',
      kind: MediaKind.series,
      status: MediaStatus.completed,
      reminder: WorkReminder(hour: 19, minute: 30, weekdays: [4]),
    );
    final release = EpisodeRelease(
      entryId: active.id,
      title: active.title,
      episode: 'Episódio 2',
      at: DateTime(2026, 12, 17, 18),
      exactTime: false,
    );
    final deleted = EpisodeRelease(
      entryId: 'deleted',
      title: 'Deleted',
      episode: 'Episódio 2',
      at: DateTime(2026, 12, 17, 18),
      exactTime: true,
    );
    Map<DateTime, List<AgendaEvent>> project(AgendaFilter filter) =>
        agendaEvents(
          entries: [active, done],
          releases: [release, release, deleted],
          first: DateTime(2026, 12, 14),
          last: DateTime(2026, 12, 27),
          now: DateTime(2026, 12, 17),
          enabled: false,
          muted: {active.id},
          filter: filter,
        );
    final all = project(AgendaFilter.all);
    expect(
      all.keys,
      unorderedEquals([DateTime(2026, 12, 17), DateTime(2026, 12, 24)]),
    );
    final first = all[DateTime(2026, 12, 17)]!;
    expect(first.length, 2);
    expect(first.first.type, AgendaEventType.release);
    expect(first.first.exactTime, isFalse);
    expect(first.last.at, DateTime(2026, 12, 17, 19, 30));
    expect(first.every((event) => !event.noticeEnabled), isTrue);
    expect(project(AgendaFilter.releases).values.expand((e) => e).length, 1);
    expect(project(AgendaFilter.reminders).values.expand((e) => e).length, 2);
  });

  test('muted release and enabled personal reminder remain distinct', () {
    final item = MediaEntry(
      id: 'tmdb:tv:1',
      title: 'Series',
      kind: MediaKind.series,
      status: MediaStatus.active,
      reminder: WorkReminder(hour: 12, minute: 0, weekdays: [4]),
    );
    final result = agendaEvents(
      entries: [item],
      releases: [
        EpisodeRelease(
          entryId: item.id,
          title: item.title,
          episode: 'E1',
          at: DateTime(2026, 12, 17, 12),
          exactTime: true,
        ),
      ],
      first: DateTime(2026, 12, 17),
      last: DateTime(2026, 12, 17),
      now: DateTime(2026, 12, 17),
      enabled: true,
      muted: {item.id},
    );
    final events = result.values.single;
    expect(events.length, 2);
    expect(
      events
          .singleWhere((e) => e.type == AgendaEventType.release)
          .noticeEnabled,
      isFalse,
    );
    expect(
      events
          .singleWhere((e) => e.type == AgendaEventType.reminder)
          .noticeEnabled,
      isTrue,
    );
  });
}
