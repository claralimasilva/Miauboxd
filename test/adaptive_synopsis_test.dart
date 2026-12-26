// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const style = TextStyle(fontFamily: 'Nunito', fontSize: 16, height: 1.4);
  const phrase = 'A gata procura um livro antigo na biblioteca';
  const text = '$phrase $phrase';

  setUpAll(() async {
    final loader = FontLoader('Nunito')
      ..addFont(rootBundle.load('assets/fonts/Nunito.ttf'));
    await loader.load();
  });

  double widthOf(String value) {
    final painter = TextPainter(
      text: TextSpan(text: value, style: style),
      textDirection: TextDirection.ltr,
      locale: const Locale('pt', 'BR'),
      textScaler: TextScaler.noScaling,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  Future<void> show(
    WidgetTester tester,
    String value,
    double width, {
    TextScaler scaler = TextScaler.noScaling,
    TextDirection direction = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        // ignore: deprecated_member_use
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: scaler),
            child: Directionality(
              textDirection: direction,
              child: Center(
                child: SizedBox(
                  width: width,
                  child: DefaultTextStyle(
                    style: style,
                    textAlign: TextAlign.start,
                    child: AdaptiveSynopsisText(value, availableWidth: width),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  }

  TextAlign? chosen(WidgetTester tester, String value) =>
      tester.widget<Text>(find.text(value)).textAlign;

  testWidgets('justifies a measured line with modest additional gaps', (
    tester,
  ) async {
    final width = widthOf(phrase) + 1;
    await show(tester, text, width);
    expect(chosen(tester, text), TextAlign.justify);
    // The rendered layout still contains the original, unchanged text.
    expect(tester.widget<Text>(find.text(text)).data, text);
  });

  testWidgets('keeps natural alignment for a short first line', (tester) async {
    const words = 'Um gato encontrou extraordinariamente muitos livros.';
    final width = widthOf('Um gato encontrou') + 55;
    await show(tester, words, width);
    expect(chosen(tester, words), TextAlign.start);
  });

  testWidgets('narrow viewport, large text and RTL stay natural', (
    tester,
  ) async {
    await show(tester, text, 150);
    expect(chosen(tester, text), TextAlign.start);
    await show(tester, text, widthOf(phrase) + 1, scaler: TextScaler.linear(2));
    expect(chosen(tester, text), TextAlign.start);
    await show(tester, text, widthOf(phrase) + 1, direction: TextDirection.rtl);
    expect(chosen(tester, text), TextAlign.start);
  });

  testWidgets('explicit paragraph breaks are not stretched', (tester) async {
    const paragraphs = '$phrase\n\n$phrase';
    await show(tester, paragraphs, widthOf(phrase) + 1);
    expect(chosen(tester, paragraphs), TextAlign.start);
    expect(tester.widget<Text>(find.text(paragraphs)).data, paragraphs);
  });

  testWidgets('single line stays natural even at wide widths', (tester) async {
    await show(tester, phrase, 550);
    expect(chosen(tester, phrase), TextAlign.start);
  });

  for (final (width, scale) in [
    (360.0, 1.0),
    (1100.0, 1.0),
    (360.0, 1.3),
    (320.0, 2.3),
  ]) {
    testWidgets('entry synopsis uses actual paragraph width at $width/$scale', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'Nunito'),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<MediaEntry>(
                  context: context,
                  builder: (_) => EntryDialog(
                    kind: MediaKind.film,
                    entry: MediaEntry(
                      id: 'synopsis-width',
                      title: 'Filme de teste',
                      kind: MediaKind.film,
                      status: MediaStatus.planned,
                      synopsis: text,
                    ),
                    isSaved: true,
                  ),
                ),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();

      final synopsis = find.byType(AdaptiveSynopsisText);
      expect(synopsis, findsOneWidget);
      final paragraph = find.text(text);
      expect(paragraph, findsOneWidget);
      await tester.ensureVisible(paragraph);
      await tester.pumpAndSettle();
      final measuredWidth = tester
          .widget<AdaptiveSynopsisText>(synopsis)
          .availableWidth;
      expect(measuredWidth, closeTo(tester.getSize(paragraph).width, 0.1));
      expect(tester.widget<Text>(paragraph).data, text);
      if (scale > 1.5) {
        expect(chosen(tester, text), TextAlign.start);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
