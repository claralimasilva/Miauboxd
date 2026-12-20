import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';

const discoverHiddenKey = 'discover_hidden_works_v1';
final discoverHiddenRevision = ValueNotifier<int>(0);

/// Store only catalog identity and display metadata, not personal activity.
class HiddenDiscoverWork {
  const HiddenDiscoverWork({
    required this.id,
    required this.title,
    required this.kind,
    required this.aliases,
  });
  final String id, title;
  final MediaKind kind;
  final List<String> aliases;

  factory HiddenDiscoverWork.fromEntry(MediaEntry entry) => HiddenDiscoverWork(
    id: entry.id,
    title: entry.title,
    kind: entry.kind,
    aliases: (catalogIdentifiers(entry).toList()..sort()),
  );

  factory HiddenDiscoverWork.fromJson(Map<String, dynamic> row) {
    final id = row['id'],
        title = row['title'],
        kind = row['kind'],
        aliases = row['aliases'];
    if (id is! String ||
        id.isEmpty ||
        id.length > 256 ||
        title is! String ||
        title.trim().isEmpty ||
        title.length > 1024 ||
        kind is! String ||
        aliases is! List ||
        aliases.length > 64 ||
        aliases.any((a) => a is! String || a.length > 256)) {
      throw const FormatException('Obra oculta inválida.');
    }
    final value = HiddenDiscoverWork(
      id: id,
      title: title,
      kind: MediaKind.values.byName(kind),
      aliases: aliases.cast<String>(),
    );
    if (!catalogIdentifiers(value.identity).containsAll(value.aliases)) {
      throw const FormatException('Identificadores inválidos.');
    }
    return value;
  }

  MediaEntry get identity =>
      MediaEntry(id: id, title: title, kind: kind, externalIds: aliases);
  bool matches(MediaEntry entry) => sameCatalogWork(identity, entry);
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'kind': kind.name,
    'aliases': aliases,
  };
}

List<HiddenDiscoverWork> decodeHiddenDiscover(String raw) {
  if (raw.length > 1024 * 1024) {
    throw const FormatException('Lista muito grande.');
  }
  final rows = jsonDecode(raw);
  if (rows is! List || rows.length > 2000) {
    throw const FormatException('Lista inválida.');
  }
  final ids = <String>{};
  return rows.map((row) {
    if (row is! Map<String, dynamic>) {
      throw const FormatException('Registro inválido.');
    }
    final item = HiddenDiscoverWork.fromJson(row);
    if (!ids.add(item.id)) throw const FormatException('Obra duplicada.');
    return item;
  }).toList();
}

List<HiddenDiscoverWork> readHiddenDiscover(SharedPreferences prefs) {
  try {
    return decodeHiddenDiscover(prefs.getString(discoverHiddenKey) ?? '[]');
  } catch (_) {
    return [];
  }
}

bool isDiscoverHidden(MediaEntry entry, Iterable<HiddenDiscoverWork> hidden) =>
    hidden.any((row) => row.matches(entry));

Future<void> writeHiddenDiscover(
  SharedPreferences prefs,
  List<HiddenDiscoverWork> rows,
) async {
  final raw = jsonEncode(rows.map((row) => row.toJson()).toList());
  decodeHiddenDiscover(raw);
  if (!await prefs.setString(discoverHiddenKey, raw)) {
    throw StateError('Não foi possível salvar.');
  }
  discoverHiddenRevision.value++;
}

Future<void> hideDiscoverWork(SharedPreferences prefs, MediaEntry entry) async {
  final rows = readHiddenDiscover(prefs);
  final index = rows.indexWhere((row) => row.matches(entry));
  if (index < 0) {
    rows.add(HiddenDiscoverWork.fromEntry(entry));
  } else {
    rows[index] = HiddenDiscoverWork.fromEntry(
      withCatalogAliases(rows[index].identity, entry),
    );
  }
  await writeHiddenDiscover(prefs, rows);
}

Future<void> unhideDiscoverWork(
  SharedPreferences prefs,
  MediaEntry entry,
) async {
  await writeHiddenDiscover(
    prefs,
    readHiddenDiscover(prefs).where((row) => !row.matches(entry)).toList(),
  );
}
