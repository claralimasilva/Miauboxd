// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'artist_catalog.dart';
import 'artist_collection_plan.dart';
import 'library.dart';
import 'artist_favorites.dart';
import 'artist_page.dart';
import 'cloud_backup.dart';

Future<bool> canAccessArtistFavorites(SharedPreferences prefs) async {
  if (prefs.getBool(cloudResetPendingKey) == true) return false;
  final client = http.Client();
  try {
    final cloud = MiauCloud(client);
    await cloud.readSession();
    final owner = prefs.getString(cloudLocalOwnerKey);
    return owner == null || owner == cloud.userId;
  } catch (_) {
    return false;
  } finally {
    client.close();
  }
}

class ArtistFavoriteButton extends StatefulWidget {
  const ArtistFavoriteButton({super.key, required this.credit, this.onChanged});
  final ArtistCredit credit;
  final VoidCallback? onChanged;

  @override
  State<ArtistFavoriteButton> createState() => _ArtistFavoriteButtonState();
}

class _ArtistFavoriteButtonState extends State<ArtistFavoriteButton> {
  ArtistFavoriteStore? store;
  bool selected = false, busy = false;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    artistFavoritesRevision.addListener(refresh);
    refresh();
  }

  @override
  void didUpdateWidget(covariant ArtistFavoriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.credit.id != widget.credit.id) refresh();
  }

  Future<void> refresh() async {
    final ticket = ++generation;
    try {
      final prefs = await SharedPreferences.getInstance();
      final allowed = await canAccessArtistFavorites(prefs);
      if (!mounted || ticket != generation) return;
      final next = allowed ? ArtistFavoriteStore(prefs) : null;
      final value = next?.contains(widget.credit.id) ?? false;
      setState(() {
        store = next;
        selected = value;
      });
    } catch (_) {
      if (mounted && ticket == generation) {
        setState(() {
          store = null;
          selected = false;
        });
      }
    }
  }

  Future<void> toggle() async {
    final current = store;
    if (current == null || busy) return;
    setState(() => busy = true);
    try {
      final ok = await current.set(
        widget.credit,
        !selected,
        allowed: () => canAccessArtistFavorites(current.prefs),
      );
      if (!ok) throw StateError('Não foi possível salvar.');
      widget.onChanged?.call();
      await refresh();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível salvar o artista favorito.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    generation++;
    artistFavoritesRevision.removeListener(refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: selected ? 'Remover artista dos favoritos' : 'Favoritar artista',
    color: selected
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.onSurface,
    onPressed: busy || store == null ? null : toggle,
    icon: Icon(
      selected ? Icons.favorite_rounded : Icons.favorite_border_rounded,
    ),
  );
}

class FavoriteArtistsPage extends StatefulWidget {
  const FavoriteArtistsPage({
    super.key,
    this.onChanged,
    this.onOpenWork,
    this.onAddToCollection,
  });
  final Future<void> Function(MediaEntry)? onOpenWork;
  final ArtistCollectionSave? onAddToCollection;
  final VoidCallback? onChanged;
  @override
  State<FavoriteArtistsPage> createState() => _FavoriteArtistsPageState();
}

class _FavoriteArtistsPageState extends State<FavoriteArtistsPage> {
  List<ArtistCredit> rows = [];
  bool loading = true, failed = false;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    artistFavoritesRevision.addListener(refresh);
    refresh();
  }

  Future<void> refresh() async {
    final ticket = ++generation;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await canAccessArtistFavorites(prefs)) {
        throw StateError('Conta indisponível');
      }
      final next = ArtistFavoriteStore(prefs).favorites;
      if (mounted && ticket == generation) {
        setState(() {
          rows = next;
          loading = false;
          failed = false;
        });
      }
    } catch (_) {
      if (mounted && ticket == generation) {
        setState(() {
          rows = [];
          loading = false;
          failed = true;
        });
      }
    }
  }

  @override
  void dispose() {
    generation++;
    artistFavoritesRevision.removeListener(refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Artistas favoritos')),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : failed
        ? Center(
            child: TextButton(
              onPressed: refresh,
              child: const Text('Não foi possível carregar. Tentar novamente'),
            ),
          )
        : rows.isEmpty
        ? const Center(child: Text('Nenhum artista favorito ainda.'))
        : ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final artist = rows[index];
              return Card(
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
                  subtitle: Text(artistRoleLabel(artist.role)),
                  trailing: ArtistFavoriteButton(
                    credit: artist,
                    onChanged: widget.onChanged,
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ArtistPage(
                        artist: artist,
                        onFavoriteChanged: widget.onChanged,
                        onOpenWork: widget.onOpenWork,
                        onAddToCollection: widget.onAddToCollection,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
  );
}
