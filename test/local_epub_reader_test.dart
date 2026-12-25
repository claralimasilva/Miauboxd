// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'epub_reader_test_controls.dart';
import 'local_epub_test.dart' show epub;

void main() {
  testWidgets(
    'zero CSS margins separate real paragraphs without shrinking prose',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final book = LocalEpub.parse(
        epub(
          firstChapter: '''
      <html><head><style>body.book p { margin: 0 24px; }</style></head>
      <body class="book"><p>Primeiro parágrafo.</p><p>Outro parágrafo.</p></body>
      </html>
    ''',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Livro',
            book: book,
            initialLocation: 'epub-v1:0',
            onChange: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final first = tester.getRect(find.text('Primeiro parágrafo.'));
      final next = tester.getRect(find.text('Outro parágrafo.'));
      final pager = tester.getRect(find.byType(PageView));
      expect(next.top - first.bottom, greaterThan(3));
      expect(next.left, first.left);
      expect(first.width, closeTo(680, 1));
      expect(first.left, closeTo(pager.center.dx - 340, 1));
    },
  );

  testWidgets(
    'chapter title, first-line indent and style toggle preserve the section',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final paragraph = List.filled(37, 'Palavra curta').join(' ');
      final continued = List.filled(8, paragraph).join(' ');
      final book = LocalEpub.parse(
        epub(
          firstChapter:
              '''
      <html><body><h1>26</h1>
        <p style="margin-left: 10px; text-indent: 20px; text-align: justify">$paragraph</p>
        <p>$continued</p>
      </body></html>
    ''',
        ),
      );
      final written = <(String, int?)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Livro de teste',
            book: book,
            initialLocation: 'epub-v1:0',
            onChange: (location, percent) async =>
                written.add((location, percent)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('26'), findsOneWidget);
      final block = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.textSpan?.toPlainText(includePlaceholders: false) ==
                paragraph,
      );
      final rich = find.descendant(of: block, matching: find.byType(RichText));
      final render = tester.renderObject<RenderParagraph>(rich);
      final a = render
          .getBoxesForSelection(
            const TextSelection(baseOffset: 1, extentOffset: 2),
          )
          .first;
      final lines = render.getBoxesForSelection(
        TextSelection(baseOffset: 1, extentOffset: paragraph.length + 1),
      );
      expect(lines.length, greaterThan(1));
      expect(a.left, closeTo(20, 1));
      expect(lines.skip(1).any((line) => line.left.abs() < 1), isTrue);
      expect(tester.widget<Text>(block).textAlign, TextAlign.justify);

      await showEpubControls(tester);
      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();
      final leftAlign = find.text('Evitar espaços largos entre palavras');
      await tester.ensureVisible(leftAlign);
      await tester.pumpAndSettle();
      await tester.tap(leftAlign.hitTestable());
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(block).textAlign, TextAlign.left);
      final bookStyle = find.text('Estilo do livro');
      await tester.ensureVisible(bookStyle);
      await tester.pumpAndSettle();
      await tester.tap(bookStyle.hitTestable());
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.text('26'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text && (widget.data?.startsWith('26\n\n') ?? false),
        ),
        findsOneWidget,
      );
      expect(written, isEmpty);

      await tester.tap(find.byTooltip('Próxima página'));
      await tester.pumpAndSettle();
      expect(find.text('26'), findsOneWidget);
      expect(written.single.$1, 'epub-v1:1');
    },
  );

  testWidgets('appearance stays in the lower half with live 2x preview', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final changes = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Livro',
          book: LocalEpub.parse(epub()),
          initialLocation: 'epub-v1:0',
          onChange: (location, _) async => changes.add(location),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final paragraph = find.text('Olá mundo é bonito.');
    final originalSize = tester.widget<Text>(paragraph).style!.fontSize!;
    final originalLeft = tester.getTopLeft(paragraph).dx;
    await showEpubControls(tester);
    await tester.tap(find.byTooltip('Aparência da leitura'));
    await tester.pumpAndSettle();

    final viewport = find.byKey(const ValueKey('epub-appearance-viewport'));
    expect(viewport, findsOneWidget);
    expect(tester.getTopLeft(viewport).dy, greaterThanOrEqualTo(319));
    expect(tester.getSize(viewport).height, lessThanOrEqualTo(321));
    expect(tester.getTopLeft(paragraph).dy, lessThan(320));
    final margin = find.byKey(const ValueKey('Margem lateral'));
    await tester.ensureVisible(margin);
    await tester.pumpAndSettle();
    final marginBounds = tester.getRect(margin);
    await tester.tapAt(Offset(marginBounds.right - 40, marginBounds.center.dy));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(paragraph).dx, greaterThan(originalLeft));
    expect(viewport, findsOneWidget);

    final font = find.byWidgetPredicate(
      (widget) => widget is Slider && widget.min == 14 && widget.max == 34,
    );
    await tester.ensureVisible(font);
    await tester.pumpAndSettle();
    final fontBounds = tester.getRect(font);
    await tester.tapAt(Offset(fontBounds.right - 40, fontBounds.center.dy));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(paragraph).style!.fontSize,
      greaterThan(originalSize),
    );
    expect(viewport, findsOneWidget);
    expect(changes, isEmpty);

    // Recalculate the cap on rotation and when the available space shrinks.
    tester.view.physicalSize = const Size(640, 320);
    await tester.pumpAndSettle();
    expect(tester.getSize(viewport).height, lessThanOrEqualTo(161));
    tester.view.viewInsets = const FakeViewPadding(bottom: 120);
    await tester.pumpAndSettle();
    expect(tester.getSize(viewport).height, lessThanOrEqualTo(101));
    expect(tester.getBottomLeft(viewport).dy, lessThanOrEqualTo(201));
    tester.view.viewInsets = const FakeViewPadding();
    await tester.pumpAndSettle();

    final close = find.byTooltip('Fechar aparência');
    await tester.ensureVisible(close);
    await tester.pumpAndSettle();
    await tester.tap(close.hitTestable());
    await tester.pumpAndSettle();
    expect(viewport, findsNothing);
    expect(changes, isEmpty);
    expect(tester.takeException(), isNull);
  });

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
      final text = tester.widget<Text>(find.text('Olá mundo é bonito.'));
      expect(text.style?.fontSize, 24);
      expect(text.style?.height, 1.8);
      await showEpubControls(tester);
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
      final style = find.text('Estilo do livro');
      await tester.ensureVisible(style);
      await tester.pumpAndSettle();
      await tester.tap(style.hitTestable());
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
    await showEpubControls(tester);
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
    await showEpubControls(tester);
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
    await showEpubControls(tester);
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
