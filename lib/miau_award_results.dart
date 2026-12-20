import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';

import 'miau_award_result_model.dart';
import 'miau_award_service.dart';
import 'miau_awards.dart';
import 'miau_awards_page.dart' show MiauAwardTrophy;
import 'share_image_file.dart';

class AwardResultsHistoryPage extends StatefulWidget {
  const AwardResultsHistoryPage({super.key, this.service});
  final MiauAwardService? service;
  @override
  State<AwardResultsHistoryPage> createState() =>
      _AwardResultsHistoryPageState();
}

class _AwardResultsHistoryPageState extends State<AwardResultsHistoryPage> {
  List<int> years = [];
  bool loading = false, failed = false;
  final cache = <int, AwardPublishedResults>{};
  @override
  void initState() {
    super.initState();
    if (widget.service != null) load();
  }

  Future<void> load() async {
    if (loading || widget.service == null) return;
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final rows = await widget.service!.publishedYears();
      if (mounted) setState(() => years = rows);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<AwardPublishedResults?> read(int year) async {
    if (cache.containsKey(year)) return cache[year];
    final result = await widget.service!.results(year);
    if (result != null) cache[year] = result;
    return result;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Resultados e histórico')),
    body: RefreshIndicator(
      onRefresh: load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (loading) const LinearProgressIndicator(),
          if (failed)
            TextButton(
              onPressed: load,
              child: const Text('Falha ao consultar. Tentar novamente'),
            ),
          if (years.isEmpty && !loading && !failed)
            const Text(
              'Nenhuma edição publicada até o momento.',
              textAlign: TextAlign.center,
            ),
          for (final year in years)
            Card(
              child: ListTile(
                leading: const Icon(Icons.emoji_events_outlined),
                title: Text('Edição $year'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        AwardResultsPage(year: year, read: () => read(year)),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class AwardResultsPage extends StatefulWidget {
  const AwardResultsPage({super.key, required this.year, required this.read});
  final int year;
  final Future<AwardPublishedResults?> Function() read;
  @override
  State<AwardResultsPage> createState() => _AwardResultsPageState();
}

class _AwardResultsPageState extends State<AwardResultsPage> {
  late Future<AwardPublishedResults?> result = widget.read();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('Vencedores ${widget.year}')),
    body: FutureBuilder<AwardPublishedResults?>(
      future: result,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() => result = widget.read()),
              child: const Text('Falha ao consultar. Tentar novamente'),
            ),
          );
        }
        final data = snapshot.data;
        if (data == null) {
          return const Center(child: Text('Resultado não publicado.'));
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final prize in AwardPrize.values) ...[
              Center(child: MiauAwardTrophy(prize: prize)),
              Text(
                prize.label,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              for (final category in data.categories.where(
                (c) => c.category.prize == prize,
              ))
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          category.category.label,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text('${category.total} votos válidos'),
                        if (category.winners.isEmpty)
                          const Text('Sem vencedor'),
                        for (final winner in category.winners)
                          ListTile(
                            leading: const Icon(Icons.emoji_events),
                            title: Text(winner.title),
                            subtitle: Text(
                              '${winner.votes} votos · ${winner.percent.toStringAsFixed(1)}%',
                            ),
                          ),
                        if (category.winners.length > 1)
                          const Text('Empate — vencedores compartilhados'),
                        if (category.entries.isNotEmpty)
                          ExpansionTile(
                            title: const Text('Todos os indicados'),
                            children: [
                              for (final row in category.entries)
                                ListTile(
                                  title: Text(row.title),
                                  trailing: Text(
                                    '${row.votes} · ${row.percent.toStringAsFixed(1)}%',
                                  ),
                                ),
                            ],
                          ),
                        if (category.winners.isNotEmpty)
                          OutlinedButton.icon(
                            onPressed: () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => _WinnerCard(
                                  year: data.year,
                                  result: category,
                                ),
                              ),
                            ),
                            icon: const Icon(Icons.share_outlined),
                            label: const Text('Compartilhar resultado'),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        );
      },
    ),
  );
}

class _WinnerCard extends StatefulWidget {
  const _WinnerCard({required this.year, required this.result});
  final int year;
  final AwardCategoryResult result;
  @override
  State<_WinnerCard> createState() => _WinnerCardState();
}

class _WinnerCardState extends State<_WinnerCard> {
  final boundary = GlobalKey();
  bool busy = false;
  Future<void> share() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final render =
          boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (render == null || render.size.width <= 0) {
        throw StateError('Card unavailable');
      }
      final image = await render.toImage(
        pixelRatio: (1080 / render.size.width).clamp(0.1, 3.0).toDouble(),
      );
      final bytes = await (() async {
        try {
          return await image.toByteData(format: ui.ImageByteFormat.png);
        } finally {
          image.dispose();
        }
      })();
      if (bytes == null) throw StateError('Image unavailable');
      final file = await createShareImage(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        'miau-premio-${widget.year}-${DateTime.now().microsecondsSinceEpoch}.png',
      );
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(files: [file]));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível compartilhar o resultado.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final winners = widget.result.winners.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Compartilhar resultado')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          RepaintBoundary(
            key: boundary,
            child: Container(
              color: colors.primaryContainer,
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0.8, end: 1),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 350),
                    builder: (_, value, child) =>
                        Transform.scale(scale: value, child: child),
                    child: MiauAwardTrophy(prize: widget.result.category.prize),
                  ),
                  Text(
                    '${widget.result.category.prize.label} · ${widget.year}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.onPrimaryContainer,
                      fontSize: 22,
                    ),
                  ),
                  Text(
                    widget.result.category.label,
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                  for (final winner in winners.take(6))
                    Text(
                      winner.title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.onPrimaryContainer,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  if (winners.length > 6)
                    Text(
                      'E mais ${winners.length - 6} vencedores empatados',
                      style: TextStyle(color: colors.onPrimaryContainer),
                    ),
                  Text(
                    'Miauboxd · Resultado oficial',
                    style: TextStyle(color: colors.onPrimaryContainer),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: busy ? null : share,
            icon: const Icon(Icons.share_outlined),
            label: const Text('Compartilhar card'),
          ),
        ],
      ),
    );
  }
}
