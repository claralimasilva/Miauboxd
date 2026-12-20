// ignore_for_file: deprecated_member_use
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/local_epub_test.dart' show epub;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android EPUB storage, details, resume and backup isolation', (
    tester,
  ) async {
    const id = 'device-reader-fixture';
    const fileName = 'not-in-account-backup.epub';
    final key = await EpubShelf.key(id, fresh: true);
    final bytes = epub();
    // Simulate the selected fixture, then use the actual Android path and SQLite.
    await EpubShelf.store.save(key, bytes, filename: fileName);
    expect((await EpubShelf.store.read(key))?.bytes, orderedEquals(bytes));
    final support = await getApplicationSupportDirectory();
    expect(
      await File('${support.parent.path}/no_backup/miauboxd_epub_local.db').exists(),
      isTrue,
    );

    final checkpoints = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: EpubDetailsActions(
              bookId: id,
              title: 'Livro fictício',
              saved: true,
              onRead: (percent) async => checkpoints.add(percent),
            ),
          ),
        ),
      ),
    );
    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 150 && finder.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(finder, findsOneWidget);
    }
    await waitFor(find.text('Ler EPUB'));
    await tester.tap(find.text('Ler EPUB'));
    await waitFor(find.text('Trecho 1 de 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Próxima página'));
    await tester.pumpAndSettle();
    expect(find.text('Trecho 2 de 2'), findsOneWidget);
    expect(checkpoints, isEmpty);
    await tester.pageBack();
    await waitFor(find.text('Ler EPUB'));
    await tester.pumpAndSettle();
    expect(checkpoints, [50]);
    expect((await EpubShelf.store.read(key))?.location, 'epub-v1:1');
    await EpubShelf.store.close();
    await tester.tap(find.text('Ler EPUB'));
    await waitFor(find.text('Trecho 2 de 2'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(checkpoints, [50]);

    final prefs = await SharedPreferences.getInstance();
    final payload = cloudPayload([
      MediaEntry(id: id, title: 'Livro fictício', kind: MediaKind.book),
    ], prefs);
    final serialized = jsonEncode(payload);
    expect(serialized, isNot(contains(fileName)));
    expect(serialized, isNot(contains('epub-v1:')));
    expect(serialized, isNot(contains(base64Encode(bytes))));
    expect(validateCloudPayload(payload).single.id, id);
    await EpubShelf.store.delete(key);
  });
}
