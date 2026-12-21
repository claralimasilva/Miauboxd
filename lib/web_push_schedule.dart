import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backup.dart';
import 'library.dart';
import 'releases.dart';
import 'social_profile_link.dart';
import 'web_push_bridge.dart';
import 'web_push_devices.dart';

String _eventKey(String value) => sha256.convert(utf8.encode(value)).toString();

String _workDestination(MediaEntry? entry) {
  if (entry == null) return './';
  final link = workShareUrl(entry);
  if (link == null) return './';
  return './?${Uri(queryParameters: {'w': link.queryParameters['w']!, 'k': entry.kind.name, 't': 'Obra'}).query}';
}

List<Map<String, String>> webReminderEvents(
  List<MediaEntry> entries,
  DateTime now, {
  required bool enabled,
}) {
  if (!enabled) return [];
  final events = <Map<String, String>>[];
  for (final entry in entries) {
    final reminder = entry.reminder;
    if (reminder == null ||
        entry.status == MediaStatus.completed ||
        entry.status == MediaStatus.dropped ||
        entry.isSoftware) {
      continue;
    }
    for (var offset = 0; offset < 14; offset++) {
      final day = DateTime(
        now.year,
        now.month,
        now.day + offset,
        reminder.hour,
        reminder.minute,
      );
      if (!day.isAfter(now) || !reminder.weekdays.contains(day.weekday)) {
        continue;
      }
      events.add({
        'event_key': _eventKey(
          'reminder:${entry.id}:${day.year}-${day.month}-${day.day}',
        ),
        'due_at': day.toUtc().toIso8601String(),
        'destination': _workDestination(entry),
      });
    }
  }
  events.sort((a, b) => a['due_at']!.compareTo(b['due_at']!));
  return events.take(100).toList();
}

List<Map<String, String>> webEpisodeEvents(
  List<MediaEntry> entries,
  Iterable<EpisodeRelease> releases,
  DateTime now, {
  required bool enabled,
  required Set<String> muted,
}) {
  final byId = {for (final entry in entries) entry.id: entry};
  final upcoming =
      eligibleReleases(
            releases,
            entries,
            now: now,
            enabled: enabled,
            muted: muted,
          )
          .where(
            (r) =>
                !r.wholeWork &&
                r.at.isBefore(now.add(const Duration(days: 30))),
          )
          .toList()
        ..sort((a, b) => a.at.compareTo(b.at));
  return upcoming
      .take(100)
      .map(
        (r) => {
          'event_key': _eventKey('episode:${r.key}'),
          'due_at': r.at.toUtc().toIso8601String(),
          'destination': _workDestination(byId[r.entryId]),
        },
      )
      .toList();
}

class WebPushSchedule {
  static Future<void> _queue = Future.value();
  static final _last = <String, (String, DateTime)>{};

  static Future<bool> sync(
    String kind,
    List<Map<String, String>> events,
    SharedPreferences prefs,
  ) async {
    if (!webPushEnabled || webPushPublicKey.isEmpty) return true;
    if (!(prefs.getBool('web_push_opt_in_v1') ?? false)) return true;
    final owner = prefs.getString(cloudLocalOwnerKey);
    final snapshot = List<Map<String, String>>.of(events);
    final work = _queue.then((_) async {
      final client = http.Client();
      try {
        if (!(prefs.getBool('web_push_opt_in_v1') ?? false)) return true;
        final cloud = MiauCloud(client);
        await cloud.readSession();
        final user = cloud.userId;
        if (user == null ||
            (owner != null && owner != user) ||
            !await prepareWebPush()) {
          return false;
        }
        final raw = await currentWebPush();
        if (raw.isEmpty) return false;
        final endpoint = (jsonDecode(raw) as Map)['endpoint'] as String;
        final key = '$user:$endpoint:$kind';
        final digest = _eventKey(jsonEncode(snapshot));
        final last = _last[key];
        if (last != null &&
            last.$1 == digest &&
            DateTime.now().difference(last.$2) < const Duration(hours: 2)) {
          return true;
        }
        final headers = await cloud.headers(expectedUser: user);
        final response = await client
            .post(
              Uri.parse('$cloudUrl/functions/v1/miau-web-push-schedule'),
              headers: headers,
              body: jsonEncode({
                'kind': kind,
                'endpoint': endpoint,
                'events': snapshot,
              }),
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) return false;
        if (_last.length > 16) _last.clear();
        _last[key] = (digest, DateTime.now());
        return true;
      } catch (_) {
        return false;
      } finally {
        client.close();
      }
    });
    _queue = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }
}
