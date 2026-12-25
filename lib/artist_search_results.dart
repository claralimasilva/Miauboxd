import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'artist_catalog.dart';
import 'artist_collection_plan.dart';
import 'artist_favorite_widgets.dart';
import 'artist_page.dart';
import 'catalog.dart';
import 'discover_section_heading.dart';
import 'library.dart';
import 'catalog_screen.dart' show storage;
import 'shared_catalog.dart';
import 'search_intent_model.dart';

/// Public metadata only, shared by preview and full search for this runtime.
/// A short bounded cache prevents a tab switch from repeating requests.
class ArtistSearchMemo {
  static final _rows = <String, (DateTime, List<ArtistCredit>, int, bool)>{};
  static (List<ArtistCredit>, int, bool)? read(String key) {
    final value = _rows[key];
    if (value == null ||
        DateTime.now().difference(value.$1) >= const Duration(minutes: 5)) {
      _rows.remove(key);
      return null;
    }
    return (List.of(value.$2), value.$3, value.$4);
  }

  static void store(String key, List<ArtistCredit> rows, int page, bool more) {
    if (rows.length > 200) return;
    _rows.remove(key);
    while (_rows.length >= 12) {
      _rows.remove(_rows.keys.first);
    }
    _rows[key] = (DateTime.now(), List.unmodifiable(rows), page, more);
  }
}

class ArtistSearchResults extends StatefulWidget {
  const ArtistSearchResults({
    super.key,
    required this.query,
    this.preview = false,
    this.onShowAll,
    this.onSelected,
    this.onFavoriteChanged,
    this.onOpenWork,
    this.onAddToCollection,
    this.active = true,
  });
  final String query;
  final bool preview, active;
  final VoidCallback? onShowAll, onSelected, onFavoriteChanged;
  final Future<void> Function(MediaEntry)? onOpenWork;
  final ArtistCollectionSave? onAddToCollection;

  @override
  State<ArtistSearchResults> createState() => _ArtistSearchResultsState();
}

class _ArtistSearchResultsState extends State<ArtistSearchResults> {
  ApiCacheClient? client;
  List<ArtistCredit> artists = [];
  int generation = 0, page = 0;
  bool busy = false, failed = false, partial = false, more = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(covariant ArtistSearchResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query || oldWidget.active != widget.active) {
      load();
    }
  }

  @override
  void dispose() {
    generation++;
    client?.close();
    super.dispose();
  }

  Future<void> load({bool append = false, bool force = false}) async {
    final ticket = ++generation;
    final query = widget.query.trim();
    client?.close();
    client = null;
    if (!append) {
      artists = [];
      page = 0;
      more = false;
    }
    if (!widget.active ||
        query.length < 3 ||
        query.length > 120 ||
        query.startsWith('@')) {
      setState(() {
        busy = false;
        failed = false;
        partial = false;
      });
      return;
    }
    setState(() {
      busy = true;
      failed = false;
      partial = false;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = catalogAccessKey(await storage.read(key: 'tmdb') ?? '');
      if (!mounted || ticket != generation) return;
      final memoKey = '${key.isNotEmpty}:$query';
      final cached = !append && !force ? ArtistSearchMemo.read(memoKey) : null;
      if (cached != null) {
        setState(() {
          artists = cached.$1;
          page = cached.$2;
          more = cached.$3;
        });
        return;
      }
      final transport = ApiCacheClient(
        http.Client(),
        prefs,
        isCancelled: () => !mounted || ticket != generation,
      );
      client = transport;
      final next = page + 1;
      final result = <ArtistCredit>[];
      var hasMore = false, failures = 0;
      await Future.wait([
        if (key.isNotEmpty)
          () async {
            try {
              final data = ArtistCatalog.map(
                await Catalog(transport).get(
                  Uri.https('api.themoviedb.org', '/3/search/person', {
                    'api_key': key,
                    'query': query,
                    'page': '$next',
                    'language': 'pt-BR',
                    'include_adult': 'false',
                  }),
                ),
              );
              hasMore =
                  hasMore ||
                  ((ArtistCatalog.providerId(data['total_pages']) ?? 0) >
                          next &&
                      next < 50);
              for (final row in ArtistCatalog.rows(data['results'])) {
                final id = ArtistCatalog.providerId(row['id']);
                final name = cleanText(row['name']);
                if (id == null || name.isEmpty || row['adult'] == true) {
                  continue;
                }
                result.add(
                  ArtistCredit(
                    id: 'tmdb:person:$id',
                    name: name,
                    role: row['known_for_department'] == 'Directing'
                        ? ArtistRole.director
                        : ArtistRole.actor,
                    photo: ArtistCatalog.tmdbPhoto(row['profile_path']),
                  ),
                );
              }
            } catch (_) {
              failures++;
            }
          }(),
        () async {
          try {
            final response = await transport
                .post(
                  Uri.https('graphql.anilist.co', '/'),
                  headers: {'Content-Type': 'application/json'},
                  body: jsonEncode({
                    'query': 'query(\$q:String,\$p:Int){Page(page:\$p,perPage:20){pageInfo{hasNextPage} staff(search:\$q,sort:SEARCH_MATCH){id name{full} image{medium}}}}',
                    'variables': {'q': query, 'p': next},
                  }),
                )
                .timeout(const Duration(seconds: 20));
            if (response.statusCode != 200) throw StateError('Unavailable');
            final data = ArtistCatalog.map(jsonDecode(response.body));
            if (data['errors'] != null) throw StateError('Unavailable');
            final rows = ArtistCatalog.map(
              ArtistCatalog.map(data['data'])['Page'],
            );
            hasMore =
                hasMore ||
                (ArtistCatalog.map(rows['pageInfo'])['hasNextPage'] == true &&
                    next < 50);
            for (final row in ArtistCatalog.rows(rows['staff'])) {
              final id = ArtistCatalog.providerId(row['id']);
              final name = cleanText(ArtistCatalog.map(row['name'])['full']);
              if (id == null || name.isEmpty) continue;
              result.add(
                ArtistCredit(
                  id: 'anilist:staff:$id',
                  name: name,
                  role: ArtistRole.voiceActor,
                  photo: ArtistCatalog.photo(
                    ArtistCatalog.map(row['image'])['medium'],
                  ),
                ),
              );
            }
          } catch (_) {
            failures++;
          }
        }(),
      ]);
      if (!mounted || ticket != generation) return;
      final byId = {
        for (final artist in [...artists, ...result]) artist.id: artist,
      };
      final term = SearchIntentModel.normalize(query);
      int match(ArtistCredit a) {
        final name = SearchIntentModel.normalize(a.name);
        return name == term
            ? 2
            : name.startsWith(term)
            ? 1
            : 0;
      }

      final ordered = byId.values.toList()
        ..sort((a, b) {
          final score = match(b).compareTo(match(a));
          return score != 0 ? score : a.name.compareTo(b.name);
        });
      if (failures == 0) {
        ArtistSearchMemo.store(memoKey, ordered, next, hasMore);
      }
      setState(() {
        artists = ordered;
        page = next;
        more = hasMore;
        failed = failures == (key.isEmpty ? 1 : 2);
        partial = failures > 0 && !failed;
      });
    } catch (_) {
      if (mounted && ticket == generation) setState(() => failed = true);
    } finally {
      if (mounted && ticket == generation) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active ||
        widget.query.trim().length < 3 ||
        widget.query.startsWith('@')) {
      return widget.preview
          ? const SizedBox.shrink()
          : const Text('Digite pelo menos 3 caracteres do nome do artista.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.preview) const DiscoverSectionHeading('Artistas'),
        if (busy) const LinearProgressIndicator(),
        if (failed || partial)
          TextButton(
            onPressed: busy ? null : () => load(force: true),
            child: Text(
              failed
                  ? 'Não foi possível buscar artistas. Tentar novamente'
                  : 'Resultados parciais. Tentar novamente',
            ),
          ),
        if (!busy && !failed && artists.isEmpty)
          const Text('Nenhum artista encontrado.'),
        for (final artist in widget.preview ? artists.take(3) : artists)
          Card(
            key: ValueKey(artist.id),
            child: ListTile(
              leading: CircleAvatar(
                foregroundImage: artist.photo.isEmpty
                    ? null
                    : ResizeImage(
                        NetworkImage(artist.photo),
                        width: (40 * MediaQuery.devicePixelRatioOf(context))
                            .round(),
                        allowUpscaling: false,
                      ),
                child: const Icon(Icons.person_outline),
              ),
              title: Text(artist.name),
              subtitle: Text(
                artist.id.startsWith('anilist:')
                    ? 'AniList · Equipe de produção'
                    : 'TMDB',
              ),
              trailing: ArtistFavoriteButton(
                credit: artist,
                onChanged: widget.onFavoriteChanged,
              ),
              onTap: () {
                widget.onSelected?.call();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ArtistPage(
                      artist: artist,
                      onFavoriteChanged: widget.onFavoriteChanged,
                      onOpenWork: widget.onOpenWork,
                      onAddToCollection: widget.onAddToCollection,
                    ),
                  ),
                );
              },
            ),
          ),
        if (widget.preview && (artists.length > 3 || more))
          TextButton(
            onPressed: widget.onShowAll,
            child: const Text('Ver todos os artistas'),
          ),
        if (!widget.preview && more)
          TextButton(
            onPressed: busy ? null : () => load(append: true),
            child: const Text('Carregar mais artistas'),
          ),
      ],
    );
  }
}
