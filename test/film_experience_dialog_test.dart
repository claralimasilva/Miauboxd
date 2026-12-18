// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/film_experience_dialog.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_mutations.dart';
import 'package:miauboxd/rating_stars.dart';

void main() {
  testWidgets('quick film evaluation has only stars and save', (tester) async {
    double? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  result = await showFilmExperienceDialog(context, 0),
              child: const Text('Assistido'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Assistido'));
    await tester.pumpAndSettle();
    expect(find.text('Como foi sua experiência?'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Tempo da atividade'), findsNothing);
    expect(find.byType(RatingStars), findsOneWidget);
    tester.widget<RatingStars>(find.byType(RatingStars)).onChanged!(4.5);
    await tester.pump();
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(result, 4.5);
    await tester.tap(find.text('Assistido'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(result, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dismissal does not confirm viewing', (tester) async {
    double? result = -1;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  result = await showFilmExperienceDialog(context, 3),
              child: const Text('Assistido'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Assistido'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  test(
    'film completion records known runtime and preserves private review',
    () {
      final entry = MediaEntry(
        id: 'film',
        title: 'Filme',
        kind: MediaKind.film,
        status: MediaStatus.active,
        runtimeMinutes: 151,
        privateReview: true,
        review: 'Privada',
      );
      final next = LibraryMutations.recordActivity(
        entry,
        DateTime.utc(2026),
        minutes: entry.runtimeMinutes,
      )..rating = 4.5;
      expect(next.status, MediaStatus.completed);
      expect(next.history.single.minutes, 151);
      expect(next.rating, 4.5);
      expect(next.privateReview, isTrue);
      expect(next.review, 'Privada');
      expect(entry.status, MediaStatus.active);
      expect(entry.history, isEmpty);
    },
  );

  testWidgets('quick rating can save and open review in a single action', (
    tester,
  ) async {
    double? result;
    var requested = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showFilmExperienceDialog(
                  context,
                  0,
                  onReviewRequested: () => requested++,
                );
              },
              child: const Text('Assistido'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Assistido'));
    await tester.pumpAndSettle();
    final button = find.widgetWithText(OutlinedButton, 'Resenhar');
    expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
    tester.widget<RatingStars>(find.byType(RatingStars)).onChanged!(4);
    await tester.pump();
    expect(
      tester.getTopLeft(button).dy,
      greaterThan(tester.getBottomLeft(find.byType(RatingStars)).dy),
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(result, 4);
    expect(requested, 1);
  });
}
