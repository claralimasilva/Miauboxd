// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
import 'miau_spacing.dart';
import 'miau_year_page.dart';
import 'miau_awards_page.dart';

/// The first year is a special local retrospective pilot. Regular campaigns
/// begin when the voting season starts and stay through the final recap week.
int? patinhasCampaignYear(DateTime now) {
  final date = now.toLocal();
  if (date.year == 2026) {
    return date.month == 12 && date.day >= 17 ? 2026 : null;
  }
  if (date.year >= 2027 && date.month >= 11) return date.year;
  if (date.year >= 2028 && date.month == 1 && date.day <= 7) {
    return date.year - 1;
  }
  return null;
}

String patinhasSeenKey(int year) => 'patinhas_campaign_seen_v1_$year';

class DiaryShortcut {
  const DiaryShortcut(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
}

/// Shared responsive shortcuts for the library and diary. Each tile uses the
/// same dimensions, including when one label wraps or text size is increased.
class CompactDiaryShortcuts extends StatelessWidget {
  const CompactDiaryShortcuts({super.key, required this.shortcuts});
  final List<DiaryShortcut> shortcuts;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final available = constraints.maxWidth.clamp(0.0, 880.0).toDouble();
      final columns = available < 300 || scaler.scale(14) > 20 ? 1 : 2;
      const gap = 8.0;
      final width = ((available - gap * (columns - 1)) / columns)
          .clamp(0.0, 240.0)
          .toDouble();
      final style =
          (Theme.of(context).textTheme.labelLarge ?? const TextStyle())
              .copyWith(fontSize: 13);
      var height = 48.0;
      for (final shortcut in shortcuts) {
        final painter =
            TextPainter(
              text: TextSpan(text: shortcut.label, style: style),
              textDirection: Directionality.of(context),
              textScaler: scaler,
              maxLines: columns == 2 ? 1 : null,
              ellipsis: columns == 2 ? '…' : null,
            )..layout(
              maxWidth: (width - 52)
                  .clamp(1.0, width > 1 ? width : 1.0)
                  .toDouble(),
            );
        final needed = painter.height + 20;
        if (needed > height) height = needed;
        painter.dispose();
      }
      return Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: width * columns + gap * (columns - 1),
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final shortcut in shortcuts)
                SizedBox(
                  width: width,
                  height: height,
                  child: OutlinedButton(
                    onPressed: shortcut.onTap,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(shortcut.icon, size: 20),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            shortcut.label,
                            textAlign: TextAlign.center,
                            maxLines: columns == 2 ? 1 : null,
                            overflow: columns == 2
                                ? TextOverflow.ellipsis
                                : null,
                            style: style,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

const patinhasAnimatedAsset =
    'assets/banner_patinhas_do_ano_2026_corrigido.gif';
const patinhasStaticAsset = 'assets/patinhas_banner_2026_estatico.png';
const patinhasPosterAsset = 'assets/patinhas_poster_2026.png';
const patinhasEventAnimatedAsset = 'assets/patinhas_evento_2026.gif';
const patinhasEventStaticAsset = 'assets/patinhas_evento_2026_estatico.png';

String? patinhasEventArt(int year, {required bool reducedMotion}) =>
    year == 2026
    ? (reducedMotion ? patinhasEventStaticAsset : patinhasEventAnimatedAsset)
    : null;

bool patinhasUseAnimatedArt(
  int year,
  DateTime now, {
  required bool reducedMotion,
}) =>
    year == 2026 &&
    now.toLocal().isBefore(DateTime(2026, 12, 29)) &&
    !reducedMotion;

class PatinhasCampaignBanner extends StatelessWidget {
  const PatinhasCampaignBanner({
    super.key,
    required this.year,
    required this.onTap,
    this.now,
  });
  final int year;
  final VoidCallback onTap;
  final DateTime? now;
  static const double height = 48;
  static double heightFor(double width, int year, double scaledText) =>
      year == 2026 && scaledText <= 20 && width.isFinite && width > 0
      ? width * 207 / 2496
      : height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final date = now ?? DateTime.now();
    final useArt =
        year == 2026 && MediaQuery.textScalerOf(context).scale(14) <= 20;
    Widget fallback() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.pets_rounded, size: 22),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'Patinhas do Ano $year',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'Quicksand', fontSize: 16),
            ),
          ),
        ],
      ),
    );
    final asset =
        patinhasUseAnimatedArt(
          year,
          date,
          reducedMotion: MediaQuery.disableAnimationsOf(context),
        )
        ? patinhasAnimatedAsset
        : patinhasStaticAsset;
    return Semantics(
      button: true,
      label: 'Patinhas do Ano $year. Retrospectiva e premiações da comunidade.',
      child: Material(
        color: useArt ? Colors.transparent : colors.primaryContainer,
        child: InkWell(
          key: const ValueKey('patinhas-campaign-banner'),
          onTap: onTap,
          child: SizedBox(
            width: double.infinity,
            height: heightFor(
              MediaQuery.sizeOf(context).width,
              year,
              MediaQuery.textScalerOf(context).scale(14),
            ),
            child: useArt
                ? Image.asset(
                    asset,
                    fit: BoxFit.contain,
                    alignment: Alignment.topCenter,
                    gaplessPlayback: false,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => fallback(),
                  )
                : fallback(),
          ),
        ),
      ),
    );
  }
}

class PatinhasCampaignDialog extends StatelessWidget {
  const PatinhasCampaignDialog({super.key, required this.year});
  final int year;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final local = DateTime.now();
    final pilot = year == 2026;
    final message = pilot
        ? local.isBefore(DateTime(2026, 12, 29))
              ? 'Confira sua retrospectiva especial e acompanhe as premiações da comunidade. Prévia até 28/12; edição final em 30/12.'
              : local.isBefore(DateTime(2026, 12, 30))
              ? 'A prévia foi encerrada. A retrospectiva final chega em 30/12.'
              : 'Sua retrospectiva final de 2026 chegou! Confira também as premiações da comunidade.'
        : 'Reviva seu ano e confira a votação, o calendário e os resultados das premiações.';
    Widget heading() => Column(
      children: [
        Icon(Icons.pets_rounded, size: 42, color: colors.primary),
        const SizedBox(height: 8),
        Text(
          'Patinhas do Ano $year',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
      ],
    );
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pilot)
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.asset(
                  patinhasPosterAsset,
                  fit: BoxFit.contain,
                  semanticLabel: 'Patinhas do Ano 2026. Um ano de histórias, emoções e patinhas.',
                  errorBuilder: (_, _, _) => heading(),
                ),
              )
            else
              heading(),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Agora não'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Ver Patinhas do Ano'),
        ),
      ],
    );
  }
}

class PatinhasCampaignPage extends StatelessWidget {
  const PatinhasCampaignPage({
    super.key,
    required this.year,
    required this.entries,
    required this.prefs,
    this.onOpenWork,
  });
  final Future<void> Function(MediaEntry)? onOpenWork;
  final int year;
  final List<MediaEntry> entries;
  final SharedPreferences prefs;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Patinhas do Ano')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        PatinhasEventHero(year: year),
        const SizedBox(height: 20),
        Card(
          child: ListTile(
            leading: const Icon(Icons.auto_awesome_rounded),
            title: const Text('Minha retrospectiva'),
            subtitle: Text(
              year == 2026
                  ? 'Prévia até 28/12 · edição final em 30/12'
                  : 'Suas estatísticas, histórias e cards do ano',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => MiauYearPage(
                  entries: entries,
                  prefs: prefs,
                  initialYear: year,
                ),
              ),
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.emoji_events_outlined),
            title: const Text('Miau de Ouro e Bola de Pelo de Ouro'),
            subtitle: const Text(
              'Votar, consultar calendário e ver resultados quando publicados',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => MiauAwardsPage(onOpenWork: onOpenWork),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Sua retrospectiva é pessoal. As premiações são votadas pela comunidade.',
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}

class PatinhasEventHero extends StatelessWidget {
  const PatinhasEventHero({super.key, required this.year});
  final int year;

  @override
  Widget build(BuildContext context) {
    final reducedMotion =
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled;
    final art = patinhasEventArt(year, reducedMotion: reducedMotion);
    Widget fallback() => Column(
      children: [
        Icon(
          Icons.pets_rounded,
          size: 48,
          color: Theme.of(context).colorScheme.primary,
        ),
        Text(
          'Patinhas do Ano $year',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 8),
        const Text(
          'Um ano de histórias, emoções e patinhas.',
          textAlign: TextAlign.center,
        ),
      ],
    );
    if (art == null) return fallback();
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Image.asset(
            art,
            fit: BoxFit.contain,
            semanticLabel:
                'Patinhas do Ano $year. Minha retrospectiva, Miau de Ouro e Bola de Pelo de Ouro.',
            errorBuilder: (_, _, _) => fallback(),
          ),
        ),
      ),
    );
  }
}
