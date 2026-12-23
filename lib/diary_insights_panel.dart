// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'diary_insights.dart';
import 'statistics.dart';

class DiaryInsightsPanel extends StatefulWidget {
  const DiaryInsightsPanel({
    super.key,
    required this.insights,
    required this.year,
    required this.month,
    required this.annual,
    required this.current,
    required this.previous,
  });

  final DiaryInsights insights;
  final int year;
  final int month;
  final bool annual;
  final LibraryStatistics current;
  final LibraryStatistics previous;

  @override
  State<DiaryInsightsPanel> createState() => _DiaryInsightsPanelState();
}

class _DiaryInsightsPanelState extends State<DiaryInsightsPanel> {
  DateTime? selected;

  String delta(int value, int before) {
    final change = value - before;
    return '${change > 0 ? '+' : ''}$change';
  }

  @override
  Widget build(BuildContext context) {
    final insights = widget.insights;
    final year = widget.year;
    final month = widget.month;
    final first = DateTime.utc(year, 1, 1);
    final start = first.subtract(Duration(days: first.weekday - 1));
    final last = DateTime.utc(year, 12, 31);
    final weeks = last.difference(start).inDays ~/ 7 + 1;
    final colors = Theme.of(context).colorScheme;
    final monthDays = DateTime.utc(year, month + 1, 0).day;
    final monthStart = DateTime.utc(year, month);
    final active =
        selected != null &&
            selected!.year == year &&
            (widget.annual || selected!.month == month)
        ? selected
        : null;
    final events = active == null
        ? const <DiaryEvent>[]
        : insights.days[active] ?? const <DiaryEvent>[];
    final genres = insights.genres(year, month: widget.annual ? null : month);
    Color shade(int count) => count == 0
        ? colors.surfaceContainerHighest
        : Color.lerp(
            colors.primaryContainer,
            colors.primary,
            (count / 5).clamp(0.2, 1.0).toDouble(),
          )!;
    Widget dayCell(DateTime day, {bool tiny = false}) {
      final count = insights.count(day);
      return Tooltip(
        message: '${day.day}/${day.month}: $count atividades',
        child: Semantics(
          button: true,
          label: '${day.day}/${day.month}, $count atividades',
          child: InkWell(
            onTap: () => setState(() => selected = day),
            child: Container(
              width: tiny ? 15 : null,
              height: tiny ? 15 : 38,
              margin: const EdgeInsets.all(1),
              decoration: BoxDecoration(
                color: shade(count),
                borderRadius: BorderRadius.circular(4),
                border: active == day
                    ? Border.all(color: colors.onSurface, width: 2)
                    : null,
              ),
              alignment: Alignment.center,
              child: tiny
                  ? null
                  : Text(
                      '${day.day}',
                      style: TextStyle(
                        color: count >= 4 ? colors.onPrimary : colors.onSurface,
                      ),
                    ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Text(
          'Calendário de atividades',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (!widget.annual)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  Row(
                    children: [
                      for (final label in ['S', 'T', 'Q', 'Q', 'S', 'S', 'D'])
                        Expanded(child: Center(child: Text(label))),
                    ],
                  ),
                  for (
                    var week = 0;
                    week < (monthDays + monthStart.weekday - 2) ~/ 7 + 1;
                    week++
                  )
                    Row(
                      children: [
                        for (var d = 0; d < 7; d++)
                          Expanded(
                            child: Builder(
                              builder: (_) {
                                final number =
                                    week * 7 + d - monthStart.weekday + 2;
                                return number < 1 || number > monthDays
                                    ? const SizedBox(height: 40)
                                    : dayCell(
                                        DateTime.utc(year, month, number),
                                      );
                              },
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        Text(
          'Mapa de frequência · $year',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var week = 0; week < weeks; week++)
                    Column(
                      children: [
                        for (var d = 0; d < 7; d++)
                          Builder(
                            builder: (_) {
                              final day = start.add(
                                Duration(days: week * 7 + d),
                              );
                              return day.year == year
                                  ? dayCell(day, tiny: true)
                                  : const SizedBox(width: 17, height: 17);
                            },
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        if (active != null)
          Card(
            child: Column(
              children: [
                ListTile(
                  title: Text('${active.day}/${active.month}/${active.year}'),
                  subtitle: Text('${events.length} atividades'),
                ),
                for (final event in events)
                  ListTile(
                    dense: true,
                    title: Text(event.entry.title),
                    subtitle: Text(event.record.label),
                  ),
              ],
            ),
          ),
        const Text(
          'Mais escuro = mais registros. Apenas atividades com data conhecida.',
        ),
        const SizedBox(height: 12),
        Text(
          'Sequências e recordes',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Card(
          child: Column(
            children: [
              ListTile(
                title: const Text('Sequência atual'),
                trailing: Text(
                  '${insights.currentStreak(DateTime.now())} dias',
                ),
              ),
              ListTile(
                title: const Text('Maior sequência'),
                trailing: Text('${insights.longestStreak()} dias'),
              ),
              ListTile(
                title: const Text('Recorde de atividades em um dia no período'),
                trailing: Text(
                  '${insights.busiestDay(year, month: widget.annual ? null : month)}',
                ),
              ),
            ],
          ),
        ),
        Text(
          'Comparação com ${widget.previous.period}',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Card(
          child: Column(
            children: [
              ListTile(
                title: const Text('Atividades'),
                trailing: Text(
                  delta(widget.current.activities, widget.previous.activities),
                ),
              ),
              ListTile(
                title: const Text('Obras'),
                trailing: Text(
                  delta(widget.current.totalWorks, widget.previous.totalWorks),
                ),
              ),
              ListTile(
                title: const Text('Episódios'),
                trailing: Text(
                  delta(widget.current.episodes, widget.previous.episodes),
                ),
              ),
              ListTile(
                title: const Text('Minutos assistidos'),
                trailing: Text(
                  delta(
                    widget.current.watchedMinutes,
                    widget.previous.watchedMinutes,
                  ),
                ),
              ),
              ListTile(
                title: const Text('Minutos jogados (manual)'),
                trailing: Text(
                  delta(
                    widget.current.playedMinutes,
                    widget.previous.playedMinutes,
                  ),
                ),
              ),
            ],
          ),
        ),
        Text(
          'Gêneros no período',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (genres.isEmpty)
          const Text('Sem gêneros registrados neste período.'),
        for (final row in genres.entries.take(10))
          ListTile(
            dense: true,
            title: Text(row.key),
            trailing: Text('${row.value} atividades'),
          ),
      ],
    );
  }
}

class CompactRetrospective extends StatelessWidget {
  const CompactRetrospective({super.key, required this.stats});
  final LibraryStatistics stats;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(24),
      ),
      child: DefaultTextStyle(
        style: TextStyle(
          color: colors.onPrimaryContainer,
          fontFamily: 'Nunito',
          fontSize: 16,
        ),
        child: Column(
          children: [
            Image.asset('assets/logo.png', cacheWidth: 1086, height: 44),
            const SizedBox(height: 10),
            Text(
              'Meu período · ${stats.period}',
              style: const TextStyle(fontFamily: 'Quicksand', fontSize: 24),
              textAlign: TextAlign.center,
            ),
            Text('${stats.totalWorks} obras · ${stats.activities} atividades'),
            Text('${stats.episodes} episódios'),
            Text(stats.completedBooksLabel),
            Text('Assistindo: ${durationLabel(stats.watchedMinutes)}'),
            Text('Jogando: ${durationLabel(stats.playedMinutes)} (manual)'),
            if (stats.readingMinutes > 0)
              Text('Lendo: ${durationLabel(stats.readingMinutes)}'),
            if (stats.syncedPlayedMinutes > 0)
              Text('API: ${durationLabel(stats.syncedPlayedMinutes)}'),
          ],
        ),
      ),
    );
  }
}
