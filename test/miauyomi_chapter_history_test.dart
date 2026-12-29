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

  test('Chapters catalog parser enforces original order, totals, and zero fabricated dates', () {
    final entry = work(incarnation);
    final before = encodeLibrary([entry]);
    Map<String, Object?> catalogPayload() => {
      'record_id': entry.id,
      'incarnation_id': incarnation,
      'link_id': link,
      'link_active': true,
      'catalog_revision': 2,
      'updated_at': '2026-12-28T12:00:00Z',
      'offset': 0,
      'has_more': false,
      'next_offset': null,
      'progress': {
        'total_chapters': 3,
        'read_chapters': 2,
        'unread_chapters': 1,
        'max_chapter_number': 2.5,
        'latest_chapter_label': 'Capítulo 2,5',
        'extra_read_count': 0,
      },
      'chapters': [
        <String, Object?>{
          'position': 0,
          'chapter_key': '1' * 64,
          'chapter_label': 'Capítulo 1',
          'chapter_number': 1,
          'is_read': true,
          'read_source': 'imported',
          'recorded_at': null,
        },
        <String, Object?>{
          'position': 1,
          'chapter_key': '2' * 64,
          'chapter_label': 'Prólogo especial',
          'chapter_number': 2.5,
          'is_read': true,
          'read_source': 'event',
          'recorded_at': '2026-12-28T12:30:00Z',
        },
        <String, Object?>{
          'position': 2,
          'chapter_key': '3' * 64,
          'chapter_label': 'Extra sem número',
          'chapter_number': null,
          'is_read': false,
          'read_source': 'unread',
          'recorded_at': null,
        },
      ],
    };

    final page = MiauyomiChaptersPage.parse(
      catalogPayload(),
      ownerId: owner,
      entry: entry,
    );
    expect(page.catalogRevision, 2);
    expect(page.progress.totalChapters, 3);
    expect(page.progress.readChapters, 2);
    expect(page.progress.unreadChapters, 1);
    expect(page.chapters.map((c) => c.position), [0, 1, 2]);
    expect(page.chapters[0].readSource, MiauyomiChapterReadSource.imported);
    expect(page.chapters[0].recordedAt, isNull);
    expect(page.chapters[1].readSource, MiauyomiChapterReadSource.event);
    expect(page.chapters[1].recordedAt, DateTime.utc(2026, 12, 28, 12, 30));
    expect(page.chapters[2].isRead, isFalse);
    expect(page.chapters[2].chapterNumber, isNull);
    expect(encodeLibrary([entry]), before);

    // Reject fabricated date on imported chapter!
    final badImportedDate = catalogPayload();
    ((badImportedDate['chapters'] as List)[0] as Map)['recorded_at'] =
        '2026-12-28T10:00:00Z';
    expect(
      () => MiauyomiChaptersPage.parse(
        badImportedDate,
        ownerId: owner,
        entry: entry,
      ),
      throwsFormatException,
    );

    // Reject missing date on event chapter!
    final badEventDate = catalogPayload();
    ((badEventDate['chapters'] as List)[1] as Map)['recorded_at'] = null;
    expect(
      () => MiauyomiChaptersPage.parse(
        badEventDate,
        ownerId: owner,
        entry: entry,
      ),
      throwsFormatException,
    );

    // Reject inconsistent total vs read+unread!
    final badTotals = catalogPayload();
    (badTotals['progress'] as Map)['unread_chapters'] = 5;
    expect(
      () => MiauyomiChaptersPage.parse(badTotals, ownerId: owner, entry: entry),
      throwsFormatException,
    );

    // Reject out-of-order positions!
    final badOrder = catalogPayload();
    ((badOrder['chapters'] as List)[1] as Map)['position'] = 5;
    expect(
      () => MiauyomiChaptersPage.parse(badOrder, ownerId: owner, entry: entry),
      throwsFormatException,
    );
  });

  test('Chapters transport stays disabled by default', () async {
    await expectLater(
      fetchMiauyomiChapters(
        entry: work(incarnation),
        ownerId: owner,
        current: () => true,
      ),
      throwsStateError,
    );
  });

  test('verifiablePublicMangaUrl accepts only public catalog URLs/IDs', () {
    expect(
      verifiablePublicMangaUrl(
        MediaEntry(
          id: 'anilist:manga:123',
          kind: MediaKind.book,
          title: 'Obra AniList',
          platforms: const ['Mangá'],
          sourceUrl: 'https://anilist.co/manga/123/obra-exemplo',
        ),
      )?.toString(),
      'https://anilist.co/manga/123/obra-exemplo',
    );
    expect(
      verifiablePublicMangaUrl(
        MediaEntry(
          id: 'local-1',
          kind: MediaKind.book,
          title: 'Obra MAL',
          platforms: const ['Quadrinhos'],
          externalIds: const ['mal:manga:42'],
          sourceUrl: 'https://private.example.invalid/reader/secret',
        ),
      )?.toString(),
      'https://myanimelist.net/manga/42',
    );
    expect(
      verifiablePublicMangaUrl(
        MediaEntry(
          id: 'kitsu:manga:77',
          kind: MediaKind.book,
          title: 'Obra Kitsu',
          platforms: const ['Manhwa'],
        ),
      )?.toString(),
      'https://kitsu.app/manga/77',
    );
    // Reject HTTP, credentials, query, fragment, private hosts, and fanfics.
    for (final badUrl in [
      'http://anilist.co/manga/123',
      'https://user:pass@anilist.co/manga/123',
      'https://anilist.co/manga/123?token=secret',
      'https://anilist.co/manga/123#frag',
      'https://anilist.co/anime/123',
      'https://reader.local/manga/123',
    ]) {
      expect(
        verifiablePublicMangaUrl(
          MediaEntry(
            id: 'local-no-id',
            kind: MediaKind.book,
            title: 'Obra sem ID público',
            platforms: const ['Quadrinhos'],
            sourceUrl: badUrl,
          ),
        ),
        isNull,
        reason: 'should reject $badUrl',
      );
    }
    expect(
      verifiablePublicMangaUrl(
        MediaEntry(
          id: 'local-fanfic',
          kind: MediaKind.book,
          title: 'Fanfic',
          bookFanfic: true,
          sourceUrl: 'https://anilist.co/manga/123',
        ),
      ),
      isNull,
    );
  });
}
