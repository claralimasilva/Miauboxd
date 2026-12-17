// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/artist_catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/work_credits_panel.dart';

void main() {
  testWidgets('credits load only on demand and reuse data on reopen', (
    tester,
  ) async {
    var requests = 0;
    final entry = MediaEntry(
      id: 'mal:42',
      title: 'Anime',
      kind: MediaKind.anime,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WorkCreditsPanel(
              entry: entry,
              loadCredits: (_) async {
                requests++;
                return const [
                  ArtistCredit(
                    id: 'anilist:staff:1',
                    name: 'Pessoa Um',
                    role: ArtistRole.voiceActor,
                    character: 'Heroína',
                    language: 'Português',
                  ),
                  ArtistCredit(
                    id: 'anilist:staff:2',
                    name: 'Pessoa Dois',
                    role: ArtistRole.director,
                  ),
                ];
              },
            ),
          ),
        ),
      ),
    );
    expect(requests, 0);
    await tester.tap(find.text('Ver elenco'));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.text('Dubladores'), findsOneWidget);
    expect(find.text('Pessoa Um'), findsOneWidget);
    expect(find.text('Heroína · Português'), findsOneWidget);
    expect(find.text('Pessoa Dois'), findsOneWidget);
    await tester.tap(find.text('Ocultar'));
    await tester.pumpAndSettle();
    expect(find.text('Pessoa Um'), findsNothing);
    await tester.tap(find.text('Ver elenco'));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.text('Pessoa Um'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('credits failure has retry and empty state', (tester) async {
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkCreditsPanel(
            entry: MediaEntry(
              id: 'tmdb:movie:42',
              title: 'Filme',
              kind: MediaKind.film,
            ),
            loadCredits: (_) async {
              if (++requests == 1) throw StateError('Unavailable');
              return [];
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ver elenco'));
    await tester.pumpAndSettle();
    expect(find.text('Não foi possível carregar o elenco.'), findsOneWidget);
    await tester.tap(find.text('Tentar novamente'));
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(
      find.text('Nenhum crédito disponível para esta obra.'),
      findsOneWidget,
    );
  });

  testWidgets('artist card exposes optional favorite and open actions', (
    tester,
  ) async {
    var opened = 0, favorites = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 110,
            height: 200,
            child: ArtistCreditCard(
              credit: const ArtistCredit(
                id: 'tmdb:person:1',
                name: 'Pessoa',
                role: ArtistRole.actor,
                character: 'Personagem',
              ),
              onOpen: () => opened++,
              onFavorite: () => favorites++,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Favoritar artista'));
    await tester.pumpAndSettle();
    expect(favorites, 1);
    expect(opened, 0);
    await tester.tap(find.text('Pessoa'));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });

  testWidgets('expanding credits reveals them in the parent scroll view', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: [
                const SizedBox(height: 480),
                WorkCreditsPanel(
                  entry: MediaEntry(
                    id: 'tmdb:movie:42',
                    title: 'Filme',
                    kind: MediaKind.film,
                  ),
                  loadCredits: (_) async {
                    requests++;
                    return const [
                      ArtistCredit(
                        id: 'tmdb:person:1',
                        name: 'Pessoa Um',
                        role: ArtistRole.actor,
                      ),
                    ];
                  },
                ),
                const SizedBox(height: 300),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ver elenco'));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    expect(find.text('Pessoa Um').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Ocultar'));
    await tester.pumpAndSettle();
    expect(find.text('Elenco').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Ver elenco'));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(tester.takeException(), isNull);
  });
}
