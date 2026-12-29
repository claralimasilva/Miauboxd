import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/manga_handoff_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_profile_link.dart';

String draft(
  Map<String, Object?> metadata, {
  String title = 'Obra teste',
  String version = '1',
  String host = 'work',
}) => Uri(
  scheme: 'miauboxd',
  host: host,
  queryParameters: {
    'w': miauyomiDraftId,
    'k': 'book',
    't': title,
    'v': version,
    'm': jsonEncode(metadata),
  },
).toString();

void main() {
  test('metadata draft is never a public identity or saved work', () {
    final entry = parseMiauyomiDraftLink(
      draft({
        'author': 'Autor',
        'artist': 'Artista',
        'synopsis': '<b>Texto</b>\nFim',
        'genres': ['Ação', 'Drama'],
        'cover': 'https://example.com/privado',
      }),
    )!;
    expect(entry.id, miauyomiDraftId);
    expect(entry.incarnationId, isNull);
    expect(entry.externalIds, isEmpty);
    expect(entry.sourceUrl, isEmpty);
    expect(entry.poster, isEmpty);
    expect(entry.title, 'Obra teste');
    expect(entry.bookAuthor, 'Autor');
    expect(entry.bookImportDetails['draftArtist'], 'Artista');
    expect(entry.synopsis, 'Texto\nFim');
    expect(entry.genres, ['Ação', 'Drama']);
    expect(parseSharedWorkLink(draft({})), isNull);
  });

  test('malformed, oversized and unauthorized parameters rejected', () {
    expect(
      parseMiauyomiDraftLink(draft({'sourceUrl': 'https://privado'})),
      isNull,
    );
    expect(parseMiauyomiDraftLink(draft({'author': 2})), isNull);
    expect(
      parseMiauyomiDraftLink(draft({'genres': List.filled(13, 'Drama')})),
      isNull,
    );
    expect(
      parseMiauyomiDraftLink(
        draft({'synopsis': List.filled(2401, 'x').join()}),
      ),
      isNull,
    );
    expect(parseMiauyomiDraftLink(draft({}, title: 'bad\u0001')), isNull);
    expect(parseMiauyomiDraftLink(draft({}, version: '2')), isNull);
    expect(parseMiauyomiDraftLink(draft({}, host: 'profile')), isNull);
    expect(parseMiauyomiDraftLink('${draft({})}&v=1'), isNull);
  });
  testWidgets('editable review and account change cancel independently', (
    tester,
  ) async {
    final revision = ValueNotifier<int>(0);
    addTearDown(revision.dispose);
    MediaEntry? result;
    final received = parseMiauyomiDraftLink(draft({'artist': 'Arte teste'}))!;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showMiauyomiCustomDraft(
                  context: context,
                  revision: revision,
                  owner: revision.value,
                  active: () => revision.value == 0,
                  draft: received,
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
    expect(find.text('Obra teste'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Título revisado');
    await tester.tap(find.text('Continuar'));
    await tester.pumpAndSettle();
    expect(result?.title, 'Título revisado');
    expect(result?.bookAuthor, 'Arte: Arte teste');
    expect(result?.externalIds, isEmpty);
    expect(result?.bookImportDetails, isEmpty);
    result = null;
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    revision.value++;
    await tester.pumpAndSettle();
    expect(find.text('Continuar'), findsNothing);
    expect(result, isNull);
  });
  testWidgets('homonymous records allow deliberate distinct edition', (
    tester,
  ) async {
    final revision = ValueNotifier<int>(0);
    addTearDown(revision.dispose);
    final existing = MediaEntry(
      id: 'record-a',
      title: 'Título',
      kind: MediaKind.book,
      bookAuthor: 'Outro autor',
      platforms: const ['Quadrinhos'],
    );
    MiauyomiSameTitleChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                choice = await showMiauyomiSameTitleChoice(
                  context: context,
                  revision: revision,
                  owner: 0,
                  active: () => revision.value == 0,
                  matches: [existing],
                );
              },
              child: const Text('Ver'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ver'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Título · Outro autor'));
    await tester.pumpAndSettle();
    expect(choice?.existing, same(existing));
    expect(choice?.createDistinct, isFalse);
    await tester.tap(find.text('Ver'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirmo que é outra obra ou edição'));
    await tester.pumpAndSettle();
    expect(choice?.existing, isNull);
    expect(choice?.createDistinct, isTrue);
  });
}
