import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:miauboxd/library.dart';
import 'package:miauboxd/manga_handoff_dialog.dart';

MediaEntry _record(String id, String title, {String alias = 'mal:manga:42'}) =>
    MediaEntry(
      id: id,
      title: title,
      kind: MediaKind.book,
      platforms: const ['Mangá'],
      externalIds: [alias],
    );

void main() {
  test('local row revalidates exact record and identity', () {
    final first = _record('local-a', 'Obra A');
    final second = _record('local-b', 'Obra B');
    expect(sameCatalogWork(first, second), isTrue);
    expect(currentMangaHandoffLocal([first, second], second), same(second));
    expect(currentMangaHandoffLocal([first], second), isNull);
    expect(currentMangaHandoffLocal([second, second], second), isNull);
    expect(
      currentMangaHandoffLocal([
        first,
        _record(second.id, second.title, alias: 'mal:manga:99'),
      ], second),
      isNull,
    );
  });

  test('deleted and recreated record cannot replace a selected local row', () {
    const oldId = 'a1234567-1234-4123-8123-123456789abc';
    const newId = 'b1234567-1234-4123-8123-123456789abc';
    MediaEntry record(String incarnation) => MediaEntry(
      id: 'mal:manga:42',
      kind: MediaKind.book,
      title: 'Fog Land',
      platforms: ['Manhwa'],
      incarnationId: incarnation,
    );
    final selected = record(oldId);
    expect(currentMangaHandoffLocal([record(newId)], selected), isNull);
    expect(currentMangaHandoffLocal([selected], selected), same(selected));
  });

  testWidgets('ambiguous local rows survive remote dedup and choose exact ID', (
    tester,
  ) async {
    final revision = ValueNotifier<int>(0);
    addTearDown(revision.dispose);
    final first = _record('local-a', 'Obra A');
    final second = _record('local-b', 'Obra B');
    final remote = _record('mal:manga:42', 'Catálogo público');
    MangaHandoffSelection? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selection = await showMangaHandoffLookup(
                  context: context,
                  revision: revision,
                  owner: 0,
                  active: () => revision.value == 0,
                  title: 'Obra',
                  suggestion: null,
                  library: () => [first, second],
                  search: (_) async => [remote],
                );
              },
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(find.text(first.title), findsOneWidget);
    expect(find.text(second.title), findsOneWidget);
    expect(find.text(remote.title), findsNothing);
    await tester.tap(find.text(second.title));
    await tester.pumpAndSettle();
    expect(selection?.fromLibrary, isTrue);
    expect(selection?.entry, same(second));
    expect(
      currentMangaHandoffLocal([first, second], selection!.entry),
      same(second),
    );
  });

  testWidgets('curved apostrophe matches straight apostrophe local comic', (
    tester,
  ) async {
    final revision = ValueNotifier<int>(0);
    addTearDown(revision.dispose);
    final saved = _record(
      'local-dragon',
      "Baby Dragon to the Duke's Rescue",
      alias: 'anilist:manga:12345',
    );
    MangaHandoffSelection? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selection = await showMangaHandoffLookup(
                  context: context,
                  revision: revision,
                  owner: 0,
                  active: () => revision.value == 0,
                  title: 'Baby Dragon to the Duke\u2019s Rescue',
                  suggestion: null,
                  library: () => [saved],
                  search: (_) async => const <MediaEntry>[],
                );
              },
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(find.text(saved.title), findsOneWidget);
    expect(find.textContaining('Na biblioteca'), findsOneWidget);
    await tester.tap(find.text(saved.title));
    await tester.pumpAndSettle();
    expect(selection?.fromLibrary, isTrue);
    expect(selection?.entry, same(saved));
  });

  testWidgets(
    'catalog failure keeps local matches and allows explicit create',
    (tester) async {
      final revision = ValueNotifier<int>(0);
      addTearDown(revision.dispose);
      MangaHandoffSelection? selection;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selection = await showMangaHandoffLookup(
                    context: context,
                    revision: revision,
                    owner: 0,
                    active: () => revision.value == 0,
                    title: 'Obra Inédita',
                    suggestion: null,
                    library: () => const <MediaEntry>[],
                    search: (_) async => throw Exception('offline'),
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      expect(
        find.text('Catálogo temporariamente indisponível.'),
        findsOneWidget,
      );
      expect(find.text('Criar personalizado'), findsOneWidget);
      await tester.tap(find.text('Criar personalizado'));
      await tester.pumpAndSettle();
      expect(selection?.fromLibrary, isFalse);
      expect(selection?.entry.title, 'Obra Inédita');
    },
  );

  testWidgets(
    'owner change dismisses direct choice without revealing old IDs',
    (tester) async {
      final revision = ValueNotifier<int>(0);
      addTearDown(revision.dispose);
      final first = _record('local-a', 'Obra privada A');
      final second = _record('local-b', 'Obra privada B');
      MediaEntry? selected = first;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selected = await showMangaHandoffChoice(
                    context: context,
                    revision: revision,
                    owner: 0,
                    active: () => revision.value == 0,
                    matches: [first, second],
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      expect(find.textContaining(first.id), findsOneWidget);
      expect(find.textContaining(second.id), findsOneWidget);
      revision.value++;
      await tester.pumpAndSettle();
      expect(find.textContaining(first.id), findsNothing);
      expect(find.textContaining(second.id), findsNothing);
      expect(find.text('Escolha a obra da sua biblioteca'), findsNothing);
      expect(find.text('Abrir'), findsOneWidget);
      expect(selected, isNull);
    },
  );

  testWidgets('owner change dismisses an open lookup with saved results', (
    tester,
  ) async {
    final revision = ValueNotifier<int>(0);
    addTearDown(revision.dispose);
    final old = _record('old-id', 'Obra privada');
    MangaHandoffSelection? selection = (entry: old, fromLibrary: true);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selection = await showMangaHandoffLookup(
                  context: context,
                  revision: revision,
                  owner: 0,
                  active: () => revision.value == 0,
                  title: 'Obra',
                  suggestion: null,
                  library: () => [old],
                  search: (_) async => const <MediaEntry>[],
                );
              },
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(find.text(old.title), findsOneWidget);
    expect(find.textContaining(old.id), findsOneWidget);
    revision.value++;
    // First rendered frame after the account epoch changes is already clear.
    await tester.pump();
    expect(find.text(old.title), findsNothing);
    expect(find.textContaining(old.id), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('Encontrar obra no Miauboxd'), findsNothing);
    expect(selection, isNull);
  });

  testWidgets(
    'owner change hides lookup rows and ignores a late search result',
    (tester) async {
      final revision = ValueNotifier<int>(0);
      addTearDown(revision.dispose);
      final old = _record('old-local-id', 'Obra privada antiga');
      final pending = Completer<List<MediaEntry>>();
      var calls = 0;
      MangaHandoffSelection? selection = (entry: old, fromLibrary: true);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selection = await showMangaHandoffLookup(
                    context: context,
                    revision: revision,
                    owner: 0,
                    active: () => revision.value == 0,
                    title: 'Obra',
                    suggestion: null,
                    library: () => [old],
                    search: (_) => calls++ == 0
                        ? Future.value(const <MediaEntry>[])
                        : pending.future,
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      expect(find.text(old.title), findsOneWidget);
      expect(find.textContaining(old.id), findsOneWidget);
      await tester.tap(find.byTooltip('Buscar'));
      await tester.pump();
      expect(calls, 2);
      revision.value++;
      await tester.pumpAndSettle();
      pending.complete([_record('mal:manga:84', 'Resultado atrasado')]);
      await tester.pumpAndSettle();
      expect(find.text(old.title), findsNothing);
      expect(find.textContaining(old.id), findsNothing);
      expect(find.text('Resultado atrasado'), findsNothing);
      expect(find.text('Encontrar obra no Miauboxd'), findsNothing);
      expect(find.text('Abrir'), findsOneWidget);
      expect(selection, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
