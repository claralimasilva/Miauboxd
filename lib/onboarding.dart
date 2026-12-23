// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'miau_spacing.dart';
import 'shared_catalog.dart';
import 'cloud_backup_panel.dart';
import 'cloud_backup.dart' show MiauCloud, webAccountEnabled;
import 'discover_preferences.dart';
import 'library.dart';
import 'welcome_follow_suggestions.dart';

const onboardingKey = 'miauboxd_onboarding_v1';

class MiauOnboarding extends StatefulWidget {
  const MiauOnboarding({
    super.key,
    required this.prefs,
    required this.onFinished,
    this.entries = const [],
    this.restore,
    this.suggestFollows = false,
  });
  final bool suggestFollows;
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
  bool _suggestionsOpen = false;

  Future<void> _accountConnected() async {
    if (!widget.suggestFollows || _suggestionsOpen || !mounted) return;
    _suggestionsOpen = true;
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final user = cloud.userId;
      if (!mounted ||
          user == null ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final key = 'welcome_follow_suggestions_v1:$user';
      if (widget.prefs.getBool(key) == true) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => WelcomeFollowSuggestionsPage(user: user),
        ),
      );
      await widget.prefs.setBool(key, true);
    } catch (_) {
      // Optional suggestions never block account creation or the welcome.
    } finally {
      client.close();
      _suggestionsOpen = false;
    }
  }

  static const count = 3;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void goTo(int target) {
    if (finishing ||
        !controller.hasClients ||
        target < 0 ||
        target >= count ||
        target == page) {
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpToPage(target);
    } else {
      controller.animateToPage(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  KeyEventResult handleNavigationKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        ModalRoute.of(context)?.isCurrent != true ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused?.widget is EditableText ||
        focused?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    final target = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => page - 1,
      LogicalKeyboardKey.arrowRight => page + 1,
      _ => null,
    };
    if (target == null) return KeyEventResult.ignored;
    goTo(target);
    return KeyEventResult.handled;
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
    final desktop = MediaQuery.sizeOf(context).width >= 900;
    final content = Column(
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
                    cacheWidth: 1086,
                    height: 84,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: 12),
                  CloudBackupPanel(
                    entries: widget.entries,
                    restore: widget.restore ?? ((_) async => false),
                    accountOnly: true,
                    onConnected: _accountConnected,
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
                            ? 'O catálogo Miau funciona sem configurar chaves ou criar conta. Usar chaves próprias nos Perfil → Ajustes → Catálogo e disponibilidade permite mais consultas e ajuda a poupar o catálogo compartilhado. Se a sua cota acabar, o Miauboxd usa o catálogo Miau quando disponível.'
                            : 'Você pode começar agora. Se quiser configurar suas próprias chaves de API, elas estão em Perfil → Ajustes → Catálogo e disponibilidade.',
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
                    ? 'Se quiser importar jogos, horas e conquistas, abra Perfil → Ajustes → Integrações de jogos. Na Steam, informe sua chave da API e seu SteamID64. Na PlayStation, use a autorização NPSSO da sua própria conta. Essas integrações são opcionais.'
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                desktop
                    ? 'Etapa ${page + 1} de $count · Use os botões ou as setas do teclado'
                    : '${page + 1}/$count · Deslize ou use os botões',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('onboarding-previous'),
                      onPressed: page == 0 || finishing
                          ? null
                          : () => goTo(page - 1),
                      icon: const Icon(Icons.arrow_back_rounded),
                      label: const Text('Anterior'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: page == count - 1
                        ? FilledButton(
                            onPressed: finishing ? null : finish,
                            child: const Text('Começar a usar'),
                          )
                        : FilledButton(
                            key: const ValueKey('onboarding-next'),
                            onPressed: finishing ? null : () => goTo(page + 1),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Flexible(child: Text('Próximo')),
                                SizedBox(width: 6),
                                Icon(Icons.arrow_forward_rounded),
                              ],
                            ),
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
    return Scaffold(
      body: SafeArea(
        child: Focus(
          autofocus: true,
          onKeyEvent: handleNavigationKey,
          child: desktop
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Card(
                        margin: EdgeInsets.zero,
                        clipBehavior: Clip.antiAlias,
                        child: content,
                      ),
                    ),
                  ),
                )
              : content,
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
                actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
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
