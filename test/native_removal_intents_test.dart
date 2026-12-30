import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_backup.dart';

const recordId = 'miauyomi-native:30000000-0000-4000-8000-000000000001';
const first = '30000000-0000-4000-8000-000000000002';
const second = '30000000-0000-4000-8000-000000000003';

Map<String, dynamic> payload(List<MediaEntry> rows) => {
  'library': jsonDecode(LibraryBackup.encode(rows)),
  'preferences': <String, dynamic>{},
};

MediaEntry entry(String incarnation) => MediaEntry(
  id: recordId,
  incarnationId: incarnation,
  title: 'Obra fictícia',
  kind: MediaKind.book,
  platforms: const ['Mangá'],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'native removals require explicit local owner and exact incarnation',
    () async {
      SharedPreferences.setMockInitialValues({cloudLocalOwnerKey: 'a'});
      final prefs = await SharedPreferences.getInstance();
      final remote = CloudSnapshot(7, payload([entry(first)]));
      final empty = payload([]);
      expect(nativeRemovalRecords(prefs, 'a', empty, remote), isEmpty);
      expect(
        await saveNativeRemovalIntents(prefs, 'a', {recordId: first}),
        isTrue,
      );
      expect(nativeRemovalRecords(prefs, 'b', empty, remote), isEmpty);
      expect(
        nativeRemovalRecords(prefs, 'a', payload([entry(first)]), remote),
        isEmpty,
      );
      expect(
        nativeRemovalRecords(
          prefs,
          'a',
          empty,
          CloudSnapshot(8, payload([entry(second)])),
        ),
        isEmpty,
      );
      expect(nativeRemovalRecords(prefs, 'a', empty, remote), [
        {'record_id': recordId, 'incarnation_id': first},
      ]);
    },
  );

  test('explicit adoption preserves local identity and refuses automatic or foreign adoption', () async {
    SharedPreferences.setMockInitialValues({cloudLocalOwnerKey: 'a'});
    final prefs = await SharedPreferences.getInstance();
    final original = entry(first);
    final local = payload([original]);
    expect(
      nativeAdoptionRecords(prefs, 'a', local, null, explicit: false),
      isEmpty,
    );
    expect(
      nativeAdoptionRecords(prefs, 'b', local, null, explicit: true),
      isEmpty,
    );
    expect(
      nativeAdoptionRecords(
        prefs,
        'a',
        local,
        CloudSnapshot(1, local),
        explicit: true,
      ),
      isEmpty,
    );
    expect(nativeAdoptionRecords(prefs, 'a', local, null, explicit: true), [
      {'record_id': recordId, 'incarnation_id': first},
    ]);
    expect(original.id, recordId);
    expect(original.incarnationId, first);
  });

  test('undo of removed native record creates a new local identity', () {
    final original = entry(first);
    final restored = restoreRemovedWorkIdentity(original);
    expect(restored.id, isNot(original.id));
    expect(restored.incarnationId, isNot(original.incarnationId));
    expect(restored.title, original.title);
    expect(restored.platforms, original.platforms);
    expect(isNativeMiauyomiRecord(restored.id), isFalse);
  });

  test('pending removal state is not part of a cloud snapshot', () async {
    SharedPreferences.setMockInitialValues({cloudLocalOwnerKey: 'a'});
    final prefs = await SharedPreferences.getInstance();
    await saveNativeRemovalIntents(prefs, 'a', {recordId: first});
    final raw = jsonEncode(cloudPayload([entry(first)], prefs));
    expect(raw, isNot(contains(nativeRemovalKey('a'))));
  });
}
