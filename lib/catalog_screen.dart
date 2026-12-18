import 'app_failure.dart';
import 'adaptive_library_sidebar.dart';
import 'dart:async';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'loading_skeleton.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_cache.dart';
import 'api_diagnostics.dart';

import 'catalog.dart';
import 'shared_catalog.dart';
import 'library.dart';
import 'igdb_panel.dart';
import 'igdb.dart';
import 'discover_preferences.dart';
import 'discover_hidden.dart';
import 'discover_hidden_page.dart';
import 'work_availability.dart';
import 'social_search_results.dart';
import 'artist_search_results.dart';
import 'artist_collection_plan.dart';
import 'artist_favorites.dart';
import 'search_intent_model.dart';
import 'miau_awards_page.dart';

const storage = FlutterSecureStorage();

bool isOnlineCatalogEntry(MediaEntry entry) => const [
  'rawg:',
  'imdb:',
  'tvmaze:',
  'tmdb:',
  'mal:',
  'anilist:',
].any(entry.id.startsWith);

/// Immediate, theme-aware placeholder inside the final details route.
class WorkDetailsSkeleton extends StatelessWidget {
  const WorkDetailsSkeleton({super.key, this.entry, this.heroTag});

  final MediaEntry? entry;
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget block(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
    );
    final poster = entry == null || heroTag == null
        ? block(126, 180)
        : Hero(
            tag: heroTag!,
            child: MediaPoster(
              url: entry!.poster,
              kind: entry!.kind,
              height: 180,
            ),
          );
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 560),
      title: const Text('Detalhes da obra'),
      content: Semantics(
        label: 'Carregando detalhes da obra',
        child: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: poster),
                const SizedBox(height: 16),
                if (entry?.title.isNotEmpty == true)
                  Center(
                    child: Text(entry!.title, textAlign: TextAlign.center),
                  ),
                const SizedBox(height: 12),
                block(double.infinity, 16),
                const SizedBox(height: 8),
                block(180, 14),
                const SizedBox(height: 20),
                block(double.infinity, 76),
                const SizedBox(height: 16),
                block(double.infinity, 44),
                const SizedBox(height: 10),
                block(double.infinity, 44),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    );
  }
}

class MediaPoster extends StatelessWidget {
  const MediaPoster({
    super.key,
    required this.url,
    this.height = 72,
    this.kind,
  });
  final String url;
  final double height;
  final MediaKind? kind;

  @override
  Widget build(BuildContext context) {
    final fallback = SizedBox(
      height: height,
      width: height * .7,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(
          switch (kind) {
            MediaKind.game => Icons.sports_esports_outlined,
            MediaKind.series => Icons.tv_rounded,
            MediaKind.anime => Icons.auto_awesome_rounded,
            _ => Icons.movie_outlined,
          },
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          semanticLabel: 'Sem capa',
        ),
      ),
    );
    if (!url.startsWith('https://')) return fallback;
    final placeholder = SkeletonBlock(
      width: height * .7,
      height: height,
      radius: 8,
    );
    // The cached image widget does not consistently show its placeholder on
    // the web. Use the same provider and expose a placeholder until its first
    // decoded frame, without making a second image request.
    if (kIsWeb) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image(
          image: CachedNetworkImageProvider(url),
          height: height,
          width: height * .7,
          fit: BoxFit.cover,
          frameBuilder: (context, child, frame, synchronous) =>
              synchronous || frame != null ? child : placeholder,
          errorBuilder: (_, _, _) => fallback,
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: CachedNetworkImage(
        imageUrl: url,
        memCacheWidth: (height * .7 * MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(1, 1440)
            .toInt(),
        height: height,
        width: height * .7,
        fit: BoxFit.cover,
        placeholder: (_, _) => placeholder,
        fadeInDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        errorWidget: (_, _, _) => fallback,
      ),
    );
  }
}

/// Only used in work details. The preview and viewer share an identical
/// image provider/key, so opening the viewer can reuse the decoded image
/// and the existing disk-backed cache, without looking up catalog metadata.
class ExpandableWorkPoster extends StatelessWidget {
  const ExpandableWorkPoster({
    super.key,
    required this.url,
    required this.kind,
    required this.title,
    this.height = 200,
    this.imageProvider,
    this.onRepair,
  });
  final VoidCallback? onRepair;
  final String url, title;
  final MediaKind kind;
  final double height;
  final ImageProvider<Object>? imageProvider;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(url);
    final fallback = MediaPoster(url: '', kind: kind, height: height);
    if (imageProvider == null &&
        (uri == null || uri.scheme != 'https' || uri.host.isEmpty)) {
      return fallback;
    }
    final width =
        (MediaQuery.sizeOf(context).width.clamp(1.0, 640.0) *
                MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(1, 1080)
            .toInt();
    final provider =
        imageProvider ??
        ResizeImage.resizeIfNeeded(
          width,
          null,
          CachedNetworkImageProvider(url),
        );
    return Semantics(
      button: true,
      label: 'Ampliar capa de $title',
      child: GestureDetector(
        key: const ValueKey('expand-work-poster'),
        onTap: () => showDialog<void>(
          context: context,
          barrierDismissible: true,
          barrierColor: Colors.black87,
          builder: (dialogContext) => Dialog(
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            insetPadding: const EdgeInsets.all(12),
            child: SafeArea(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  GestureDetector(
                    key: const ValueKey('expanded-work-poster'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.pop(dialogContext),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: 1000,
                        maxHeight:
                            MediaQuery.sizeOf(dialogContext).height * .85,
                      ),
                      child: Image(
                        image: provider,
                        width: 1000,
                        height: MediaQuery.sizeOf(dialogContext).height * .85,
                        fit: BoxFit.contain,
                        semanticLabel: 'Capa ampliada de $title',
                        errorBuilder: (_, _, _) => const Padding(
                          padding: EdgeInsets.all(32),
                          child: Text(
                            'Capa indisponível',
                            style: TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: IconButton.filled(
                      tooltip: 'Fechar capa ampliada',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black54,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image(
            image: provider,
            height: height,
            width: height * .7,
            fit: BoxFit.cover,
            semanticLabel: 'Capa de $title',
            frameBuilder: (_, child, frame, synchronous) =>
                synchronous || frame != null ? child : fallback,
            errorBuilder: (_, _, _) => onRepair == null
                ? fallback
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      fallback,
                      TextButton.icon(
                        onPressed: onRepair,
                        icon: const Icon(Icons.image_search_outlined),
                        label: const Text('Recuperar capa'),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

enum CatalogKeyResult {
  valid,
  empty,
  rejected,
  rateLimited,
  unavailable,
  timeout,
  connection,
}

Future<bool> testCatalogKey(
  http.Client client,
  String provider,
  String key,
) async =>
    await validateCatalogKey(client, provider, key) == CatalogKeyResult.valid;

Future<CatalogKeyResult> validateCatalogKey(
  http.Client client,
  String provider,
  String key,
) async {
  if (key.trim().isEmpty) return CatalogKeyResult.empty;
  final uri = switch (provider) {
    'omdb' => Uri.https('www.omdbapi.com', '/', {
      'apikey': key,
      'i': 'tt0111161',
    }),
    'rawg' => Uri.https('api.rawg.io', '/api/games', {
      'key': key,
      'page_size': '1',
    }),
    'tmdb' => Uri.https('api.themoviedb.org', '/3/configuration', {
      'api_key': key,
    }),
    _ => throw ArgumentError('Unknown provider'),
  };
  try {
    final response = await client.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode == 429) return CatalogKeyResult.rateLimited;
    if (response.statusCode == 401 || response.statusCode == 403) {
      return CatalogKeyResult.rejected;
    }
    if (response.statusCode != 200) return CatalogKeyResult.unavailable;
    final data = jsonDecode(response.body);
    if (data is! Map<String, dynamic>) return CatalogKeyResult.unavailable;
    if (provider == 'omdb' && data['Response'] == 'False') {
      final error = '${data['Error']}'.toLowerCase();
      if (error.contains('limit')) return CatalogKeyResult.rateLimited;
      return error.contains('key')
          ? CatalogKeyResult.rejected
          : CatalogKeyResult.unavailable;
    }
    final valid = switch (provider) {
      'omdb' => data['Response'] == 'True',
      'rawg' => data['results'] is List,
      'tmdb' => data['images'] is Map,
      _ => false,
    };
    return valid ? CatalogKeyResult.valid : CatalogKeyResult.unavailable;
  } on TimeoutException {
    return CatalogKeyResult.timeout;
  } on http.ClientException {
    return CatalogKeyResult.connection;
  } catch (_) {
    return CatalogKeyResult.unavailable;
  }
}

class CatalogSettings extends StatefulWidget {
  const CatalogSettings({super.key, this.developerOnly = false});
  final bool developerOnly;
  @override
  State<CatalogSettings> createState() => _CatalogSettingsState();
}

class _CatalogSettingsState extends State<CatalogSettings> {
  String? testing;
  String? sharedStatus;
  bool checkingShared = false;

  Future<void> checkShared() async {
    setState(() {
      checkingShared = true;
      sharedStatus = null;
    });
    String message;
    try {
      final response = await requestSharedCatalog({
        'provider': 'tmdb',
        'path': '/3/movie/popular',
        'params': {'language': 'pt-BR', 'page': '1', 'include_adult': 'false'},
      });
      final error = sharedCatalogError(response);
      if (error != null) {
        message = error;
      } else if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        message =
            data is Map &&
                data['results'] is List &&
                (data['results'] as List).isNotEmpty
            ? 'Catálogo Miau conectado (TMDB).'
            : 'Catálogo Miau retornou dados vazios ou inválidos.';
      } else {
        message = 'Não foi possível consultar o Catálogo Miau.';
      }
    } catch (_) {
      message = 'Não foi possível conectar ao Catálogo Miau.';
    }
    if (!mounted) return;
    setState(() {
      checkingShared = false;
      sharedStatus = message;
    });
  }

  final statuses = <String, Future<String>>{};
  Future<String> status(String key) async {
    try {
      return (await storage.read(key: key) ?? '').trim().isEmpty
          ? (sharedCatalogEnabled
                ? 'Catálogo Miau · automático'
                : 'Não configurada')
          : 'Chave pessoal salva';
    } catch (_) {
      return 'Estado indisponível';
    }
  }

  Widget keyStatus(String key) => FutureBuilder<String>(
    future: statuses.putIfAbsent(key, () => status(key)),
    builder: (_, snapshot) =>
        Text(snapshot.data ?? 'Verificando configuração…'),
  );

  Future<void> configure(BuildContext context, String key, String title) async {
    if (testing != null) return;
    String previous;
    try {
      previous = await storage.read(key: key) ?? '';
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(this.context).showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível acessar as chaves salvas. Tente novamente.',
            ),
          ),
        );
      }
      return;
    }
    final controller = TextEditingController(text: previous);
    if (!context.mounted) {
      controller.dispose();
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (sharedCatalogEnabled)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  'Sua chave é opcional e tem prioridade. Se a cota acabar, o app tenta o catálogo Miau. Remova a chave para usar apenas o catálogo compartilhado.',
                ),
              ),
            TextField(
              controller: controller,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Chave da API'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'remove'),
            child: const Text('Remover'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'test'),
            child: const Text('Testar e salvar'),
          ),
        ],
      ),
    );
    final value = controller.text.trim();
    controller.dispose();
    if (!mounted || action == null) return;
    if (action == 'remove') {
      try {
        await storage.delete(key: key);
        if (mounted) setState(() => statuses.remove(key));
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(this.context).showSnackBar(
            const SnackBar(
              content: Text(
                'Não foi possível remover a chave. Tente novamente.',
              ),
            ),
          );
        }
      }
      return;
    }
    setState(() => testing = key);
    final client = http.Client();
    String message;
    try {
      final result = await validateCatalogKey(client, key, value);
      if (result == CatalogKeyResult.valid) {
        await storage.write(key: key, value: value);
        message = 'Conexão confirmada. Chave pessoal salva.';
      } else {
        message = switch (result) {
          CatalogKeyResult.empty => 'Informe uma chave.',
          CatalogKeyResult.rejected => 'O serviço recusou a chave.',
          CatalogKeyResult.rateLimited => AppFailure.message(
            FailureKind.rateLimited,
          ),
          CatalogKeyResult.timeout => AppFailure.message(FailureKind.timeout),
          CatalogKeyResult.connection => AppFailure.message(
            FailureKind.connection,
          ),
          _ => AppFailure.message(FailureKind.unavailable),
        };
        message += ' A chave anterior foi preservada.';
      }
    } catch (_) {
      message = 'Não foi possível testar a conexão. Tente novamente.';
    } finally {
      client.close();
    }
    if (mounted) {
      setState(() {
        testing = null;
        statuses.remove(key);
      });
      ScaffoldMessenger.of(
        this.context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> configureBudget(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    if (!context.mounted) return;
    const providers = {
      'www.omdbapi.com': ('OMDb', 800),
      'api.rawg.io': ('RAWG', 500),
      'api.themoviedb.org': ('TMDB', 800),
      'api.jikan.moe': ('Jikan', 500),
      'graphql.anilist.co': ('AniList', 500),
      'api.tvmaze.com': ('TVmaze', 500),
    };
    final limits = {
      for (final item in providers.entries)
        item.key:
            (prefs.getInt('api_budget_limit:${item.key}') ?? item.value.$2)
                .clamp(0, item.value.$2)
                .toInt(),
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Limites diários de consultas'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Limites locais por instalação; não representam a quota oficial nem compartilhada da conta. Zero usa apenas o cache.',
                ),
                for (final item in providers.entries) ...[
                  Text('${item.value.$1}: ${limits[item.key]}'),
                  Slider(
                    min: 0,
                    max: item.value.$2.toDouble(),
                    divisions: item.value.$2 ~/ 10,
                    value: limits[item.key]!.toDouble(),
                    onChanged: (value) =>
                        update(() => limits[item.key] = value.round()),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    for (final item in limits.entries) {
      await prefs.setInt('api_budget_limit:${item.key}', item.value);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      children: [
        if (!widget.developerOnly) ...[
          if (sharedCatalogEnabled)
            const ListTile(
              leading: Icon(Icons.cloud_outlined),
              title: Text('Catálogo compartilhado Miau'),
              subtitle: Text(
                'O catálogo Miau funciona sem conta. Chaves próprias têm prioridade, ampliam seu limite de consultas e poupam a cota coletiva. Ao atingir a cota pessoal, o app tenta o catálogo Miau, se disponível.',
              ),
            ),
          if (sharedCatalogEnabled)
            ListTile(
              leading: const Icon(Icons.wifi_find_rounded),
              title: const Text('Testar conexão com o Catálogo Miau'),
              subtitle: Text(
                checkingShared
                    ? 'Verificando…'
                    : sharedStatus ?? 'Teste a consulta sem usar sua chave.',
              ),
              onTap: checkingShared ? null : checkShared,
            ),
          if (testing != null) const LinearProgressIndicator(),
          ListTile(
            title: const Text('Chave OMDb'),
            subtitle: keyStatus('omdb'),
            onTap: () => configure(context, 'omdb', 'OMDb'),
          ),
          ListTile(
            title: const Text('Chave RAWG'),
            subtitle: keyStatus('rawg'),
            onTap: () => configure(context, 'rawg', 'RAWG'),
          ),
          ListTile(
            leading: const Icon(Icons.help_outline_rounded),
            title: const Text('Como conseguir as chaves'),
            subtitle: const Text('Instruções para usar suas próprias chaves'),
            onTap: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Configurar catálogos'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'OMDb: solicite uma chave, confirme o e-mail e copie a chave recebida. Volte aos Ajustes, toque em Chave OMDb, cole e salve.',
                      ),
                      TextButton(
                        onPressed: () => launchUrl(
                          Uri.https('www.omdbapi.com', '/apikey.aspx'),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: const Text('Obter chave OMDb'),
                      ),
                      const Text(
                        'RAWG: crie uma conta, acesse a área da API, copie sua chave e salve em Chave RAWG nos Ajustes.',
                      ),
                      TextButton(
                        onPressed: () => launchUrl(
                          Uri.https('rawg.io', '/apidocs'),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: const Text('Obter chave RAWG'),
                      ),
                      const Text(
                        'TMDB: crie uma conta, solicite a chave API v3 e cole em Chave TMDB nos Ajustes.',
                      ),
                      TextButton(
                        onPressed: () => launchUrl(
                          Uri.https('www.themoviedb.org', '/settings/api'),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: const Text('Obter chave TMDB'),
                      ),
                      const Text(
                        'TVmaze, Jikan e AniList não precisam de chave.',
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Preços e críticas • Catálogo Miau',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const Text(
                        'As fontes compartilhadas abaixo usam credenciais no servidor. Não é necessário cadastrar chaves pessoais no aplicativo. A disponibilidade depende da autorização e dos limites de cada fonte.',
                      ),
                      const Text(
                        'GG.deals: preços de PC, lojas oficiais e revendedores, em reais. A mantenedora cadastra a chave no servidor; os preços ficam em cache por 24 horas.',
                      ),
                      TextButton(
                        onPressed: () => launchUrl(
                          Uri.https('gg.deals', '/api/'),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: const Text('Documentação GG.deals'),
                      ),
                      const Text(
                        'IsThereAnyDeal: preço atual da Steam, preço original e desconto. A mantenedora registra o aplicativo e solicita autorização de uso. Não informe a chave em resenhas ou publicações.',
                      ),
                      TextButton(
                        onPressed: () => launchUrl(
                          Uri.https('isthereanydeal.com', '/apps/'),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: const Text(
                          'Registrar aplicativo IsThereAnyDeal',
                        ),
                      ),
                      const Text(
                        'PlatPrices: integração PS4/PS5 planejada, sujeita à aprovação da API e à cobertura brasileira.',
                      ),
                      TextButton(
                        onPressed: () => launchUrl(
                          Uri.https('platprices.com', '/api-request'),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: const Text('Solicitar acesso PlatPrices'),
                      ),
                      const Text(
                        'OpenCritic: notas e links de críticas de jogos. A mantenedora configura a assinatura e os limites de acesso no servidor.',
                      ),
                      TextButton(
                        onPressed: () => launchUrl(
                          Uri.https(
                            'rapidapi.com',
                            '/opencritic-opencritic-default/api/opencritic-api',
                          ),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: const Text('OpenCritic no RapidAPI'),
                      ),
                    ],
                  ),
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
            title: const Text('Chave TMDB'),
            subtitle: keyStatus('tmdb'),
            onTap: () => configure(context, 'tmdb', 'TMDB — chave API v3'),
          ),
          const IgdbSettings(),
        ],
        if (widget.developerOnly) ...[
          ListTile(
            title: const Text('Limites de consultas'),
            subtitle: const Text('Orçamento diário por provedor'),
            onTap: () => configureBudget(context),
          ),
          ListTile(
            title: const Text('Diagnóstico das APIs'),
            subtitle: const Text('Latência, falhas e cache nesta sessão'),
            onTap: () => showApiDiagnostics(context),
          ),
        ],
        if (!widget.developerOnly)
          const ListTile(
            title: Text('Fontes do catálogo'),
            subtitle: Text(
              'OMDb / IMDb, TMDB, TVmaze, Jikan / MyAnimeList, AniList, RAWG, IGDB, GG.deals, IsThereAnyDeal e OpenCritic (conforme disponibilidade)',
            ),
          ),
      ],
    ),
  );
}

class CatalogScreen extends StatefulWidget {
  const CatalogScreen({
    super.key,
    required this.kind,
    required this.query,
    this.onCustom,
    this.deferDetails = false,
    this.matchMode = false,
    this.alreadySaved,
    this.existingWork,
    this.replaceBrokenPoster = false,
  });

  final bool deferDetails;
  final bool matchMode;
  final bool Function(MediaEntry)? alreadySaved;
  final MediaEntry? existingWork;
  final bool replaceBrokenPoster;
  final MediaKind kind;
  final String query;
  final VoidCallback? onCustom;

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  final client = http.Client();
  late final Future<Catalog> catalogFuture = SharedPreferences.getInstance()
      .then((prefs) => Catalog(ApiCacheClient(client, prefs)));
  late final query = TextEditingController(text: widget.query);
  List<MediaEntry> results = [];
  String message = '';
  Future<void> Function()? retry;
  bool busy = false;
  int page = 1;
  Timer? _matchDebounce;
  final _matchCache = <String, (List<MediaEntry>, bool)>{};
  MediaEntry? _resolvedExact;
  bool _igdbResults = false;

  Future<List<MediaEntry>> _igdb(String term, {int? id}) async => IgdbClient(
    client,
    await SharedPreferences.getInstance(),
  ).metadata(term, id: id);

  @override
  void initState() {
    super.initState();
    if (widget.matchMode && query.text.trim().length >= 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _initialMatch();
      });
    }
  }

  Future<void> _initialMatch() async {
    final work = widget.existingWork;
    final ids = work == null ? <String>{} : catalogIdentifiers(work);
    final exact = ids
        .where(
          (id) => const [
            'tmdb:movie:',
            'tmdb:tv:',
            'imdb:',
            'rawg:',
            'igdb:',
            'mal:',
            'anilist:',
            'tvmaze:',
          ].any(id.startsWith),
        )
        .firstOrNull;
    if (work == null || exact == null) {
      await search(1);
      return;
    }
    setState(() => busy = true);
    try {
      final base = MediaEntry.fromJson({
        ...work.toJson(),
        'id': exact,
        if (widget.replaceBrokenPoster) 'poster': '',
      });
      final candidate = exact.startsWith('igdb:')
          ? (await _igdb(
              work.title,
              id: int.parse(exact.split(':').last),
            )).first
          : await (await catalogFuture).details(
              base,
              omdb: await storage.read(key: 'omdb') ?? '',
              rawg: await storage.read(key: 'rawg') ?? '',
              tmdb: await storage.read(key: 'tmdb') ?? '',
            );
      if (!mounted) return;
      if ((!validCatalogPoster(work.poster) || widget.replaceBrokenPoster) &&
              validCatalogPoster(candidate.poster) &&
              candidate.poster != work.poster ||
          work.synopsis.trim().isEmpty &&
              candidate.synopsis.trim().isNotEmpty) {
        setState(() {
          _resolvedExact = candidate;
          results = [candidate];
          message = 'Correspondência pelo identificador existente.';
        });
        return;
      }
    } catch (_) {
      // Keep manual lookup available if the exact provider is unavailable.
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) await search(1);
  }

  void _scheduleMatch(String text) {
    _matchDebounce?.cancel();
    if (!widget.matchMode || text.trim().length < 2) return;
    _matchDebounce = Timer(const Duration(milliseconds: 900), () {
      if (mounted) search(1);
    });
  }

  @override
  void dispose() {
    _matchDebounce?.cancel();
    client.close();
    query.dispose();
    super.dispose();
  }

  Future<void> search(int requestedPage) async {
    _matchDebounce?.cancel();
    final term = query.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (busy ||
        term.isEmpty ||
        (widget.matchMode && (term.length < 2 || requestedPage > 3))) {
      return;
    }
    final cacheKey = '${term.toLowerCase()}:$requestedPage';
    final cached = widget.matchMode ? _matchCache[cacheKey] : null;
    if (cached != null) {
      setState(() {
        results = cached.$1;
        _igdbResults = cached.$2;
        page = requestedPage;
        retry = null;
        message = cached.$1.isEmpty ? 'Nenhum resultado.' : '';
      });
      return;
    }
    setState(() {
      busy = true;
      message = '';
      retry = null;
      if (requestedPage == 1) results = [];
      _igdbResults = false;
    });
    try {
      List<MediaEntry> found;
      try {
        found = await (await catalogFuture).search(
          widget.kind,
          term,
          omdb: await storage.read(key: 'omdb') ?? '',
          rawg: await storage.read(key: 'rawg') ?? '',
          tmdb: await storage.read(key: 'tmdb') ?? '',
          page: requestedPage,
        );
      } catch (_) {
        if (!widget.matchMode ||
            widget.kind != MediaKind.game ||
            requestedPage != 1) {
          rethrow;
        }
        found = await _igdb(term);
        _igdbResults = true;
      }
      if (widget.matchMode &&
          widget.kind == MediaKind.game &&
          requestedPage == 1 &&
          found.isEmpty &&
          !_igdbResults) {
        found = await _igdb(term);
        _igdbResults = true;
      }
      if (!mounted) return;
      setState(() {
        results = found;
        if (widget.matchMode) {
          _matchCache[cacheKey] = (found, _igdbResults);
          if (_matchCache.length > 12) {
            _matchCache.remove(_matchCache.keys.first);
          }
        }
        page = requestedPage;
        message = found.isEmpty ? 'Nenhum resultado.' : '';
      });
    } on CatalogException catch (error) {
      if (mounted) {
        setState(() {
          message = error.message;
          retry = () => search(requestedPage);
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          message = AppFailure.describe(
            error,
            fallback: FailureKind.unavailable,
          );
          retry = () => search(requestedPage);
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _searchIgdb() async {
    if (busy || query.text.trim().length < 2) return;
    _matchDebounce?.cancel();
    setState(() {
      busy = true;
      message = '';
      retry = null;
    });
    try {
      final found = await _igdb(query.text);
      if (!mounted) return;
      setState(() {
        _igdbResults = true;
        results = found;
        page = 1;
        message = found.isEmpty ? 'Nenhum resultado no IGDB.' : '';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          message =
              'IGDB indisponível. Tente novamente ou use o catálogo normal.';
          retry = _searchIgdb;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> select(MediaEntry entry) async {
    if (busy || widget.alreadySaved?.call(entry) == true) return;
    if (widget.deferDetails ||
        identical(entry, _resolvedExact) ||
        entry.id.startsWith('igdb:')) {
      busy = true;
      Navigator.pop(context, entry);
      return;
    }
    setState(() {
      busy = true;
      message = '';
      retry = null;
    });
    try {
      final result = await (await catalogFuture).details(
        entry,
        omdb: await storage.read(key: 'omdb') ?? '',
        rawg: await storage.read(key: 'rawg') ?? '',
        tmdb: await storage.read(key: 'tmdb') ?? '',
      );
      if (mounted) {
        if (widget.alreadySaved?.call(result) == true) {
          setState(() => message = 'Esta obra já está na biblioteca.');
        } else {
          Navigator.pop(context, result);
        }
      }
    } catch (error) {
      if (mounted) {
        if (widget.matchMode) {
          // Search metadata is sufficient for an explicit match.
          Navigator.pop(context, entry);
          return;
        }
        setState(() {
          message = error is CatalogException
              ? error.message
              : AppFailure.describe(error, fallback: FailureKind.unavailable);
          retry = () => select(entry);
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.matchMode ? 'Encontrar correspondência' : 'Catálogo online',
      ),
    ),
    body: ListView(
      padding: EdgeInsets.symmetric(
        horizontal: MediaQuery.sizeOf(context).width > 640
            ? (MediaQuery.sizeOf(context).width - 608) / 2
            : 16,
        vertical: 16,
      ),
      children: [
        TextField(
          controller: query,
          enabled: !busy,
          onChanged: _scheduleMatch,
          onSubmitted: (_) => search(1),
          decoration: const InputDecoration(labelText: 'Título da obra'),
        ),
        FilledButton(
          onPressed: busy ? null : () => search(1),
          child: const Text('Pesquisar'),
        ),
        if (widget.onCustom != null)
          TextButton(
            onPressed: busy ? null : widget.onCustom,
            child: const Text('Adicionar personalizado'),
          ),
        if (widget.matchMode && widget.kind == MediaKind.game)
          TextButton.icon(
            onPressed: busy ? null : _searchIgdb,
            icon: const Icon(Icons.sports_esports_outlined),
            label: const Text('Buscar no IGDB'),
          ),
        if (widget.matchMode)
          const Text(
            'Escolha a obra correspondente ou volte para continuar manualmente.',
          ),
        if (busy) const LinearProgressIndicator(),
        if (message.isNotEmpty) Text(message),
        if (retry != null)
          TextButton.icon(
            onPressed: busy ? null : retry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Tentar novamente'),
          ),
        for (final entry in results)
          Card(
            child: ListTile(
              leading: MediaPoster(url: entry.poster),
              title: Text(
                entry.title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              subtitle: Text(
                [
                  entry.releaseYear,
                  entry.source,
                  if (widget.matchMode) ...entry.platforms.take(3),
                  entry.externalRating,
                  if (widget.alreadySaved?.call(entry) == true)
                    'Já está na biblioteca',
                ].where((value) => value.isNotEmpty).join(' · '),
              ),
              trailing: Icon(
                widget.alreadySaved?.call(entry) == true
                    ? Icons.check_circle_outline
                    : Icons.add_circle_outline,
              ),
              onTap: busy || widget.alreadySaved?.call(entry) == true
                  ? null
                  : () => select(entry),
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TextButton(
              onPressed: busy || _igdbResults || page <= 1
                  ? null
                  : () => search(page - 1),
              child: const Text('Anterior'),
            ),
            TextButton(
              onPressed:
                  busy ||
                      _igdbResults ||
                      results.isEmpty ||
                      (widget.matchMode && page >= 3)
                  ? null
                  : () => search(page + 1),
              child: const Text('Próxima'),
            ),
          ],
        ),
      ],
    ),
  );
}

/// Poster-first discovery tile. Adding and rating belong to work details.
class DiscoverPosterCard extends StatelessWidget {
  const DiscoverPosterCard({
    super.key,
    required this.entry,
    required this.onTap,
    this.onLongPress,
  });
  final MediaEntry entry;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Material(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Stack(
          fit: StackFit.expand,
          children: [
            MediaPoster(
              url: entry.poster,
              height: constraints.maxHeight,
              kind: entry.kind,
            ),
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.transparent,
                      Color(0xE6000000),
                    ],
                    stops: [0, .40, 1],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Text(
                entry.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  shadows: const [Shadow(color: Colors.black54, blurRadius: 3)],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class DiscoverPage extends StatefulWidget {
  const DiscoverPage({
    super.key,
    required this.onSelect,
    required this.savedIds,
    this.catalogOverride,
    this.library = const [],
    this.active = true,
    this.onAccount,
    this.onHiddenChanged,
    this.onAddArtistCollection,
    this.deferDetails = false,
    this.consumeReload,
  });
  final bool deferDetails;
  final bool Function()? consumeReload;
  final Future<void> Function(MediaEntry) onSelect;
  final Set<String> savedIds;
  final Catalog? catalogOverride;
  final List<MediaEntry> library;
  final bool active;
  final VoidCallback? onAccount;
  final VoidCallback? onHiddenChanged;
  final ArtistCollectionSave? onAddArtistCollection;
  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage>
    with AutomaticKeepAliveClientMixin<DiscoverPage> {
  @override
  bool get wantKeepAlive => true;
  final client = http.Client();
  late final Future<Catalog> catalogFuture = widget.catalogOverride == null
      ? SharedPreferences.getInstance().then(
          (prefs) => Catalog(ApiCacheClient(client, prefs)),
        )
      : Future.value(widget.catalogOverride!);
  final query = TextEditingController();
  Timer? debounce;
  ApiCacheClient? searchClient;
  static const maxCachedSections = 24;
  final cachedPages = <String, int>{};
  final cache = <String, List<MediaEntry>>{};
  final peopleCache = PeopleSearchCache();
  final errors = <String, String>{};
  MediaKind? category;
  bool busy = true;
  final loading = <String>{};
  DateTime? _lastManualRefresh;
  String? _lastManualScope;
  String submitted = '';
  int page = 1;
  int generation = 0;
  bool usersOnly = false;
  bool artistsOnly = false;
  final discoverModelMemo = DiscoverModelMemo();
  Set<String> favoriteArtistIds = {};
  int _mlPreferencesGeneration = 0;
  void _favoritesChanged() {
    if (mounted) unawaited(readPreferences());
  }

  SearchIntentStore? intentStore;
  List<int> get intentOrder {
    if (submitted.isEmpty || intentStore?.enabled != true) {
      return [1, 2, 3, 4, 5, 6];
    }
    final term = SearchIntentModel.normalize(submitted);
    final relevance = <int, double>{};
    for (final kind in MediaKind.values) {
      final entries = cache[_chartKey(kind, 'popular', null, submitted)] ?? [];
      if (entries.any((e) => SearchIntentModel.normalize(e.title) == term)) {
        relevance[kind.index + 1] = 2;
      } else if (entries.any(
        (e) => SearchIntentModel.normalize(e.title).startsWith(term),
      )) {
        relevance[kind.index + 1] = 1;
      }
    }
    return intentStore!.read().rank(submitted, relevance: relevance);
  }

  Future<void> learnIntent(int kind, String term) async {
    if (term.trim().isEmpty) return;
    final store = await currentSearchIntentStore();
    if (!mounted || store == null || store.scope != intentStore?.scope) return;
    await store.observe(term, kind);
    if (mounted) setState(() {});
  }

  int get selectedSearchCategory => artistsOnly
      ? artistsSearchCategory
      : usersOnly
      ? usersSearchCategory
      : (category == null ? 0 : category!.index + 1);
  String mode = 'popular';
  bool hideSpecials = false;
  bool advancedFilters = false;
  bool adaptiveRecommendations = true;
  Set<String> subscriptions = {};
  bool onlySubscriptions = false;
  bool checkingOffers = false;
  int offerGeneration = 0;
  final confirmedOffers = <String, bool>{};
  final _offerMemo = <String, (DateTime, List<AvailabilityOffer>)>{};
  static const _offerBatchSize = 12;
  List<HiddenDiscoverWork> _hidden = [];

  void _hiddenChanged() {
    if (mounted) unawaited(readHidden());
  }

  Future<void> readHidden() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) setState(() => _hidden = readHiddenDiscover(prefs));
  }

  Future<void> toggleHidden(MediaEntry entry) async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    await confirmDiscoverVisibility(
      context,
      prefs,
      entry,
      onChanged: widget.onHiddenChanged,
    );
  }

  @override
  void didUpdateWidget(covariant DiscoverPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      readPreferences();
      if (cache.isEmpty && !busy) {
        load(revalidate: widget.consumeReload?.call() ?? false);
      }
    }
  }

  Future<void> readPreferences() async {
    final ticket = ++_mlPreferencesGeneration;
    final prefs = await SharedPreferences.getInstance();
    final store = await currentSearchIntentStore();
    if (!mounted || ticket != _mlPreferencesGeneration) return;
    var favorites = <String>{};
    if (store != null) {
      try {
        favorites = ArtistFavoriteStore(
          prefs,
        ).favorites.map((artist) => artist.id).toSet();
      } catch (_) {
        /* Keep malformed data untouched. */
      }
    }
    final next = (prefs.getStringList(discoverSubscriptionsKey) ?? []).toSet();
    setState(() {
      if (next.length != subscriptions.length ||
          !next.containsAll(subscriptions)) {
        subscriptions = next;
        confirmedOffers.clear();
        onlySubscriptions = false;
        offerGeneration++;
        checkingOffers = false;
      }
      if (intentStore?.scope != store?.scope) discoverModelMemo.clear();
      intentStore = store;
      favoriteArtistIds = favorites;
      hideSpecials = prefs.getBool('discover_hide_specials') ?? false;
      adaptiveRecommendations = store == null
          ? false
          : (prefs.getBool(
                  'discover_adaptive_recommendations:${store.scope}',
                ) ??
                prefs.getBool('discover_adaptive_recommendations') ??
                true);
      _hidden = readHiddenDiscover(prefs);
    });
  }

  Future<void> configureSubscriptions() async {
    final selected = {...subscriptions};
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(discoverSubscriptionsKey, result.toList());
    if (!mounted) return;
    setState(() {
      subscriptions = result;
      confirmedOffers.clear();
      onlySubscriptions = false;
      offerGeneration++;
      checkingOffers = false;
    });
  }

  Future<void> filterOffers() async {
    if (checkingOffers) return;
    final request = ++offerGeneration;
    if (subscriptions.isEmpty) {
      await configureSubscriptions();
      return;
    }
    setState(() {
      onlySubscriptions = true;
      checkingOffers = true;
      confirmedOffers.clear();
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final tmdb = await storage.read(key: 'tmdb') ?? '';
      if (!mounted || request != offerGeneration) return;
      final country = prefs.getString('availability_country') ?? 'BR';
      final allCandidates = uniqueCatalogWorks(
        cache.entries
            .where((row) => row.key.endsWith(':$submitted'))
            .expand((row) => row.value)
            .where(
              (entry) =>
                  entry.kind != MediaKind.game &&
                  (submitted.isNotEmpty || !isDiscoverHidden(entry, _hidden)) &&
                  (category == null || entry.kind == category),
            )
            .toList(),
      );
      final groups = [
        for (final kind in MediaKind.values.where(
          (kind) => kind != MediaKind.game,
        ))
          allCandidates.where((entry) => entry.kind == kind).toList(),
      ];
      final candidates = <MediaEntry>[
        for (var i = 0; i < 40; i++)
          for (final group in groups)
            if (i < group.length) group[i],
      ].take(40).toList();
      final now = DateTime.now();
      final missing = <MediaEntry>[];
      for (final entry in candidates) {
        final memo = _offerMemo['$country:${entry.id}'];
        if (memo != null &&
            now.difference(memo.$1) < const Duration(hours: 24)) {
          confirmedOffers[entry.id] = matchesDiscoverSubscriptions(
            memo.$2,
            subscriptions,
          );
        } else {
          missing.add(entry);
        }
      }
      if (mounted && request == offerGeneration) setState(() {});
      final batch = missing.take(_offerBatchSize).toList();
      final transport = ApiCacheClient(
        client,
        prefs,
        closeInner: false,
        isCancelled: () => !mounted || request != offerGeneration,
      );
      final service = WorkAvailability(transport);
      var cursor = 0;
      Future<void> worker() async {
        while (cursor < batch.length && mounted && request == offerGeneration) {
          final entry = batch[cursor++];
          try {
            final offers = await service.load(
              entry,
              tmdb: tmdb,
              country: country,
            );
            if (!mounted || request != offerGeneration) return;
            _offerMemo['$country:${entry.id}'] = (DateTime.now(), offers);
            while (_offerMemo.length > 120) {
              _offerMemo.remove(_offerMemo.keys.first);
            }
            setState(
              () => confirmedOffers[entry.id] = matchesDiscoverSubscriptions(
                offers,
                subscriptions,
              ),
            );
          } catch (_) {
            /* Unknown availability is not a match. */
          }
        }
      }

      try {
        await Future.wait(List.generate(2, (_) => worker()));
      } finally {
        transport.close();
      }
    } catch (_) {
      /* Keep unverified results excluded. */
    } finally {
      if (mounted && request == offerGeneration) {
        setState(() => checkingOffers = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    discoverHiddenRevision.addListener(_hiddenChanged);
    artistFavoritesRevision.addListener(_favoritesChanged);
    unawaited(readHidden());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        readPreferences();
        if (widget.active) {
          load(revalidate: widget.consumeReload?.call() ?? false);
        } else {
          setState(() => busy = false);
        }
      }
    });
  }

  @override
  void dispose() {
    discoverHiddenRevision.removeListener(_hiddenChanged);
    artistFavoritesRevision.removeListener(_favoritesChanged);
    _mlPreferencesGeneration++;
    debounce?.cancel();
    generation++;
    searchClient?.close();
    client.close();
    query.dispose();
    super.dispose();
  }

  // Keep the general tab's existing mode and cache keys. Individual tabs
  // expose the separate charts rather than mixing premiere and popularity.
  List<String> _charts(MediaKind kind, MediaKind? selected, String search) {
    if (search.isNotEmpty) return ['popular'];
    if (selected != null) {
      return [
        'popular',
        'trending',
        'recent',
        if (kind == MediaKind.series) 'seasons',
        if (mode == 'recommended') 'recommended',
      ];
    }
    return [
      if (mode == 'trending') 'trending' else 'popular',
      if (mode == 'recent') 'recent',
    ];
  }

  String _chartKey(
    MediaKind kind,
    String chart,
    MediaKind? selected,
    String search,
  ) {
    if (selected == MediaKind.series && search.isEmpty && chart == 'recent') {
      return '${kind.name}:true:premieres:$search';
    }
    return switch (chart) {
      'seasons' => '${kind.name}:true:seasons:$search',
      'trending' => '${kind.name}:false:trend:$search',
      'recent' => '${kind.name}:true:$search',
      _ => '${kind.name}:false:$search',
    };
  }

  Future<void> _refreshCatalog() async {
    if (busy || usersOnly || artistsOnly) return;
    final scope = '$category:$mode:$submitted';
    final now = DateTime.now();
    final last = _lastManualRefresh;
    if (_lastManualScope == scope &&
        last != null &&
        now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastManualScope = scope;
    _lastManualRefresh = now;
    page = 1;
    await load(refresh: true);
  }

  Future<void> load({
    bool refresh = false,
    bool append = false,
    bool revalidate = false,
  }) async {
    final request = ++generation;
    offerGeneration++;
    onlySubscriptions = false;
    checkingOffers = false;
    searchClient?.close();
    searchClient = null;
    if (usersOnly || artistsOnly) {
      setState(() {
        busy = false;
        loading.clear();
      });
      return;
    }
    final selected = category;
    final search = submitted;
    final currentPage = page;
    final types = selected == null ? MediaKind.values : [selected];
    setState(() {
      busy = true;
      loading.clear();

      for (final kind in types) {
        for (final chart in _charts(
          kind,
          selected,
          search,
        ).where((chart) => chart != 'recommended')) {
          final key = _chartKey(kind, chart, selected, search);
          if (refresh || append || !cache.containsKey(key)) {
            loading.add(key);
            errors.remove(key);
          }
        }
      }
    });
    Catalog requestCatalog;
    if (widget.catalogOverride != null) {
      requestCatalog = widget.catalogOverride!;
    } else {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || request != generation) return;
      final scoped = ApiCacheClient(
        client,
        prefs,
        closeInner: false,
        revalidateFreshCache: revalidate,
        isCancelled: () => !mounted || request != generation,
      );
      searchClient = scoped;
      requestCatalog = Catalog(scoped);
    }
    String tmdb = '', rawg = '', omdb = '';
    try {
      final keys = await Future.wait([
        storage.read(key: 'tmdb'),
        storage.read(key: 'rawg'),
        storage.read(key: 'omdb'),
      ]);
      tmdb = keys[0] ?? '';
      rawg = keys[1] ?? '';
      omdb = keys[2] ?? '';
    } catch (_) {
      /* Keyless providers remain available. */
    }
    await Future.wait([
      for (final kind in types)
        for (final chart in _charts(
          kind,
          selected,
          search,
        ).where((chart) => chart != 'recommended'))
          () async {
            if (!mounted || request != generation) return;
            final key = _chartKey(kind, chart, selected, search);
            if (!refresh && !append && cache.containsKey(key)) return;
            try {
              final sectionPage = append
                  ? (cachedPages[key] ?? 0) + 1
                  : currentPage;
              final entries =
                  search.isNotEmpty &&
                      (kind == MediaKind.film || kind == MediaKind.series)
                  ? await requestCatalog.search(
                      kind,
                      search,
                      omdb: omdb,
                      tmdb: tmdb,
                      page: sectionPage,
                    )
                  : chart == 'trending'
                  ? await requestCatalog.trending(
                      kind,
                      tmdb: tmdb,
                      rawg: rawg,
                      page: sectionPage,
                    )
                  : selected == MediaKind.series &&
                        search.isEmpty &&
                        (chart == 'recent' || chart == 'seasons')
                  ? await requestCatalog.seriesPremieres(
                      tmdb: tmdb,
                      page: sectionPage,
                      returning: chart == 'seasons',
                    )
                  : await requestCatalog.popular(
                      kind,
                      tmdb: tmdb,
                      rawg: rawg,
                      recent: chart == 'recent',
                      query: search,
                      page: sectionPage,
                    );
              if (!mounted || request != generation) return;
              setState(() {
                final combined = [if (append) ...?cache[key], ...entries];
                cache.remove(key);
                cache[key] = uniqueCatalogWorks(combined);
                cachedPages[key] = sectionPage;
                while (cache.length > maxCachedSections) {
                  final oldest = cache.keys.first;
                  cache.remove(oldest);
                  cachedPages.remove(oldest);
                  errors.remove(oldest);
                }
                errors.remove(key);
                loading.remove(key);
              });
            } catch (error) {
              if (!mounted || request != generation) return;
              setState(() {
                loading.remove(key);
                errors[key] = error is CatalogException
                    ? error.message
                    : AppFailure.describe(
                        error,
                        fallback: FailureKind.unavailable,
                      );
              });
            }
          }(),
    ]);
    if (mounted && request == generation) {
      setState(() {
        busy = false;
        loading.clear();
      });
    }
  }

  void scheduleSearch(String value) {
    debounce?.cancel();
    if (value.trim().startsWith('@') && !usersOnly) {
      setState(() {
        usersOnly = true;
        artistsOnly = false;
        category = null;
        submitted = '';
      });
      load();
    }
    debounce = Timer(const Duration(milliseconds: 900), search);
  }

  void search() {
    debounce?.cancel();
    final value = query.text.trim();
    if (value.startsWith('@') && !usersOnly) {
      setState(() {
        usersOnly = true;
        artistsOnly = false;
        category = null;
      });
    }
    if (!usersOnly && value.isNotEmpty && value.length < 3) return;
    if (submitted == value) return;
    setState(() {
      submitted = value;
      page = 1;
    });
    load();
  }

  void selectSearchCategory(int index) {
    debounce?.cancel();
    final value = query.text.trim();
    setState(() {
      usersOnly = index == usersSearchCategory;
      artistsOnly = index == artistsSearchCategory;
      category = index == 0 || usersOnly || artistsOnly
          ? null
          : MediaKind.values[index - 1];
      submitted = value.startsWith('@') && !usersOnly ? '' : value;
      if (value.startsWith('@') && !usersOnly) query.clear();
      page = 1;
    });
    load();
  }

  bool _openingWork = false;

  Future<void> select(MediaEntry entry) async {
    if (_openingWork) return;
    _openingWork = true;
    final term = submitted;
    try {
      if (term.isNotEmpty) await learnIntent(entry.kind.index + 1, term);
      if (!widget.deferDetails && isOnlineCatalogEntry(entry)) {
        try {
          entry = await (await catalogFuture).details(
            entry,
            omdb: await storage.read(key: 'omdb') ?? '',
            rawg: await storage.read(key: 'rawg') ?? '',
            tmdb: await storage.read(key: 'tmdb') ?? '',
          );
        } catch (_) {
          // Keep available metadata.
        }
      }
      if (mounted) await widget.onSelect(entry);
    } finally {
      _openingWork = false;
    }
  }

  Widget section(MediaKind kind, String chart) {
    final key = _chartKey(kind, chart, category, submitted);
    final raw = cache[key] ?? [];
    final filtered = raw
        .where(
          (entry) =>
              (submitted.isNotEmpty || !isDiscoverHidden(entry, _hidden)) &&
              (!hideSpecials || !isAnimeSpecial(entry)) &&
              (!onlySubscriptions ||
                  entry.kind == MediaKind.game ||
                  confirmedOffers[entry.id] == true),
        )
        .toList();
    final entries =
        submitted.isEmpty &&
            (chart == 'recommended' ||
                (category == null && mode == 'recommended'))
        ? recommendDiscover(
            filtered,
            widget.library,
            adaptive: adaptiveRecommendations,
            memo: discoverModelMemo,
            favoriteArtists: favoriteArtistIds,
          )
        : filtered;
    final label = submitted.isNotEmpty
        ? 'resultados'
        : chart == 'seasons'
        ? 'novas temporadas'
        : chart == 'recent'
        ? (category == MediaKind.series
              ? 'estreias dos últimos 90 dias'
              : 'lançamentos recentes')
        : chart == 'recommended' || (category == null && mode == 'recommended')
        ? 'para você'
        : chart == 'trending'
        ? (kind == MediaKind.game
              ? 'populares entre lançamentos'
              : kind == MediaKind.anime
              ? 'em alta / em exibição'
              : 'em alta na semana')
        : 'populares';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(
          '${searchCategories[kind.index + 1]} — $label',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (errors.containsKey(key))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(errors[key]!),
                TextButton.icon(
                  onPressed: busy ? null : _refreshCatalog,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Tentar novamente'),
                ),
              ],
            ),
          ),
        if (entries.isEmpty &&
            cache.containsKey(key) &&
            !loading.contains(key) &&
            !errors.containsKey(key))
          const Text('Nenhuma obra encontrada.'),
        if (!cache.containsKey(key) &&
            !errors.containsKey(key) &&
            (busy || loading.contains(key)))
          DiscoverSkeleton(
            key: ValueKey('discover-skeleton:$key'),
            searchGrid: category != null && submitted.isNotEmpty,
          ),
        if (entries.isNotEmpty && loading.contains(key))
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('Atualizando…', style: TextStyle(fontSize: 12)),
          ),
        if (entries.isNotEmpty)
          LayoutBuilder(
            builder: (context, constraints) {
              final desktop =
                  useSideNavigation(MediaQuery.sizeOf(context).width) &&
                  constraints.maxWidth >= 720;
              Widget cardAt(BuildContext context, int i) {
                final entry = entries[i];
                return DiscoverPosterCard(
                  entry: entry,
                  onTap: () => select(entry),
                  onLongPress: () => toggleHidden(entry),
                );
              }

              if (desktop || (category != null && submitted.isNotEmpty)) {
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: desktop
                      ? const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 176,
                          childAspectRatio: 2 / 3,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                        )
                      : const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          childAspectRatio: 2 / 3,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                        ),
                  itemCount: entries.length,
                  itemBuilder: cardAt,
                );
              }
              final width = ((constraints.maxWidth - 16) / 3)
                  .clamp(84.0, 160.0)
                  .toDouble();
              return SizedBox(
                height: width * 1.5,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) =>
                      SizedBox(width: width, child: cardAt(context, i)),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget peopleResults({bool preview = false}) => SocialSearchResults(
    key: const ValueKey('discover-people-search'),
    query: submitted,
    cache: peopleCache,
    active: widget.active,
    onOpen: widget.onSelect,
    onAccount: widget.onAccount,
    preview: preview,
    onShowAll: () => selectSearchCategory(usersSearchCategory),
    onSelected: () => unawaited(learnIntent(usersSearchCategory, submitted)),
  );

  Widget artistResults({bool preview = false}) => ArtistSearchResults(
    key: const ValueKey('discover-artist-search'),
    query: submitted,
    active: widget.active,
    preview: preview,
    onShowAll: () => selectSearchCategory(artistsSearchCategory),
    onFavoriteChanged: widget.onHiddenChanged,
    onOpenWork: widget.onSelect,
    onAddToCollection: widget.onAddArtistCollection,
    onSelected: () => unawaited(learnIntent(artistsSearchCategory, submitted)),
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final rankedCategories = intentOrder;
    return RefreshIndicator(
      onRefresh: _refreshCatalog,
      child: ListView(
        key: const PageStorageKey('discover'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Text('Descobrir', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          if (submitted.isEmpty &&
              category == null &&
              !usersOnly &&
              !artistsOnly)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const MiauAwardsPage()),
                  ),
                  icon: const Icon(Icons.emoji_events_outlined),
                  label: const Text('Premiações da comunidade'),
                ),
              ),
            ),
          TextField(
            controller: query,
            onChanged: scheduleSearch,
            onSubmitted: (_) => search(),
            decoration: InputDecoration(
              labelText: 'Buscar obras, artistas ou @usuário',
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Limpar pesquisa',
                    onPressed: () {
                      debounce?.cancel();
                      query.clear();
                      setState(() {
                        submitted = '';
                        page = 1;
                      });
                      load();
                    },
                    icon: const Icon(Icons.close_rounded),
                  ),
                  IconButton(
                    tooltip: 'Pesquisar',
                    onPressed: search,
                    icon: const Icon(Icons.search),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          SearchCategoryBar(
            selected: selectedSearchCategory,
            onChanged: selectSearchCategory,
            order: rankedCategories,
          ),
          if (usersOnly) peopleResults(),
          if (artistsOnly) artistResults(),
          if (!usersOnly && !artistsOnly) ...[
            Row(
              children: [
                if (submitted.isEmpty)
                  Expanded(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: mode,
                      items: [
                        for (final option in const {
                          'popular': 'Populares',
                          'trending': 'Em alta',
                          'recent': 'Lançamentos',
                          'recommended': 'Para você',
                        }.entries)
                          DropdownMenuItem(
                            value: option.key,
                            child: Text(option.value),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() {
                            mode = value;
                            page = 1;
                          });
                          load();
                        }
                      },
                    ),
                  )
                else
                  const Spacer(),
                TextButton.icon(
                  onPressed: () =>
                      setState(() => advancedFilters = !advancedFilters),
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: Text(
                    onlySubscriptions || hideSpecials
                        ? 'Filtros ativos'
                        : 'Filtros',
                  ),
                ),
              ],
            ),
            if (advancedFilters)
              Card(
                child: Column(
                  children: [
                    ListTile(
                      dense: true,
                      title: const Text('Meus streamings'),
                      subtitle: Text('${subscriptions.length} selecionados'),
                      trailing: const Icon(Icons.settings_outlined),
                      onTap: configureSubscriptions,
                    ),
                    if (category != MediaKind.game)
                      SwitchListTile(
                        dense: true,
                        title: const Text('Nas minhas assinaturas'),
                        value: onlySubscriptions,
                        onChanged: busy || checkingOffers
                            ? null
                            : (value) async {
                                if (value) {
                                  await filterOffers();
                                } else {
                                  setState(() {
                                    onlySubscriptions = false;
                                    offerGeneration++;
                                  });
                                }
                              },
                      ),
                    if (category == null || category == MediaKind.anime)
                      SwitchListTile(
                        dense: true,
                        title: const Text('Ocultar OVAs e especiais'),
                        value: hideSpecials,
                        onChanged: (value) async {
                          setState(() => hideSpecials = value);
                          final prefs = await SharedPreferences.getInstance();
                          await prefs.setBool('discover_hide_specials', value);
                        },
                      ),
                    if (intentStore != null) ...[
                      SwitchListTile(
                        dense: true,
                        title: const Text('Busca adaptativa'),
                        subtitle: const Text(
                          'Aprende com os resultados que você abre.',
                        ),
                        value: intentStore!.enabled,
                        onChanged: (value) async {
                          final store = intentStore!;
                          await store.setEnabled(value);
                          if (mounted) setState(() {});
                        },
                      ),
                      ListTile(
                        dense: true,
                        title: const Text('Redefinir aprendizado da busca'),
                        onTap: () async {
                          await intentStore?.reset();
                          if (mounted) setState(() {});
                        },
                      ),
                    ],
                    if (mode == 'recommended')
                      SwitchListTile(
                        dense: true,
                        title: const Text('Aprendizado personalizado'),
                        subtitle: const Text(
                          'Usa suas avaliações e preferências localmente. Desative para usar a ordenação anterior.',
                        ),
                        value: adaptiveRecommendations,
                        onChanged: intentStore == null
                            ? null
                            : (value) async {
                                final store = intentStore!;
                                setState(() => adaptiveRecommendations = value);
                                if (!value) discoverModelMemo.clear();
                                await store.prefs.setBool(
                                  'discover_adaptive_recommendations:${store.scope}',
                                  value,
                                );
                              },
                      ),
                    if (mode == 'recommended' && adaptiveRecommendations)
                      ListTile(
                        dense: true,
                        title: const Text('Recalcular recomendações'),
                        subtitle: const Text(
                          'Reconstrói o modelo a partir da biblioteca atual, sem consultar o catálogo.',
                        ),
                        onTap: () => setState(discoverModelMemo.clear),
                      ),
                    if (onlySubscriptions)
                      const Padding(
                        padding: EdgeInsets.all(8),
                        child: Text(
                          'Até 12 novas verificações por vez; resultados recentes são reaproveitados. Disponibilidade regional pode variar. Jogos não são filtrados por streaming.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
            if (checkingOffers) const LinearProgressIndicator(),
            if (mode == 'recommended' && submitted.isEmpty && advancedFilters)
              const Text(
                'Sugestões baseadas nas suas preferências. O modelo adaptativo usa avaliações positivas e negativas quando há histórico suficiente.',
                style: TextStyle(fontSize: 12),
              ),
            FutureBuilder<Catalog>(
              future: catalogFuture,
              builder: (context, snapshot) {
                final client = snapshot.data?.client;
                if ((client is ApiCacheClient && client.usedStaleData) ||
                    (searchClient?.usedStaleData ?? false)) {
                  final dates = [
                    if (client is ApiCacheClient) client.oldestStaleData,
                    searchClient?.oldestStaleData,
                  ].whereType<DateTime>().toList()..sort();
                  final oldest = dates.firstOrNull;
                  final date = oldest == null
                      ? ''
                      : ' Cache mais antigo: ${MaterialLocalizations.of(context).formatCompactDate(oldest)}.';
                  return Text('Alguns dados podem estar desatualizados.$date');
                }
                return const SizedBox.shrink();
              },
            ),
            if (category == null && submitted.isNotEmpty)
              for (final index in rankedCategories)
                if (index == usersSearchCategory)
                  peopleResults(preview: true)
                else if (index == artistsSearchCategory)
                  artistResults(preview: true)
                else
                  section(MediaKind.values[index - 1], 'popular')
            else
              for (final kind
                  in category == null ? MediaKind.values : [category!])
                for (final chart in _charts(kind, category, submitted))
                  if (category != null ||
                      mode != 'recent' ||
                      submitted.isNotEmpty ||
                      chart == 'recent')
                    section(kind, chart),
            TextButton(
              onPressed: busy
                  ? null
                  : () {
                      page++;
                      load(append: true);
                    },
              child: const Text('Carregar mais'),
            ),
            if (useSideNavigation(MediaQuery.sizeOf(context).width))
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: busy ? null : _refreshCatalog,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Atualizar catálogo'),
                ),
              ),
            const Text(
              'Dados: TMDB, Jikan / MyAnimeList, RAWG, OMDb e TVmaze. Este produto usa a API TMDB, mas não é endossado nem certificado pelo TMDB.',
            ),
          ],
        ],
      ),
    );
  }
}

class DiscoverSkeleton extends StatelessWidget {
  const DiscoverSkeleton({super.key, this.searchGrid = false});
  final bool searchGrid;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Carregando obras',
    child: LayoutBuilder(
      builder: (context, constraints) {
        final desktop =
            useSideNavigation(MediaQuery.sizeOf(context).width) &&
            constraints.maxWidth >= 720;
        Widget cardAt(BuildContext context, int index) =>
            const SkeletonBlock(height: double.infinity, radius: 12);
        if (desktop || searchGrid) {
          final count = desktop
              ? (constraints.maxWidth / 176).ceil().clamp(1, 12).toInt()
              : 3;
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: desktop
                ? const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 176,
                    childAspectRatio: 2 / 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  )
                : const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    childAspectRatio: 2 / 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
            itemCount: count,
            itemBuilder: cardAt,
          );
        }
        final width = ((constraints.maxWidth - 16) / 3)
            .clamp(84.0, 160.0)
            .toDouble();
        return SizedBox(
          height: width * 1.5,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: 4,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) =>
                SizedBox(width: width, child: cardAt(context, index)),
          ),
        );
      },
    ),
  );
}
