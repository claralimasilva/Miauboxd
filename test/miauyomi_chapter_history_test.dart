import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miauyomi_chapter_history.dart';
import 'package:miauboxd/miauyomi_chapter_history_panel.dart';

MediaEntry work(String incarnation) => MediaEntry(
  id: 'local-comic',
  incarnationId: incarnation,
  title: 'Quadrinho sintético',
  kind: MediaKind.book,
  status: MediaStatus.active,
  platforms: const ['Mangá'],
  progress: 140,
  total: 200,
  history: [ActivityRecord(DateTime.utc(2026, 12, 15), null, 'Leitura manual')],
);

void main() {
  const incarnation = '30000000-0000-4000-8000-000000000042';
  const owner = '10000000-0000-4000-8000-000000000001';
  const link = '30000000-0000-4000-8000-000000000001';
  final chapter = {
    'chapter_key': 'a' * 64,
    'chapter_label': 'Capítulo 12',
    'recorded_at': '2026-12-25T12:00:00Z',
  };
  Map<String, Object?> response() => {
    'record_id': 'local-comic',
    'incarnation_id': incarnation,
    'link_id': link,
    'truncated': false,
    'chapters': [chapter],
  };
  test(
    'real receipt response is bounded and only presented for exact incarnation',
    () {
      final entry = work(incarnation);
      final before = encodeLibrary([entry]);
      final parsed = MiauyomiHistoryResult.parse(
        response(),
        ownerId: owner,
        entry: entry,
      );
      addTearDown(parsed.history.dispose);
      expect(
        parsed.history
            .forWork([entry], activeOwner: owner, id: entry.id)
            .single
            .label,
        'Capítulo 12',
      );
      expect(
        parsed.history.forWork(
          [work('30000000-0000-4000-8000-000000000043')],
          activeOwner: owner,
          id: entry.id,
        ),
        isEmpty,
      );
      expect(
        parsed.history.forWork([entry], activeOwner: null, id: entry.id),
        isEmpty,
      );
      expect(encodeLibrary([entry]), before);
      expect(
        () => MiauyomiHistoryResult.parse(
          {...response(), 'incarnation_id': 'wrong'},
          ownerId: owner,
          entry: entry,
        ),
        throwsFormatException,
      );
      expect(
        () => MiauyomiHistoryResult.parse(
          {
            ...response(),
            'chapters': [chapter, chapter],
          },
          ownerId: owner,
          entry: entry,
        ),
        throwsFormatException,
      );
      expect(
        () => MiauyomiHistoryResult.parse(
          {...response(), 'chapters': List.filled(101, chapter)},
          ownerId: owner,
          entry: entry,
        ),
        throwsFormatException,
      );
    },
  );

  test('numeric monitor progress is independent of labels and manual data', () {
    final entry = work(incarnation);
    final before = encodeLibrary([entry]);
    final legacy = MiauyomiHistoryResult.parse(
      response(),
      ownerId: owner,
      entry: entry,
    );
    addTearDown(legacy.history.dispose);
    expect(legacy.progress.maxChapterNumber, isNull);
    expect(legacy.progress.latestChapterLabel, 'Capítulo 12');
    final withNumber = {
      ...response(),
      'chapters': [
        {...chapter, 'chapter_number': 7.25},
      ],
      'progress': {
        'max_chapter_number': 12.5,
        'latest_chapter_label': chapter['chapter_label'],
      },
    };
    final parsed = MiauyomiHistoryResult.parse(
      withNumber,
      ownerId: owner,
      entry: entry,
    );
    addTearDown(parsed.history.dispose);
    expect(parsed.progress.maxChapterNumber, 12.5);
    expect(
      parsed.history
          .forWork([entry], activeOwner: owner, id: entry.id)
          .single
          .chapterNumber,
      7.25,
    );
    expect(encodeLibrary([entry]), before);
    for (final bad in [-1, double.nan, double.infinity, '12.5', 2]) {
      expect(
        () => MiauyomiHistoryResult.parse(
          {
            ...withNumber,
            'progress': {
              'max_chapter_number': bad,
              'latest_chapter_label': chapter['chapter_label'],
            },
          },
          ownerId: owner,
          entry: entry,
        ),
        throwsFormatException,
      );
    }
  });

  test('monitor status requires an opaque, well-formed revision', () {
    final status = MiauyomiMonitoringStatus.parse({
      'state': 'disabled',
      'revision': 'a' * 64,
    });
    expect(status.state, MiauyomiMonitoring.disabled);
    expect(status.revision, 'a' * 64);
    for (final payload in [
      'disabled',
      {'state': 'disabled'},
      {'state': 'pending', 'revision': 'invalid'},
      {'state': 'unknown', 'revision': 'a' * 64},
    ]) {
      expect(
        () => MiauyomiMonitoringStatus.parse(payload),
        throwsFormatException,
      );
    }
  });

  test('feature is off by default and never reaches transport', () async {
    expect(miauyomiHistoryEnabled, isFalse);
    await expectLater(
      updateMiauyomiMonitoring(
        entry: work(incarnation),
        ownerId: owner,
        current: () => true,
        enabled: true,
      ),
      throwsStateError,
    );
    await expectLater(
      fetchMiauyomiHistory(
        entry: work(incarnation),
        ownerId: owner,
        current: () => true,
      ),
      throwsStateError,
    );
  });

  test('Diary signature matches PostgreSQL JSONB Unicode fixture, not compact JSON', () {
    final entry = MediaEntry(
      id: 'local-comic',
      incarnationId: incarnation,
      kind: MediaKind.book,
      title: 'Mangá "猫"',
      platforms: const ['Mangá', 'HQ'],
    );
    const canonical =
        '["local-comic", "30000000-0000-4000-8000-000000000042", "book", "Mangá \\"猫\\"", "", "", "", "", "", [], "", null, ["Mangá", "HQ"]]';
    final expected = sha256.convert(utf8.encode(canonical)).toString();
    expect(miauyomiDiaryEditionSignature(entry), expected);
    expect(
      expected,
      isNot(
        sha256
            .convert(
              utf8.encode(jsonEncode(MiauyomiChapterHistory.identity(entry))),
            )
            .toString(),
      ),
    );
    final payload = {
      'as_of': '2026-12-26T12:00:00Z',
      'next_cursor': null,
      'chapters': [
        {
          ...chapter,
          'record_id': entry.id,
          'incarnation_id': incarnation,
          'edition_signature': expected,
          'link_id': link,
        },
      ],
    };
    final page = MiauyomiDiaryPage.parse(payload, owner);
    expect(page.receipts.single.matches(entry, owner), isTrue);
    expect(page.receipts.single.matches(entry, 'other-owner'), isFalse);
    expect(page.receipts.single.matches(work(incarnation), owner), isFalse);
    expect(
      () => MiauyomiDiaryPage.parse({...payload, 'next_cursor': {}}, owner),
      throwsFormatException,
    );
  });

  test('Diary transport stays disabled', () async {
    await expectLater(
      fetchMiauyomiDiary(ownerId: owner, current: () => true),
      throwsStateError,
    );
  });
}
