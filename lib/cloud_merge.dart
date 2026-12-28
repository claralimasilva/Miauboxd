import 'dart:convert';

import 'package:miau_core/miau_core.dart';

import 'artist_favorites.dart';
import 'cloud_backup.dart';
import 'discover_hidden.dart';
import 'library.dart';
import 'library_backup.dart';

/// Work fields left out of the JSON to mean "empty".
///
/// Older apps leave them out because they do not know them, so every upload
/// names the ones its version writes; see [cloudWriterKey].
const cloudOptionalWorkFields = [
  'reminder',
  'privateReview',
  'privateEpisodeReviews',
  'bookFanfic',
  'bookCharacters',
  'bookImportDetails',
  'bookPercent',
  'gameStoryPercent',
];

/// Sent beside the library and ignored by older apps and by [cloudDigest].
const cloudWriterKey = 'optionalFields';

/// Preferences and optional fields an older app dropped from the cloud, with
/// the last revision without them. Whoever put them back may not have had all
/// of them, so to a device that last synced up to that revision something
/// missing there was not removed.
const cloudRebuiltKey = 'rebuiltAfter';

Set<String> _knownFields(Map<String, dynamic> payload) {
  final writer = payload[cloudWriterKey];
  return {
    if (writer is List) ...writer.whereType<String>(),
    for (final work in (payload['library'] as Map)['entries'] as List)
      for (final field in cloudOptionalWorkFields)
        if ((work as Map).containsKey(field)) field,
    // As old as books themselves, and only valid with their progress.
    'bookPercent',
  };
}

/// The value of [cloudRebuiltKey] when [payload] replaces [remote].
Map<String, Object?> cloudRebuilt(
  Map<String, dynamic> payload,
  CloudSnapshot? remote,
) {
  if (remote == null) return const {};
  final known = _knownFields(remote.payload);
  final before = remote.payload['preferences'] as Map;
  final carried = remote.payload[cloudRebuiltKey];
  return {
    if (carried is Map) ...carried.cast<String, Object?>(),
    for (final MapEntry(:key, :value)
        in (payload['preferences'] as Map).entries)
      if (value != null && before[key] == null) key as String: remote.revision,
    for (final field in cloudOptionalWorkFields)
      if (!known.contains(field)) field: remote.revision,
  };
}

String Function(Object?) _eventKey(List<String> fields) => (item) {
  final row = item as Map;
  // Browsers keep milliseconds and Android microseconds of the same record.
  final at = DateTime.tryParse(row['at'] as String? ?? '');
  return jsonEncode([
    at?.millisecondsSinceEpoch ?? row['at'],
    for (final field in fields) row[field],
  ]);
};

int _byDate(Object? a, Object? b) =>
    compareInstants((a as Map)['at'], (b as Map)['at']);

const _event = RecordRule(fields: {'at': MinRule(compare: compareInstants)});

final _work = RecordRule(
  fields: {
    'externalIds': const SetRule(),
    'genres': const SetRule(),
    'platforms': const SetRule(),
    'favoriteEpisodes': const SetRule(sort: compareNatural),
    'privateEpisodeReviews': const SetRule(sort: compareNatural),
    'history': ListRule(
      keyOf: _eventKey(['episode', 'label']),
      item: _event,
      sort: _byDate,
    ),
    'playtimeSnapshots': ListRule(
      keyOf: _eventKey(['source']),
      item: _event,
      sort: _byDate,
    ),
    'playStation': const MapRule(),
    'subRatings': const MapRule(),
    'subReviews': const MapRule(),
    'subEmotions': const MapRule(),
    'bookImportDetails': const MapRule(),
  },
  groups: const [
    {'status', 'total', 'progress', 'watchedEpisodes', 'bookPercent'},
    {
      'steamAppId',
      'steamMinutes',
      'steamUnlocked',
      'steamAchievements',
      'steamLastPlayed',
    },
    {'source', 'sourceUrl'},
  ],
  absenceFor: {
    for (final field in cloudOptionalWorkFields) field: Absence.delete,
  },
);

const _works = 'works';
final _byId = fieldsKey(['id']);
final _document = RecordRule(
  fields: {
    _works: ListRule(keyOf: _byId, item: _work),
    'media_collections_v1': ListRule(
      keyOf: _byId,
      item: const RecordRule(fields: {'ids': SetRule()}),
    ),
    'miau_goals_v1': ListRule(keyOf: _byId),
    'miau_rewards_unlocked_v1': const MapRule(
      value: MinRule(compare: compareInstants),
    ),
    discoverHiddenKey: ListRule(keyOf: _byId),
    // Removing a favorite leaves a record, so a missing one was not removed.
    artistFavoritesKey: ListRule(keyOf: _byId, absence: Absence.keep),
    for (final key in cloudListKeys) key: const SetRule(),
  },
);

typedef _Json = Map<String, Object?>;

/// Merges this device's payload with the cloud copy, field by field.
///
/// [remote] must be the received JSON: decoding it into works first would turn
/// a field its writer does not know into an explicit default value.
class CloudMergePlan {
  CloudMergePlan(
    this.local,
    this.remote, {
    this.base,
    this.baseRevision,
    this.lastSent,
  });
  final Map<String, dynamic> local, remote;
  final Map<String, dynamic>? base;

  /// The cloud revision [base] was synced with.
  final int? baseRevision;

  /// This device's payload at its last unconfirmed upload. What the cloud has
  /// equal to it came from here and is not a change by another device.
  final Map<String, dynamic>? lastSent;

  late final _localWorks = _entries(local);
  late final _remoteWorks = _entries(remote);
  late final _draft = _merge(null);

  /// Records that need a choice: a work id or "preference/id".
  late final List<String> conflicts = _draft.open.keys.toList();

  static Map<String, _Json> _entries(Map<String, dynamic>? payload) {
    if (payload == null) return {};
    List<Object?> read(Map<String, dynamic> from) =>
        (from['library'] as Map)['entries'] as List;
    var rows = read(payload);
    // Old backups may hold a game linked to two platforms in one record.
    if (rows.any(
      (row) =>
          (row as Map)['steamAppId'] != null &&
          (row['playStation'] as Map? ?? const {}).isNotEmpty,
    )) {
      rows = read(receiveCloudPayload(payload));
    }
    return {for (final row in rows) (row as _Json)['id'] as String: row};
  }

  static Object? _decoded(String key, Object? value) =>
      cloudStringKeys.contains(key) ? jsonDecode(value as String) : value;

  static _Json _documentOf(
    Map<String, dynamic> payload,
    Map<String, _Json> works,
  ) => {
    _works: works.values.toList(),
    for (final MapEntry(:key, :value)
        in (payload['preferences'] as Map).cast<String, Object?>().entries)
      if (value != null) key: _decoded(key, value),
  };

  late final _rebuilt = {
    if (remote[cloudRebuiltKey] case final Map after)
      for (final MapEntry(:key, :value) in after.entries)
        if (value is int && (baseRevision ?? value) <= value) key as String,
  };

  /// Fills in what the writer of [remote] did not know.
  late final Map<String, _Json> _filledRemoteWorks = () {
    final base = _entries(this.base);
    final known = _knownFields(remote);
    final unsent = this.base?[cloudUnsentFieldsKey] as Map? ?? const {};
    return {
      for (final MapEntry(key: id, value: work) in _remoteWorks.entries)
        id: {
          ...work,
          for (final field in cloudOptionalWorkFields)
            if (!work.containsKey(field) &&
                base[id]?[field] != null &&
                (!known.contains(field) ||
                    _rebuilt.contains(field) ||
                    (unsent[id] as List? ?? const []).contains(field)))
              field: base[id]![field],
        },
    };
  }();

  _Json? _baseDocument(_Json remote) {
    final base = this.base;
    if (base == null) return null;
    final result = _documentOf(base, _entries(base));
    // The cloud lacked these preferences at the last sync. A list that arrives
    // now may come from a device that never saw the local items, so what is
    // missing there was not removed. An explicit empty value still removes.
    for (final key in {
      ...(base[cloudUnsentKey] as List? ?? const []).cast<String>(),
      ..._rebuilt,
    }) {
      final old = result[key], sent = remote[key];
      if (old is Map && sent is Map && sent.isNotEmpty) {
        result[key] = {
          for (final MapEntry(key: id, :value) in old.entries)
            if (sent.containsKey(id)) id as String: value,
        };
      }
      if (old is! List || sent is! List || sent.isEmpty) continue;
      Object? id(Object? item) => item is Map ? item['id'] : item;
      final ids = sent.map(id).toSet();
      result[key] = old.where((item) => ids.contains(id(item))).toList();
    }
    return result;
  }

  ({_Json document, Map<String, List<MergeConflict>> open}) _merge(
    MergeSide Function(String id)? choose,
  ) {
    final mine = _documentOf(local, _localWorks);
    final theirs = _documentOf(remote, _filledRemoteWorks);
    final open = <String, List<MergeConflict>>{};
    final sent = lastSent;
    final document = mergeRecord(
      base: _baseDocument(theirs),
      lastSent: sent == null ? null : _documentOf(sent, _entries(sent)),
      local: mine,
      remote: theirs,
      rule: _document,
      onConflict: (conflict) {
        final side = _automatic(conflict) ?? choose?.call(_idOf(conflict));
        if (side == null) (open[_idOf(conflict)] ??= []).add(conflict);
        return side;
      },
    ).value!;
    document[_works] = [
      for (final work in (document[_works] as List).cast<_Json>())
        _withoutUnprovenIncarnation(_checked(work, open, choose)),
    ];
    return (document: document, open: open);
  }

  _Json _withoutUnprovenIncarnation(_Json work) {
    final id = work['id'];
    final mine = _localWorks[id], theirs = _remoteWorks[id];
    // A legacy row can have the same catalog ID after local deletion. Never
    // carry identity across two rows unless both snapshots agree on it.
    if (mine != null &&
        theirs != null &&
        mine[incarnationIdKey] != theirs[incarnationIdKey]) {
      return {...work}..remove(incarnationIdKey);
    }
    return work;
  }

  /// A combination of both sides must be as valid as each of them.
  _Json _checked(
    _Json work,
    Map<String, List<MergeConflict>> open,
    MergeSide Function(String id)? choose,
  ) {
    final id = work['id'] as String;
    final mine = _localWorks[id], theirs = _filledRemoteWorks[id];
    if (mine == null || theirs == null) return work;
    if (_same(work, mine) || _same(work, theirs)) return work;
    _keepPrivate(work, mine, theirs);
    try {
      LibraryBackup.decodeEntry(work);
      return work;
    } on FormatException {
      final side = choose?.call(id);
      if (side == null) open[id] ??= const [];
      return side == MergeSide.remote ? theirs : mine;
    }
  }

  /// A review becomes public only with the text that was made public.
  static void _keepPrivate(_Json work, _Json mine, _Json theirs) {
    final sides = [mine, theirs];
    if (work['privateReview'] != true &&
        !sides.any(
          (side) =>
              side['privateReview'] != true && side['review'] == work['review'],
        )) {
      work['privateReview'] = true;
    }
    List<Object?> hidden(_Json side) =>
        side['privateEpisodeReviews'] as List? ?? const [];
    Object? text(_Json side, Object? episode) =>
        (side['subReviews'] as Map?)?['episode:$episode'];
    final kept = {
      ...hidden(work),
      for (final episode in {...hidden(mine), ...hidden(theirs)})
        if (!sides.any(
          (side) =>
              !hidden(side).contains(episode) &&
              text(side, episode) == text(work, episode),
        ))
          episode,
    };
    if (kept.length != hidden(work).length) {
      work['privateEpisodeReviews'] = kept.toList()..sort(compareNatural);
    }
  }

  static bool _same(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((key) => b.containsKey(key) && _same(a[key], b[key]));
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          Iterable<int>.generate(a.length).every((i) => _same(a[i], b[i]));
    }
    return a == b;
  }

  static String _idOf(MergeConflict conflict) {
    final path = [...conflict.path, ...conflict.fields];
    if (path.first == _works) return path[1];
    return '${path.first}/${path.length > 1 ? path[1] : 'value'}';
  }

  /// Decisions that never lose something the person wrote.
  MergeSide? _automatic(MergeConflict conflict) {
    final path = [...conflict.path, ...conflict.fields];
    final mine = conflict.local, theirs = conflict.remote;
    if (path.first == artistFavoritesKey &&
        conflict.base == null &&
        mine is Map &&
        theirs is Map) {
      if (mine['removed'] == true) return MergeSide.local;
      if (theirs['removed'] == true) return MergeSide.remote;
    }
    if (path.first != _works || path.length < 3) return null;
    // Identity disagreement is resolved after the data merge.
    if (path[2] == incarnationIdKey) return MergeSide.remote;
    // The score published by a catalog, refreshed on its own.
    if (path[2] == 'externalRating') return MergeSide.remote;
    if (mine is! Map || theirs is! Map) return null;
    // Both devices import from the same account: the newer reading wins.
    if (path.contains('steamAppId') &&
        mine['steamAppId'] == theirs['steamAppId']) {
      return _newer(mine, theirs, [
        'steamLastPlayed',
        'steamMinutes',
        'steamUnlocked',
      ]);
    }
    if (path[2] == 'playStation') {
      return _newer(mine, theirs, ['lastPlayed', 'minutes', 'progress']);
    }
    return null;
  }

  static MergeSide _newer(Map mine, Map theirs, List<String> fields) {
    for (final field in fields) {
      final a = mine[field], b = theirs[field];
      final order = a is String && b is String
          ? compareInstants(a, b)
          : compareNatural(a, b);
      if (order != 0) return order > 0 ? MergeSide.local : MergeSide.remote;
    }
    return MergeSide.remote;
  }

  /// The merged payload. Conflicts take the cloud version for the ids in
  /// [preferRemote] and this device's version for the others.
  Map<String, dynamic> resolve(
    Set<String> preferRemote, {
    required bool remotePreferences,
  }) {
    final document = conflicts.isEmpty
        ? _draft.document
        : _merge(
            (id) =>
                preferRemote.contains(id) ||
                    (remotePreferences && id.contains('/'))
                ? MergeSide.remote
                : MergeSide.local,
          ).document;
    final preferences = <String, dynamic>{};
    for (final MapEntry(:key, :value) in document.entries) {
      if (key == _works || !cloudPreferenceKeys.contains(key)) continue;
      // Reuse the text already in use, so nothing looks changed.
      final original = [remote, local]
          .map((side) => (side['preferences'] as Map)[key])
          .where((side) => side != null && _same(_decoded(key, side), value))
          .firstOrNull;
      preferences[key] =
          original ??
          (cloudStringKeys.contains(key) ? jsonEncode(value) : value);
    }
    return receiveCloudPayload({
      'library': {...remote['library'] as Map, 'entries': document[_works]},
      'preferences': preferences,
    });
  }

  /// Compares [merged] with the cloud copy ignoring what its writer does not
  /// know. When nothing else differs, sending it again would alternate forever
  /// with that older app; [markers] then record what the cloud still lacks.
  ({bool onlyGaps, Map<String, dynamic> markers}) gaps(
    Map<String, dynamic> merged,
  ) {
    final works = _entries(merged);
    final preferences = remote['preferences'] as Map;
    final keys = [
      for (final MapEntry(:key, :value)
          in (merged['preferences'] as Map).entries)
        if (preferences[key] == null && value != null) key as String,
    ];
    final fields = <String, List<String>>{};
    final completed = [
      for (final MapEntry(key: id, value: work) in _remoteWorks.entries)
        {
          for (final MapEntry(:key, :value)
              in (works[id] ?? const <String, Object?>{}).entries)
            if (!work.containsKey(key)) key: value,
          ...work,
        },
    ];
    for (final MapEntry(key: id, value: work) in _remoteWorks.entries) {
      final lacks = [
        for (final field in cloudOptionalWorkFields)
          if (!work.containsKey(field) && works[id]?[field] != null) field,
      ];
      if (lacks.isNotEmpty) fields[id] = lacks;
    }
    bool same;
    try {
      same =
          cloudDigest(
            receiveCloudPayload({
              'library': {...remote['library'] as Map, 'entries': completed},
              'preferences': {
                ...preferences,
                for (final key in keys)
                  key: (merged['preferences'] as Map)[key],
              },
            }),
          ) ==
          cloudDigest(merged);
    } on FormatException {
      same = false;
    }
    return (
      onlyGaps: same,
      markers: {
        if (keys.isNotEmpty) cloudUnsentKey: keys,
        if (fields.isNotEmpty) cloudUnsentFieldsKey: fields,
      },
    );
  }

  String label(String conflict) {
    final slash = conflict.indexOf('/');
    final group = slash < 0 ? '' : conflict.substring(0, slash);
    final isPreference = cloudPreferenceKeys.contains(group);
    if (isPreference && cloudScalarKeys.contains(group)) {
      return 'Endereço do catálogo de livros';
    }
    final id = isPreference ? conflict.substring(slash + 1) : conflict;
    Object? find(Map<String, dynamic> side, Map<String, _Json> works) {
      if (!isPreference) return works[id];
      final value = (side['preferences'] as Map)[group];
      if (value == null) return null;
      final rows = _decoded(group, value);
      if (rows is Map) return rows[id];
      return (rows as List)
          .where((row) => row is Map ? row['id'] == id : row == id)
          .firstOrNull;
    }

    final mine = find(local, _localWorks), theirs = find(remote, _remoteWorks);
    final row = mine ?? theirs;
    final title = row is Map
        ? (row['title'] ?? row['name'] ?? id).toString()
        : id;
    final kind = !isPreference
        ? 'Obra'
        : switch (group) {
            'media_collections_v1' => 'Coleção',
            artistFavoritesKey => 'Artista favorito',
            'miau_goals_v1' => 'Meta ou desafio',
            discoverHiddenKey => 'Obra oculta',
            _ => 'Registro',
          };
    if (mine == null) return '$kind: $title (excluído neste aparelho)';
    if (theirs == null) return '$kind: $title (excluído na nuvem)';
    final details = isPreference
        ? const <String>{}
        : {for (final c in _draft.open[conflict] ?? const []) _detail(c)};
    return '$kind: $title${details.isEmpty ? '' : ' (${details.join(', ')})'}';
  }

  static String _detail(MergeConflict conflict) {
    final path = [...conflict.path, ...conflict.fields];
    final field = path[2];
    final episode = path.length > 3 && path[3].startsWith('episode:')
        ? ' do episódio ${path[3].substring(8)}'
        : '';
    if (path.contains('progress')) return 'progresso';
    if (path.contains('steamAppId')) return 'dados da Steam';
    return switch (field) {
      'title' => 'título',
      'synopsis' => 'sinopse',
      'poster' => 'capa',
      'rating' => 'nota',
      'review' => 'avaliação',
      'reminder' => 'lembrete',
      'history' => 'registro do diário',
      'subRatings' => 'nota$episode',
      'subReviews' => 'comentário$episode',
      'subEmotions' => 'reação$episode',
      'playStation' => 'dados do PlayStation',
      'gameStoryPercent' => 'progresso da história',
      'bookAuthor' => 'autoria',
      'bookCharacters' => 'personagens',
      'bookPublisher' || 'bookIsbn' || 'bookLanguage' => 'edição do livro',
      _ => 'detalhes',
    };
  }
}

/// [payload] as sent: without local markers and naming the fields it writes.
Map<String, dynamic> cloudSnapshot(Map<String, dynamic> payload) => {
  'library': payload['library'],
  'preferences': payload['preferences'],
  cloudWriterKey: cloudOptionalWorkFields,
  if (payload[cloudRebuiltKey] case final Map after when after.isNotEmpty)
    cloudRebuiltKey: after,
};
