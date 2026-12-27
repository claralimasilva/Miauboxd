// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:miauboxd/external_reviews.dart';
import 'package:miauboxd/external_reviews_panel.dart';
import 'package:miauboxd/library.dart';

void main() {
  testWidgets('professional and audience sources remain separate', (
    tester,
  ) async {
    final client = MockClient(
      (_) async => throw StateError('Fixture must not query providers'),
    );
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExternalReviewsPanel(
            work: MediaEntry(
              id: 'manual-fixture',
              title: 'Obra',
              kind: MediaKind.film,
            ),
            episode: 0,
            service: ExternalReviews(client),
            initialData: const ExternalReviewData(
              [
                ExternalRating('Crítica A', 80, 100, critics: true),
                ExternalRating('Público B', 4.5, 5, count: 35),
              ],
              [
                ExternalReviewLink(
                  'Steam',
                  'Avaliações dos jogadores',
                  'https://steamcommunity.com/app/42/reviews/',
                ),
              ],
              false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Crítica especializada'), findsOneWidget);
    expect(find.text('Comunidades externas'), findsOneWidget);
    expect(find.text('Crítica A'), findsOneWidget);
    expect(find.text('Público B'), findsOneWidget);
    expect(find.text('35 avaliações'), findsOneWidget);
    expect(find.text('Avaliações dos jogadores'), findsOneWidget);
    expect(
      find.text('Nenhuma avaliação profissional disponível.'),
      findsNothing,
    );
    expect(
      tester.getTopLeft(find.text('Crítica A')).dy,
      lessThan(tester.getTopLeft(find.text('Comunidades externas')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Comunidades externas')).dy,
      lessThan(tester.getTopLeft(find.text('Público B')).dy),
    );
  });

  testWidgets('confirmed Steam ID shows link even without external score', (
    tester,
  ) async {
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ExternalCritiquesPage(
          work: MediaEntry(
            id: 'steam:27182818',
            title: 'Jogo de teste',
            kind: MediaKind.game,
          ),
          clientFactory: () => MockClient((_) async {
            requests++;
            throw StateError('Only an existing source link is expected');
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Avaliações da crítica'), findsOneWidget);
    expect(
      find.text('Nenhuma avaliação profissional disponível.'),
      findsOneWidget,
    );
    expect(find.text('Comunidades externas'), findsOneWidget);
    expect(find.text('Avaliações dos jogadores'), findsOneWidget);
    expect(find.text('Críticos'), findsNothing);
    expect(requests, 0);
  });
}
