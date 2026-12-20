import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// History keys describe the data schema, never the installed app version.
class BenchmarkHistory {
  BenchmarkHistory(this.prefs);
  final SharedPreferences prefs;

  static const historyKey = 'miau_benchmark_history_v1';
  static const referenceKey = 'miau_benchmark_v1';

  Future<List<Map<String, dynamic>>> read() async {
    await prefs.reload();
    final raw = prefs.getString(historyKey);
    final reference = prefs.getString(referenceKey);
    final rows = <Map<String, dynamic>>[
      if (raw != null)
        for (final row in jsonDecode(raw) as List)
          Map<String, dynamic>.from(row as Map),
      if (reference != null)
        Map<String, dynamic>.from(jsonDecode(reference) as Map),
    ];
    return merge(rows);
  }

  static List<Map<String, dynamic>> merge(Iterable<Map<String, dynamic>> rows) {
    final unique = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      final date = row['date'];
      final version = row['version'];
      if (date is! String ||
          DateTime.tryParse(date) == null ||
          version is! String) {
        throw const FormatException('Invalid benchmark');
      }
      unique['$version:$date'] = row;
    }
    return unique.values.toList()..sort(
      (a, b) =>
          DateTime.parse(a['date'] as String)
              .compareTo(DateTime.parse(b['date'] as String)),
    );
  }

  Future<List<Map<String, dynamic>>> append(Map<String, dynamic> row) async {
    final rows = merge([...await read(), row]);
    if (!await prefs.setString(historyKey, jsonEncode(rows))) {
      throw StateError('Could not save history');
    }
    // The old reference is retained for backwards compatibility. History is
    // authoritative; a failed reference write cannot erase earlier rows.
    await prefs.setString(referenceKey, jsonEncode(rows.last));
    return rows;
  }
}
