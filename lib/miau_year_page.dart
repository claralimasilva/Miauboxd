import 'dart:math' as math;
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'artist_statistics.dart';
import 'miau_rewards.dart';
import 'miau_rewards_page.dart' show MiauMedal;

import 'library.dart';
import 'miau_spacing.dart';
import 'miau_year.dart';
import 'share_image_file.dart';
import 'statistics.dart';

class MiauYearPage extends StatefulWidget {
  const MiauYearPage({
    super.key,
    required this.entries,
    required this.prefs,
    this.initialYear,
  });
  final int? initialYear;
  final List<MediaEntry> entries;
  final SharedPreferences prefs;

  @override
  State<MiauYearPage> createState() => _MiauYearPageState();
}

class _MiauYearPageState extends State<MiauYearPage> {
  final controller = PageController();
  final boundaries = List.generate(9, (_) => GlobalKey());
  final now = DateTime.now();
  late final years = ({
    ...MiauYear.availableYears(widget.entries, now),
    if (widget.initialYear != null &&
        widget.initialYear! <= now.year &&
        widget.initialYear! > 0)
      widget.initialYear!,
  }.toList()..sort((a, b) => b.compareTo(a)));
  late final editions = <int, MiauYear>{};
  late final credits = ArtistCreditIndex.decode(
    widget.prefs.getString(ArtistCreditIndex.key),
  );
  late final rewards = readRewards();

  Map<String, String> readRewards() {
    try {
      return MiauRewardStore(widget.prefs).readEligible(widget.entries);
    } catch (_) {
      return {};
    }
  }

  late int year = years.contains(widget.initialYear)
      ? widget.initialYear!
      : years.first;
  int index = 0;
  bool busy = false;
  bool includeTitles = false;

  MiauYear get edition => editions.putIfAbsent(
    year,
    () => MiauYear(
      widget.entries,
      year,
      now: now,
      credits: credits,
      unlockedRewards: rewards,
    ),
  );

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void move(int target) {
    if (busy || target < 0 || target >= boundaries.length) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpToPage(target);
    } else {
      controller.animateToPage(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  bool get sensitiveCard => index == 4 || index == 6;

  Future<void> share() async {
    if (busy || (sensitiveCard && !includeTitles)) return;
    final selected = index;
    setState(() => busy = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final render =
          boundaries[selected].currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (render == null || render.size.width <= 0) {
        throw StateError('Card indisponível');
      }
      final image = await render.toImage(
        pixelRatio: math.min(
          1080 / render.size.width,
          2400 / render.size.height,
        ),
      );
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
        'patinhas-do-ano-$year-${selected + 1}-${DateTime.now().microsecondsSinceEpoch}.png',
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

  List<String> lines(MiauYear data, int page) {
    final stats = data.stats;
    const names = {
      MediaKind.film: 'Filmes',
      MediaKind.series: 'Séries',
      MediaKind.anime: 'Animes',
      MediaKind.game: 'Jogos',
      MediaKind.book: 'Livros',
    };
    String time(int value) =>
        value > 0 ? durationLabel(value) : 'Sem tempo conhecido';
    return switch (page) {
      0 => [
        '${data.totalWorks} obras com registros no ano',
        '${stats.episodes} episódios',
        stats.completedBooksLabel,
        '${stats.activities} atividades',
        '${data.activeDays} dias ativos',
      ],
      1 => [
        for (final kind in names.keys)
          '${names[kind]}: ${data.worksByKind[kind]}',
      ],
      2 => [
        'Assistindo: ${time(stats.watchedMinutes)}',
        'Jogando (manual): ${time(stats.playedMinutes)}',
        'Jogando (API): ${time(stats.syncedPlayedMinutes)}',
        if (stats.readingMinutes > 0) 'Lendo: ${time(stats.readingMinutes)}',
        '${stats.unknownDuration} atividades sem duração conhecida',
        'Horas manuais e sincronizadas não são somadas.',
      ],
      3 => [
        'Maior sequência: ${data.longestStreak} dias',
        'Recorde diário: ${data.busiestDay} atividades',
        if (data.busiestMonth != null)
          'Mês mais ativo: ${const ['Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho', 'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro'][data.busiestMonth! - 1]}',
        if (data.genres.isNotEmpty)
          'Gêneros: ${data.genres.keys.take(3).join(', ')}',
      ],
      4 => [
        if (data.topRated.isEmpty && data.favorites.isEmpty)
          'Nenhuma obra avaliada ou favorita no período.',
        for (final (name, rating) in data.topRated)
          '$name · ${rating.toStringAsFixed(1)} ★',
        if (data.favorites.isNotEmpty)
          'Favoritos atuais: ${data.favorites.take(3).join(', ')}',
        'Notas e favoritos refletem o estado atual da biblioteca.',
      ],
      5 => [
        if (!data.hasPrevious)
          'Sem registros do ano anterior para comparar.'
        else ...[
          '${data.previous.year}: ${data.previous.activities} atividades',
          '${data.year}: ${stats.activities} atividades',
          '${data.previous.episodes} → ${stats.episodes} episódios',
          '${data.previous.completedBooks} → ${stats.completedBooks} livros lidos',
          if (data.matchedPeriod) 'Comparação até a mesma data dos dois anos.',
        ],
        'Patinhas do Ano · Miauboxd',
      ],
      6 => [
        if (data.artists.rows.isEmpty)
          'Ainda não há créditos disponíveis para o período.',
        for (final row in data.artists.rows.take(3))
          '${row.artist.name} · ${row.count} obras',
        'Cobertura: ${data.artists.covered}/${data.artists.total} obras concluídas com atividade no ano.',
        'Baseado no elenco já disponível neste aparelho.',
      ],
      7 => [
        '${data.medals.length} medalhas com registro de desbloqueio no ano',
        if (data.medals.isEmpty) 'Nenhuma medalha datada neste período.',
        for (final medal in data.medals.take(3)) medal.title,
        'Não inclui troféus Steam/PSN sem data de obtenção.',
      ],
      _ => [
        '${data.totalWorks} obras · ${stats.episodes} episódios',
        stats.completedBooksLabel,
        '${data.activeDays} dias ativos',
        'Assistindo: ${time(stats.watchedMinutes)}',
        'Jogando (manual): ${time(stats.playedMinutes)}',
        'Jogando (API): ${time(stats.syncedPlayedMinutes)}',
        '${data.medals.length} medalhas Miauboxd registradas',
      ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final data = edition;
    final colors = Theme.of(context).colorScheme;
    const titles = [
      'Patinhas do Ano',
      'Meu universo',
      'Tempo de diversão',
      'Meu ritmo',
      'Meus destaques',
      'Minha evolução',
      'Artistas do meu ano',
      'Minhas medalhas',
      'Meu ano em um card',
    ];
    const icons = [
      Icons.auto_awesome_rounded,
      Icons.movie_creation_outlined,
      Icons.schedule_rounded,
      Icons.calendar_month_rounded,
      Icons.favorite_outline_rounded,
      Icons.insights_rounded,
      Icons.people_outline_rounded,
      Icons.emoji_events_outlined,
      Icons.pets_rounded,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Patinhas do Ano'),
        actions: [
          DropdownButton<int>(
            value: year,
            onChanged: busy
                ? null
                : (value) {
                    if (value == null) return;
                    setState(() {
                      year = value;
                      index = 0;
                      includeTitles = false;
                    });
                    controller.jumpToPage(0);
                  },
            items: [
              for (final value in years)
                DropdownMenuItem(value: value, child: Text('$value')),
            ],
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  for (var i = 0; i < boundaries.length; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: LinearProgressIndicator(
                          value: i <= index ? 1 : 0,
                          semanticsLabel:
                              'Página ${i + 1} de ${boundaries.length}',
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: controller,
                physics: busy ? const NeverScrollableScrollPhysics() : null,
                itemCount: boundaries.length,
                onPageChanged: (value) => setState(() {
                  index = value;
                  includeTitles = false;
                }),
                itemBuilder: (context, page) => LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: RepaintBoundary(
                      key: boundaries[page],
                      child: Container(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              colors.primaryContainer,
                              Color.lerp(
                                colors.primaryContainer,
                                colors.surface,
                                0.22,
                              )!,
                            ],
                          ),
                          border: Border.all(color: colors.outlineVariant),
                          borderRadius: BorderRadius.circular(28),
                        ),
                        child: DefaultTextStyle(
                          style: TextStyle(
                            fontFamily: 'Nunito',
                            fontSize: 19,
                            color: colors.onPrimaryContainer,
                          ),
                          textAlign: TextAlign.center,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: CircleAvatar(
                                  radius: 32,
                                  backgroundColor: colors.surface,
                                  foregroundColor: colors.primary,
                                  child: Icon(icons[page], size: 32),
                                ),
                              ),
                              const SizedBox(height: 24),
                              Text(
                                titles[page],
                                style: TextStyle(
                                  fontFamily: 'Quicksand',
                                  fontSize: 32,
                                  color: colors.onPrimaryContainer,
                                ),
                              ),
                              Text('$year · ${data.editionLabel}'),
                              if (data.pilot)
                                const Text(
                                  'Edição especial de 2026 · registros até 28/12 · final em 30/12',
                                  style: TextStyle(fontSize: 13),
                                ),
                              const SizedBox(height: 24),
                              if (page == 7 && data.medals.isNotEmpty)
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: 8,
                                  children: [
                                    for (final medal in data.medals.take(3))
                                      MiauMedal(reward: medal, size: 56),
                                  ],
                                ),
                              for (final line in lines(data, page))
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: Text(line),
                                ),
                              const SizedBox(height: 16),
                              Image.asset(
                                'assets/logo.png',
                                cacheWidth: 1086,
                                height: 40,
                              ),
                              const Text(
                                'Miauboxd',
                                style: TextStyle(fontSize: 14),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (sensitiveCard)
              CheckboxListTile(
                value: includeTitles,
                onChanged: busy
                    ? null
                    : (value) => setState(() => includeTitles = value ?? false),
                title: Text(
                  index == 4
                      ? 'Incluir títulos e notas ao compartilhar'
                      : 'Incluir nomes de artistas ao compartilhar',
                ),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: MiauSpacing.buttonGap,
              runSpacing: MiauSpacing.buttonGap,
              children: [
                IconButton(
                  tooltip: 'Anterior',
                  onPressed: busy || index == 0 ? null : () => move(index - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
                FilledButton.icon(
                  onPressed: busy || (sensitiveCard && !includeTitles)
                      ? null
                      : share,
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Compartilhar card'),
                ),
                IconButton(
                  tooltip: 'Próximo',
                  onPressed: busy || index == boundaries.length - 1
                      ? null
                      : () => move(index + 1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
