// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/rating_stars.dart';
import 'package:miauboxd/review_status_prompt.dart';

void main() {
  test('only statuses that have not established consumption need a prompt', () {
    expect(needsReviewStatus(MediaKind.film, MediaStatus.active), isTrue);
    expect(needsReviewStatus(MediaKind.film, MediaStatus.completed), isFalse);
    expect(needsReviewStatus(MediaKind.series, MediaStatus.planned), isTrue);
    expect(needsReviewStatus(MediaKind.series, MediaStatus.active), isFalse);
    expect(needsReviewStatus(MediaKind.game, MediaStatus.notGame), isFalse);
    expect(
      reviewStatusAfter(null, ReviewStatusChoice.keep),
      MediaStatus.planned,
    );
    expect(
      reviewStatusAfter(MediaStatus.planned, ReviewStatusChoice.started),
      MediaStatus.active,
    );
  });

  for (final mark in [true, false]) {
    testWidgets('film rating asks for status and respects choice: $mark', (
      tester,
    ) async {
      MediaEntry? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDialog<MediaEntry>(
                    context: context,
                    builder: (_) => EntryDialog(
                      kind: MediaKind.film,
                      entry: MediaEntry(
                        id: 'film',
                        title: 'Filme',
                        kind: MediaKind.film,
                        runtimeMinutes: 90,
                        status: MediaStatus.planned,
                      ),
                      isSaved: true,
                    ),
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
      final evaluation = find.text('Minha avaliação');
      await tester.ensureVisible(evaluation);
      await tester.tap(evaluation);
      await tester.pumpAndSettle();
      final stars = find.byType(RatingStars);
      tester.widget<RatingStars>(stars).onChanged!(4.5);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar avaliação'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
      await tester.pumpAndSettle();
      expect(find.text('Atualizar status da obra?'), findsOneWidget);
      expect(result, isNull);
      await tester.tap(
        find.text(mark ? 'Marcar como assistido' : 'Manter sem marcar'),
      );
      await tester.pumpAndSettle();
      expect(result?.rating, 4.5);
      expect(
        result?.status,
        mark ? MediaStatus.completed : MediaStatus.planned,
      );
      expect(result?.history.length, mark ? 1 : 0);
      if (mark) expect(result?.history.single.minutes, 90);
      expect(tester.takeException(), isNull);
    });
  }
}
