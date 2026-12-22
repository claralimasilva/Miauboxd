// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/miau_award_service.dart';
import 'package:miauboxd/miau_awards.dart';
import 'package:miauboxd/miau_awards_page.dart';

class _Service extends MiauAwardService {
  _Service(super.cloud);
  @override
  Future<List<AwardSuggestionStatus>> ownSuggestions(
    int year,
    AwardCategory category,
  ) async {
    expect(year, 2026);
    expect(category, AwardCategory.bestFilm);
    return const [AwardSuggestionStatus('Meu filme', 'pending')];
  }
}

void main() {
  testWidgets('slate distinguishes official, community and private pending', (
    tester,
  ) async {
    final client = MockClient((_) async => throw StateError('no networking'));
    addTearDown(client.close);
    await tester.binding.setSurfaceSize(const Size(500, 1300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: AwardCategoryPage(
          category: AwardCategory.bestFilm,
          service: _Service(MiauCloud(client)),
          edition: const AwardEdition(
            year: 2026,
            nominees: [
              AwardNominee(
                workId: '1',
                category: AwardCategory.bestFilm,
                title: 'Filme Oficial',
                releaseYear: 2026,
                moderation: AwardModeration.approved,
                origin: 'award',
              ),
              AwardNominee(
                workId: '2',
                category: AwardCategory.bestFilm,
                title: 'Filme da Comunidade',
                releaseYear: 2026,
                moderation: AwardModeration.approved,
                origin: 'community',
              ),
              AwardNominee(
                workId: '3',
                category: AwardCategory.bestFilm,
                title: 'Pendente de terceiros',
                releaseYear: 2026,
                moderation: AwardModeration.pending,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Indicações oficiais'), findsOneWidget);
    expect(find.text('Indicados pela comunidade Miauboxd'), findsOneWidget);
    expect(find.text('Filme Oficial'), findsOneWidget);
    expect(find.text('Filme da Comunidade'), findsOneWidget);
    expect(find.text('Minhas indicações'), findsOneWidget);
    expect(find.text('Meu filme'), findsOneWidget);
    expect(find.text('Em avaliação'), findsOneWidget);
    expect(find.text('Pendente de terceiros'), findsNothing);
    expect(find.byTooltip('Votar'), findsNothing);
  });

  testWidgets('nomination response is above an open sheet', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: (sheet) => TextButton(
                  onPressed: () => showAwardNominationNotice(
                    sheet,
                    'Indicação enviada para avaliação.',
                  ),
                  child: const Text('Indicar da ficha'),
                ),
              ),
              child: const Text('Abrir ficha'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir ficha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Indicar da ficha'));
    await tester.pumpAndSettle();
    expect(find.text('Indicação enviada para avaliação.'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Indicar da ficha'), findsOneWidget);
  });
}
