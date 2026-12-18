// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'catalog_screen.dart';
import 'library.dart';
import 'release_agenda_model.dart';
import 'release_calendar.dart';
import 'work_reminders.dart';

/// A local view of the existing release controller and current library.
/// Opening, changing dates and filters never call the catalog.
class ReleaseAgendaPage extends StatefulWidget {
  const ReleaseAgendaPage({
    super.key,
    required this.controller,
    required this.entries,
    required this.onOpen,
  });
  final ReleaseCalendarController controller;
  final List<MediaEntry> Function() entries;
  final Future<void> Function(MediaEntry) onOpen;

  @override
  State<ReleaseAgendaPage> createState() => _ReleaseAgendaPageState();
}

class _ReleaseAgendaPageState extends State<ReleaseAgendaPage> {
  late DateTime selected = agendaDay(DateTime.now());
  late DateTime focus = selected;
  bool week = false;
  AgendaFilter filter = AgendaFilter.all;
  final FocusNode _calendarFocus = FocusNode();
  bool _opening = false;
  double _drag = 0;

  @override
  void dispose() {
    _calendarFocus.dispose();
    super.dispose();
  }

  void _move(int direction) {
    setState(() {
      if (week) {
        focus = agendaAddDays(focus, direction * 7);
      } else {
        final month = DateTime(focus.year, focus.month + direction);
        final last = DateTime(month.year, month.month + 1, 0).day;
        focus = DateTime(
          month.year,
          month.month,
          selected.day.clamp(1, last).toInt(),
        );
      }
      selected = focus;
    });
  }

  void _select(DateTime day) => setState(() {
    selected = day;
    focus = day;
  });

  void _today() => _select(agendaDay(DateTime.now()));

  Future<void> _open(MediaEntry entry) async {
    if (_opening) return;
    _opening = true;
    try {
      final current = widget
          .entries()
          .where((item) => item.id == entry.id)
          .firstOrNull;
      if (current != null) await widget.onOpen(current);
    } finally {
      _opening = false;
      if (mounted) setState(() {});
    }
  }

  String _monthLabel(DateTime date) {
    const months = [
      'janeiro',
      'fevereiro',
      'março',
      'abril',
      'maio',
      'junho',
      'julho',
      'agosto',
      'setembro',
      'outubro',
      'novembro',
      'dezembro',
    ];
    return '${months[date.month - 1][0].toUpperCase()}${months[date.month - 1].substring(1)} de ${date.year}';
  }

  String _dayLabel(DateTime day) =>
      '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}/${day.year}';

  Color _eventColor(BuildContext context, AgendaEvent event) {
    final colors = Theme.of(context).colorScheme;
    return event.type == AgendaEventType.release
        ? colors.primary
        : colors.tertiary;
  }

  String _time(AgendaEvent event) => !event.exactTime
      ? 'Horário oficial não informado'
      : '${event.at.hour.toString().padLeft(2, '0')}:${event.at.minute.toString().padLeft(2, '0')}';

  Widget _dayCell(
    BuildContext context,
    DateTime day,
    List<AgendaEvent> events,
    DateTime today,
    bool wide,
  ) {
    final colors = Theme.of(context).colorScheme;
    final chosen = day == selected;
    final current = day == today;
    final outside = !week && day.month != focus.month;
    final limit = wide ? (week ? 4 : 2) : (week ? 2 : 1);
    return Semantics(
      button: true,
      selected: chosen,
      label:
          '${_dayLabel(day)}${current ? ', hoje' : ''}, ${events.length} eventos',
      child: Material(
        color: chosen ? colors.primaryContainer : colors.surface,
        child: InkWell(
          onTap: () => _select(day),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(
                color: current ? colors.primary : colors.outlineVariant,
                width: current ? 1.5 : .5,
              ),
            ),
            padding: const EdgeInsets.all(4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Text(
                    '${day.day}',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: chosen || current
                          ? FontWeight.bold
                          : FontWeight.normal,
                      color: outside
                          ? colors.onSurfaceVariant
                          : chosen
                          ? colors.onPrimaryContainer
                          : colors.onSurface,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                for (final event in events.take(limit))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 3,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: _eventColor(
                          context,
                          event,
                        ).withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        event.entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: _eventColor(context, event),
                        ),
                      ),
                    ),
                  ),
                if (events.length > limit)
                  Text(
                    '+${events.length - limit}',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _eventTile(BuildContext context, AgendaEvent event) => Card(
    child: ListTile(
      leading: SizedBox(
        width: 42,
        child: MediaPoster(url: event.entry.poster, height: 60),
      ),
      title: Text(event.entry.title),
      subtitle: Text(
        [
          event.type == AgendaEventType.release
              ? 'Lançamento · ${event.label}'
              : event.label,
          _time(event),
          if (!event.noticeEnabled) 'Aviso desativado',
        ].join('\n'),
      ),
      isThreeLine: true,
      trailing: Icon(
        event.type == AgendaEventType.release
            ? Icons.event_available_outlined
            : Icons.notifications_outlined,
        color: _eventColor(context, event),
      ),
      onTap: _opening ? null : () => _open(event.entry),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final today = agendaDay(DateTime.now());
      final days = agendaVisibleDays(focus, week: week);
      final events = agendaEvents(
        entries: widget.entries(),
        releases: widget.controller.releases,
        first: days.first,
        last: days.last,
        now: DateTime.now(),
        enabled: widget.controller.enabled,
        muted: widget.controller.muted,
        filter: filter,
      );
      final daily = events[selected] ?? const <AgendaEvent>[];
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final colors = Theme.of(context).colorScheme;
      return Scaffold(
        appBar: AppBar(
          title: const Text('Calendário'),
          actions: [
            IconButton(
              tooltip: 'Atualizar lançamentos',
              onPressed: widget.controller.busy
                  ? null
                  : () => widget.controller.refresh(
                      widget.entries(),
                      manual: true,
                    ),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1050),
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (widget.controller.busy) const LinearProgressIndicator(),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('Mês')),
                          ButtonSegment(value: true, label: Text('Semana')),
                        ],
                        selected: {week},
                        showSelectedIcon: false,
                        onSelectionChanged: (value) => setState(() {
                          week = value.single;
                          focus = selected;
                        }),
                      ),
                      OutlinedButton(
                        onPressed: _today,
                        child: const Text('Hoje'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      IconButton(
                        tooltip: week ? 'Semana anterior' : 'Mês anterior',
                        onPressed: () => _move(-1),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(
                        child: Text(
                          week
                              ? '${_dayLabel(days.first)} – ${_dayLabel(days.last)}'
                              : _monthLabel(focus),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: week ? 'Próxima semana' : 'Próximo mês',
                        onPressed: () => _move(1),
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final (value, label) in const [
                        (AgendaFilter.all, 'Todos'),
                        (AgendaFilter.releases, 'Lançamentos'),
                        (AgendaFilter.reminders, 'Lembretes'),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: filter == value,
                          onSelected: (_) => setState(() => filter = value),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 680;
                      final height =
                          (wide
                              ? (week ? 150.0 : 94.0)
                              : (week ? 104.0 : 70.0)) *
                          scale.clamp(1.0, 2.5).toDouble();
                      return Focus(
                        focusNode: _calendarFocus,
                        onKeyEvent: (_, event) {
                          if (event is! KeyDownEvent) {
                            return KeyEventResult.ignored;
                          }
                          final delta = switch (event.logicalKey) {
                            LogicalKeyboardKey.arrowLeft => -1,
                            LogicalKeyboardKey.arrowRight => 1,
                            LogicalKeyboardKey.arrowUp => -7,
                            LogicalKeyboardKey.arrowDown => 7,
                            _ => 0,
                          };
                          if (delta == 0) return KeyEventResult.ignored;
                          _select(agendaAddDays(selected, delta));
                          return KeyEventResult.handled;
                        },
                        child: GestureDetector(
                          onHorizontalDragStart: (_) => _drag = 0,
                          onHorizontalDragUpdate: (event) =>
                              _drag += event.delta.dx,
                          onHorizontalDragEnd: (_) {
                            if (_drag.abs() > 50) _move(_drag < 0 ? 1 : -1);
                            _drag = 0;
                          },
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  for (final day in reminderDays)
                                    Expanded(
                                      child: Center(
                                        child: Text(
                                          day,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.labelMedium,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              for (var i = 0; i < days.length; i += 7)
                                SizedBox(
                                  height: height,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (final day in days.skip(i).take(7))
                                        Expanded(
                                          child: _dayCell(
                                            context,
                                            day,
                                            events[day] ?? const [],
                                            today,
                                            wide,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 16,
                    runSpacing: 4,
                    children: [
                      Text(
                        '● Lançamento',
                        style: TextStyle(color: colors.primary),
                      ),
                      Text(
                        '● Lembrete',
                        style: TextStyle(color: colors.tertiary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Agenda de ${_dayLabel(selected)}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (daily.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'Nenhum lançamento ou lembrete conhecido neste dia.',
                      ),
                    ),
                  for (final event in daily) _eventTile(context, event),
                  const SizedBox(height: 12),
                  const Text(
                    'Datas conhecidas do catálogo e lembretes locais. Toque em uma obra para editar seus lembretes. Lançamentos sem data confirmada continuam na lista.',
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
