import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/artist_search_results.dart';
import 'package:miauboxd/discover_section_heading.dart';
import 'package:miauboxd/social_search_results.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('work, user and artist preview headings align at 320dp and 2x',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const term = 'Pessoa fictícia';
      ArtistSearchMemo.store('false:$term', [], 1, false);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const DiscoverSectionHeading('Filmes — resultados'),
                  SocialSearchResults(
                    query: term,
                    preview: true,
                    clientFactory: () => MockClient((_) async => http.Response('', 500)),
                  ),
                  const ArtistSearchResults(query: term, preview: true),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final workStyle = tester.widget<Text>(find.text('Filmes — resultados')).style;
      for (final label in ['Filmes — resultados', 'Usuários', 'Artistas']) {
        final heading = find.widgetWithText(DiscoverSectionHeading, label);
        final title = find.text(label);
        expect(heading, findsOneWidget);
        expect(tester.widget<Text>(title).style, workStyle);
        expect(tester.getTopLeft(title).dy - tester.getTopLeft(heading).dy, 16);
        expect(MediaQuery.textScalerOf(tester.element(title)).scale(16), 32);
      }
      expect(find.text('Nenhum artista encontrado.'), findsOneWidget);
      expect(find.text('Entre na Conta Miau para buscar usuários'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Dedicated tabs keep their existing body, not a duplicate preview heading.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SocialSearchResults(
                  query: term,
                  clientFactory: () => MockClient((_) async => http.Response('', 500)),
                ),
                const ArtistSearchResults(query: term),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DiscoverSectionHeading), findsNothing);
      expect(find.text('Nenhum artista encontrado.'), findsOneWidget);
      expect(find.text('Entre na Conta Miau para buscar usuários'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
