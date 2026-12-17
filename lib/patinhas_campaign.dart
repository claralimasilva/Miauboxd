// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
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
  final VoidCallback onTap;
}

class CompactDiaryShortcuts extends StatelessWidget {
  const CompactDiaryShortcuts({super.key, required this.shortcuts});
  final List<DiaryShortcut> shortcuts;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14);
      final columns = constraints.maxWidth < 300 || scale > 20
          ? 1
          : constraints.maxWidth >= 720
          ? 4
          : 2;
      const gap = 8.0;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final shortcut in shortcuts)
            SizedBox(
              width: width,
              child: OutlinedButton(
                onPressed: shortcut.onTap,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(shortcut.icon, size: 17),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        shortcut.label,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class PatinhasCampaignBanner extends StatelessWidget {
  const PatinhasCampaignBanner({
    super.key,
    required this.year,
    required this.onTap,
  });
  final int year;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.primaryContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: colors.surface,
                foregroundColor: colors.primary,
                child: const Icon(Icons.pets_rounded, size: 27),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Patinhas do Ano $year',
                      style: TextStyle(
                        fontFamily: 'Fredoka',
                        fontSize: 20,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    Text(
                      'Sua retrospectiva e as premiações da comunidade',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: colors.onPrimaryContainer,
              ),
            ],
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
  Widget build(BuildContext context) => AlertDialog(
    icon: Icon(
      Icons.pets_rounded,
      size: 42,
      color: Theme.of(context).colorScheme.primary,
    ),
    title: Text('Patinhas do Ano $year', textAlign: TextAlign.center),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Um ano de histórias, emoções e patinhas.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            year == 2026
                ? 'Confira sua prévia especial de 2026. A retrospectiva final chega em 30 de dezembro.'
                : 'Reviva seu ano e confira a votação, o calendário e os resultados das premiações.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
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

class PatinhasCampaignPage extends StatelessWidget {
  const PatinhasCampaignPage({
    super.key,
    required this.year,
    required this.entries,
    required this.prefs,
  });
  final int year;
  final List<MediaEntry> entries;
  final SharedPreferences prefs;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Patinhas do Ano')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: Icon(
            Icons.pets_rounded,
            size: 48,
            color: Theme.of(context).colorScheme.primary,
          ),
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
              MaterialPageRoute(builder: (_) => const MiauAwardsPage()),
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
