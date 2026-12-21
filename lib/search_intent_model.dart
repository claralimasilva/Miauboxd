import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

import 'cloud_backup.dart';

/// Category intent, not a relevance score for individual works.
/// Stable category IDs match the search tabs (1–4 original works, 5 people, 6 artists, 7 books).
class SearchIntentModel {
  static const categories = [1, 2, 3, 4, 5, 6, 7];
  static const maxEvents = 240;
  static const maxTokens = 12;
  final List<(int, List<String>)> _events = [];
  final _rankCache = <String, List<int>>{};

  static String normalize(String value) {
    var result = value.toLowerCase();
    const accents = {
      'á': 'a',
      'à': 'a',
      'â': 'a',
      'ã': 'a',
      'ä': 'a',
      'é': 'e',
      'ê': 'e',
      'è': 'e',
      'ë': 'e',
      'í': 'i',
      'ì': 'i',
      'ï': 'i',
      'î': 'i',
      'ó': 'o',
      'ò': 'o',
      'ô': 'o',
      'õ': 'o',
      'ö': 'o',
      'ú': 'u',
      'ù': 'u',
      'û': 'u',
      'ü': 'u',
      'ç': 'c',
      'ñ': 'n',
    };
    for (final pair in accents.entries) {
      result = result.replaceAll(pair.key, pair.value);
    }
    return result.replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  }

  static List<String> tokens(String query) {
    final words = normalize(query)
        .split(' ')
        .where((w) => w.length >= 2)
        .take(6);
    return {
          for (final word in words) ...[
            'w:${word.substring(0, math.min(40, word.length))}',
            if (word.length >= 3) 'p:${word.substring(0, 3)}',
          ],
        }
        .take(maxTokens)
        .map((s) => sha256.convert(utf8.encode(s)).toString())
        .toList();
  }

  void observe(String query, int category) {
    if (!categories.contains(category)) return;
    final vector = tokens(query);
    if (vector.isEmpty) return;
    _rankCache.clear();
    _events.add((category, vector));
    if (_events.length > maxEvents) _events.removeAt(0);
  }

  List<int> rank(String query, {Map<int, double> relevance = const {}}) {
    if (query.trim().startsWith('@')) return [5, 1, 2, 3, 4, 6, 7];
    final cacheKey = jsonEncode([
      normalize(query),
      for (final category in categories) relevance[category] ?? 0,
    ]);
    final cached = _rankCache[cacheKey];
    if (cached != null) return List.of(cached);
    final vector = tokens(query);
    final docs = <int, double>{};
    final totals = <int, double>{};
    final counts = <(int, String), double>{};
    final vocabulary = <String>{};
    for (final (i, event) in _events.indexed) {
      final (category, words) = event;
      final weight = math.pow(.985, _events.length - 1 - i).toDouble();
      docs.update(category, (n) => n + weight, ifAbsent: () => weight);
      totals.update(
        category,
        (n) => n + weight * words.length,
        ifAbsent: () => weight * words.length,
      );
      for (final word in words) {
        vocabulary.add(word);
        counts.update(
          (category, word),
          (n) => n + weight,
          ifAbsent: () => weight,
        );
      }
    }
    final result = [...categories];
    // Ignore unseen tokens, rather than letting class-specific denominators
    // manufacture evidence for a query with no learned words.
    final known = vector.where(vocabulary.contains).toList();
    if (known.isEmpty) {
      result.sort((a, b) {
        final diff = (relevance[b] ?? 0).compareTo(relevance[a] ?? 0);
        return diff != 0 ? diff : a.compareTo(b);
      });
      return _rememberRank(cacheKey, result);
    }
    final total = docs.values.fold<double>(0, (a, b) => a + b);
    double score(int category) {
      var score = math.log(
        ((docs[category] ?? 0) + 1) / (total + categories.length),
      );
      for (final word in known) {
        score += math.log(
          ((counts[(category, word)] ?? 0) + 1) /
              ((totals[category] ?? 0) + math.max(1, vocabulary.length)),
        );
      }
      return score + (relevance[category] ?? 0).clamp(0, 2);
    }

    result.sort((a, b) {
      final compared = score(b).compareTo(score(a));
      return compared != 0 ? compared : a.compareTo(b);
    });
    return _rememberRank(cacheKey, result);
  }

  List<int> _rememberRank(String key, List<int> order) {
    if (_rankCache.length >= 32) _rankCache.remove(_rankCache.keys.first);
    _rankCache[key] = List.unmodifiable(order);
    return order;
  }

  String encode() => jsonEncode([
    for (final (category, words) in _events) [category, words],
  ]);

  static SearchIntentModel decode(String? raw) {
    final model = SearchIntentModel();
    if (raw == null || raw.length > 300000) return model;
    try {
      final rows = jsonDecode(raw);
      if (rows is! List) return model;
      for (final row in rows.reversed.take(maxEvents).toList().reversed) {
        if (row is! List ||
            row.length != 2 ||
            !categories.contains(row[0]) ||
            row[1] is! List) {
          continue;
        }
        final words = (row[1] as List)
            .whereType<String>()
            .where((v) => RegExp(r'^[a-f0-9]{64}$').hasMatch(v))
            .take(maxTokens)
            .toList();
        if (words.isNotEmpty) model._events.add((row[0] as int, words));
      }
    } catch (_) {
      /* Invalid local state starts fresh. */
    }
    return model;
  }
}

class SearchIntentStore {
  SearchIntentStore(this.prefs, this.scope);
  final SharedPreferences prefs;
  final String scope;
  String get key => 'search_intent_v1:$scope';
  String get enabledKey => 'search_intent_enabled_v1:$scope';
  bool get enabled => prefs.getBool(enabledKey) ?? true;
  String? _raw;
  SearchIntentModel? _model;
  static Future<void> _writes = Future.value();
  SearchIntentModel read() {
    final raw = prefs.getString(key);
    if (_model == null || raw != _raw) {
      _raw = raw;
      _model = SearchIntentModel.decode(raw);
    }
    return _model!;
  }

  Future<void> observe(String query, int category) {
    final work = _writes.then((_) async {
      if (!enabled || prefs.getBool(cloudResetPendingKey) == true) return;
      final model = SearchIntentModel.decode(prefs.getString(key))
        ..observe(query, category);
      await prefs.setString(key, model.encode());
    });
    _writes = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }

  Future<void> reset() async {
    final work = _writes.then((_) async {
      await prefs.remove(key);
    });
    _writes = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    await work;
  }

  Future<void> setEnabled(bool value) async {
    await prefs.setBool(enabledKey, value);
  }
}

Future<SearchIntentStore?> currentSearchIntentStore() async {
  final client = http.Client();
  try {
    final cloud = MiauCloud(client);
    await cloud.readSession();
    final prefs = await SharedPreferences.getInstance();
    final user = cloud.userId;
    final owner = prefs.getString(cloudLocalOwnerKey);
    if (prefs.getBool(cloudResetPendingKey) == true ||
        (owner != null && owner != user)) {
      return null;
    }
    final scope = user == null
        ? 'guest'
        : sha256.convert(utf8.encode(user)).toString();
    return SearchIntentStore(prefs, scope);
  } catch (_) {
    // A storage/session failure must not fall back to another person's model.
    return null;
  } finally {
    client.close();
  }
}
