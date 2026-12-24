// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart'
    show bookStatusOffersLocalCleanup, confirmLocalEpubCleanup;

void main() {
  MediaEntry book(MediaStatus status) => MediaEntry(
    id: 'book-a',
    title: 'Livro de teste',
    kind: MediaKind.book,
    status: status,
    review: 'Resenha preservada',
    bookPercent: 58,
    history: [ActivityRecord(DateTime(2026, 12, 24), null, 'Progresso')],
  );

  test('only a manual transition to read or abandoned offers cleanup', () {
    final previous = book(MediaStatus.active);
    final read = book(MediaStatus.completed);
    final abandoned = book(MediaStatus.dropped);
    final before = encodeLibrary([previous, read, abandoned]);
    expect(bookStatusOffersLocalCleanup(previous, read), isTrue);
    expect(bookStatusOffersLocalCleanup(previous, abandoned), isTrue);
    expect(bookStatusOffersLocalCleanup(read, read), isFalse);
    expect(
      bookStatusOffersLocalCleanup(previous, book(MediaStatus.paused)),
      isFalse,
    );
    expect(
      bookStatusOffersLocalCleanup(
        previous,
        MediaEntry(
          id: 'another',
          title: 'Outro',
          kind: MediaKind.book,
          status: MediaStatus.completed,
        ),
      ),
      isFalse,
    );
    expect(encodeLibrary([previous, read, abandoned]), before);
  });

  for (final removingWorks in [false, true]) {
    testWidgets('local cleanup is opt-in (removingWorks=$removingWorks)', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  result = await confirmLocalEpubCleanup(
                    context,
                    count: 1,
                    byteCount: 2 * 1024 * 1024,
                    removingWorks: removingWorks,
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
      expect(find.textContaining('2,0 MiB'), findsOneWidget);
      expect(find.textContaining('Arquivos na nuvem'), findsOneWidget);
      expect(result, isNull);
      await tester.ensureVisible(find.text('Manter'));
      await tester.tap(find.text('Manter'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Remover'));
      await tester.tap(find.text('Remover'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
