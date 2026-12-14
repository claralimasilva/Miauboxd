import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/releases.dart';
import 'package:miauboxd/share_temp.dart';
import 'package:miauboxd/statistics.dart';

void main() {
  test('period statistics are reused and bounded', () {
    final entry = MediaEntry(
      id: '1',
      title: 'Film',
      kind: MediaKind.film,
      history: [
        ActivityRecord(DateTime(2026, 12, 1), null, 'Assisti', minutes: 100),
      ],
    );
    final cache = StatisticsCache([entry], limit: 2);
    final december = cache.forPeriod(2026, month: 12);
    expect(december.watchedMinutes, 100);
    expect(identical(december, cache.forPeriod(2026, month: 12)), isTrue);
    cache.forPeriod(2026, month: 11);
    cache.forPeriod(2026, month: 10);
    expect(identical(december, cache.forPeriod(2026, month: 12)), isFalse);
  });

  test(
    'release workers bound concurrent requests and preserve all results',
    () async {
      var running = 0;
      var peak = 0;
      final client = MockClient((_) async {
        running++;
        if (running > peak) peak = running;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        running--;
        return http.Response(
          jsonEncode({
            'next_episode_to_air': {
              'season_number': 1,
              'episode_number': 2,
              'air_date': '2026-12-20',
            },
          }),
          200,
        );
      });
      addTearDown(client.close);
      final result = await fetchReleases(
        client,
        [
          for (var i = 0; i < 8; i++)
            MediaEntry(
              id: 'tmdb:tv:$i',
              title: 'Series $i',
              kind: MediaKind.series,
              status: MediaStatus.active,
            ),
        ],
        now: DateTime(2026, 12, 14),
        tmdb: 'key',
        reminderHour: 18,
      );
      expect(result, hasLength(8));
      expect(peak, 3);
    },
  );

  test('cleanup preserves recent shares and unrelated files', () async {
    final dir = await Directory.systemTemp.createTemp('miau-test-');
    addTearDown(() => dir.delete(recursive: true));
    final old = await File('${dir.path}/miauboxd-123.png').writeAsString('old');
    final recent = await File(
      '${dir.path}/miauboxd-retrospectiva-456.png',
    ).writeAsString('recent');
    final unrelated = await File(
      '${dir.path}/personal.png',
    ).writeAsString('keep');
    final now = DateTime.now();
    await old.setLastModified(now.subtract(const Duration(days: 3)));
    await unrelated.setLastModified(now.subtract(const Duration(days: 3)));
    await pruneShareImages(dir, now: now);
    expect(await old.exists(), isFalse);
    expect(await recent.exists(), isTrue);
    expect(await unrelated.exists(), isTrue);
  });
}
