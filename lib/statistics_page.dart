import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';

import 'library.dart';
import 'library_store.dart';
import 'share_image_file.dart';
import 'rating_stars.dart';
import 'statistics.dart';
import 'diary_insights.dart';
import 'diary_insights_panel.dart';

const statisticLabels = {
  MediaKind.series: 'Séries',
  MediaKind.film: 'Filmes',
  MediaKind.anime: 'Animes',
  MediaKind.game: 'Jogos',
  MediaKind.book: 'Livros',
};

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({
    super.key,
    required this.entries,
    this.store,
    this.onArtistStatistics,
  });
  final VoidCallback? onArtistStatistics;
  final LibraryStore? store;
  final List<MediaEntry> entries;

  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  final boundary = GlobalKey();
  late final StatisticsCache fallbackStatistics = StatisticsCache(
    widget.entries,
  );
  late final int? snapshotRevision = widget.store?.revision;
  int? indexedYear;
  Future<StatisticsCache>? indexedStatistics;

  Future<StatisticsCache> loadStatistics(int year) async {
    final store = widget.store;
    final revision = snapshotRevision;
    if (store == null || revision == null) return fallbackStatistics;
    try {
      final snapshot = fallbackStatistics.entries;
      final positions = await store.activityPositions(
        DateTime(year - 1),
        DateTime(year + 1),
        expectedRevision: revision,
      );
      return StatisticsCache(snapshot, historyPositions: positions);
    } catch (_) {
      return fallbackStatistics;
    }
  }

  int year = DateTime.now().year;
  int month = DateTime.now().month;
  bool annual = false;
  bool busy = false;
  bool compactRetrospective = false;
  late final insights = DiaryInsights(widget.entries);

  Future<void> share() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final render =
          boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (render == null || render.size.width <= 0) {
        throw StateError('Card indisponível');
      }
      final image = await render.toImage(pixelRatio: 1080 / render.size.width);
      final bytes = await (() async {
        try {
          return await image.toByteData(format: ui.ImageByteFormat.png);
        } finally {
          image.dispose();
        }
      })();
      if (bytes == null) throw StateError('Imagem indisponível');
      final file = await createShareImage(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        'miauboxd-retrospectiva-${DateTime.now().microsecondsSinceEpoch}.png',
      );
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(files: [file]));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível compartilhar.')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void move(int delta) {
    setState(() {
      if (annual) {
        year += delta;
      } else {
        final date = DateTime(year, month + delta);
        year = date.year;
        month = date.month;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.store == null) {
      return buildStatistics(context, fallbackStatistics);
    }
    if (indexedYear != year) {
      indexedYear = year;
      indexedStatistics = loadStatistics(year);
    }
    return FutureBuilder<StatisticsCache>(
      future: indexedStatistics,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Scaffold(
            appBar: AppBar(title: const Text('Minhas estatísticas')),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        return buildStatistics(context, snapshot.data ?? fallbackStatistics);
      },
    );
  }

  Widget buildStatistics(BuildContext context, StatisticsCache statistics) {
    final stats = statistics.forPeriod(year, month: annual ? null : month);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bucketCount = annual ? 12 : DateTime(year, month + 1, 0).day;
    final maxCount = stats.frequency.values.fold(1, (a, b) => a > b ? a : b);
    final now = DateTime.now();
    final canMoveNext = annual
        ? year < now.year
        : DateTime(year, month).isBefore(DateTime(now.year, now.month));
    return Scaffold(
      appBar: AppBar(title: const Text('Minhas estatísticas')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Mensal')),
              ButtonSegment(value: true, label: Text('Anual')),
            ],
            selected: {annual},
            onSelectionChanged: busy
                ? null
                : (value) => setState(() => annual = value.single),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                onPressed: busy ? null : () => move(-1),
                icon: const Icon(Icons.chevron_left_rounded),
                tooltip: 'Período anterior',
              ),
              Text(stats.period, style: theme.textTheme.titleLarge),
              IconButton(
                onPressed: busy || !canMoveNext ? null : () => move(1),
                icon: const Icon(Icons.chevron_right_rounded),
                tooltip: 'Próximo período',
              ),
            ],
          ),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Detalhada')),
              ButtonSegment(value: true, label: Text('Compacta')),
            ],
            selected: {compactRetrospective},
            onSelectionChanged: busy
                ? null
                : (value) =>
                      setState(() => compactRetrospective = value.single),
          ),
          const SizedBox(height: 8),
          RepaintBoundary(
            key: boundary,
            child: compactRetrospective
                ? CompactRetrospective(stats: stats)
                : RetrospectiveCard(stats: stats),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: busy ? null : share,
            icon: const Icon(Icons.share_outlined),
            label: const Text('Compartilhar retrospectiva'),
          ),
          if (widget.onArtistStatistics != null)
            Card(
              child: ListTile(
                leading: const Icon(Icons.people_outline_rounded),
                title: const Text('Artistas mais assistidos'),
                subtitle: const Text(
                  'Conheça os artistas presentes nas suas obras.',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: widget.onArtistStatistics,
              ),
            ),
          DiaryInsightsPanel(
            insights: insights,
            year: year,
            month: month,
            annual: annual,
            current: stats,
            previous: annual
                ? statistics.forPeriod(year - 1)
                : statistics.forPeriod(
                    DateTime(year, month - 1).year,
                    month: DateTime(year, month - 1).month,
                  ),
          ),
          if (widget.entries.any(
            (entry) => !entry.isSoftware && entry.steamMinutes != null,
          ))
            Card(
              child: ListTile(
                leading: const Icon(Icons.sports_esports_outlined),
                title: const Text('Horas Steam acumuladas'),
                subtitle: const Text(
                  'Total de todos os tempos, separado das sessões registradas no Diário.',
                ),
                trailing: Text(
                  durationLabel(
                    {
                      for (final entry in widget.entries)
                        if (!entry.isSoftware &&
                            entry.steamAppId != null &&
                            entry.steamMinutes != null)
                          entry.steamAppId!: entry.steamMinutes!,
                    }.values.fold<int>(0, (sum, minutes) => sum + minutes),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 16),
          for (final platform in ['PS4', 'PS5'])
            if (widget.entries.any(
              (entry) => entry.playStation.values.any(
                (game) => game.platform == platform && game.minutes != null,
              ),
            ))
              Card(
                child: ListTile(
                  title: Text('Horas $platform acumuladas'),
                  subtitle: const Text('Separadas das sessões manuais.'),
                  trailing: Text(
                    durationLabel(
                      {
                        for (final entry in widget.entries)
                          if (!entry.isSoftware)
                            for (final game in entry.playStation.values)
                              if (game.platform == platform &&
                                  game.minutes != null)
                                game.id: game.minutes!,
                      }.values.fold<int>(0, (sum, minutes) => sum + minutes),
                    ),
                  ),
                ),
              ),
          Text('Jogos no período', style: theme.textTheme.titleLarge),
          Card(
            child: Column(
              children: [
                ListTile(
                  title: const Text('Registrado manualmente'),
                  trailing: Text(durationLabel(stats.playedMinutes)),
                ),
                ListTile(
                  title: const Text('Sincronizado pelas APIs'),
                  trailing: Text(durationLabel(stats.syncedPlayedMinutes)),
                ),
                for (final row in stats.syncedByPlatform.entries)
                  ListTile(
                    title: Text(row.key),
                    trailing: Text(durationLabel(row.value)),
                  ),
                if (stats.unallocatedMinutes > 0)
                  ListTile(
                    title: const Text('Intervalo sem período preciso'),
                    subtitle: const Text('Não incluído no total do período.'),
                    trailing: Text(durationLabel(stats.unallocatedMinutes)),
                  ),
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'As horas manuais e sincronizadas podem se sobrepor. Não são somadas automaticamente. A primeira sincronização serve de referência, não de atividade retroativa.',
                  ),
                ),
              ],
            ),
          ),
          if (stats.syncedGames.isNotEmpty) ...[
            Text(
              'Jogos mais jogados pelas APIs',
              style: theme.textTheme.titleLarge,
            ),
            for (final row
                in (stats.syncedGames.entries.toList()
                      ..sort((a, b) => b.value.compareTo(a.value)))
                    .take(5))
              ListTile(
                title: Text(row.key),
                trailing: Text(durationLabel(row.value)),
              ),
          ],
          Text('Frequência de atividades', style: theme.textTheme.titleLarge),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  SizedBox(
                    height: 100,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (var i = 1; i <= bucketCount; i++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 1,
                              ),
                              child: Tooltip(
                                message:
                                    '${annual ? 'Mês' : 'Dia'} $i: ${stats.frequency[i] ?? 0}',
                                child: Container(
                                  height:
                                      3 +
                                      90 * (stats.frequency[i] ?? 0) / maxCount,
                                  decoration: BoxDecoration(
                                    color: (stats.frequency[i] ?? 0) == 0
                                        ? colors.surfaceContainerHighest
                                        : colors.primary,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [const Text('1'), Text('$bucketCount')],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text('Ranking pessoal', style: theme.textTheme.titleLarge),
          if (stats.ranked.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Nenhuma obra avaliada com atividade neste período.'),
            ),
          for (final (index, entry) in stats.ranked.take(10).indexed)
            Card(
              child: ListTile(
                leading: CircleAvatar(child: Text('${index + 1}')),
                title: Text(entry.title),
                subtitle: RatingStars(rating: entry.rating, size: 18),
                trailing: Text(entry.rating.toStringAsFixed(1)),
              ),
            ),
          const SizedBox(height: 12),
          Text('Distribuição de notas', style: theme.textTheme.titleLarge),
          for (var score = 5; score >= 1; score--)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  SizedBox(width: 30, child: Text('$score ★')),
                  Expanded(
                    child: LinearProgressIndicator(
                      value: stats.ranked.isEmpty
                          ? 0
                          : stats.ranked
                                    .where(
                                      (entry) => entry.rating.ceil() == score,
                                    )
                                    .length /
                                stats.ranked.length,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${stats.ranked.where((entry) => entry.rating.ceil() == score).length}',
                  ),
                ],
              ),
            ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Estatísticas baseadas em registros datados. Marcações em lote sem data não entram no período. Durações desconhecidas não são estimadas. Notas representam a avaliação atual.',
            ),
          ),
        ],
      ),
    );
  }
}

class RetrospectiveCard extends StatelessWidget {
  const RetrospectiveCard({super.key, required this.stats});
  final LibraryStatistics stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(24),
      ),
      child: DefaultTextStyle(
        style: TextStyle(
          fontFamily: 'Nunito',
          color: colors.onSurface,
          fontSize: 14,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Minha retrospectiva',
              textAlign: TextAlign.center,
              style: const TextStyle(fontFamily: 'Quicksand', fontSize: 26),
            ),
            Text(stats.period, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            Text(
              '${stats.totalWorks} obras · ${stats.activities} atividades',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            Text(
              '${stats.episodes} episódios assistidos',
              textAlign: TextAlign.center,
            ),
            Text(stats.completedBooksLabel, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            for (final kind in MediaKind.values)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    SizedBox(width: 60, child: Text(statisticLabels[kind]!)),
                    Expanded(
                      child: LinearProgressIndicator(
                        value: stats.totalWorks == 0
                            ? 0
                            : stats.works[kind]! / stats.totalWorks,
                        color: colors.primary,
                        backgroundColor: colors.surfaceContainerHighest,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('${stats.works[kind]}'),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Text(
              'Tempo registrado',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              'Assistindo: ${durationLabel(stats.watchedMinutes)}',
              textAlign: TextAlign.center,
            ),
            Text(
              'Jogando (manual): ${durationLabel(stats.playedMinutes)}',
              textAlign: TextAlign.center,
            ),
            Text(
              'Jogando (API): ${durationLabel(stats.syncedPlayedMinutes)}',
              textAlign: TextAlign.center,
            ),
            if (stats.readingMinutes > 0)
              Text(
                'Lendo: ${durationLabel(stats.readingMinutes)}',
                textAlign: TextAlign.center,
              ),
            if (stats.unknownDuration > 0)
              Text(
                '${stats.unknownDuration} atividades sem duração',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            const SizedBox(height: 12),
            Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFFFFE8F1) : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  child: Image.asset(
                    'assets/logo.png',
                    cacheWidth: 1086,
                    height: 44,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
