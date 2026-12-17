import 'library.dart';
import 'releases.dart';
import 'work_reminders.dart';

enum AgendaEventType { release, reminder }

enum AgendaFilter { all, releases, reminders }

DateTime agendaDay(DateTime value) {
  final local = value.toLocal();
  return DateTime(local.year, local.month, local.day);
}

/// Calendar arithmetic, not 24-hour durations (DST can change day length).
DateTime agendaAddDays(DateTime day, int count) =>
    DateTime(day.year, day.month, day.day + count);

DateTime agendaWeekStart(DateTime day) =>
    agendaAddDays(agendaDay(day), 1 - day.weekday);

List<DateTime> agendaVisibleDays(DateTime focus, {required bool week}) {
  final first = week
      ? agendaWeekStart(focus)
      : agendaWeekStart(DateTime(focus.year, focus.month));
  if (week) return List.generate(7, (i) => agendaAddDays(first, i));
  final last = DateTime(focus.year, focus.month + 1, 0);
  final end = agendaAddDays(agendaWeekStart(last), 7);
  final days = <DateTime>[];
  for (var day = first; day.isBefore(end); day = agendaAddDays(day, 1)) {
    days.add(day);
  }
  return days;
}

class AgendaEvent {
  const AgendaEvent({
    required this.entry,
    required this.at,
    required this.type,
    required this.label,
    required this.exactTime,
    required this.noticeEnabled,
  });

  final MediaEntry entry;
  final DateTime at;
  final AgendaEventType type;
  final String label;
  final bool exactTime, noticeEnabled;
}

/// Pure projection of already-known local data. No network, alarm scheduling,
/// persisted recurring events or guessed future release dates.
Map<DateTime, List<AgendaEvent>> agendaEvents({
  required Iterable<MediaEntry> entries,
  required Iterable<EpisodeRelease> releases,
  required DateTime first,
  required DateTime last,
  required DateTime now,
  required bool enabled,
  required Set<String> muted,
  AgendaFilter filter = AgendaFilter.all,
}) {
  final start = agendaDay(first);
  final end = agendaAddDays(agendaDay(last), 1);
  final byId = {for (final entry in entries) entry.id: entry};
  final result = <DateTime, List<AgendaEvent>>{};
  final keys = <String>{};
  void add(AgendaEvent event) {
    final day = agendaDay(event.at);
    if (day.isBefore(start) || !day.isBefore(end)) return;
    final key =
        '${event.entry.id}:${event.type.name}:${event.label}:${event.at.millisecondsSinceEpoch}';
    if (!keys.add(key)) return;
    result.putIfAbsent(day, () => []).add(event);
  }

  if (filter != AgendaFilter.reminders) {
    for (final release in releases) {
      final entry = byId[release.entryId];
      if (entry == null || !releaseTracked(entry, now)) continue;
      add(
        AgendaEvent(
          entry: entry,
          at: release.at.toLocal(),
          type: AgendaEventType.release,
          label: release.episode,
          exactTime: release.exactTime,
          noticeEnabled: enabled && !muted.contains(entry.id),
        ),
      );
    }
  }
  if (filter != AgendaFilter.releases) {
    for (final entry in byId.values.where(reminderEligible)) {
      final reminder = entry.reminder!;
      for (var day = start; day.isBefore(end); day = agendaAddDays(day, 1)) {
        if (!reminder.weekdays.contains(day.weekday)) continue;
        add(
          AgendaEvent(
            entry: entry,
            at: DateTime(
              day.year,
              day.month,
              day.day,
              reminder.hour,
              reminder.minute,
            ),
            type: AgendaEventType.reminder,
            label: 'Lembrete personalizado',
            exactTime: true,
            noticeEnabled: enabled,
          ),
        );
      }
    }
  }
  for (final events in result.values) {
    events.sort((a, b) {
      // Date-only releases are displayed as all-day entries, not a fake time.
      final time = (a.exactTime ? 1 : 0).compareTo(b.exactTime ? 1 : 0);
      if (time != 0) return time;
      final at = a.at.compareTo(b.at);
      if (at != 0) return at;
      final title = a.entry.title.compareTo(b.entry.title);
      return title != 0 ? title : a.type.index.compareTo(b.type.index);
    });
  }
  return result;
}
