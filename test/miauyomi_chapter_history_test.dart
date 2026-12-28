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

  test('Diary caches only explicit owner-scoped receipt reads for this session', () {
    final entry = work(incarnation);
    final before = encodeLibrary([entry]);
    final history = MiauyomiDiaryHistory();
    final parsed = MiauyomiHistoryResult.parse(response(), ownerId: owner, entry: entry);
    expect(history.forWork(entry, owner: owner, accountRevision: 1), isEmpty);
    history.remember(entry, parsed, owner: owner, accountRevision: 1);
    history.remember(entry, parsed, owner: owner, accountRevision: 1);
    parsed.history.dispose();
    expect(history.forWork(entry, owner: owner, accountRevision: 1).single.label, 'Capítulo 12');
    expect(history.forWork(entry, owner: owner, accountRevision: 2), isEmpty);
    expect(history.forWork(entry, owner: 'other', accountRevision: 1), isEmpty);
    expect(history.forWork(work('30000000-0000-4000-8000-000000000043'),
      owner: owner, accountRevision: 1), isEmpty);
    expect(encodeLibrary([entry]), before);
    expect(entry.history.single.label, 'Leitura manual');
    final generation = history.generation;
    history.clear();
    expect(history.generation, generation + 1);
    expect(history.forWork(entry, owner: owner, accountRevision: 1), isEmpty);
  });
}
