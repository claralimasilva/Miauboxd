// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'local_epub_test.dart' show epub;

void main() {
  testWidgets(
    'restores appearance and keeps it independent of reading progress',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'epub_reader_appearance_v1':
            '{"appearance":"sepia","font":24,"spacing":1.8}',
      });
      final pages = <int?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Livro',
            book: LocalEpub.parse(epub()),
            initialLocation: null,
            onChange: (_, percent) async => pages.add(percent),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final text = tester.widget<SelectableText>(
        find.byType(SelectableText).first,
      );
      expect(text.style?.fontSize, 24);
      expect(text.style?.height, 1.8);
      expect(text.textSpan?.toPlainText(), contains('Capítulo 1'));
      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();
      expect(find.text('Sépia'), findsOneWidget);
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, 'Estilo do livro'),
            )
            .value,
        isTrue,
      );
      await tester.tap(find.text('Estilo do livro'));
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('epub_reader_appearance_v1'),
        contains('"bookStyle":false'),
      );
      expect(pages, isEmpty);
    },
  );

  testWidgets('resumes saved text without overwriting progress on open', (
    tester,
  ) async {
    final changes = <(String, int?)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Livro de teste',
          book: LocalEpub.parse(epub()),
          initialLocation: 'epub-v1:1',
          onChange: (location, percent) async =>
              changes.add((location, percent)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Trecho 2 de 2'), findsOneWidget);
    expect(changes, isEmpty);
    await tester.tap(find.byTooltip('Página anterior'));
    await tester.pumpAndSettle();
    expect(find.text('Trecho 1 de 2'), findsOneWidget);
    expect(changes.single, ('epub-v1:0', 0));
  });

  testWidgets('does not mark book completed just by opening the last section', (
    tester,
  ) async {
    final changes = <int?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => EpubReadingPage(
                  title: 'Livro',
                  book: LocalEpub.parse(epub()),
                  initialLocation: null,
                  onChange: (_, percent) async => changes.add(percent),
                ),
              ),
            ),
            child: const Text('Abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Próxima página'));
    await tester.pumpAndSettle();
    expect(changes, [50]);
    await tester.tap(find.text('Concluir leitura'));
    await tester.pumpAndSettle();
    expect(changes, [50, 100]);
    expect(find.text('Abrir'), findsOneWidget);
  });
  testWidgets('navigation and background checkpoint are separate signals', (
    tester,
  ) async {
    int? current;
    final checkpoints = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Livro',
          book: LocalEpub.parse(epub()),
          initialLocation: null,
          onChange: (_, percent) async => current = percent,
          onBackground: () async {
            final percent = current;
            if (percent != null &&
                (checkpoints.isEmpty || checkpoints.last != percent)) {
              checkpoints.add(percent);
            }
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Próxima página'));
    await tester.pumpAndSettle();
    expect(current, 50);
    expect(checkpoints, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(checkpoints, [50]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  });
}
