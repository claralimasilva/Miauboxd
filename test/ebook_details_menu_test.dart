// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/personal_book_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'local_epub_test.dart' show epub;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory temp;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('ebook_details_menu');
    messenger.setMockMethodCallHandler(pathProviderChannel, (_) async {
      return temp.path;
    });
    SharedPreferences.setMockInitialValues({
      personalBookCatalogKey: 'https://catalogo.example/',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final key = await EpubShelf.key('isbn:9780143127741');
    await EpubShelf.store.save(
      key,
      epub(),
      filename: 'Livro.epub',
      numberedPages: 30,
    );
  });

  tearDown(() async {
    await EpubShelf.store.close();
    messenger.setMockMethodCallHandler(pathProviderChannel, null);
    await temp.delete(recursive: true);
  });

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets('attached ebook actions at 320 dp 2x ($brightness)', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 712);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final entry = MediaEntry(
        id: 'isbn:9780143127741',
        title: 'Livro fictício',
        synopsis: 'Sinopse deste livro',
        kind: MediaKind.book,
        status: MediaStatus.active,
        total: 30,
        bookPercent: 50,
      );
      var deletedWorks = 0;
      var friendOpens = 0;
      final prefs = await SharedPreferences.getInstance();
      Future<void> waitFor(
        Finder target, {
        Future<void> Function()? start,
        bool gone = false,
      }) async {
        await tester.runAsync(() async {
          if (start != null) await start();
          bool reached() => target.evaluate().isEmpty == gone;
          for (var i = 0; i < 100 && !reached(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 30));
            await tester.pump(const Duration(milliseconds: 30));
          }
          // A busy progress animation remains active underneath the remove
          // confirmation until it is answered. Wait for the route transition,
          // not for all animations to stop.
          await tester.pump(const Duration(milliseconds: 350));
        });
        expect(target, gone ? findsNothing : findsOneWidget);
      }

      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: MiauboxdApp(prefs: prefs).theme(brightness),
            home: Scaffold(
              body: EntryDialog(
                kind: MediaKind.book,
                entry: entry,
                prefs: prefs,
                isSaved: true,
                onDelete: () => deletedWorks++,
                onOpenFriendsWork: (_, _) async {
                  friendOpens++;
                },
              ),
            ),
          ),
        );
      });
      await waitFor(find.text('Ler ebook'));
      expect(find.byType(MiauStatusSelector), findsOneWidget);
      final hidden = [
        'Trocar ebook',
        'Remover ebook local',
        'Informações do ebook',
        'Buscar progresso no KOSync',
        'Buscar no meu catálogo',
        'Ler com amigos',
        'Minha avaliação',
      ];
      for (final label in hidden) {
        expect(find.text(label), findsNothing);
      }
      expect(find.byTooltip('Copiar título para pesquisar'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Sinopse')).dy,
        greaterThan(tester.getBottomLeft(find.text('Ler ebook')).dy),
      );
      final menu = find.byKey(const ValueKey('entry-more-actions'));
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      for (final label in hidden) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.byTooltip('Copiar título para pesquisar'), findsOneWidget);
      final friends = find.text('Ler com amigos');
      await tester.ensureVisible(friends);
      await tester.tap(friends);
      await tester.pumpAndSettle();
      expect(friendOpens, 1);
      final remove = find.text('Remover ebook local');
      await tester.ensureVisible(remove);
      final removeDialog = find.text('Remover ebook?');
      await waitFor(removeDialog, start: () => tester.tap(remove));
      expect(
        find.textContaining('A obra continua na estante.'),
        findsOneWidget,
      );
      await waitFor(
        removeDialog,
        start: () => tester.tap(find.text('Cancelar').last),
        gone: true,
      );
      await waitFor(find.byType(LinearProgressIndicator), gone: true);
      expect(deletedWorks, 0);
      final attached = await tester.runAsync(
        () => EpubShelf.contains(entry.id),
      );
      expect(attached, isTrue);
      expect(entry.bookProgressPercent, 50);
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      final removeWork = find.byTooltip('Remover obra da biblioteca');
      await tester.ensureVisible(removeWork);
      await tester.tap(removeWork);
      await tester.pumpAndSettle();
      expect(find.text('Excluir obra?'), findsOneWidget);
      await tester.tap(find.text('Cancelar').last);
      await tester.pumpAndSettle();
      expect(deletedWorks, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
