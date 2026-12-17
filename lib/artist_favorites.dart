import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'artist_catalog.dart';

const artistFavoritesKey = 'artist_favorites_v1';
final artistFavoritesRevision = ValueNotifier<int>(0);

class ArtistFavorite {
  const ArtistFavorite(this.credit, {this.removed = false});
  final ArtistCredit credit;
  final bool removed;

  Map<String, Object?> toJson() => {
    'id': credit.id,
    'name': credit.name,
    'role': credit.role.name,
    'photo': credit.photo,
    'language': credit.language,
    'removed': removed,
  };

  factory ArtistFavorite.fromJson(Map<String, dynamic> row) {
    final id = row['id'];
    final name = row['name'];
    final role = row['role'];
    if (id is! String ||
        !RegExp(
          r'^(tmdb:person|tvmaze:person|anilist:staff|mal:person):[1-9][0-9]{0,11}$',
        ).hasMatch(id) ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 250 ||
        role is! String ||
        row['removed'] is! bool) {
      throw const FormatException('Artista favorito inválido.');
    }
    return ArtistFavorite(
      ArtistCredit(
        id: id,
        name: name,
        role: ArtistRole.values.byName(role),
        photo: ArtistCatalog.photo(row['photo']),
        language: row['language'] is String
            ? (row['language'] as String).substring(
                0,
                (row['language'] as String).length.clamp(0, 80).toInt(),
              )
            : '',
      ),
      removed: row['removed'] as bool,
    );
  }
}

List<ArtistFavorite> decodeArtistFavorites(String raw) {
  if (raw.length > 2000000) throw const FormatException('Favoritos demais.');
  final data = jsonDecode(raw);
  if (data is! List || data.length > 2000) {
    throw const FormatException('Favoritos inválidos.');
  }
  final ids = <String>{};
  return [
    for (final row in data)
      if (row is Map<String, dynamic> && ids.add(row['id'].toString()))
        ArtistFavorite.fromJson(row)
      else
        throw const FormatException('Favorito inválido ou duplicado.'),
  ];
}

String encodeArtistFavorites(Iterable<ArtistFavorite> rows) {
  final list = rows.toList()
    ..sort((a, b) => a.credit.id.compareTo(b.credit.id));
  return jsonEncode(list.map((r) => r.toJson()).toList());
}

class ArtistFavoriteStore {
  ArtistFavoriteStore(this.prefs);
  final SharedPreferences prefs;
  static Future<void> _queue = Future.value();

  List<ArtistFavorite> read() =>
      decodeArtistFavorites(prefs.getString(artistFavoritesKey) ?? '[]');
  List<ArtistCredit> get favorites =>
      read().where((r) => !r.removed).map((r) => r.credit).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  bool contains(String id) =>
      read().any((r) => r.credit.id == id && !r.removed);

  Future<bool> set(
    ArtistCredit credit,
    bool value, {
    Future<bool> Function()? allowed,
  }) {
    final operation = _queue.then((_) async {
      if (allowed != null && !await allowed()) return false;
      final rows = {for (final row in read()) row.credit.id: row};
      if (value == (rows[credit.id]?.removed == false)) return true;
      final record = ArtistFavorite.fromJson(
        ArtistFavorite(credit, removed: !value).toJson(),
      );
      if (rows.length >= 2000 && !rows.containsKey(credit.id)) return false;
      rows[credit.id] = record;
      final ok = await prefs.setString(
        artistFavoritesKey,
        encodeArtistFavorites(rows.values),
      );
      if (ok) artistFavoritesRevision.value++;
      return ok;
    });
    _queue = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }
}
