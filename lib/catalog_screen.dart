import 'app_failure.dart';
import 'adaptive_library_sidebar.dart';

import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb, ValueListenable;
import 'package:flutter/rendering.dart' show RenderAbstractViewport;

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
import 'cover_image_cache.dart';
import 'gutenberg_catalog.dart';
import 'gutenberg_catalog_widgets.dart';
import 'mal_catalog_api.dart';
import 'miau_spacing.dart';
import 'shared_catalog.dart';
import 'library.dart';
import 'igdb_panel.dart';
import 'igdb.dart';
import 'discover_community.dart';
import 'discover_comics.dart';
import 'discover_section_heading.dart';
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
  'kitsu:manga:',
  'isbn:',
  'google:',
  'openlibrary:',
].any(entry.id.startsWith);

/// Gap between cards on Descobrir, shared with the work editor actions.
const double discoverCardSpacing = 8;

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
            MediaKind.book => Icons.menu_book_outlined,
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
    final cacheKey = CoverImageUrls.cacheKey(url);
    if (CoverImageCache.isUnavailable(cacheKey)) return fallback;
    // The cached image widget does not consistently show its placeholder on
    // the web. Use the same provider and expose a placeholder until its first
    // decoded frame, without making a second image request.
    if (kIsWeb) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image(
          image: CachedNetworkImageProvider(url, cacheKey: cacheKey),
          height: height,
          width: height * .7,
          fit: BoxFit.cover,
          frameBuilder: (context, child, frame, synchronous) =>
              synchronous || frame != null ? child : placeholder,
          errorBuilder: (_, error, _) {
            CoverImageCache.rememberUnavailable(cacheKey, error);
            return fallback;
          },
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: CachedNetworkImage(
        imageUrl: url,
        cacheKey: cacheKey,
        cacheManager: CoverImageCache.thumbnails,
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
        errorWidget: (_, _, error) {
          CoverImageCache.rememberUnavailable(cacheKey, error);
          return fallback;
        },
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
    this.onEdit,
    this.scopeRevision,
  });
  final VoidCallback? onRepair, onEdit;
  final ValueListenable<int>? scopeRevision;
  final String url, title;
  final MediaKind kind;
  final double height;
  final ImageProvider<Object>? imageProvider;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(url);
    final fallback = MediaPoster(url: '', kind: kind, height: height);
    final rawCacheKey =
        uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? CoverImageUrls.cacheKey(url)
        : null;
    final hasRemote =
        rawCacheKey != null && !CoverImageCache.isUnavailable(rawCacheKey);
    if (imageProvider == null && !hasRemote && onEdit == null) {
      return fallback;
    }
    final width =
        (MediaQuery.sizeOf(context).width.clamp(1.0, 640.0) *
                MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(1, 1080)
            .toInt();
    final cacheKey = hasRemote ? rawCacheKey : null;
    final hdUrl = hasRemote && imageProvider == null
        ? CoverImageUrls.hdVariant(url)
        : null;
    final ImageProvider<Object>? provider =
        imageProvider ??
        (hasRemote
            ? ResizeImage.resizeIfNeeded(
                width,
                null,
                CachedNetworkImageProvider(
                  url,
                  cacheKey: cacheKey,
                  cacheManager: CoverImageCache.thumbnails,
                ),
              )
            : null);
    Widget buildExpandedFallbackImage(BuildContext dialogContext) => Image(
      image: provider!,
      width: 1000,
      height: MediaQuery.sizeOf(dialogContext).height * .85,
      fit: BoxFit.contain,
      semanticLabel: 'Capa ampliada de $title',
      errorBuilder: (_, error, _) {
        if (cacheKey != null) {
          CoverImageCache.rememberUnavailable(cacheKey, error);
        }
        return const Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Capa indisponível',
            style: TextStyle(color: Colors.white),
          ),
        );
      },
    );
    Widget buildExpandedImage(BuildContext dialogContext) {
      if (provider == null) {
        return SizedBox(
          width: 1000,
          height: MediaQuery.sizeOf(dialogContext).height * .85,
          child: const Center(
            child: Icon(
              Icons.image_outlined,
              color: Colors.white70,
              size: 96,
              semanticLabel: 'Capa indisponível',
            ),
          ),
        );
      }
      if (hdUrl == null || hdUrl == url) {
        return buildExpandedFallbackImage(dialogContext);
      }
      final hdKey = CoverImageUrls.cacheKey(hdUrl);
      if (kIsWeb) {
        return Image(
          image: ResizeImage.resizeIfNeeded(
            width,
            null,
            CachedNetworkImageProvider(hdUrl, cacheKey: hdKey),
          ),
          width: 1000,
          height: MediaQuery.sizeOf(dialogContext).height * .85,
          fit: BoxFit.contain,
          semanticLabel: 'Capa ampliada de $title',
          frameBuilder: (context, child, frame, synchronous) =>
              synchronous || frame != null
              ? child
              : buildExpandedFallbackImage(dialogContext),
          errorBuilder: (_, _, _) => buildExpandedFallbackImage(dialogContext),
        );
      }
      return CachedNetworkImage(
        imageUrl: hdUrl,
        cacheKey: hdKey,
        cacheManager: CoverImageCache.hd,
        memCacheWidth: width,
        width: 1000,
        height: MediaQuery.sizeOf(dialogContext).height * .85,
        fit: BoxFit.contain,
        fadeInDuration: MediaQuery.disableAnimationsOf(dialogContext)
            ? Duration.zero
            : const Duration(milliseconds: 120),
        placeholder: (_, _) => buildExpandedFallbackImage(dialogContext),
        errorWidget: (_, _, _) => buildExpandedFallbackImage(dialogContext),
      );
    }

    return Semantics(
      button: true,
      label: 'Ampliar capa de $title',
      child: GestureDetector(
        key: const ValueKey('expand-work-poster'),
        onTap: () {
          final revision = scopeRevision?.value;
          showDialog<void>(
            context: context,
            barrierDismissible: true,
            barrierColor: Colors.black87,
            builder: (dialogContext) {
              Widget viewer() => Dialog(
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
                          child: buildExpandedImage(dialogContext),
                        ),
                      ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: MiauSpacing.buttonGap,
                          children: [
                            if (onEdit != null)
                              IconButton.filled(
                                tooltip: 'Editar capa',
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.black54,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () {
                                  Navigator.pop(dialogContext);
                                  if (context.mounted) onEdit!();
                                },
                                icon: const Icon(Icons.edit_outlined),
                              ),
                            IconButton.filled(
                              tooltip: 'Fechar capa ampliada',
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.black54,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: () => Navigator.pop(dialogContext),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
              final scope = scopeRevision;
              if (scope == null) return viewer();
              return ValueListenableBuilder<int>(
                valueListenable: scope,
                builder: (_, value, _) => value == revision
                    ? viewer()
                    : AlertDialog(
                        content: const Text('A Conta Miau mudou.'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogContext),
                            child: const Text('Fechar'),
                          ),
                        ],
                      ),
              );
            },
          );
        },
        child: provider == null
            ? fallback
            : ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image(
                  image: provider,
                  height: height,
                  width: height * .7,
                  fit: BoxFit.cover,
                  semanticLabel: 'Capa de $title',
                  frameBuilder: (_, child, frame, synchronous) =>
                      synchronous || frame != null ? child : fallback,
                  errorBuilder: (_, error, _) {
                    if (cacheKey != null) {
                      CoverImageCache.rememberUnavailable(cacheKey, error);
                    }
                    return onRepair == null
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
                          );
                  },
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
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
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
      ScaffoldMessenger.of(this.context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> configureBudget(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    if (!context.mounted) return;
    const providers = {
      'www.omdbapi.com': ('OMDb', 800),
      'api.rawg.io': ('RAWG', 500),
      'api.themoviedb.org': ('TMDB', 800),
      'api.tenrai.org': ('Tenrai / MAL', 500),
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
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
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

  Widget _sourceName(String name, String url) => Semantics(
    link: true,
    child: InkWell(
      onTap: () async {
        try {
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
        } catch (_) {
          /* Optional external documentation. */
        }
      },
      child: Text(
        name,
        style: TextStyle(
          color: Theme.of(context).colorScheme.primary,
          decoration: TextDecoration.underline,
        ),
      ),
    ),
  );

  Widget _publicSource(
    String name,
    String purpose,
    String url,
    String configuration,
  ) => ListTile(
    title: _sourceName(name, url),
    subtitle: Text('$purpose\n$configuration'),
  );

  Widget _personalSource(
    String name,
    String key,
    String purpose,
    String url,
    String instructions,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ListTile(
        title: _sourceName(name, url),
        subtitle: Text('$purpose\n$instructions'),
      ),
      ListTile(
        title: Text('Chave $name'),
        subtitle: keyStatus(key),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => configure(context, key, name),
      ),
    ],
  );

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
          ExpansionTile(
            key: const PageStorageKey('api-films-series'),
            leading: const Icon(Icons.movie_outlined),
            title: const Text('Filmes e séries'),
            subtitle: const Text('TMDB, OMDb e TVmaze'),
            children: [
              _personalSource(
                'TMDB',
                'tmdb',
                'Capas, sinopses, elenco, episódios, notas e disponibilidade de streaming. Também complementa animes.',
                'https://www.themoviedb.org/settings/api',
                'Crie uma conta, solicite a chave API v3 e salve sua chave pessoal.',
              ),
              _personalSource(
                'OMDb',
                'omdb',
                'Notas IMDb, Metascore e Rotten Tomatoes quando disponibilizadas, além de informações complementares.',
                'https://www.omdbapi.com/apikey.aspx',
                'Solicite uma chave e confirme o e-mail recebido.',
              ),
              _publicSource(
                'TVmaze',
                'Catálogo de séries, episódios e datas de transmissão.',
                'https://www.tvmaze.com/api',
                'Sem chave; consulta automática.',
              ),
            ],
          ),
          ExpansionTile(
            key: const PageStorageKey('api-anime'),
            leading: const Icon(Icons.animation_outlined),
            title: const Text('Animes e mangás'),
            subtitle: const Text('AniList, Tenrai / MyAnimeList, Kitsu e TMDB'),
            children: [
              _publicSource(
                'AniList',
                'Catálogo de animes, mangás, manhwas, webtoons e light novels, capas, sinopses e datas de episódios.',
                'https://anilist.gitbook.io/anilist-apiv2-docs/',
                'Sem chave para dados públicos.',
              ),
              _publicSource(
                'Tenrai / MyAnimeList',
                'Metadados, sinopses, mangás e episódios como complemento (substitui o Jikan público).',
                tenraiDocsUrl,
                'Sem chave; respeita a cota pública (4 req/s, 120/min).',
              ),
              const ListTile(
                title: Text('TMDB'),
                subtitle: Text(
                  'Complementa informações e disponibilidade quando a obra é identificada. Configure a chave em Filmes e séries.',
                ),
              ),
            ],
          ),
          ExpansionTile(
            key: const PageStorageKey('api-games'),
            leading: const Icon(Icons.sports_esports_outlined),
            title: const Text('Jogos'),
            subtitle: const Text('Catálogo, duração, preços e críticas'),
            children: [
              _personalSource(
                'RAWG',
                'rawg',
                'Catálogo, capas, gêneros, plataformas, lojas e notas externas.',
                'https://rawg.io/apidocs',
                'Crie uma conta e copie a chave da área da API.',
              ),
              const ListTile(
                title: Text('IGDB'),
                subtitle: Text(
                  'Metadados de jogos e estimativas de duração quando disponíveis. Configure suas credenciais Twitch abaixo, se desejar.',
                ),
              ),
              const IgdbSettings(),
              _publicSource(
                'GG.deals',
                'Preços de PC em reais, menores preços históricos e revendedores de chaves.',
                'https://gg.deals/api/',
                'Catálogo Miau: chave no servidor; não exige chave pessoal.',
              ),
              _publicSource(
                'IsThereAnyDeal',
                'Preço atual da Steam, preço original, percentual e término da promoção quando informado.',
                'https://isthereanydeal.com/apps/',
                'Catálogo Miau: depende de autorização e disponibilidade no servidor.',
              ),
              _publicSource(
                'OpenCritic',
                'Notas e links de críticas profissionais de jogos.',
                'https://rapidapi.com/opencritic-opencritic-default/api/opencritic-api',
                'Catálogo Miau: sujeito à licença e à cota do provedor.',
              ),
            ],
          ),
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
    this.embedded = false,
    this.alreadySaved,
    this.mismatchReason,
    this.existingWork,
    this.replaceBrokenPoster = false,
    this.catalogOverride,
  });

  final bool deferDetails;
  final bool matchMode;
  final bool embedded;
  final bool Function(MediaEntry)? alreadySaved;
  final String? Function(MediaEntry)? mismatchReason;
  final MediaEntry? existingWork;
  final bool replaceBrokenPoster;
  final Catalog? catalogOverride;
  final MediaKind kind;
  final String query;
  final VoidCallback? onCustom;

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  final client = http.Client();
  late final Future<Catalog> catalogFuture = widget.catalogOverride == null
      ? SharedPreferences.getInstance().then(
          (prefs) => Catalog(ApiCacheClient(client, prefs)),
        )
      : Future.value(widget.catalogOverride!);
  bool get _isBookMatch => widget.matchMode && widget.kind == MediaKind.book;

  static String _knownBookYear(MediaEntry? work) {
    if (work == null) return '';
    final pattern = RegExp(r'\b(1[0-9]{3}|20[0-9]{2})\b');
    for (final candidate in [
      work.releaseYear,
      work.bookImportDetails['originalYear'] ?? '',
      work.bookEditionYear,
    ]) {
      final match = pattern.firstMatch(candidate)?.group(1);
      if (match != null) return match;
    }
    return '';
  }

  late final query = TextEditingController(text: widget.query);
  late final authorFilter = TextEditingController(
    text: _isBookMatch ? (widget.existingWork?.bookAuthor ?? '') : '',
  );
  late final yearFilter = TextEditingController(
    text: _isBookMatch ? _knownBookYear(widget.existingWork) : '',
  );
  bool _useAuthorFilter = false;
  bool _useYearFilter = false;
  String? _appliedTitleFilter;
  String _appliedAuthorFilter = '';
  String _appliedYearFilter = '';

  String _normalizedFilter(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ');

  String get _bookAuthorTerm => _isBookMatch && _useAuthorFilter
      ? _normalizedFilter(authorFilter.text)
      : '';

  String get _bookYearTerm =>
      _isBookMatch && _useYearFilter ? yearFilter.text.trim() : '';

  bool get _pendingBookSearch =>
      _isBookMatch &&
      !busy &&
      _appliedTitleFilter != null &&
      (_appliedTitleFilter != _normalizedFilter(query.text) ||
          _appliedAuthorFilter != _bookAuthorTerm ||
          _appliedYearFilter != _bookYearTerm);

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
    final ids = work == null
        ? <String>{}
        : {
            ...catalogIdentifiers(work),
            if (work.kind == MediaKind.book) ...[work.id, ...work.externalIds],
          };
    final exact = ids
        .where(
          (id) => const [
            'isbn:',
            'openlibrary:',
            'google:',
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
              omdb: widget.kind == MediaKind.book
                  ? ''
                  : (await storage.read(key: 'omdb') ?? ''),
              rawg: widget.kind == MediaKind.book
                  ? ''
                  : (await storage.read(key: 'rawg') ?? ''),
              tmdb: widget.kind == MediaKind.book
                  ? ''
                  : (await storage.read(key: 'tmdb') ?? ''),
            );
      if (!mounted) return;
      if ((!validCatalogPoster(work.poster) || widget.replaceBrokenPoster) &&
              validCatalogPoster(candidate.poster) &&
              candidate.poster != work.poster ||
          work.synopsis.trim().isEmpty &&
              candidate.synopsis.trim().isNotEmpty) {
        setState(() {
          _resolvedExact = candidate;
          _appliedTitleFilter = _normalizedFilter(query.text);
          _appliedAuthorFilter = '';
          _appliedYearFilter = '';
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
    if (!widget.matchMode || _isBookMatch || text.trim().length < 2) return;
    _matchDebounce = Timer(const Duration(milliseconds: 900), () {
      if (mounted) search(1);
    });
  }

  @override
  void dispose() {
    _matchDebounce?.cancel();
    client.close();
    query.dispose();
    authorFilter.dispose();
    yearFilter.dispose();
    super.dispose();
  }

  Future<void> search(int requestedPage) async {
    _matchDebounce?.cancel();
    final term = _normalizedFilter(query.text);
    final bookMatch = _isBookMatch;
    final authorTerm = _bookAuthorTerm;
    final yearTerm = _bookYearTerm;
    if (busy ||
        term.isEmpty ||
        (widget.matchMode && (term.length < 2 || requestedPage > 3))) {
      return;
    }
    final providerTerm = bookMatch && authorTerm.isNotEmpty
        ? '$term $authorTerm'
        : term;
    final cacheKey =
        '${term.toLowerCase()}|${authorTerm.toLowerCase()}|${yearTerm.toLowerCase()}:$requestedPage';
    final cached = widget.matchMode ? _matchCache[cacheKey] : null;
    if (cached != null) {
      setState(() {
        _resolvedExact = null;
        _appliedTitleFilter = term;
        _appliedAuthorFilter = authorTerm;
        _appliedYearFilter = yearTerm;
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
      if (requestedPage == 1) {
        _resolvedExact = null;
        results = [];
      }
      _igdbResults = false;
    });
    try {
      List<MediaEntry> found;
      try {
        found = await (await catalogFuture).search(
          widget.kind,
          providerTerm,
          omdb: widget.kind == MediaKind.book
              ? ''
              : (await storage.read(key: 'omdb') ?? ''),
          rawg: widget.kind == MediaKind.book
              ? ''
              : (await storage.read(key: 'rawg') ?? ''),
          tmdb: widget.kind == MediaKind.book
              ? ''
              : (await storage.read(key: 'tmdb') ?? ''),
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
      if (bookMatch) {
        found = rankBookMatchCandidates(
          found.where((entry) => entry.source != gutenbergSource).toList(),
          title: term,
          author: authorTerm,
          year: yearTerm,
        );
      }
      if (!mounted) return;
      setState(() {
        _appliedTitleFilter = term;
        _appliedAuthorFilter = authorTerm;
        _appliedYearFilter = yearTerm;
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
    if (busy ||
        widget.alreadySaved?.call(entry) == true ||
        widget.mismatchReason?.call(entry) != null) {
      return;
    }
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
        omdb: widget.kind == MediaKind.book
            ? ''
            : (await storage.read(key: 'omdb') ?? ''),
        rawg: widget.kind == MediaKind.book
            ? ''
            : (await storage.read(key: 'rawg') ?? ''),
        tmdb: widget.kind == MediaKind.book
            ? ''
            : (await storage.read(key: 'tmdb') ?? ''),
      );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        final mismatch = widget.mismatchReason?.call(result);
        if (mismatch != null) {
          setState(() => message = '$mismatch.');
        } else if (widget.alreadySaved?.call(result) == true) {
          setState(() => message = 'Esta obra já está na biblioteca.');
        } else {
          Navigator.pop(context, result);
        }
      }
    } catch (error) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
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
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final activeFilterFill = colors.secondaryContainer.withValues(alpha: 0.25);
    final searchControls = <Widget>[
      TextField(
        key: _isBookMatch ? const ValueKey('book-match-title-field') : null,
        controller: query,
        enabled: !busy,
        onChanged: _isBookMatch ? (_) => setState(() {}) : _scheduleMatch,
        onSubmitted: (_) => search(1),
        decoration: InputDecoration(
          labelText: 'Título da obra',
          isDense: _isBookMatch,
        ),
      ),
      if (_isBookMatch)
        Padding(
          padding: const EdgeInsets.only(top: MiauSpacing.buttonGap),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final textScale = MediaQuery.textScalerOf(context).scale(1);

              Widget filterField({
                required Widget field,
                required Key toggleKey,
                required String label,
                required String tooltip,
                required bool selected,
                required ValueChanged<bool> onSelected,
              }) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilterChip(
                      key: toggleKey,
                      label: Text(label),
                      tooltip: tooltip,
                      selected: selected,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      onSelected: busy ? null : onSelected,
                    ),
                  ),
                  const SizedBox(height: 4),
                  field,
                ],
              );

              final authorField = filterField(
                toggleKey: const ValueKey('book-match-author-toggle'),
                label: 'Usar autor',
                tooltip: 'Incluir autor na busca',
                selected: _useAuthorFilter,
                onSelected: (value) => setState(() => _useAuthorFilter = value),
                field: TextField(
                  key: const ValueKey('book-match-author-filter'),
                  controller: authorFilter,
                  enabled: !busy,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => search(1),
                  decoration: InputDecoration(
                    labelText: 'Autor',
                    isDense: true,
                    filled: _useAuthorFilter,
                    fillColor: _useAuthorFilter ? activeFilterFill : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                ),
              );
              final yearField = filterField(
                toggleKey: const ValueKey('book-match-year-toggle'),
                label: 'Usar ano',
                tooltip: 'Incluir ano na busca',
                selected: _useYearFilter,
                onSelected: (value) => setState(() => _useYearFilter = value),
                field: TextField(
                  key: const ValueKey('book-match-year-filter'),
                  controller: yearFilter,
                  enabled: !busy,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => search(1),
                  decoration: InputDecoration(
                    labelText: 'Ano',
                    hintText: 'Ex.: 2016',
                    isDense: true,
                    filled: _useYearFilter,
                    fillColor: _useYearFilter ? activeFilterFill : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                  ),
                ),
              );
              final compact = constraints.maxWidth < 280 || textScale >= 1.35;
              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    authorField,
                    const SizedBox(height: MiauSpacing.buttonGap),
                    yearField,
                  ],
                );
              }
              final yearWidth = (112.0 * textScale)
                  .clamp(112.0, 144.0)
                  .toDouble();
              return Row(
                spacing: MiauSpacing.buttonGap,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: authorField),
                  SizedBox(width: yearWidth, child: yearField),
                ],
              );
            },
          ),
        ),
      if (_pendingBookSearch)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            'Pesquisar para aplicar',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      const SizedBox(height: MiauSpacing.buttonGap),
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
      if (widget.kind == MediaKind.book && !widget.matchMode)
        GutenbergCatalogControl(onChanged: () => search(1)),
    ];
    final resultWidgets = <Widget>[
      if (busy) const LinearProgressIndicator(),
      if (message.isNotEmpty) Text(message),
      if (retry != null)
        TextButton.icon(
          onPressed: busy ? null : retry,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Tentar novamente'),
        ),
      for (final entry in results)
        Builder(
          builder: (context) {
            final mismatch = widget.mismatchReason?.call(entry);
            final saved =
                mismatch == null && widget.alreadySaved?.call(entry) == true;
            final yearNote = _isBookMatch && entry.kind == MediaKind.book
                ? bookYearMatchNote(entry, _appliedYearFilter)
                : null;
            final book = entry.kind == MediaKind.book;
            final edition = [
              if (book) entry.bookPublisher,
              entry.releaseYear,
              if (book &&
                  entry.bookEditionYear.isNotEmpty &&
                  entry.bookEditionYear != entry.releaseYear)
                'Edição ${entry.bookEditionYear}',
            ].where((value) => value.isNotEmpty).join(' · ');
            final format = [
              if (book && entry.total > 0) '${entry.total} páginas',
              if (book && entry.source == gutenbergSource) entry.bookLanguage,
            ].where((value) => value.isNotEmpty).join(' · ');
            final platforms = widget.matchMode || book
                ? entry.platforms
                      .take(3)
                      .where((value) => value.isNotEmpty)
                      .join(' · ')
                : '';
            final theme = Theme.of(context).textTheme;
            return Card(
              child: ListTile(
                leading: MediaPoster(url: entry.poster, kind: entry.kind),
                title: Text(
                  entry.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (book && entry.bookAuthor.isNotEmpty)
                      Text(entry.bookAuthor, style: theme.bodyMedium),
                    for (final line in [edition, format, platforms])
                      if (line.isNotEmpty) Text(line, style: theme.bodySmall),
                    if (entry.source.isNotEmpty ||
                        entry.externalRating.isNotEmpty)
                      Text(
                        [
                          entry.source,
                          entry.externalRating,
                        ].where((value) => value.isNotEmpty).join(' · '),
                        style: theme.bodySmall,
                      ),
                    if (yearNote != null && yearNote.isNotEmpty) Text(yearNote),
                    if (mismatch != null || saved)
                      Text(
                        mismatch ?? 'Já está na biblioteca',
                        style: theme.labelLarge,
                      ),
                  ],
                ),
                trailing: Icon(
                  mismatch != null
                      ? Icons.block_outlined
                      : saved
                      ? Icons.check_circle_outline
                      : Icons.add_circle_outline,
                ),
                onTap: busy || mismatch != null || saved
                    ? null
                    : () => select(entry),
              ),
            );
          },
        ),
      if (widget.kind != MediaKind.book)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          spacing: MiauSpacing.buttonGap,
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
    ];
    return Scaffold(
      resizeToAvoidBottomInset: !widget.embedded,
      appBar: AppBar(
        primary: !widget.embedded,
        automaticallyImplyLeading: !widget.embedded,
        title: Text(
          widget.matchMode ? 'Encontrar correspondência' : 'Catálogo online',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (widget.embedded)
            IconButton(
              tooltip: 'Fechar',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = EdgeInsets.symmetric(
            horizontal: constraints.maxWidth > 640
                ? (constraints.maxWidth - 608) / 2
                : 16,
            vertical: widget.embedded ? 12 : 16,
          );
          // Keep the search visible in the modal. On very short windows or
          // while the keyboard occupies most of the screen, allow the entire
          // body to scroll so no controls overflow.
          final textScale = MediaQuery.textScalerOf(context).scale(1);
          final compactBookHeader =
              constraints.maxWidth - padding.horizontal < 280 ||
              textScale >= 1.35;
          final searchHeight = widget.kind == MediaKind.game
              ? 300.0
              : _isBookMatch
              ? (compactBookHeader ? 380.0 : 310.0) * textScale.clamp(1.0, 2.2)
              : 200.0;
          if (!widget.embedded || constraints.maxHeight < searchHeight) {
            return ListView(
              padding: padding,
              children: [...searchControls, ...resultWidgets],
            );
          }
          return Column(
            children: [
              Padding(
                padding: padding,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: searchControls,
                ),
              ),
              Expanded(
                child: ListView(
                  padding: padding.copyWith(top: 0),
                  children: resultWidgets,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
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
                entry.kind == MediaKind.book && entry.bookAuthor.isNotEmpty
                    ? '${entry.title} · ${entry.bookAuthor}'
                    : entry.title,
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

/// Vertical browsing requires both filters to select a specific value.
/// Keep text search and the dedicated comics browser separate.
bool discoverUsesHorizontalShelves({
  required MediaKind? category,
  required String mode,
  bool searching = false,
  bool dedicatedComics = false,
}) => !dedicatedComics && (category == null || (!searching && mode == 'all'));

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
    this.settingsRevision = 0,
    this.communityClientFactory,
    this.onOpenEpisode,
  });
  final Future<void> Function(MediaEntry entry, int episode)? onOpenEpisode;
  final http.Client Function()? communityClientFactory;
  final int settingsRevision;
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
  ApiCacheClient? searchClient;
  static const maxCachedSections = 24;
  final cachedPages = <String, int>{};
  final comicBrowseHasNext = <String, bool>{};
  final _beforeAppendIds = <String, Set<String>>{};
  final _presentedShelves = <String>{};
  final _noNewVisible = <String>{};
  final _endedSections = <String>{};
  final _recommendationOrder = <String, List<String>>{};
  GlobalKey _newVerticalCard = GlobalKey();
  int _shelfAppendToken = 0;
  bool _appendPresentationReady = false;
  final cache = <String, List<MediaEntry>>{};
  final peopleCache = PeopleSearchCache();
  final errors = <String, String>{};
  final _failedSections =
      <
        String,
        ({MediaKind kind, String chart, int page, bool append, bool revalidate})
      >{};
  MediaKind? category;
  bool _showComics = false;
  DiscoverComicSubtype? _comicSubtype;

  List<String> get _comicOrigins => switch (_comicSubtype) {
    DiscoverComicSubtype.manga => const ['JP'],
    DiscoverComicSubtype.manhwa => const ['KR'],
    DiscoverComicSubtype.manhua => const ['CN', 'TW'],
    _ => const [],
  };
  bool busy = true;
  final loading = <String>{};
  DateTime? _lastManualRefresh;
  String? _lastManualScope;
  String submitted = '';
  int page = 1;
  int generation = 0;
  bool usersOnly = false;
  bool artistsOnly = false;

  /// The community view exists only after it is opened once; then both views
  /// stay mounted, so text, filters and scroll survive the switch.
  bool _community = false;
  bool _communityOpened = false;
  final discoverModelMemo = DiscoverModelMemo();
  Set<String> favoriteArtistIds = {};
  int _mlPreferencesGeneration = 0;
  void _favoritesChanged() {
    if (mounted) unawaited(readPreferences());
  }

  SearchIntentStore? intentStore;
  List<int> get intentOrder {
    if (submitted.isEmpty || intentStore?.enabled != true) {
      return [1, 2, 3, 4, 7, 5, 6];
    }
    final term = SearchIntentModel.normalize(submitted);
    final relevance = <int, double>{};
    for (final kind in MediaKind.values) {
      final entries = _currentSearchEntries(
        kind,
        cache[_chartKey(kind, 'popular', null, submitted)] ?? [],
      ).where((entry) => !isDiscoverComic(entry));
      if (entries.any((e) => SearchIntentModel.normalize(e.title) == term)) {
        relevance[workSearchCategory(kind)] = 2;
      } else if (entries.any(
        (e) => SearchIntentModel.normalize(e.title).startsWith(term),
      )) {
        relevance[workSearchCategory(kind)] = 1;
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
      : _showComics
      ? comicsSearchCategory
      : (category == null ? 0 : workSearchCategory(category!));
  String mode = 'all';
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
    if (widget.settingsRevision != oldWidget.settingsRevision) {
      discoverModelMemo.clear();
      _recommendationOrder.clear();
      unawaited(readPreferences());
    }
    if (widget.active && !oldWidget.active) {
      _cancelAppendPresentation();
      _recommendationOrder.clear();
      readPreferences();
      if (cache.isEmpty && !busy) {
        load(revalidate: widget.consumeReload?.call() ?? false);
      }
    }
  }

  GutenbergLocalCatalog? _memoizedGutenberg;
  String? _memoizedGutenbergQuery;
  List<MediaEntry> _memoizedGutenbergMatches = const [];
  static const int _gutenbergPageSize = 24;
  int _gutenbergPage = 1;
  String _gutenbergLanguage = '';
  final TextEditingController _gutenbergLocalQuery = TextEditingController();
  final ScrollController _discoverScrollController = ScrollController();

  void _setGutenbergPage(int next) {
    setState(() => _gutenbergPage = next);
    if (_discoverScrollController.hasClients) {
      _discoverScrollController.jumpTo(0);
    }
  }

  bool get _horizontalShelves => discoverUsesHorizontalShelves(
    category: category,
    mode: mode,
    searching: submitted.isNotEmpty,
    dedicatedComics: _showComics,
  );

  bool get _isGutenbergBrowseMode =>
      !_showComics && category == MediaKind.book && onlySubscriptions;

  /// Keep the remote results in place; refresh only local Gutenberg editions
  /// when installing, updating or removing the CSV, including cached searches.
  List<MediaEntry> _currentSearchEntries(
    MediaKind kind,
    List<MediaEntry> remoteAndLocal,
  ) {
    if (kind != MediaKind.book) return remoteAndLocal;
    final current = GutenbergLocalCatalog.installed;
    if (submitted.isEmpty) {
      if (onlySubscriptions && current != null) {
        final localPreview = current.browse(page: 1, pageSize: 12).items;
        return uniqueCatalogWorks([
          ...localPreview,
          ...remoteAndLocal.where(
            (entry) => gutenbergEditionPage(entry.id) == null,
          ),
        ]);
      }
      return remoteAndLocal;
    }
    if (!identical(current, _memoizedGutenberg) ||
        submitted != _memoizedGutenbergQuery) {
      _memoizedGutenberg = current;
      _memoizedGutenbergQuery = submitted;
      _memoizedGutenbergMatches = current?.search(submitted) ?? const [];
    }
    return uniqueCatalogWorks([
      ..._memoizedGutenbergMatches,
      ...remoteAndLocal.where(
        (entry) => gutenbergEditionPage(entry.id) == null,
      ),
    ]);
  }

  void _reconcileGutenbergFilter() {
    if (GutenbergLocalCatalog.installed == null &&
        onlySubscriptions &&
        category != MediaKind.book &&
        subscriptions.isEmpty) {
      onlySubscriptions = false;
      offerGeneration++;
      checkingOffers = false;
    }
  }

  void _gutenbergChanged() {
    if (mounted) {
      setState(() {
        _gutenbergPage = 1;
        _gutenbergLanguage = '';
        _reconcileGutenbergFilter();
      });
    }
  }

  Future<void> readPreferences() async {
    final ticket = ++_mlPreferencesGeneration;
    final prefs = await SharedPreferences.getInstance();
    await GutenbergLocalCatalog.restore();
    final store = await currentSearchIntentStore();
    if (!mounted || ticket != _mlPreferencesGeneration) return;
    var favorites = <String>{};
    if (store != null) {
      try {
        favorites = ArtistFavoriteStore(prefs).favorites
            .map((artist) => artist.id)
            .toSet();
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
      if (intentStore?.scope != store?.scope) {
        discoverModelMemo.clear();
        _recommendationOrder.clear();
      }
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
      _reconcileGutenbergFilter();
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

  Future<void> filterOffers({
    bool preserveConfirmed = false,
    String? onlySection,
  }) async {
    if (checkingOffers) return;
    final request = ++offerGeneration;
    await GutenbergLocalCatalog.restore();
    if (!mounted || request != offerGeneration) return;
    // Books browse the installed Gutenberg CSV locally (or show absent state)
    // without asking for streaming subscriptions or making API calls.
    if (category == MediaKind.book) {
      setState(() {
        onlySubscriptions = true;
        checkingOffers = false;
        _gutenbergPage = 1;
      });
      return;
    }
    // Gutenberg is a free installed catalog, not a paid streaming subscription.
    if (subscriptions.isEmpty &&
        (category != null || GutenbergLocalCatalog.installed == null)) {
      await configureSubscriptions();
      return;
    }
    setState(() {
      onlySubscriptions = true;
      checkingOffers = true;
      if (!preserveConfirmed) confirmedOffers.clear();
    });
    try {
      // Books need only the local index; never ask streaming APIs for them.
      if (category == MediaKind.book || subscriptions.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      final tmdb = await storage.read(key: 'tmdb') ?? '';
      if (!mounted || request != offerGeneration) return;
      final country = prefs.getString('availability_country') ?? 'BR';
      final kinds = category == null ? MediaKind.values : [category!];
      final activeKeys = onlySection == null
          ? {
              for (final kind in kinds)
                for (final chart in _charts(kind, category, submitted))
                  _chartKey(kind, chart, category, submitted),
            }
          : {onlySection};
      final allCandidates = uniqueCatalogWorks(
        cache.entries
            .where((row) => activeKeys.contains(row.key))
            .expand((row) => row.value)
            .where(
              (entry) =>
                  entry.kind != MediaKind.game &&
                  entry.kind != MediaKind.book &&
                  (submitted.isNotEmpty || !isDiscoverHidden(entry, _hidden)) &&
                  (category == null || entry.kind == category) &&
                  (!preserveConfirmed ||
                      !confirmedOffers.containsKey(entry.id)),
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
    generation++;
    searchClient?.close();
    client.close();
    query.dispose();
    _gutenbergLocalQuery.dispose();
    _discoverScrollController.dispose();
    super.dispose();
  }

  // Keep each mode on its own chart/cache. Series releases have two
  // distinct date-scoped shelves; Para você reuses only the popular source.
  List<String> _charts(MediaKind kind, MediaKind? selected, String search) {
    if (_showComics) {
      // The unsearched comics shelf has its own provider and never needs the
      // textual book chart. Searches still allow proven book-catalog matches.
      return [if (search.isNotEmpty) 'popular', 'comics'];
    }
    if (search.isNotEmpty) {
      return [
        'popular',
        if (selected == null && kind == MediaKind.book && !onlySubscriptions)
          'comics',
      ];
    }
    if (mode == 'all') {
      return [
        'popular',
        'trending',
        'recent',
        if (selected == MediaKind.series) 'seasons',
        if (selected == null && kind == MediaKind.book) 'comics',
        'recommended',
      ];
    }
    final chart = switch (mode) {
      'trending' => 'trending',
      'recent' => 'recent',
      _ => 'popular', // Para você ranks this same source locally.
    };
    return [
      chart,
      if (selected == MediaKind.series && chart == 'recent') 'seasons',
      if (selected == null && kind == MediaKind.book && chart == 'popular')
        'comics',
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
      'comics' =>
        _showComics && search.isEmpty && _comicOrigins.isNotEmpty
            ? 'book:comics:$search:${_comicOrigins.join(",")}'
            : 'book:comics:$search',
      'seasons' => '${kind.name}:true:seasons:$search',
      'trending' => '${kind.name}:false:trend:$search',
      'recent' => '${kind.name}:true:$search',
      _ => '${kind.name}:false:$search',
    };
  }

  Future<void> _refreshCatalog() async {
    if (busy || usersOnly || artistsOnly) return;
    final scope =
        '$selectedSearchCategory:$mode:$submitted:${_comicOrigins.join(",")}';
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

  void _cancelAppendPresentation() {
    _beforeAppendIds.clear();
    _presentedShelves.clear();
    _noNewVisible.clear();
    _appendPresentationReady = false;
    _newVerticalCard = GlobalKey();
    _shelfAppendToken++;
  }

  void _appendSection(
    MediaKind kind,
    String chart,
    String shelfId,
    List<MediaEntry> entries,
  ) {
    if (busy || checkingOffers) return;
    _cancelAppendPresentation();
    _beforeAppendIds[shelfId] = entries.map((entry) => entry.id).toSet();
    unawaited(load(appendSection: (kind, chart)));
  }

  void _retrySection(
    String errorKey,
    String shelfId,
    List<MediaEntry> entries,
  ) {
    if (busy || checkingOffers) return;
    final failed = _failedSections[errorKey];
    if (failed == null ||
        _chartKey(failed.kind, failed.chart, category, submitted) != errorKey) {
      return;
    }
    _cancelAppendPresentation();
    if (failed.append) {
      _beforeAppendIds[shelfId] = entries.map((entry) => entry.id).toSet();
    }
    unawaited(load(retryErrorKey: errorKey));
  }

  Future<void> load({
    bool refresh = false,
    (MediaKind, String)? appendSection,
    String? retryErrorKey,
    bool revalidate = false,
  }) async {
    final failed = _failedSections[retryErrorKey];
    if (retryErrorKey != null && failed == null) return;
    final requestedSection = failed == null
        ? appendSection
        : (failed.kind, failed.chart);
    final append = failed?.append ?? (appendSection != null);
    if (!append) {
      _cancelAppendPresentation();
      _recommendationOrder.clear();
    }
    final request = ++generation;
    final continueSubscriptionFilter = append && onlySubscriptions;
    offerGeneration++;
    if (!continueSubscriptionFilter) onlySubscriptions = false;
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
    final sections = requestedSection == null
        ? [
            for (final kind in types)
              for (final chart in _charts(kind, selected, search))
                if (chart != 'recommended') (kind, chart),
          ]
        : [requestedSection];
    setState(() {
      busy = true;
      loading.clear();

      for (final (kind, chart) in sections) {
        final key = _chartKey(kind, chart, selected, search);
        if (refresh || failed != null || append || !cache.containsKey(key)) {
          loading.add(key);
          errors.remove(key);
          _failedSections.remove(key);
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
        revalidateFreshCache: failed?.revalidate ?? revalidate,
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
    final showComics = _showComics;
    var appendedNewEntries = false;
    Future<void> loadSection(MediaKind kind, String chart) async {
      if (!mounted || request != generation) return;
      final key = _chartKey(kind, chart, selected, search);
      if (!refresh && failed == null && !append && cache.containsKey(key)) {
        return;
      }
      if (showComics &&
          append &&
          chart == 'popular' &&
          search.isNotEmpty &&
          cache.containsKey(key)) {
        loading.remove(key);
        return;
      }
      final sectionPage =
          failed?.page ?? (append ? (cachedPages[key] ?? 0) + 1 : currentPage);
      try {
        final dedicatedComicBrowse =
            chart == 'comics' && showComics && search.isEmpty;
        if (chart == 'comics' &&
            ((!dedicatedComicBrowse && sectionPage > 5) ||
                (dedicatedComicBrowse &&
                    append &&
                    comicBrowseHasNext[key] == false))) {
          if (mounted && request == generation) {
            setState(() => loading.remove(key));
          }
          return;
        }
        final comicPage = dedicatedComicBrowse
            ? await requestCatalog.discoverComicBrowsePage(
                page: sectionPage,
                origins: _comicOrigins,
              )
            : null;
        final entries = comicPage != null
            ? comicPage.entries
            : chart == 'comics'
            ? await requestCatalog.discoverComics(search, page: sectionPage)
            : search.isNotEmpty &&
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
          final previous = cache[key] ?? const <MediaEntry>[];
          final combined = [if (append) ...previous, ...entries];
          final unique = uniqueCatalogWorks(combined);
          if (append) {
            final previousIds = previous.map((entry) => entry.id).toSet();
            appendedNewEntries |= unique.any(
              (entry) => !previousIds.contains(entry.id),
            );
          }
          cache.remove(key);
          cache[key] = unique;
          cachedPages[key] = sectionPage;
          if (comicPage != null) comicBrowseHasNext[key] = comicPage.hasNext;
          if (comicPage == null && !append) comicBrowseHasNext.remove(key);
          if (comicPage == null && entries.isEmpty) {
            _endedSections.add(key);
          } else if (!append) {
            _endedSections.remove(key);
          }
          while (cache.length > maxCachedSections) {
            final oldest = cache.keys.first;
            cache.remove(oldest);
            cachedPages.remove(oldest);
            comicBrowseHasNext.remove(oldest);
            _endedSections.remove(oldest);
            errors.remove(oldest);
            _failedSections.remove(oldest);
          }
          errors.remove(key);
          _failedSections.remove(key);
          loading.remove(key);
        });
      } catch (error) {
        if (!mounted || request != generation) return;
        setState(() {
          loading.remove(key);
          _failedSections[key] = (
            kind: kind,
            chart: chart,
            page: sectionPage,
            append: append,
            revalidate: failed?.revalidate ?? revalidate,
          );
          errors[key] = error is CatalogException
              ? error.message
              : AppFailure.describe(error, fallback: FailureKind.unavailable);
        });
      }
    }

    await Future.wait([
      for (final (kind, chart) in sections)
        if (chart != 'comics') loadSection(kind, chart),
    ]);
    // The reading query can already have loaded the manga fallback. Use the
    // same scoped API/cache, including the general Popular shelf; never reload
    // the dedicated catalog just to filter a subtype or revisit the shelf.
    // The comics provider stays separate from textual book results.
    if (sections.contains((MediaKind.book, 'comics'))) {
      await loadSection(MediaKind.book, 'comics');
    }
    if (mounted && request == generation) {
      setState(() {
        busy = false;
        loading.clear();
      });
      if (continueSubscriptionFilter &&
          appendedNewEntries &&
          requestedSection != null) {
        await filterOffers(
          preserveConfirmed: true,
          onlySection: _chartKey(
            requestedSection.$1,
            requestedSection.$2,
            selected,
            search,
          ),
        );
      }
      if (append && mounted && request == generation) {
        setState(() => _appendPresentationReady = true);
      }
    }
  }

  void search() {
    final value = query.text.trim();
    if (value.startsWith('@') && !usersOnly) {
      setState(() {
        usersOnly = true;
        artistsOnly = false;
        _showComics = false;
        category = null;
      });
    }
    if (_isGutenbergBrowseMode && !usersOnly) {
      if (submitted == value) return;
      setState(() {
        submitted = value;
        _gutenbergPage = 1;
      });
      return;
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
    if (index == selectedSearchCategory) return;
    final value = submitted;
    setState(() {
      usersOnly = index == usersSearchCategory;
      artistsOnly = index == artistsSearchCategory;
      _showComics = index == comicsSearchCategory;
      _comicSubtype = null;
      category = index == 0 || usersOnly || artistsOnly
          ? null
          : _showComics
          ? MediaKind.book
          : searchCategoryWork(index)!;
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
      if (term.isNotEmpty && !isDiscoverComic(entry)) {
        await learnIntent(workSearchCategory(entry.kind), term);
      }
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

  // Keep already presented recommendations in place during a library/status
  // update or append. Removed entries stay removed and new ones follow the
  // current ranking after the remaining cards. Refresh/re-entry recalculates.
  List<MediaEntry> _stableRecommendations(
    String shelfId,
    List<MediaEntry> ranked,
  ) {
    final byId = {for (final entry in ranked) entry.id: entry};
    final result = <MediaEntry>[
      for (final id in _recommendationOrder[shelfId] ?? const <String>[])
        if (byId.remove(id) case final MediaEntry entry) entry,
      ...byId.values,
    ];
    _recommendationOrder[shelfId] = result.map((entry) => entry.id).toList();
    return result;
  }

  void _presentVerticalAppend(
    BuildContext sectionContext,
    String shelfId,
    int token,
  ) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !widget.active ||
          _community ||
          token != _shelfAppendToken ||
          _presentedShelves.contains(shelfId) ||
          !_discoverScrollController.hasClients) {
        return;
      }
      final target = _newVerticalCard.currentContext?.findRenderObject();
      if (target == null || !target.attached || !sectionContext.mounted) return;
      final section = sectionContext.findRenderObject();
      if (section == null || !section.attached) return;
      // Resolve the viewport from outside the nested shrink-wrapped grid.
      // The nearest viewport of the card itself belongs to that grid.
      final viewport = RenderAbstractViewport.maybeOf(section);
      if (viewport == null) return;
      final position = _discoverScrollController.position;
      if (!position.hasContentDimensions) return;
      final top = viewport.getOffsetToReveal(target, 0).offset;
      final bottom = viewport.getOffsetToReveal(target, 1).offset;
      _presentedShelves.add(shelfId);
      // Do nothing if the new card already fits in the current viewport.
      if (top >= position.pixels && bottom <= position.pixels) return;
      final offset = viewport
          .getOffsetToReveal(target, 0.15)
          .offset
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if (MediaQuery.disableAnimationsOf(context)) {
        _discoverScrollController.jumpTo(offset);
      } else {
        unawaited(
          _discoverScrollController.animateTo(
            offset,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    });
  }

  Widget section(MediaKind kind, String chart, {bool comics = false}) {
    final comicKey = _chartKey(kind, 'comics', category, submitted);
    final dedicatedBrowse = comics && submitted.isEmpty && chart == 'popular';
    final key = dedicatedBrowse
        ? comicKey
        : _chartKey(kind, chart, category, submitted);
    final useComicCatalog =
        comics && (_showComics || (category == null && submitted.isNotEmpty));
    final errorKey =
        dedicatedBrowse || (useComicCatalog && errors.containsKey(comicKey))
        ? comicKey
        : key;
    final problem = errors[errorKey];
    final sectionLoading =
        loading.contains(key) ||
        (!dedicatedBrowse && useComicCatalog && loading.contains(comicKey));
    final sectionCached =
        cache.containsKey(key) ||
        (!dedicatedBrowse && useComicCatalog && cache.containsKey(comicKey));
    final raw = dedicatedBrowse
        ? (cache[comicKey] ?? <MediaEntry>[])
        : _currentSearchEntries(kind, cache[key] ?? []);
    final cachedComics = !dedicatedBrowse && comics && chart == 'popular'
        ? cache[comicKey]
        : null;
    final candidates = cachedComics != null
        ? uniqueCatalogWorks([...raw, ...cachedComics])
        : raw;
    final ranked = comics && submitted.isNotEmpty
        ? rankComicSearchResults(
            submitted,
            candidates,
            browsed: cache[_chartKey(kind, 'comics', category, '')] ?? const [],
            requireRelevance: true,
          )
        : candidates;
    final filtered = ranked.where((entry) {
      if ((submitted.isEmpty && isDiscoverHidden(entry, _hidden)) ||
          (hideSpecials && isAnimeSpecial(entry))) {
        return false;
      }
      if (kind == MediaKind.book) {
        final classification = discoverComicClassification(
          entry,
          allowSubjectEvidence: submitted.isNotEmpty || chart != 'popular',
        );
        if (comics) {
          return !onlySubscriptions &&
              classification.isComic &&
              (_comicSubtype == null ||
                  classification.subtypes.contains(_comicSubtype));
        }
        if (classification.isComic) return false;
      }
      return !onlySubscriptions ||
          entry.kind == MediaKind.game ||
          (entry.kind == MediaKind.book
              ? GutenbergLocalCatalog.installed?.containsWork(entry) == true
              : confirmedOffers[entry.id] == true);
    }).toList();
    if (comics &&
        !_showComics &&
        (onlySubscriptions || (!dedicatedBrowse && filtered.isEmpty))) {
      return const SizedBox.shrink();
    }
    final recommending =
        submitted.isEmpty &&
        !_showComics &&
        (mode == 'recommended' || chart == 'recommended');
    final recommendation = recommending
        ? recommendDiscoverResult(
            filtered,
            widget.library,
            adaptive: adaptiveRecommendations,
            memo: discoverModelMemo,
            favoriteArtists: favoriteArtistIds,
          )
        : null;
    final shelfId =
        '$key:${comics ? 'comics' : 'works'}${chart == 'recommended' ? ':recommended' : ''}';
    final entries = recommendation == null
        ? filtered
        : _stableRecommendations(shelfId, recommendation.entries);
    final sourceChart = dedicatedBrowse || useComicCatalog
        ? 'comics'
        : chart == 'recommended'
        ? 'popular'
        : chart;
    final sourceKey = _chartKey(kind, sourceChart, category, submitted);
    final hasMore =
        !_endedSections.contains(sourceKey) &&
        (sourceChart != 'comics' ||
            (_showComics && submitted.isEmpty
                ? comicBrowseHasNext[sourceKey] != false
                : (cachedPages[sourceKey] ?? 0) < 5)) &&
        (category != MediaKind.book || submitted.isEmpty || _showComics);
    final beforeAppend = _beforeAppendIds[shelfId];
    final firstNew =
        beforeAppend == null ||
            !_appendPresentationReady ||
            busy ||
            checkingOffers ||
            sectionLoading ||
            _presentedShelves.contains(shelfId)
        ? -1
        : entries.indexWhere((entry) => !beforeAppend.contains(entry.id));
    if (beforeAppend != null &&
        !_presentedShelves.contains(shelfId) &&
        _appendPresentationReady &&
        firstNew < 0 &&
        !busy &&
        !checkingOffers &&
        !sectionLoading) {
      _presentedShelves.add(shelfId);
      if (problem == null) _noNewVisible.add(shelfId);
    }
    final appendToken = _shelfAppendToken;
    final label = submitted.isNotEmpty
        ? 'resultados'
        : chart == 'seasons'
        ? 'novas temporadas'
        : chart == 'recent'
        ? (category == MediaKind.series
              ? 'estreias dos últimos 90 dias'
              : kind == MediaKind.book
              ? 'publicações recentes'
              : 'lançamentos recentes')
        : recommending
        ? (recommendation!.personalized
              ? 'para você'
              : (chart == 'recommended'
                    ? 'para você (ordem popular)'
                    : 'populares (sem personalização)'))
        : chart == 'trending'
        ? (kind == MediaKind.game
              ? 'populares entre lançamentos'
              : kind == MediaKind.anime
              ? 'em alta / em exibição'
              : 'em alta na semana')
        : 'populares';
    final more = hasMore && sectionCached && problem == null
        ? TextButton(
            key: ValueKey('discover-more:$shelfId'),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(48, 40),
            ),
            onPressed: busy || checkingOffers
                ? null
                : () => _appendSection(kind, sourceChart, shelfId, entries),
            child: Text(
              sectionLoading ? 'Carregando…' : 'Carregar mais',
              textAlign: TextAlign.center,
            ),
          )
        : null;
    return Column(
      key: comics
          ? ValueKey('discover-comics-section:$key')
          : ValueKey('discover-section:$shelfId'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DiscoverSectionHeading(
          '${comics ? (_showComics ? _comicSubtype?.label ?? 'Quadrinhos' : 'Quadrinhos') : searchCategories[workSearchCategory(kind)]} — $label',
          trailing: _horizontalShelves ? more : null,
        ),
        if (recommending &&
            recommendation?.personalized == false &&
            entries.isNotEmpty &&
            !sectionLoading)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('As preferências atuais não distinguem estas obras.'),
          ),
        if (dedicatedBrowse)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              'Fonte: AniList. Outros quadrinhos podem aparecer na busca.',
            ),
          ),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(problem),
                TextButton.icon(
                  onPressed: busy || checkingOffers
                      ? null
                      : () => _retrySection(errorKey, shelfId, entries),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Tentar novamente'),
                ),
              ],
            ),
          ),
        if (entries.isEmpty &&
            sectionCached &&
            !sectionLoading &&
            problem == null)
          const Text('Nenhuma obra encontrada.'),
        if (entries.isEmpty &&
            problem == null &&
            (sectionLoading || (!sectionCached && busy)))
          DiscoverSkeleton(
            key: ValueKey('discover-skeleton:$key'),
            searchGrid: !_horizontalShelves,
          ),
        if (entries.isNotEmpty && sectionLoading && _beforeAppendIds.isEmpty)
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
                  key: !_horizontalShelves && i == firstNew
                      ? _newVerticalCard
                      : ValueKey(entry.id),
                  entry: entry,
                  onTap: () => select(entry),
                  onLongPress: () => toggleHidden(entry),
                );
              }

              if (!_horizontalShelves) {
                if (firstNew >= 0) {
                  _presentVerticalAppend(context, shelfId, appendToken);
                }
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: desktop
                      ? const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 176,
                          childAspectRatio: 2 / 3,
                          crossAxisSpacing: discoverCardSpacing,
                          mainAxisSpacing: discoverCardSpacing,
                        )
                      : const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          childAspectRatio: 2 / 3,
                          crossAxisSpacing: discoverCardSpacing,
                          mainAxisSpacing: discoverCardSpacing,
                        ),
                  itemCount: entries.length,
                  itemBuilder: cardAt,
                );
              }
              final width =
                  ((constraints.maxWidth - 2 * discoverCardSpacing) / 3)
                      .clamp(84.0, 160.0)
                      .toDouble();
              return DiscoverHorizontalShelf(
                key: PageStorageKey('discover-horizontal:$shelfId'),
                width: width,
                itemCount: entries.length,
                itemBuilder: cardAt,
                firstNewIndex: firstNew < 0 ? null : firstNew,
                appendToken: appendToken,
                onPresented: () {
                  if (appendToken == _shelfAppendToken) {
                    _presentedShelves.add(shelfId);
                  }
                },
              );
            },
          ),
        // A focused vertical grid keeps its action after the last row.
        // Horizontal shelves reuse the heading's row instead of consuming a
        // second vertical button row for every catalog.
        if (!_horizontalShelves && more != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Center(child: more),
          ),
        if (_noNewVisible.contains(shelfId) && hasMore)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Nenhuma nova obra nesta página para este filtro.'),
          ),
        if (!hasMore &&
            ((_endedSections.contains(sourceKey) && beforeAppend != null) ||
                (sourceChart == 'comics' && _showComics && submitted.isEmpty)))
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: Text('Fim dos resultados disponíveis nesta fonte.'),
          ),
      ],
    );
  }

  Widget _gutenbergBrowseSection() {
    final theme = Theme.of(context);
    final installed = GutenbergLocalCatalog.installed;
    if (installed == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Card(
          key: const ValueKey('gutenberg-absent-state'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.menu_book_outlined),
                    const SizedBox(width: MiauSpacing.buttonGap),
                    Expanded(
                      child: Text(
                        'Catálogo Project Gutenberg ausente',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Baixe ou carregue o CSV oficial para explorar livros do Project Gutenberg neste aparelho, com paginação local e sem consultas à rede por página.',
                ),
                const SizedBox(height: 6),
                Text(gutenbergRightsNotice, style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                GutenbergCatalogControl(onChanged: _gutenbergChanged),
              ],
            ),
          ),
        ),
      );
    }

    final localTerm = _gutenbergLocalQuery.text.trim();
    final combinedQuery = [
      submitted.trim(),
      localTerm,
    ].where((value) => value.isNotEmpty).join(' ');
    final pageResult = installed.browse(
      query: combinedQuery,
      language: _gutenbergLanguage,
      page: _gutenbergPage,
      pageSize: _gutenbergPageSize,
    );
    final visibleItems =
        combinedQuery.isNotEmpty || _gutenbergLanguage.isNotEmpty
        ? pageResult.items
        : pageResult.items
              .where((entry) => !isDiscoverHidden(entry, _hidden))
              .toList();
    final languages = installed.availableLanguages.take(8).toList();

    return Column(
      key: const ValueKey('gutenberg-browse-section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(
          'Project Gutenberg — ${pageResult.totalMatches} ${pageResult.totalMatches == 1 ? 'edição' : 'edições'}',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'Página ${pageResult.page} de ${pageResult.totalPages} · catálogo local (${installed.length} no total)',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('gutenberg-local-filter'),
          controller: _gutenbergLocalQuery,
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() => _gutenbergPage = 1),
          decoration: InputDecoration(
            isDense: true,
            labelText: 'Filtrar Gutenberg por título, autor ou idioma',
            prefixIcon: const Icon(Icons.filter_list_rounded),
            suffixIcon: localTerm.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Limpar filtro Gutenberg',
                    onPressed: () {
                      _gutenbergLocalQuery.clear();
                      setState(() => _gutenbergPage = 1);
                    },
                    icon: const Icon(Icons.close_rounded),
                  ),
          ),
        ),
        if (languages.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: MiauSpacing.buttonGap,
            runSpacing: MiauSpacing.buttonGap,
            children: [
              ChoiceChip(
                label: const Text('Todos os idiomas'),
                selected: _gutenbergLanguage.isEmpty,
                onSelected: (_) => setState(() {
                  _gutenbergLanguage = '';
                  _gutenbergPage = 1;
                }),
              ),
              for (final lang in languages)
                ChoiceChip(
                  label: Text(lang.toUpperCase()),
                  selected: _gutenbergLanguage == lang,
                  onSelected: (_) => setState(() {
                    _gutenbergLanguage = _gutenbergLanguage == lang ? '' : lang;
                    _gutenbergPage = 1;
                  }),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Text(gutenbergRightsNotice, style: theme.textTheme.bodySmall),
        const SizedBox(height: 12),
        if (visibleItems.isEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Nenhuma edição encontrada no catálogo local para este filtro.',
              ),
              if (combinedQuery.isNotEmpty ||
                  _gutenbergLanguage.isNotEmpty) ...[
                const SizedBox(height: MiauSpacing.buttonGap),
                OutlinedButton(
                  onPressed: () {
                    query.clear();
                    _gutenbergLocalQuery.clear();
                    setState(() {
                      submitted = '';
                      _gutenbergLanguage = '';
                      _gutenbergPage = 1;
                    });
                  },
                  child: const Text('Limpar filtros'),
                ),
              ],
            ],
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final desktop =
                  useSideNavigation(MediaQuery.sizeOf(context).width) &&
                  constraints.maxWidth >= 720;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: desktop
                    ? const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 176,
                        childAspectRatio: 2 / 3,
                        crossAxisSpacing: discoverCardSpacing,
                        mainAxisSpacing: discoverCardSpacing,
                      )
                    : const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        childAspectRatio: 2 / 3,
                        crossAxisSpacing: discoverCardSpacing,
                        mainAxisSpacing: discoverCardSpacing,
                      ),
                itemCount: visibleItems.length,
                itemBuilder: (context, index) {
                  final entry = visibleItems[index];
                  return DiscoverPosterCard(
                    entry: entry,
                    onTap: () => select(entry),
                    onLongPress: () => toggleHidden(entry),
                  );
                },
              );
            },
          ),
        if (pageResult.totalPages > 1) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: MiauSpacing.buttonGap,
            runSpacing: MiauSpacing.buttonGap,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('gutenberg-prev-page'),
                onPressed: pageResult.hasPrevious
                    ? () => _setGutenbergPage(pageResult.page - 1)
                    : null,
                icon: const Icon(Icons.chevron_left_rounded),
                label: const Text('Anterior'),
              ),
              Text('Página ${pageResult.page} de ${pageResult.totalPages}'),
              OutlinedButton.icon(
                key: const ValueKey('gutenberg-next-page'),
                onPressed: pageResult.hasNext
                    ? () => _setGutenbergPage(pageResult.page + 1)
                    : null,
                icon: const Icon(Icons.chevron_right_rounded),
                label: const Text('Próxima'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget peopleResults({bool preview = false}) => SocialSearchResults(
    key: const ValueKey('discover-people-search'),
    query: submitted,
    cache: peopleCache,
    active: widget.active && !_community,
    onOpen: widget.onSelect,
    onAccount: widget.onAccount,
    preview: preview,
    onShowAll: () => selectSearchCategory(usersSearchCategory),
    onSelected: () => unawaited(learnIntent(usersSearchCategory, submitted)),
  );

  Widget artistResults({bool preview = false}) => ArtistSearchResults(
    key: const ValueKey('discover-artist-search'),
    query: submitted,
    active: widget.active && !_community,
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
    final rankedCategories = [
      for (final index in intentOrder) ...[
        index,
        if (index == booksSearchCategory) comicsSearchCategory,
      ],
    ];
    final header = DiscoverHeader(
      community: _community,
      onChanged: (value) {
        FocusScope.of(context).unfocus();
        setState(() {
          _cancelAppendPresentation();
          _community = value;
          _communityOpened = _communityOpened || value;
        });
      },
    );
    final searchView = RefreshIndicator(
      onRefresh: _refreshCatalog,
      child: ListView(
        key: const PageStorageKey('discover'),
        controller: _discoverScrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          header,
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
                    MaterialPageRoute(
                      builder: (_) =>
                          MiauAwardsPage(onOpenWork: widget.onSelect),
                    ),
                  ),
                  icon: const Icon(Icons.emoji_events_outlined),
                  label: const Text('Premiações da comunidade'),
                ),
              ),
            ),
          TextField(
            controller: query,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => search(),
            decoration: InputDecoration(
              labelText: 'Buscar obras, artistas ou @usuário',
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: MiauSpacing.buttonGap,
                children: [
                  IconButton(
                    tooltip: 'Limpar pesquisa',
                    onPressed: () {
                      query.clear();
                      if (_isGutenbergBrowseMode) {
                        _gutenbergLocalQuery.clear();
                        setState(() {
                          submitted = '';
                          _gutenbergLanguage = '';
                          _gutenbergPage = 1;
                        });
                        return;
                      }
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
                    onPressed: () {
                      FocusScope.of(context).unfocus();
                      search();
                    },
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
            includeComics: true,
            onFilter: usersOnly || artistsOnly || _showComics
                ? null
                : () => setState(() => advancedFilters = !advancedFilters),
            filtersActive:
                advancedFilters ||
                onlySubscriptions ||
                hideSpecials ||
                mode != 'all',
          ),
          if (usersOnly) peopleResults(),
          if (artistsOnly) artistResults(),
          if (!usersOnly && !artistsOnly) ...[
            if (_showComics)
              Padding(
                padding: const EdgeInsets.only(top: MiauSpacing.buttonGap),
                child: MiauCategorySelect<String>(
                  selected: _comicSubtype?.name ?? '',
                  tooltip: 'Escolher subtipo',
                  options: {
                    '': 'Todos os subtipos',
                    for (final subtype in DiscoverComicSubtype.values)
                      subtype.name: subtype.label,
                  },
                  onChanged: (value) {
                    final previousOrigins = _comicOrigins.join(',');
                    setState(() {
                      _cancelAppendPresentation();
                      _comicSubtype = DiscoverComicSubtype.values
                          .where((subtype) => subtype.name == value)
                          .firstOrNull;
                      page = 1;
                    });
                    if (submitted.isEmpty &&
                        previousOrigins != _comicOrigins.join(',')) {
                      load();
                    }
                  },
                ),
              ),
            if (advancedFilters && !_showComics)
              Card(
                child: Column(
                  children: [
                    if (submitted.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: MiauCategorySelect<String>(
                          selected: mode,
                          options: const {
                            'all': 'Todos os modos',
                            'popular': 'Populares',
                            'trending': 'Em alta',
                            'recent': 'Lançamentos',
                            'recommended': 'Para você',
                          },
                          icons: const {
                            'all': Icons.view_carousel_outlined,
                            'popular': Icons.favorite_border_rounded,
                            'trending': Icons.trending_up_rounded,
                            'recent': Icons.calendar_today_outlined,
                            'recommended': Icons.auto_awesome_rounded,
                          },
                          onChanged: (value) {
                            if (value == mode) return;
                            setState(() {
                              mode = value;
                              page = 1;
                            });
                            load();
                          },
                        ),
                      ),
                    if (category != MediaKind.game)
                      SwitchListTile(
                        dense: true,
                        title: const Text('Nas minhas assinaturas'),
                        value: onlySubscriptions,
                        onChanged:
                            (busy && category != MediaKind.book) ||
                                checkingOffers
                            ? null
                            : (value) async {
                                if (value) {
                                  await filterOffers();
                                } else {
                                  final wasGutenberg = _isGutenbergBrowseMode;
                                  setState(() {
                                    _cancelAppendPresentation();
                                    onlySubscriptions = false;
                                    offerGeneration++;
                                    if (wasGutenberg) page = 1;
                                  });
                                  if (wasGutenberg) await load();
                                }
                              },
                      ),
                    if (mode == 'recommended')
                      ListTile(
                        dense: true,
                        title: const Text('Recalcular recomendações'),
                        subtitle: const Text(
                          'Atualiza automaticamente quando a biblioteca muda, sem consultar o catálogo.',
                        ),
                        onTap: () {
                          setState(() {
                            discoverModelMemo.clear();
                            _recommendationOrder.clear();
                            _cancelAppendPresentation();
                          });
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Recomendações atualizadas com a biblioteca atual.',
                              ),
                            ),
                          );
                        },
                      ),
                    if (onlySubscriptions)
                      const Padding(
                        padding: EdgeInsets.all(8),
                        child: Text(
                          'Até 12 novas verificações por vez; resultados recentes são reaproveitados. Livros usam o catálogo Gutenberg instalado; jogos não são filtrados por streaming.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
            if (checkingOffers) const LinearProgressIndicator(),
            if (!_showComics &&
                mode == 'recommended' &&
                submitted.isEmpty &&
                advancedFilters)
              const Text(
                'Ordena obras ainda não salvas pelas preferências da biblioteca. Quando elas não distinguem os resultados, mostra a ordem do catálogo sem personalização.',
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
            if (!_showComics &&
                (category == null || category == MediaKind.book) &&
                !_isGutenbergBrowseMode)
              GutenbergCatalogControl(
                hideWhenInstalled: true,
                onChanged: _gutenbergChanged,
              ),
            if (_isGutenbergBrowseMode)
              _gutenbergBrowseSection()
            else if (_showComics)
              section(MediaKind.book, 'popular', comics: true)
            else if (category == null && submitted.isNotEmpty)
              for (final index in rankedCategories)
                if (index == usersSearchCategory)
                  peopleResults(preview: true)
                else if (index == artistsSearchCategory)
                  artistResults(preview: true)
                else if (index == comicsSearchCategory)
                  section(MediaKind.book, 'popular', comics: true)
                else
                  section(searchCategoryWork(index)!, 'popular')
            else
              for (final kind
                  in category == null ? MediaKind.values : [category!])
                for (final chart in _charts(kind, category, submitted))
                  if (category != null ||
                      mode != 'recent' ||
                      submitted.isNotEmpty ||
                      chart == 'recent') ...[
                    if (chart == 'comics')
                      section(kind, 'popular', comics: true)
                    else ...[
                      section(kind, chart),
                      if (category == null &&
                          kind == MediaKind.book &&
                          chart != 'popular' &&
                          chart != 'recommended')
                        section(kind, chart, comics: true),
                    ],
                  ],
            const Padding(
              padding: EdgeInsets.only(top: 20),
              child: Text(
                'Dados: TMDB, AniList, Tenrai / MyAnimeList, Kitsu, RAWG, OMDb, TVmaze, Open Library, Google Books, BrasilAPI, Apple Books e Project Gutenberg. Este produto usa a API TMDB, mas não é endossado nem certificado pelo TMDB.',
              ),
            ),
          ],
        ],
      ),
    );
    return IndexedStack(
      index: _community ? 1 : 0,
      sizing: StackFit.expand,
      children: [
        searchView,
        if (_communityOpened)
          DiscoverCommunity(
            active: widget.active && _community,
            header: header,
            onOpen: widget.onSelect,
            onOpenEpisode: widget.onOpenEpisode,
            onAccount: widget.onAccount,
            library: widget.library,
            clientFactory: widget.communityClientFactory,
          ),
      ],
    );
  }
}

/// A compact shelf only used in the general mobile view. Advances once per
/// explicit load-more token, including when a lazy shelf is mounted later.
class DiscoverHorizontalShelf extends StatefulWidget {
  const DiscoverHorizontalShelf({
    super.key,
    required this.width,
    required this.itemCount,
    required this.itemBuilder,
    required this.appendToken,
    required this.onPresented,
    this.firstNewIndex,
  });

  final double width;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final int? firstNewIndex;
  final int appendToken;
  final VoidCallback onPresented;

  @override
  State<DiscoverHorizontalShelf> createState() =>
      _DiscoverHorizontalShelfState();
}

class _DiscoverHorizontalShelfState extends State<DiscoverHorizontalShelf> {
  final _controller = ScrollController();
  int? _presentedToken;
  int _callbackGeneration = 0;

  @override
  void initState() {
    super.initState();
    _presentNewItems();
  }

  @override
  void didUpdateWidget(covariant DiscoverHorizontalShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.appendToken != oldWidget.appendToken ||
        widget.firstNewIndex != oldWidget.firstNewIndex) {
      _presentNewItems();
    }
  }

  void _presentNewItems() {
    final callback = ++_callbackGeneration;
    final index = widget.firstNewIndex;
    final token = widget.appendToken;
    if (index == null ||
        index < 0 ||
        index >= widget.itemCount ||
        _presentedToken == token) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          callback != _callbackGeneration ||
          widget.appendToken != token ||
          !_controller.hasClients) {
        return;
      }
      final position = _controller.position;
      final target = (index * (widget.width + discoverCardSpacing))
          .clamp(0.0, position.maxScrollExtent)
          .toDouble();
      _presentedToken = token;
      widget.onPresented();
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.jumpTo(target);
      } else {
        unawaited(
          _controller.animateTo(
            target,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.width * 1.5,
    child: ListView.separated(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      itemCount: widget.itemCount,
      separatorBuilder: (_, _) => const SizedBox(width: discoverCardSpacing),
      itemBuilder: (context, i) =>
          SizedBox(width: widget.width, child: widget.itemBuilder(context, i)),
    ),
  );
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
        if (searchGrid) {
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
                    crossAxisSpacing: discoverCardSpacing,
                    mainAxisSpacing: discoverCardSpacing,
                  )
                : const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    childAspectRatio: 2 / 3,
                    crossAxisSpacing: discoverCardSpacing,
                    mainAxisSpacing: discoverCardSpacing,
                  ),
            itemCount: count,
            itemBuilder: cardAt,
          );
        }
        final width = ((constraints.maxWidth - 2 * discoverCardSpacing) / 3)
            .clamp(84.0, 160.0)
            .toDouble();
        return SizedBox(
          height: width * 1.5,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: 4,
            separatorBuilder: (_, _) =>
                const SizedBox(width: discoverCardSpacing),
            itemBuilder: (context, index) =>
                SizedBox(width: width, child: cardAt(context, index)),
          ),
        );
      },
    ),
  );
}
