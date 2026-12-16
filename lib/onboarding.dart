// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catalog_screen.dart';
import 'shared_catalog.dart';
import 'cloud_backup_panel.dart';
import 'discover_preferences.dart';
import 'library.dart';

const onboardingKey = 'miauboxd_onboarding_v1';

class MiauOnboarding extends StatefulWidget {
  const MiauOnboarding({
    super.key,
    required this.prefs,
    required this.onFinished,
    this.entries = const [],
    this.restore,
  });
  final List<MediaEntry> entries;
  final Future<bool> Function(List<MediaEntry>)? restore;

  final SharedPreferences prefs;
  final VoidCallback onFinished;

  @override
  State<MiauOnboarding> createState() => _MiauOnboardingState();
}

class _MiauOnboardingState extends State<MiauOnboarding> {
  final controller = PageController();
  int page = 0;
  bool finishing = false;
  static const count = 4;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> finish() async {
    if (finishing) return;
    setState(() => finishing = true);
    var saved = false;
    try {
      saved = await widget.prefs.setBool(onboardingKey, true);
    } catch (_) {
      // Keep the final page available if the preference could not be saved.
    }
    if (!mounted) return;
    if (saved) {
      widget.onFinished();
    } else {
      setState(() => finishing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível salvar. Tente novamente.'),
        ),
      );
    }
  }

  Widget slide(IconData icon, String title, String body, List<Widget> extra) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: Icon(icon, size: 64, color: theme.colorScheme.primary)),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: 12),
          Text(body, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          ...extra,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Row(
                children: [
                  for (var i = 0; i < count; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Semantics(
                          label: 'Etapa ${i + 1} de $count',
                          selected: i == page,
                          child: Container(
                            height: 5,
                            decoration: BoxDecoration(
                              color: i <= page
                                  ? colors.primary
                                  : colors.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: controller,
                onPageChanged: (value) => setState(() => page = value),
                children: [
                  slide(
                    Icons.pets_rounded,
                    'Boas-vindas ao Miauboxd!',
                    'Seu diário de filmes, séries, animes e jogos. Organize o que quer ver, acompanhe episódios e registre suas avaliações.',
                    [
                      Image.asset(
                        'assets/logo.png',
                        height: 84,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(height: 12),
                      CloudBackupPanel(
                        entries: widget.entries,
                        restore: widget.restore ?? ((_) async => false),
                        accountOnly: true,
                      ),
                    ],
                  ),
                  slide(
                    Icons.key_rounded,
                    'Configure os catálogos',
                    sharedCatalogEnabled
                        ? 'Entre na Conta Miau para usar o catálogo compartilhado de filmes, séries e jogos. Chaves pessoais são opcionais. TVmaze, Jikan e AniList continuam disponíveis sem chave.'
                        : 'Para filmes e séries, configure a chave TMDB e, se quiser, OMDb para notas IMDb. Para jogos, use RAWG. TVmaze, Jikan e AniList não precisam de chave. Toque em Como conseguir as chaves para abrir os sites e siga as instruções. Você pode configurar agora ou depois.',
                    [const CatalogSettings()],
                  ),
                  slide(
                    Icons.live_tv_rounded,
                    'Seus streamings',
                    'Selecione os serviços que você assina. Eles terão prioridade em Onde assistir; as outras opções ficam em Ver mais.',
                    [StreamingPreferencesTile(prefs: widget.prefs)],
                  ),
                  slide(
                    Icons.sports_esports_rounded,
                    'Conecte suas plataformas',
                    'Se quiser importar jogos, horas e conquistas, abra Ajustes → Jogos e integrações. Na Steam, informe sua chave da API e seu SteamID64. Na PlayStation, use a autorização NPSSO da sua própria conta. Essas integrações são opcionais.',
                    const [
                      ListTile(
                        leading: Icon(Icons.videogame_asset_outlined),
                        title: Text('Steam e PlayStation'),
                        subtitle: Text('Instruções e conexão nos Ajustes'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: page == count - 1
                  ? SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: finishing ? null : finish,
                        child: const Text('Começar a usar'),
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text('${page + 1}/$count · Deslize para continuar'),
                        const SizedBox(width: 8),
                        const Icon(Icons.swipe_left_rounded),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class StreamingPreferencesTile extends StatefulWidget {
  const StreamingPreferencesTile({super.key, required this.prefs});
  final SharedPreferences prefs;

  @override
  State<StreamingPreferencesTile> createState() =>
      _StreamingPreferencesTileState();
}

class _StreamingPreferencesTileState extends State<StreamingPreferencesTile> {
  @override
  Widget build(BuildContext context) {
    final current = (widget.prefs.getStringList(discoverSubscriptionsKey) ?? [])
        .toSet();
    return Card(
      child: ListTile(
        leading: const Icon(Icons.live_tv_rounded),
        title: const Text('Meus streamings'),
        subtitle: Text(
          current.isEmpty ? 'Nenhum selecionado' : current.join(', '),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          final selected = {...current};
          final result = await showDialog<Set<String>>(
            context: context,
            builder: (context) => StatefulBuilder(
              builder: (context, update) => AlertDialog(
                title: const Text('Meus streamings'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final name in discoverStreamingNames)
                        CheckboxListTile(
                          title: Text(name),
                          value: selected.contains(name),
                          onChanged: (value) => update(() {
                            if (value == true) {
                              selected.add(name);
                            } else {
                              selected.remove(name);
                            }
                          }),
                        ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, selected),
                    child: const Text('Salvar'),
                  ),
                ],
              ),
            ),
          );
          if (!mounted || result == null) return;
          await widget.prefs.setStringList(
            discoverSubscriptionsKey,
            result.toList(),
          );
          if (mounted) setState(() {});
        },
      ),
    );
  }
}
