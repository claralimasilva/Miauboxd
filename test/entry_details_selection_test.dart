import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:miauboxd/discover_hidden.dart';
import 'package:miauboxd/catalog_screen.dart'
    show CatalogScreen, discoverCardSpacing;
import 'package:miauboxd/main.dart';
import "package:miauboxd/rating_stars.dart";

Finder posterButton(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

Finder menuTile(String label) => find.widgetWithText(ListTile, label);
Finder moreActions() => find.byKey(const ValueKey('entry-more-actions'));

Future<void> openPosterMenu(WidgetTester tester) async {
  if (posterButton('Recolher opções').evaluate().isNotEmpty) return;
  await tester.ensureVisible(moreActions());
  await tester.tap(moreActions());
  await tester.pumpAndSettle();
}

Future<void> closePosterMenu(WidgetTester tester) async {
  if (posterButton('Recolher opções').evaluate().isEmpty) return;
  await tester.ensureVisible(moreActions());
  await tester.tap(moreActions());
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Nunito',
    )..addFont(rootBundle.load('assets/fonts/Nunito.ttf'))).load();
  });

  for (final width in [360.0, 1100.0]) {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'completed book has a centered green check at $width ($brightness)',
        (tester) async {
          await tester.binding.setSurfaceSize(Size(width, 850));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Scaffold(
                body: EntryDialog(
                  kind: MediaKind.book,
                  entry: MediaEntry(
                    id: 'finished-book',
                    title: 'Livro lido',
                    kind: MediaKind.book,
                    status: MediaStatus.completed,
                  ),
                  isSaved: true,
                  onDelete: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final check = posterButton('Remover obra da biblioteca');
          final color = tester.widget<IconButton>(check).style!.foregroundColor;
          expect(
            color!.resolve({}),
            brightness == Brightness.dark
                ? Colors.greenAccent.shade200
                : Colors.green.shade800,
          );
          final poster = tester.getRect(
            find.byKey(const ValueKey('entry-details-poster')),
          );
          final first = tester.getRect(check);
          final last = tester.getRect(moreActions());
          expect((first.left + last.right) / 2, closeTo(poster.center.dx, 1));
          expect(first.center.dy, closeTo(last.center.dy, 1));
          expect(first.top, greaterThanOrEqualTo(poster.bottom));
          expect(first.top - poster.bottom, lessThan(32));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'work collection popup lists saved collections and supports creating a new one',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,

        'media_collections_v1': '[{"id":"c","title":"Minha coleção","ids":[]}]',
      });
      final entry = MediaEntry(
        id: 'manual-film',
        title: 'Filme',
        kind: MediaKind.film,
      );
      final calls = <(String?, String?)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntryDialog(
              kind: MediaKind.film,
              entry: entry,
              isSaved: true,
              onAddArtistCollection: (works, id, name) async {
                expect(works.single.id, entry.id);
                calls.add((id, name));
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openPosterMenu(tester);
      final button = menuTile('Adicionar à coleção');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Minha coleção'), findsOneWidget);
      expect(find.text('Criar nova coleção'), findsOneWidget);
      await tester.tap(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.text('Cancelar'),
            )
            .last,
      );
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Minha coleção'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Adicionar'));
      await tester.pumpAndSettle();
      expect(calls, [('c', null)]);
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Criar nova coleção'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Nome da coleção'),
        'Nova',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Adicionar'));
      await tester.pumpAndSettle();
      expect(calls, [('c', null), (null, 'Nova')]);
      expect(find.byType(EntryDialog), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets('critics open from the work menu without the social feed', (
    tester,
  ) async {
    final entry = MediaEntry(
      id: 'manual-critics-book',
      title: 'Livro local',
      kind: MediaKind.book,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntryDialog(kind: MediaKind.book, entry: entry, isSaved: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(menuTile('Avaliações da crítica'), findsNothing);
    await openPosterMenu(tester);
    final critics = menuTile('Avaliações da crítica');
    expect(critics, findsOneWidget);
    await tester.ensureVisible(critics);
    await tester.tap(critics);
    await tester.pumpAndSettle();
    expect(find.text('Avaliações da crítica'), findsOneWidget);
    expect(find.text('Crítica especializada'), findsOneWidget);
    expect(find.text('Comunidades externas'), findsOneWidget);
    expect(find.text('Nenhuma avaliação externa disponível.'), findsOneWidget);
    expect(find.text('Entre na Conta Miau'), findsNothing);
    expect(find.text('Resenhas'), findsNothing);
    expect(find.text('Publicações'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(critics, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'manual work with exact TMDB identity exposes a closed similar drawer',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntryDialog(
              kind: MediaKind.film,
              entry: MediaEntry(
                id: 'manual-film',
                title: 'Filme local',
                kind: MediaKind.film,
                externalIds: const ['tmdb:movie:42'],
              ),
              isSaved: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Elenco'), findsNothing);
      expect(find.text('Obras similares'), findsOneWidget);
      expect(find.text('Ver similares'), findsOneWidget);
      expect(find.text('Ocultar similares'), findsNothing);
      expect(find.bySemanticsLabel('Carregando obras similares'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('poster menu long press does not activate any action', (
    tester,
  ) async {
    var writes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntryDialog(
            kind: MediaKind.film,
            entry: MediaEntry(
              id: 'tooltip-film',
              title: 'Filme',
              kind: MediaKind.film,
            ),
            isSaved: true,
            onSavePosterAction: (previous, next) async {
              writes++;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(menuTile('Adicionar aos favoritos'), findsNothing);
    await tester.longPress(moreActions());
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Mais opções'), findsOneWidget);
    expect(writes, 0);
    expect(menuTile('Adicionar aos favoritos'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await openPosterMenu(tester);
    final favorite = menuTile('Adicionar aos favoritos');
    await tester.ensureVisible(favorite);
    await tester.tap(favorite);
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(menuTile('Remover dos favoritos'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
    'saved details use a compact one-row footer and preserve private review',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      MediaEntry? saved;
      var deletions = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Nunito'),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  saved = await showDialog<MediaEntry>(
                    context: context,
                    builder: (_) => EntryDialog(
                      kind: MediaKind.game,
                      entry: MediaEntry(
                        id: 'private-game',
                        title: 'Jogo',
                        kind: MediaKind.game,
                        status: MediaStatus.paused,
                        rating: 4,
                        review: 'Minha resenha privada',
                        privateReview: true,
                      ),
                      isSaved: true,
                      onDelete: () async {
                        deletions++;
                      },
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
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final delete = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Excluir obra',
      );
      final cancel = find.widgetWithText(TextButton, 'Cancelar');
      final save = find.widgetWithText(FilledButton, 'Salvar');
      expect(delete, findsOneWidget);
      expect(
        tester.widget<IconButton>(delete).style!.foregroundColor!.resolve({}),
        const Color(0xFFFF6B6B),
      );
      expect(tester.getSize(delete).width, greaterThanOrEqualTo(48));
      expect(
        tester.getCenter(delete).dy,
        closeTo(tester.getCenter(cancel).dy, 1),
      );
      expect(
        tester.getCenter(cancel).dy,
        closeTo(tester.getCenter(save).dy, 1),
      );
      expect(
        tester.getRect(save).left - tester.getRect(cancel).right,
        closeTo(discoverCardSpacing, 0.01),
      );
      expect(
        tester.getRect(cancel).left - tester.getRect(delete).right,
        greaterThan(discoverCardSpacing),
      );
      expect(find.byTooltip('Visibilidade: privada'), findsNothing);
      expect(find.byTooltip('Visibilidade: pública'), findsNothing);
      await tester.tap(delete);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Excluir obra?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancelar').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(deletions, 0);
      await tester.tap(save);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(saved?.privateReview, isTrue);
      expect(saved?.review, 'Minha resenha privada');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('book accepts exactly 74 percent without a page number', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 1050));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    MediaEntry? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                saved = await showDialog<MediaEntry>(
                  context: context,
                  builder: (_) => EntryDialog(
                    kind: MediaKind.book,
                    entry: MediaEntry(
                      id: 'reading-percent-74',
                      title: 'Livro de teste',
                      kind: MediaKind.book,
                      status: MediaStatus.active,
                      total: 320,
                    ),
                    isSaved: true,
                  ),
                );
              },
              child: const Text('Abrir livro'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir livro'));
    await tester.pumpAndSettle();
    final percent = find.widgetWithText(TextField, 'Progresso de leitura (%)');
    await tester.ensureVisible(percent);
    await tester.enterText(percent, '74');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
    await tester.pumpAndSettle();
    expect(saved?.bookProgressPercent, 74);
    expect(saved?.progress, 0);
    expect(saved?.total, 320);
    expect(saved?.status, MediaStatus.active);
    expect(tester.takeException(), isNull);
  });

  testWidgets('work footer wraps safely at a large text size', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    tester.platformDispatcher.textScaleFactorTestValue = 2.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var deletions = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Nunito'),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<MediaEntry>(
                context: context,
                builder: (_) => EntryDialog(
                  kind: MediaKind.film,
                  entry: MediaEntry(
                    id: 'footer-testo-grande',
                    title: 'Duna: Parte Três',
                    kind: MediaKind.film,
                    status: MediaStatus.planned,
                  ),
                  isSaved: true,
                  onDelete: () => deletions++,
                ),
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final delete = find.byTooltip('Excluir obra');
    final cancel = find.widgetWithText(TextButton, 'Cancelar');
    final save = find.widgetWithText(FilledButton, 'Salvar');
    for (final action in [delete, cancel, save]) {
      expect(action.hitTestable(), findsOneWidget);
      expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
    }
    expect(
      tester.getRect(cancel).right,
      closeTo(tester.getRect(save).right, 1),
    );
    expect(
      tester.getRect(cancel).bottom + discoverCardSpacing,
      closeTo(tester.getRect(save).top, 1),
    );
    expect(tester.getRect(delete).right, lessThan(tester.getRect(save).left));
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.byType(EntryDialog), findsNothing);
    expect(deletions, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('source is a working compact link in Mais detalhes', (
    tester,
  ) async {
    const url = 'https://www.themoviedb.org/movie/42';
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    final launches = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'launch') return false;
      launches.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntryDialog(
            kind: MediaKind.film,
            entry: MediaEntry(
              id: 'tmdb:movie:42',
              title: 'Filme',
              kind: MediaKind.film,
              source: 'TMDB',
              sourceUrl: url,
            ),
            isSaved: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final source = find.widgetWithText(TextButton, 'TMDB');
    final more = find.text('Mais detalhes');
    expect(more, findsOneWidget);
    expect(source, findsNothing);
    expect(find.text(url), findsNothing);
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(source, findsOneWidget);
    expect(
      find.descendant(
        of: source,
        matching: find.byIcon(Icons.open_in_new_rounded),
      ),
      findsOneWidget,
    );
    expect(tester.widget<TextButton>(source).onPressed, isNotNull);
    await tester.ensureVisible(source);
    await tester.tap(source);
    await tester.pumpAndSettle();
    expect(launches, [url]);
    expect(find.text(url), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('quick actions confirm above the card after successful writes', (
    tester,
  ) async {
    MediaEntry? committed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntryDialog(
            kind: MediaKind.film,
            entry: MediaEntry(
              id: 'feedback-film',
              title: 'Filme',
              kind: MediaKind.film,
            ),
            isSaved: false,
            onQuickAdd: (entry) async {
              committed = entry;
              return true;
            },
            onSavePosterAction: (previous, next) async {
              committed = next;
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byTooltip(
        'Adicionar a ${statusLabel(MediaKind.film, MediaStatus.planned)}',
      ),
    );
    await tester.pumpAndSettle();
    expect(committed?.status, MediaStatus.planned);
    expect(find.byType(EntryDialog), findsOneWidget);
    expect(find.text('Obra adicionada à biblioteca'), findsOneWidget);
    expect(find.byTooltip('Remover obra da biblioteca'), findsOneWidget);
    await openPosterMenu(tester);
    await tester.ensureVisible(menuTile('Adicionar aos favoritos'));
    await tester.tap(menuTile('Adicionar aos favoritos'));
    await tester.pumpAndSettle();
    expect(committed?.favorite, isTrue);
    expect(find.text('Adicionado aos favoritos'), findsOneWidget);
    expect(find.text('Obra adicionada à biblioteca'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const ValueKey('entry-action-feedback')), findsNothing);
  });

  testWidgets('compact details show release year and status before metadata', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntryDialog(
            kind: MediaKind.film,
            entry: MediaEntry(
              id: 'tmdb:movie:42',
              title: 'Filme',
              kind: MediaKind.film,
              releaseYear: '2026',
              externalRating: 'IMDb 7.4/10',
              synopsis: List.filled(50, 'Sinopse extensa.').join(' '),
            ),
            prefs: prefs,
            isSaved: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Filme (2026)'), findsOneWidget);
    final status = find.byType(MiauStatusSelector);
    expect(status.hitTestable(), findsOneWidget);
    final more = find.text('Mais detalhes');
    final imdb = find.text('IMDb 7.4/10');
    expect(more, findsOneWidget);
    expect(imdb, findsNothing);
    expect(
      tester.getBottomLeft(status).dy,
      lessThan(tester.getTopLeft(more).dy),
    );
    expect(menuTile('Avaliações da comunidade'), findsNothing);
    expect(menuTile('Compartilhar obra'), findsNothing);
    final add = posterButton(
      'Adicionar a ${statusLabel(MediaKind.film, MediaStatus.planned)}',
    );
    final first = tester.getRect(add);
    final last = tester.getRect(moreActions());
    final statusRect = tester.getRect(status);
    expect(first.left, greaterThanOrEqualTo(statusRect.left - 1));
    expect(last.right, lessThanOrEqualTo(statusRect.right + 1));
    expect((first.left + last.right) / 2, closeTo(statusRect.center.dx, 1));
    expect(first.center.dy, closeTo(last.center.dy, 1));
    expect(first.width, closeTo(last.width, 1));
    expect(first.width, greaterThanOrEqualTo(48));
    expect(first.width, lessThanOrEqualTo(50));
    final style = tester.widget<IconButton>(add).style!;
    expect(style.fixedSize!.resolve({}), const Size.square(40));
    expect(style.iconSize!.resolve({}), 22);
    final poster = find.byKey(const ValueKey('entry-details-poster'));
    expect(tester.getSize(poster).height, greaterThanOrEqualTo(200));
    await openPosterMenu(tester);
    final community = menuTile('Avaliações da comunidade');
    expect(community, findsOneWidget);
    expect(
      (tester.widget<ListTile>(community).leading as Icon).icon,
      Icons.article_outlined,
    );
    expect(menuTile('Compartilhar obra'), findsOneWidget);
    await closePosterMenu(tester);

    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(imdb, findsOneWidget);
    expect(
      tester.getBottomLeft(status).dy,
      lessThan(tester.getTopLeft(imdb).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Discover visibility is a named menu action and reflects changes',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final entry = MediaEntry(
        id: 'tmdb:movie:42',
        title: 'Filme',
        kind: MediaKind.film,
        source: 'TMDB',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntryDialog(
              kind: MediaKind.film,
              entry: entry,
              prefs: prefs,
              isSaved: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(menuTile('Ocultar obra'), findsNothing);
      await openPosterMenu(tester);
      final hide = menuTile('Ocultar obra');
      final share = menuTile('Compartilhar obra');
      expect(hide, findsOneWidget);
      expect(share, findsOneWidget);
      final community = menuTile('Avaliações da comunidade');
      final favorite = menuTile('Adicionar aos favoritos');
      expect(
        tester.getCenter(favorite).dy,
        lessThan(tester.getCenter(community).dy),
      );
      expect(
        tester.getCenter(community).dy,
        lessThan(tester.getCenter(hide).dy),
      );
      expect(
        (tester.widget<ListTile>(hide).leading as Icon).icon,
        Icons.visibility_off_outlined,
      );
      await hideDiscoverWork(prefs, entry);
      await tester.pumpAndSettle();
      final show = menuTile('Mostrar obra');
      expect(show, findsOneWidget);
      expect(
        (tester.widget<ListTile>(show).leading as Icon).icon,
        Icons.visibility_outlined,
      );
    },
  );

  testWidgets('poster actions use readable colors in both themes', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      final colors = ColorScheme.fromSeed(
        seedColor: const Color(0xFFECA5BF),
        brightness: brightness,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: colors),
          home: Scaffold(
            body: EntryDialog(
              key: ValueKey(brightness),
              kind: MediaKind.film,
              entry: MediaEntry(
                id: 'poster-actions',
                title: 'Filme',
                kind: MediaKind.film,
              ),
              isSaved: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final tooltip in [
        'Adicionar a ${statusLabel(MediaKind.film, MediaStatus.planned)}',
        'Mais opções',
      ]) {
        final button = tester.widget<IconButton>(posterButton(tooltip));
        expect(button.style!.backgroundColor!.resolve({}), colors.primary);
        expect(button.style!.foregroundColor!.resolve({}), colors.onPrimary);
      }
      await openPosterMenu(tester);
      await tester.ensureVisible(menuTile('Adicionar aos favoritos'));
      await tester.tap(menuTile('Adicionar aos favoritos'));
      await tester.pumpAndSettle();
      final favorite = tester.widget<ListTile>(
        menuTile('Remover dos favoritos'),
      );
      expect((favorite.leading as Icon).icon, Icons.favorite_rounded);
    }
  });

  testWidgets('quick add returns planned work without a second confirmation', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
    });
    FlutterSecureStorage.setMockInitialValues({});
    for (final kind in [MediaKind.film, MediaKind.game]) {
      MediaEntry? result;
      final entry = MediaEntry(
        id: 'quick-${kind.name}',
        title: 'Nova obra',
        kind: kind,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showDialog<MediaEntry>(
                    context: context,
                    builder: (_) =>
                        EntryDialog(kind: kind, entry: entry, isSaved: false),
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      // Wait for the route transition, not unrelated asynchronous catalog panels.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final add = find.byTooltip(
        'Adicionar a ${statusLabel(kind, MediaStatus.planned)}',
      );
      expect(add, findsOneWidget);
      final more = moreActions();
      final poster = find.byKey(const ValueKey('entry-details-poster'));
      expect(menuTile('Adicionar aos favoritos'), findsNothing);
      expect(menuTile('Compartilhar obra'), findsNothing);
      expect(
        tester.getTopLeft(add).dy,
        greaterThan(tester.getBottomLeft(poster).dy),
      );
      expect(tester.getCenter(add).dy, tester.getCenter(more).dy);
      expect(tester.getCenter(add).dx, lessThan(tester.getCenter(more).dx));
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(result?.status, MediaStatus.planned);
      expect(result?.id, entry.id);
      expect(find.byType(EntryDialog), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('finishing a planned film records a single watch', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    var entry = MediaEntry(
      id: 'planned-film',
      title: 'Filme da lista',
      kind: MediaKind.film,
      status: MediaStatus.planned,
      runtimeMinutes: 98,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final next = await showDialog<MediaEntry>(
                  context: context,
                  builder: (_) => EntryDialog(
                    kind: MediaKind.film,
                    entry: entry,
                    isSaved: true,
                  ),
                );
                if (next != null) entry = next;
              },
              child: const Text('Abrir ficha'),
            ),
          ),
        ),
      ),
    );

    Future<void> open() async {
      await tester.tap(find.text('Abrir ficha'));
      await tester.pumpAndSettle();
    }

    Future<void> save() async {
      final button = find.widgetWithText(FilledButton, 'Salvar');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await open();
    final selector = find.byType(MiauStatusSelector);
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    final watched = find.widgetWithText(
      ListTile,
      statusLabel(MediaKind.film, MediaStatus.completed),
    );
    await tester.ensureVisible(watched);
    await tester.tap(watched);
    await tester.pumpAndSettle();
    await save();
    expect(entry.status, MediaStatus.completed);
    expect(entry.history.single.label, 'Filme assistido');
    expect(entry.history.single.minutes, 98);
    await open();
    await save();
    expect(entry.history.single.label, 'Filme assistido');
  });

  testWidgets(
    'unsaved catalog work requires explicit status and shows poster favorite',
    (tester) async {
      final entry = MediaEntry(
        id: 'new-film',
        title: 'Novo filme',
        kind: MediaKind.film,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntryDialog(
              kind: MediaKind.film,
              entry: entry,
              isSaved: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Selecionar'), findsOneWidget);
      expect(find.byTooltip('Excluir obra'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Salvar'))
            .onPressed,
        isNull,
      );
      await openPosterMenu(tester);
      await tester.ensureVisible(menuTile('Adicionar aos favoritos'));
      await tester.tap(menuTile('Adicionar aos favoritos'));
      await tester.pumpAndSettle();
      expect(menuTile('Remover dos favoritos'), findsOneWidget);
      await tester.ensureVisible(find.text('Selecionar'));
      await tester.tap(find.text('Selecionar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quero assistir'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Salvar'))
            .onPressed,
        isNotNull,
      );
      expect(find.byTooltip('Excluir obra'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saved work retains its status and can be deleted from details with undo',
    (tester) async {
      final entry = MediaEntry(
        id: 'saved-film',
        title: 'Filme salvo',
        kind: MediaKind.film,
        status: MediaStatus.active,
      );
      SharedPreferences.setMockInitialValues({
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,

        'library_v1': encodeLibrary([entry]),
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(MiauboxdApp(prefs: prefs));
      await tester.pumpAndSettle();
      final cover = find.byWidgetPredicate(
        (widget) =>
            widget is Hero && widget.tag == 'library-cover:0:saved-film',
      );
      await tester.tap(cover);
      await tester.pumpAndSettle();
      expect(find.byType(EntryDialog), findsOneWidget);
      final added = tester.widget<IconButton>(
        posterButton('Remover obra da biblioteca'),
      );
      expect(added.onPressed, isNotNull);
      expect((added.icon as Icon).icon, Icons.check_rounded);
      expect(find.text('Selecionar'), findsNothing);
      expect(find.byTooltip('Excluir obra'), findsOneWidget);
      await tester.tap(posterButton('Remover obra da biblioteca'));
      await tester.pumpAndSettle();
      expect(find.text('Excluir obra?'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.ancestor(
            of: find.text('Excluir obra?'),
            matching: find.byType(AlertDialog),
          ),
          matching: find.text('Cancelar'),
        ),
      );
      await tester.pumpAndSettle();
      expect(decodeLibrary(prefs.getString('library_v1')!).single.id, entry.id);
      await tester.tap(posterButton('Remover obra da biblioteca'));
      await tester.pumpAndSettle();
      expect(find.text('Excluir obra?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
      await tester.pumpAndSettle();
      expect(decodeLibrary(prefs.getString('library_v1')!), isEmpty);
      await tester.tap(find.byTooltip('Desfazer'));
      await tester.pumpAndSettle();
      expect(decodeLibrary(prefs.getString('library_v1')!).single.id, entry.id);
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [320.0, 1100.0]) {
    testWidgets(
      'Archive feedback remains next to its work menu action ($width)',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = Size(width, 712);
        tester.platformDispatcher.textScaleFactorTestValue = width == 320
            ? 2
            : 1;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        // HTTP streamed responses and their timeout timers must share the
        // real asynchronous zone with the user gesture and mock completion.
        await tester.runAsync(() async {
          final metadata = Completer<http.Response>();
          final metadataRequested = Completer<void>();
          var searches = 0;
          var lookups = 0;

          await http.runWithClient(
            () async {
              await tester.pumpWidget(
                MaterialApp(
                  home: Scaffold(
                    body: EntryDialog(
                      kind: MediaKind.book,
                      entry: MediaEntry(
                        id: 'archive-menu-book',
                        title: 'Livro fictício',
                        bookAuthor: 'Autora fictícia',
                        kind: MediaKind.book,
                        status: MediaStatus.planned,
                      ),
                      isSaved: true,
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();
              final action = menuTile('Verificar no Internet Archive');
              expect(action, findsNothing);
              await openPosterMenu(tester);
              expect(tester.widget<ListTile>(action).enabled, isTrue);
              await tester.ensureVisible(action);
              await tester.tap(action);
              try {
                await metadataRequested.future.timeout(
                  const Duration(seconds: 5),
                );
              } on TimeoutException {
                await tester.pump();
                final texts = tester.widgetList<Text>(
                  find.descendant(
                    of: find.byKey(const ValueKey('archive-details-feedback')),
                    matching: find.byType(Text),
                  ),
                );
                fail(
                  'Archive metadata request missing: searches=$searches; '
                  'busy=${!tester.widget<ListTile>(action).enabled}; '
                  'feedback=${texts.map((text) => text.data).join(', ')}',
                );
              }
              await tester.pump(const Duration(milliseconds: 100));
              expect(searches, 1);
              final feedbackTexts = tester.widgetList<Text>(
                find.descendant(
                  of: find.byKey(const ValueKey('archive-details-feedback')),
                  matching: find.byType(Text),
                ),
              );
              expect(
                lookups,
                1,
                reason:
                    'Catalog match must reach the metadata lookup; '
                    'feedback: ${feedbackTexts.map((text) => text.data).join(', ')}',
              );
              expect(tester.widget<ListTile>(action).enabled, isFalse);
              expect(tester.widget<ListTile>(action).onTap, isNull);
              final feedback = find.byKey(
                const ValueKey('archive-details-feedback'),
              );
              expect(
                find.descendant(
                  of: feedback,
                  matching: find.byType(LinearProgressIndicator),
                ),
                findsOneWidget,
              );
              await tester.tap(action);
              await tester.pump();
              expect(searches, 1);
              expect(lookups, 1);

              metadata.complete(http.Response('{}', 404));
              final notice = find.textContaining(
                'Edição encontrada, mas sem EPUB de acesso aberto confirmado',
              );
              // The progress indicator animates until the mocked stream has
              // actually completed. Let real async callbacks finish first.
              for (
                var frame = 0;
                frame < 100 && notice.evaluate().isEmpty;
                frame++
              ) {
                await Future<void>.delayed(const Duration(milliseconds: 30));
                await tester.pump(const Duration(milliseconds: 30));
              }
              expect(notice, findsOneWidget);
              await tester.pumpAndSettle();
              expect(
                find.descendant(of: feedback, matching: notice),
                findsOneWidget,
              );
              expect(
                tester.getTopLeft(feedback).dy -
                    tester.getBottomLeft(action).dy,
                closeTo(0, 1),
              );
              expect(find.text('Abrir edição oficial'), findsOneWidget);
              expect(find.text('Baixar EPUB aberto'), findsNothing);
              expect(tester.widget<ListTile>(action).enabled, isTrue);
              await closePosterMenu(tester);
              expect(notice, findsNothing);
              await openPosterMenu(tester);
              expect(notice, findsOneWidget);
              expect(searches, 1);
              expect(lookups, 1);
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox.shrink());
            },
            () => MockClient((request) async {
              if (request.url.host != 'archive.org') {
                return http.Response('{}', 404);
              }
              if (request.url.path == '/advancedsearch.php') {
                searches++;
                return http.Response.bytes(
                  utf8.encode(
                    jsonEncode({
                      'response': {
                        'docs': [
                          {
                            'identifier': 'fixture',
                            'title': 'Livro fictício',
                            'creator': 'Autora fictícia',
                          },
                        ],
                      },
                    }),
                  ),
                  200,
                  headers: {'content-type': 'application/json; charset=utf-8'},
                );
              }
              expect(request.url.path, '/metadata/fixture');
              lookups++;
              if (!metadataRequested.isCompleted) metadataRequested.complete();
              return metadata.future;
            }),
          );
        });
      },
    );
  }

  testWidgets(
    'book details group actions and hide editable metadata and inactive progress',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntryDialog(
              kind: MediaKind.book,
              entry: MediaEntry(
                id: 'isbn:9780143127741',
                title: 'Livro de teste',
                bookAuthor: 'Autora fictícia',
                synopsis: 'Sinopse completa, somente leitura',
                kind: MediaKind.book,
                status: MediaStatus.active,
                total: 304,
                bookPercent: 72,
              ),
              isSaved: true,
              onOpenFriendsWork: (_, _) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final together = menuTile('Ler com amigos');
      final evaluation = menuTile('Minha avaliação');
      expect(together, findsNothing);
      expect(evaluation, findsNothing);
      expect(find.text('Anexar ebook'), findsOneWidget);
      expect(find.byType(RatingStars), findsNothing);
      expect(find.widgetWithText(TextField, 'Sinopse'), findsNothing);
      expect(find.text('Sinopse completa, somente leitura'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Autor(a)'), findsNothing);
      expect(find.widgetWithText(TextField, 'Título'), findsNothing);
      expect(find.widgetWithText(TextField, 'Páginas lidas'), findsNothing);
      expect(find.text('Verificar no Internet Archive'), findsNothing);
      await openPosterMenu(tester);
      expect(menuTile('Verificar no Internet Archive'), findsOneWidget);
      expect(together, findsOneWidget);
      expect(evaluation, findsOneWidget);
      final share = menuTile('Compartilhar obra');
      await tester.ensureVisible(share);
      await tester.tap(share);
      await tester.pumpAndSettle();
      expect(find.text('Compartilhar link'), findsOneWidget);
      expect(find.text('Compartilhar card'), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await openPosterMenu(tester);
      await tester.ensureVisible(evaluation);
      await tester.tap(evaluation);
      await tester.pumpAndSettle();
      expect(find.byType(RatingStars), findsOneWidget);
      await tester.tap(find.text('Cancelar').last);
      await tester.pumpAndSettle();
      await closePosterMenu(tester);
      expect(together, findsNothing);
      expect(evaluation, findsNothing);
      final details = find.text('Mais detalhes');
      await tester.ensureVisible(details);
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Autor(a)'), findsNothing);
      expect(find.widgetWithText(TextField, 'Título'), findsNothing);
      expect(find.byTooltip('Editar autor(a)'), findsOneWidget);
      expect(find.byTooltip('Editar título'), findsOneWidget);
      expect(find.byTooltip('Editar editora'), findsOneWidget);
      expect(
        find.byTooltip('Editar total de páginas da edição'),
        findsOneWidget,
      );
      final pages = find.widgetWithText(ChoiceChip, 'Páginas');
      await tester.ensureVisible(pages);
      await tester.tap(pages);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Páginas lidas'), findsOneWidget);
      expect(
        find.widgetWithText(TextField, 'Progresso de leitura (%)'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'imported book details show pencils and preserve identity and reading progress',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 1050));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      MediaEntry? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  saved = await showDialog<MediaEntry>(
                    context: context,
                    builder: (_) => EntryDialog(
                      kind: MediaKind.book,
                      entry: MediaEntry(
                        id: 'imported-book',
                        incarnationId: '30000000-0000-4000-8000-000000000042',
                        title: 'Livro original',
                        kind: MediaKind.book,
                        status: MediaStatus.active,
                        source: 'Google Books',
                        bookAuthor: 'Autor original',
                        bookPublisher: 'Editora original',
                        bookIsbn: '9780143127741',
                        bookPercent: 74,
                        total: 304,
                        bookImportDetails: const {'binding': 'Capa comum'},
                      ),
                      isSaved: true,
                    ),
                  );
                },
                child: const Text('Abrir livro'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir livro'));
      await tester.pumpAndSettle();
      expect(find.text('Dados importados do Papel Amassado'), findsNothing);
      expect(find.byTooltip('Editar título'), findsNothing);
      expect(find.widgetWithText(TextField, 'Título'), findsNothing);
      final details = find.text('Mais detalhes');
      await tester.ensureVisible(details);
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(find.text('Dados importados do Papel Amassado'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Título'), findsNothing);
      expect(find.widgetWithText(TextField, 'Editora'), findsNothing);

      Future<void> change(String label, String next) async {
        final pencil = find.byTooltip('Editar ${label.toLowerCase()}');
        await tester.ensureVisible(pencil);
        await tester.tap(pencil);
        await tester.pumpAndSettle();
        final field = find.widgetWithText(TextField, label);
        expect(field, findsOneWidget);
        await tester.enterText(field, next);
        await tester.tap(find.widgetWithText(FilledButton, 'Aplicar'));
        await tester.pumpAndSettle();
        expect(field, findsNothing);
      }

      await change('Título', 'Livro editado');
      await change('Autor(a)', 'Autora editada');
      await change('Editora', 'Nova editora');
      await change('Total de páginas da edição', '330');
      final epub = tester.widget<EpubDetailsActions>(
        find.byType(EpubDetailsActions),
      );
      expect(epub.title, 'Livro editado');
      expect(epub.archiveAuthor, 'Autora editada');
      expect(epub.showArchiveAction, isFalse);
      await openPosterMenu(tester);
      expect(menuTile('Verificar no Internet Archive'), findsOneWidget);
      await closePosterMenu(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
      await tester.pumpAndSettle();
      expect(saved?.id, 'imported-book');
      expect(saved?.incarnationId, '30000000-0000-4000-8000-000000000042');
      expect(saved?.title, 'Livro editado');
      expect(saved?.bookAuthor, 'Autora editada');
      expect(saved?.bookPublisher, 'Nova editora');
      expect(saved?.bookIsbn, '9780143127741');
      expect(saved?.total, 330);
      expect(saved?.bookProgressPercent, 74);
      expect(saved?.bookImportDetails['binding'], 'Capa comum');
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [390.0, 1200.0]) {
    testWidgets(
      'book cover placeholder edits through pencil and ebook is centered at $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        FlutterSecureStorage.setMockInitialValues({});
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EntryDialog(
                kind: MediaKind.book,
                entry: MediaEntry(
                  id: 'cover-edit-book',
                  title: 'Livro sem capa',
                  kind: MediaKind.book,
                  status: MediaStatus.planned,
                ),
                isSaved: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final epub = find.ancestor(
          of: find.text('Anexar ebook'),
          matching: find.byWidgetPredicate(
            (widget) => widget is OutlinedButton,
          ),
        );
        final cover = find.byKey(const ValueKey('entry-details-poster'));
        expect(epub, findsOneWidget);
        expect(
          tester.getCenter(epub).dx,
          closeTo(tester.getCenter(cover).dx, 1),
        );
        expect(find.text('Capa da galeria'), findsNothing);
        expect(find.text('Adicionar imagem'), findsNothing);
        final thumbnail = find.byKey(const ValueKey('expand-work-poster'));
        await tester.ensureVisible(thumbnail);
        await tester.tap(thumbnail);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Editar capa'));
        await tester.pumpAndSettle();
        expect(find.text('Buscar outra capa'), findsOneWidget);
        expect(find.text('Adicionar imagem'), findsOneWidget);
        expect(find.text('Remover capa da galeria'), findsNothing);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Adicionar imagem'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final source in {
    'public.kafka.com.br': 'BAU',
    'uploads.mangadex.org': 'MangaDex',
    'cdn.mangaupdates.com': 'MangaUpdates',
  }.entries) {
    testWidgets(
      'cover source ${source.value} is disclosed only inside details',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        FlutterSecureStorage.setMockInitialValues({});
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EntryDialog(
                kind: MediaKind.book,
                entry: MediaEntry(
                  id: 'attribution-book',
                  title: 'Livro',
                  kind: MediaKind.book,
                  poster: 'https://${source.key}/example.png',
                ),
                isSaved: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final attribution = find.text('Capa: ${source.value}');
        expect(attribution, findsNothing);
        final details = find.text('Mais detalhes');
        await tester.ensureVisible(details);
        await tester.tap(details);
        await tester.pumpAndSettle();
        expect(attribution, findsOneWidget);
        expect(find.text('https://${source.key}/example.png'), findsNothing);
      },
    );
  }

  for (final width in [390.0, 1200.0]) {
    testWidgets('metadata choices compact long synopsis at $width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      ({bool cover, bool summary})? selection;
      final synopsis = List.filled(
        50,
        'Uma longa sinopse de exemplo.',
      ).join(' ');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selection = await showDialog<({bool cover, bool summary})>(
                    context: context,
                    builder: (_) => BookMetadataUpdateDialog(
                      candidate: MediaEntry(
                        id: 'match',
                        title: 'Livro correspondente',
                        kind: MediaKind.book,
                        poster: 'https://example.com/cover.jpg',
                        synopsis: synopsis.replaceAll(' ', '&#xa0;'),
                      ),
                      coverAvailable: true,
                      summaryAvailable: true,
                      initialCover: false,
                      initialSummary: true,
                    ),
                  );
                },
                child: const Text('Atualizar'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Atualizar'));
      await tester.pumpAndSettle();
      final content = find.byKey(
        const ValueKey('book-metadata-update-content'),
      );
      expect(tester.getSize(content).width, lessThanOrEqualTo(520));
      expect(tester.widget<Text>(find.text(synopsis)).maxLines, 5);
      expect(find.text('Ler mais'), findsOneWidget);
      final preview =
          tester
                  .widget<Image>(
                    find.descendant(of: content, matching: find.byType(Image)),
                  )
                  .image
              as ResizeImage;
      expect(preview.height, (112 * tester.view.devicePixelRatio).round());
      expect(preview.width, isNull);
      final apply = find.widgetWithText(FilledButton, 'Aplicar seleção');
      expect(apply.hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('Ler mais'));
      await tester.tap(find.text('Ler mais'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text(synopsis)).maxLines, isNull);
      expect(apply.hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('Recolher'));
      await tester.tap(find.text('Recolher'));
      await tester.pumpAndSettle();
      final cover = find.widgetWithText(CheckboxListTile, 'Usar esta capa');
      final summary = find.widgetWithText(
        CheckboxListTile,
        'Usar esta sinopse',
      );
      await tester.ensureVisible(cover);
      await tester.tap(cover);
      await tester.pumpAndSettle();
      await tester.ensureVisible(summary);
      await tester.tap(summary);
      await tester.pumpAndSettle();
      await tester.tap(apply);
      await tester.pumpAndSettle();
      expect(selection, (cover: true, summary: false));
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [390.0, 1200.0]) {
    testWidgets('embedded matching has bounded search and close at $width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<MediaEntry>(
                  context: context,
                  builder: (_) => const Dialog(
                    insetPadding: EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 20,
                    ),
                    child: SizedBox(
                      width: 620,
                      height: 500,
                      child: CatalogScreen(
                        kind: MediaKind.book,
                        query: '',
                        matchMode: true,
                        embedded: true,
                      ),
                    ),
                  ),
                ),
                child: const Text('Encontrar'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Encontrar'));
      await tester.pumpAndSettle();
      final catalog = find.byType(CatalogScreen);
      expect(tester.getSize(catalog).width, lessThanOrEqualTo(620));
      expect(find.text('Encontrar correspondência'), findsOneWidget);
      expect(
        find.widgetWithText(TextField, 'Título da obra').hitTestable(),
        findsOneWidget,
      );
      expect(find.text('Pesquisar').hitTestable(), findsOneWidget);
      expect(
        find.text(
          'Escolha a obra correspondente ou volte para continuar manualmente.',
        ),
        findsNothing,
      );
      await tester.tap(find.byTooltip('Fechar'));
      await tester.pumpAndSettle();
      expect(catalog, findsNothing);
      expect(find.text('Encontrar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
