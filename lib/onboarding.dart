// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'shared_catalog.dart';
import 'cloud_backup_panel.dart';
import 'cloud_backup.dart' show webAccountEnabled;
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
  static const count = 3;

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
                      const SizedBox(height: 12),
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.movie_outlined),
                          title: const Text('Catálogo de obras'),
                          subtitle: Text(
                            !webAccountEnabled
                                ? 'Use o catálogo Miau compartilhado sem criar conta. A configuração de chaves próprias será liberada com o acesso seguro à Conta Miau.'
                                : sharedCatalogEnabled
                                ? 'O catálogo Miau funciona sem configurar chaves ou criar conta. Usar chaves próprias nos Ajustes → Catálogos e disponibilidade permite mais consultas e ajuda a poupar o catálogo compartilhado. Se a sua cota acabar, o Miauboxd usa o catálogo Miau quando disponível.'
                                : 'Você pode começar agora. Se quiser configurar suas próprias chaves de API, elas estão em Ajustes → Catálogos e disponibilidade.',
                          ),
                        ),
                      ),
                    ],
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
                    webAccountEnabled
                        ? 'Se quiser importar jogos, horas e conquistas, abra Ajustes → Jogos e integrações. Na Steam, informe sua chave da API e seu SteamID64. Na PlayStation, use a autorização NPSSO da sua própria conta. Essas integrações são opcionais.'
                        : 'Você pode cadastrar e registrar jogos manualmente. As conexões pessoais com Steam e PlayStation permanecem no Android até a liberação da Conta Miau Web.',
                    [
                      ListTile(
                        leading: const Icon(Icons.videogame_asset_outlined),
                        title: const Text('Steam e PlayStation'),
                        subtitle: Text(
                          webAccountEnabled
                              ? 'Instruções e conexão nos Ajustes'
                              : 'Integrações pessoais disponíveis no Android',
                        ),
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
