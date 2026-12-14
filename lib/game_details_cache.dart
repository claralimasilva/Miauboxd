import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stores only successful achievement results, never credentials.
/// Account fingerprints isolate data across connected accounts.
class GameDetailsCache {
  GameDetailsCache(this.prefs, {DateTime Function()? clock})
    : clock = clock ?? DateTime.now;

  final SharedPreferences prefs;
  final DateTime Function() clock;
  static const prefix = 'game_details_v1:';
  static const ttl = Duration(hours: 6);
  static final _pending = <String, Future<List<Map<String, dynamic>>?>>{};
  static final _generations = <String, int>{};

  static String fingerprint(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  String key(String provider, String account, String game) =>
      '$prefix$provider:${fingerprint(account)}:$game';

  Future<List<Map<String, dynamic>>?> load(
    String provider,
    String account,
    String game,
    Future<List<Map<String, dynamic>>?> Function() fetch, {
    bool force = false,
  }) async {
    final id = key(provider, account, game);
    List<Map<String, dynamic>>? stale;
    try {
      final raw = prefs.getString(id);
      if (raw != null) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        final age = clock().difference(
          DateTime.fromMillisecondsSinceEpoch(data['at'] as int),
        );
        if (!age.isNegative) {
          stale = (data['rows'] as List)
              .map((row) => Map<String, dynamic>.from(row as Map))
              .toList();
          if (!force && age < ttl) return stale;
        }
      }
    } catch (_) {
      // Invalid cache entries can be replaced by a successful request.
    }
    final generation = _generations[provider] ?? 0;
    final pendingKey = '$id:$generation';
    final pending =
        _pending[pendingKey] ??
        Future<List<Map<String, dynamic>>?>.sync(() async {
          final rows = await fetch();
          if (rows != null && generation == (_generations[provider] ?? 0)) {
            try {
              await prefs.setString(
                id,
                jsonEncode({
                  'at': clock().millisecondsSinceEpoch,
                  'rows': rows,
                }),
              );
              final keys = prefs
                  .getKeys()
                  .where((k) => k.startsWith('$prefix$provider:'))
                  .toList();
              if (keys.length > 200) {
                int stamp(String k) {
                  try {
                    return (jsonDecode(prefs.getString(k)!) as Map)['at']
                        as int;
                  } catch (_) {
                    return 0;
                  }
                }

                final times = {for (final k in keys) k: stamp(k)};
                keys.sort((a, b) => times[a]!.compareTo(times[b]!));
                for (final old in keys.take(keys.length - 200)) {
                  await prefs.remove(old);
                }
              }
            } catch (_) {
              // A cache write failure must not hide a successful network response.
            }
          }
          return generation == (_generations[provider] ?? 0) ? rows : null;
        });
    _pending[pendingKey] = pending;
    try {
      final rows = await pending;
      if (generation != (_generations[provider] ?? 0)) return null;
      return rows ?? (force ? null : stale);
    } catch (_) {
      if (generation != (_generations[provider] ?? 0)) return null;
      if (!force && stale != null) return stale;
      rethrow;
    } finally {
      if (identical(_pending[pendingKey], pending)) _pending.remove(pendingKey);
    }
  }

  static Future<void> clear(SharedPreferences prefs, String provider) async {
    _generations[provider] = (_generations[provider] ?? 0) + 1;
    for (final key
        in prefs
            .getKeys()
            .where((k) => k.startsWith('$prefix$provider:'))
            .toList()) {
      await prefs.remove(key);
    }
  }
}
