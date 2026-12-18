part of 'main.dart';

/// Settings retain their own storage namespace while the overlay is closed.
class _SettingsTab extends StatefulWidget {
  const _SettingsTab({required this.sections});
  final List<Widget> Function(BuildContext) sections;

  @override
  State<_SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<_SettingsTab>
    with AutomaticKeepAliveClientMixin<_SettingsTab> {
  final bucket = PageStorageBucket();
  final scroll = ScrollController(keepScrollOffset: false);

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return PageStorage(
      bucket: bucket,
      child: Builder(
        builder: (context) => LayoutBuilder(
          builder: (context, constraints) => ListView(
            key: const ValueKey('settings-scroll'),
            controller: scroll,
            primary: false,
            padding: EdgeInsets.symmetric(
              horizontal: constraints.maxWidth > 760
                  ? (constraints.maxWidth - 728) / 2
                  : 16,
              vertical: 16,
            ),
            children: widget.sections(context),
          ),
        ),
      ),
    );
  }
}

class _SettingsHeading extends StatelessWidget {
  const _SettingsHeading(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
    child: Text(
      label,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

extension _LibrarySettingsPage on _LibraryScreenState {
  Future<bool> restoreAccountLibrary(List<MediaEntry> next) async {
    if (savingProgress || !mounted) return false;
    final ok = await saveSteamLibrary(next);
    if (ok && mounted) {
      await calendar.schedule(items);
      refreshCalendar(force: true);
    }
    return ok;
  }

  List<Widget> settingsSections(BuildContext context) => [
    const _SettingsHeading('Conta Miau e perfil'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-account'),
        maintainState: true,
        dense: true,
        leading: const Icon(Icons.cloud_outlined),
        title: const Text('Conta Miau e backup'),
        subtitle: const Text('Nuvem, importação e exportação'),
        children: [
          BackupPanel(
            entries: items,
            resetLocal: resetAccountLibrary,
            onSignedOut: view.onAccountReset,
            onConnected: () => unawaited(initializeSocialSync()),
            restore: restoreAccountLibrary,
          ),
        ],
      ),
    ),
    Card(
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.privacy_tip_outlined),
        title: const Text('Privacidade social'),
        subtitle: const Text('Perfil, compartilhamento e sincronização'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => SocialProfilePage(
              privacyOnly: true,
              onSocialChanged: scheduleSocialSync,
            ),
          ),
        ),
      ),
    ),
    const _SettingsHeading('Aparência e experiência'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-appearance'),
        maintainState: true,
        dense: true,
        leading: const Icon(Icons.palette_outlined),
        title: const Text('Aparência'),
        subtitle: const Text('Cores e tema'),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Estilo de cores'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final palette in MiauPalette.values)
                        ChoiceChip(
                          avatar: CircleAvatar(
                            backgroundColor: Color(palette.seed),
                            radius: 9,
                          ),
                          label: Text(palette.label),
                          selected: view.palette == palette,
                          onSelected: (_) =>
                              view.onPaletteChanged?.call(palette),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text('Modo de exibição'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mode in ThemeMode.values)
                        ChoiceChip(
                          label: Text(switch (mode) {
                            ThemeMode.system => 'Automático',
                            ThemeMode.light => 'Claro',
                            ThemeMode.dark => 'Escuro',
                          }),
                          avatar: Icon(switch (mode) {
                            ThemeMode.system => Icons.brightness_auto_rounded,
                            ThemeMode.light => Icons.light_mode_rounded,
                            ThemeMode.dark => Icons.dark_mode_rounded,
                          }),
                          selected: view.themeMode == mode,
                          onSelected: (_) => view.onThemeChanged?.call(mode),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-experience'),
        dense: true,
        leading: const Icon(Icons.visibility_off_outlined),
        title: const Text('Experiência de uso'),
        subtitle: const Text('Antisspoiler e feedback tátil'),
        children: [
          SwitchListTile(
            title: const Text('Modo antisspoiler'),
            subtitle: const Text(
              'Oculta títulos, imagens e sinopses de episódios não assistidos.',
            ),
            value: view.prefs.getBool(spoilerProtectionKey) ?? false,
            onChanged: (value) async {
              await view.prefs.setBool(spoilerProtectionKey, value);
              rebuild(() {});
            },
          ),
          SwitchListTile(
            title: const Text('Feedback tátil'),
            subtitle: const Text(
              'Vibração sutil ao registrar progresso e avaliações.',
            ),
            value: view.prefs.getBool(hapticFeedbackKey) ?? true,
            onChanged: (value) async {
              await view.prefs.setBool(hapticFeedbackKey, value);
              rebuild(() {});
            },
          ),
        ],
      ),
    ),
    const _SettingsHeading('Notificações e widgets'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-notifications'),
        maintainState: true,
        dense: true,
        leading: const Icon(Icons.widgets_outlined),
        title: const Text('Widgets e notificações'),
        subtitle: const Text('Tela inicial e lembretes'),
        children: [
          if (isWebRuntime)
            WebPushTile(
              onEnabled: () async {
                await syncWorkReminders(items, view.prefs);
                await calendar.schedule(items);
              },
            ),
          if (isAndroidNative)
            HomeWidgetSettings(
              prefs: view.prefs,
              onChanged: () =>
                  publishHomeWidgets(items, calendar.releases, view.prefs),
            ),
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: const Text('Lembretes por obra'),
            subtitle: Text(
              '${items.where((item) => item.reminder != null).length} configurados',
            ),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => WorkRemindersPage(
                  entries: items,
                  onOpen: (entry) => edit(entry),
                ),
              ),
            ),
          ),
          if (!isWebRuntime)
            AndroidServicesPanel(
              prefs: view.prefs,
              active: false,
              showUpdates: false,
              onNotificationsChanged: () async {
                await syncWorkReminders(items, view.prefs);
                await calendar.schedule(items);
                calendarChanged();
              },
            ),
        ],
      ),
    ),
    const _SettingsHeading('Catálogo e integrações'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-catalog'),
        maintainState: true,
        dense: true,
        leading: const Icon(Icons.live_tv_rounded),
        title: const Text('Catálogos e disponibilidade'),
        subtitle: const Text('Fontes, região e chaves pessoais'),
        children: [
          AvailabilityCountryTile(prefs: view.prefs),
          StreamingPreferencesTile(prefs: view.prefs),
          ListTile(
            leading: const Icon(Icons.image_search_outlined),
            title: const Text('Completar capas e sinopses'),
            subtitle: const Text(
              'Revisar obras incompletas sem consultas automáticas',
            ),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => _MetadataReviewPage(
                  entries: () => List.of(items),
                  onOpen: (entry) => edit(entry),
                ),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.visibility_off_outlined),
            title: const Text('Obras ocultas no Descobrir'),
            subtitle: const Text('Gerenciar obras bloqueadas'),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => HiddenDiscoverPage(
                  prefs: view.prefs,
                  onChanged: scheduleCloudBackup,
                ),
              ),
            ),
          ),
          if (webAccountEnabled)
            const CatalogSettings()
          else
            const ListTile(
              title: Text('Catálogo Miau'),
              subtitle: Text(
                'Use o catálogo compartilhado na prévia web. Chaves pessoais serão liberadas com a Conta Miau.',
              ),
            ),
        ],
      ),
    ),
    if (webAccountEnabled)
      Card(
        child: ExpansionTile(
          key: const PageStorageKey<String>('settings-games'),
          maintainState: true,
          dense: true,
          leading: const Icon(Icons.sports_esports_outlined),
          title: const Text('Jogos e integrações'),
          subtitle: const Text('Steam e PlayStation'),
          children: [
            Card(
              child: Column(
                children: [
                  for (final provider in ['Steam', 'PlayStation'])
                    ListTile(
                      leading: const Icon(Icons.sync_rounded),
                      title: Text('Sincronizar $provider agora'),
                      subtitle: Text(
                        lastSyncLabel(
                          view.prefs.getInt(
                            provider == 'Steam'
                                ? 'steam_last_sync'
                                : 'psn_last_sync',
                          ),
                        ),
                      ),
                      onTap: syncingSteam || syncingPlayStation
                          ? null
                          : () async {
                              if (provider == 'Steam') {
                                await syncSteamOnOpen(force: true);
                              } else {
                                await syncPlayStationOnOpen(force: true);
                              }
                              if (mounted) rebuild(() {});
                            },
                    ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.sports_esports_outlined),
              title: const Text('Integração Steam'),
              subtitle: const Text('Biblioteca, horas e conquistas'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => SteamPage(
                    entries: items,
                    prefs: view.prefs,
                    save: saveSteamLibrary,
                  ),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.sports_esports_outlined),
              title: const Text('Integração PlayStation'),
              subtitle: const Text('PS4, PS5, horas e troféus'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => PlayStationPage(
                    entries: items,
                    prefs: view.prefs,
                    save: saveSteamLibrary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    const _SettingsHeading('Armazenamento e manutenção'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-about'),
        maintainState: true,
        dense: true,
        leading: const Icon(Icons.info_outline),
        title: const Text('Aplicativo e armazenamento'),
        subtitle: const Text('Instalação, recarga e cache'),
        children: [
          if (!isWebRuntime)
            AndroidServicesPanel(
              prefs: view.prefs,
              active: false,
              showNotifications: false,
            ),
          if (isWebRuntime)
            ListTile(
              leading: const Icon(Icons.install_mobile_outlined),
              title: const Text('Instalar Miauboxd'),
              subtitle: const Text(
                'Usar como aplicativo no celular ou computador',
              ),
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Instalar Miauboxd'),
                  content: const Text(
                    'iPhone/iPad: abra no Safari, toque em Compartilhar e em Adicionar à Tela de Início.\n\n'
                    'Android: abra no Chrome e use Instalar app ou Adicionar à tela inicial.\n\n'
                    'Computador: use o ícone de instalação na barra de endereço ou a opção de instalar site como aplicativo, quando disponível.\n\n'
                    'Você também pode continuar usando normalmente no navegador.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Fechar'),
                    ),
                  ],
                ),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.help_outline_rounded),
            title: const Text('Ver tutorial novamente'),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (context) => MiauOnboarding(
                  prefs: view.prefs,
                  entries: items,
                  onFinished: () => Navigator.pop(context),
                ),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.refresh_rounded),
            title: const Text('Recarregar aplicativo'),
            subtitle: const Text('Atualiza as telas sem apagar seus dados'),
            onTap: savingProgress || syncingSteam || syncingPlayStation
                ? null
                : reloadApp,
          ),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Limpar cache de episódios'),
            subtitle: const Text('Preserva favoritos, avaliações e histórico'),
            onTap: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Limpar cache de episódios?'),
                  content: const Text(
                    'Os detalhes serão consultados novamente quando necessário. Seus registros serão preservados.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Limpar'),
                    ),
                  ],
                ),
              );
              if (confirmed != true || !context.mounted) return;
              await EpisodeCache.clear(view.prefs);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Cache de episódios limpo.')),
                );
              }
            },
          ),
        ],
      ),
    ),
    const _SettingsHeading('Sobre'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-credits'),
        dense: true,
        leading: const Icon(Icons.info_outline),
        title: const Text('Sobre o Miauboxd'),
        subtitle: const Text('Versão, licenças e Miau Dev'),
        children: [
          ListTile(
            leading: Image.asset('assets/icon.png', width: 40),
            title: const Text('Sobre o Miauboxd'),
            subtitle: const AppVersion(),
            onTap: () async {
              final allowed = await requestMiauDev(context);
              if (!allowed || !context.mounted) return;
              await Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => MiauDevPage(store: view.store),
                ),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.gavel_rounded),
            title: const Text('Licenças de código aberto'),
            subtitle: const Text('Bibliotecas e componentes utilizados'),
            onTap: () =>
                showLicensePage(context: context, applicationName: 'Miauboxd'),
          ),
          ListTile(
            title: const Text('Ícones por Flaticon'),
            subtitle: const Text('UIcons Regular Rounded'),
            onTap: () => launchUrl(
              Uri.https('www.flaticon.com', '/uicons'),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ],
      ),
    ),
  ];
}

/// Reviews local records only. Each provider lookup requires a deliberate
/// choice in the details dialog, never a background sweep of the library.
class _MetadataReviewPage extends StatefulWidget {
  const _MetadataReviewPage({required this.entries, required this.onOpen});
  final List<MediaEntry> Function() entries;
  final Future<void> Function(MediaEntry) onOpen;

  @override
  State<_MetadataReviewPage> createState() => _MetadataReviewPageState();
}

class _MetadataReviewPageState extends State<_MetadataReviewPage> {
  int limit = 10;

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries().where(missingWorkMetadata).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Completar metadados')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('${entries.length} obras sem capa ou sinopse.'),
          const Text(
            'Abra uma obra e escolha a correspondência. Seus dados pessoais não serão substituídos.',
          ),
          if (entries.isEmpty)
            const ListTile(title: Text('Nenhuma obra incompleta.')),
          for (final entry in entries.take(limit))
            ListTile(
              key: ValueKey(entry.id),
              leading: MediaPoster(url: entry.poster, kind: entry.kind),
              title: Text(entry.title),
              subtitle: Text(
                [
                  if (!validCatalogPoster(entry.poster)) 'Sem capa',
                  if (entry.synopsis.trim().isEmpty) 'Sem sinopse',
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                await widget.onOpen(entry);
                if (mounted) setState(() {});
              },
            ),
          if (entries.length > limit)
            TextButton(
              onPressed: () => setState(() => limit += 10),
              child: const Text('Ver mais 10 obras'),
            ),
        ],
      ),
    );
  }
}
