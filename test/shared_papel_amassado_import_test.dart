// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/backup_panel.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/portable_library.dart';

void main() {
  testWidgets('shared CSV preview saves only after explicit import', (
    tester,
  ) async {
    final preview = decodePapelAmassado(
      'Title,Author,Exclusive Shelf,My Review\n'
      'Livro de teste,Autora de teste,read,Resenha de teste',
    );
    final saved = <MediaEntry>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('Abrir prévia'),
              onPressed: () => unawaited(
                showPortableImportPreview(
                  context,
                  preview: preview,
                  format: ImportFormat.papelAmassado,
                  readEntries: () => saved,
                  restore: (entries) async {
                    saved.addAll(entries);
                    return true;
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir prévia'));
    await tester.pumpAndSettle();
    expect(find.text('Prévia da importação'), findsOneWidget);
    expect(find.textContaining('Livro de teste'), findsOneWidget);
    expect(
      find.textContaining('resenhas importadas ficam privadas'),
      findsOneWidget,
    );
    expect(saved, isEmpty);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);
    await tester.tap(find.text('Abrir prévia'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Importar'));
    await tester.pumpAndSettle();
    expect(saved.single.title, 'Livro de teste');
    expect(saved.single.kind, MediaKind.book);
  });
}
