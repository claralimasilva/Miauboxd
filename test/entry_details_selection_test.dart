// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/discover_hidden.dart';
import 'package:miauboxd/catalog_screen.dart' show discoverCardSpacing;
import 'package:miauboxd/main.dart';
import "package:miauboxd/rating_stars.dart";

Finder posterButton(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Nunito',
    )..addFont(rootBundle.load('assets/fonts/Nunito.ttf'))).load();
  });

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
      final button = posterButton('Adicionar à coleção');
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

  testWidgets('holding a poster action shows its label without activating it', (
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
    final favorite = posterButton('Adicionar aos favoritos');
    await tester.longPress(favorite);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Adicionar aos favoritos'), findsOneWidget);
    expect(writes, 0);
    expect(tester.widget<IconButton>(favorite).isSelected, isFalse);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.tap(favorite);
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(posterButton('Remover dos favoritos'), findsOneWidget);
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
    await tester.tap(find.byTooltip('Adicionar aos favoritos'));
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
    final community = posterButton('Avaliações da comunidade');
    expect(community, findsOneWidget);
    final add = posterButton(
      'Adicionar a ${statusLabel(MediaKind.film, MediaStatus.planned)}',
    );
    final first = tester.getRect(add);
    final share = posterButton('Compartilhar obra');
    final last = tester.getRect(share);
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
    expect(
      (tester.widget<IconButton>(community).icon as Icon).icon,
      Icons.article_outlined,
    );
    expect(
      tester.getBottomLeft(community).dy,
      lessThan(tester.getTopLeft(status).dy),
    );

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

  testWidgets('Discover visibility is a poster icon and reflects changes', (
    tester,
  ) async {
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
    final hide = posterButton('Não mostrar no Descobrir');
    final share = find.byTooltip('Compartilhar obra');
    expect(hide, findsOneWidget);
    expect(tester.getCenter(hide).dy, tester.getCenter(share).dy);
    expect(tester.getCenter(hide).dx, lessThan(tester.getCenter(share).dx));
    final community = posterButton('Avaliações da comunidade');
    final favorite = posterButton('Adicionar aos favoritos');
    expect(
      tester.getCenter(favorite).dx,
      lessThan(tester.getCenter(community).dx),
    );
    expect(tester.getCenter(community).dx, lessThan(tester.getCenter(hide).dx));
    expect(
      (tester.widget<IconButton>(hide).icon as Icon).icon,
      Icons.visibility_off_outlined,
    );
    await hideDiscoverWork(prefs, entry);
    await tester.pumpAndSettle();
    final show = posterButton('Mostrar no Descobrir');
    expect(show, findsOneWidget);
    expect(
      (tester.widget<IconButton>(show).icon as Icon).icon,
      Icons.visibility_outlined,
    );
  });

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
        'Adicionar aos favoritos',
        'Compartilhar obra',
      ]) {
        final button = tester.widget<IconButton>(posterButton(tooltip));
        expect(button.style!.backgroundColor!.resolve({}), colors.primary);
        expect(button.style!.foregroundColor!.resolve({}), colors.onPrimary);
      }
      await tester.tap(find.byTooltip('Adicionar aos favoritos'));
      await tester.pumpAndSettle();
      final favorite = tester.widget<IconButton>(
        posterButton('Remover dos favoritos'),
      );
      expect(favorite.isSelected, isTrue);
      expect(
        favorite.style!.foregroundColor!.resolve({WidgetState.selected}),
        colors.onPrimary,
      );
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
      final favorite = find.byTooltip('Adicionar aos favoritos');
      final share = find.byTooltip('Compartilhar obra');
      final poster = find.byKey(const ValueKey('entry-details-poster'));
      expect(
        tester.getTopLeft(add).dy,
        greaterThan(tester.getBottomLeft(poster).dy),
      );
      expect(tester.getCenter(add).dy, tester.getCenter(favorite).dy);
      expect(tester.getCenter(favorite).dy, tester.getCenter(share).dy);
      expect(tester.getCenter(add).dx, lessThan(tester.getCenter(favorite).dx));
      expect(
        tester.getCenter(favorite).dx,
        lessThan(tester.getCenter(share).dx),
      );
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
      await tester.tap(find.byTooltip('Adicionar aos favoritos'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Remover dos favoritos'), findsOneWidget);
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
      Finder action(String label) => find
          .ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate(
              (widget) => widget is OutlinedButton,
            ),
          )
          .first;
      final together = action('Ler com amigos');
      final evaluation = action('Minha avaliação');
      await tester.ensureVisible(together);
      await tester.pumpAndSettle();
      expect(together, findsOneWidget);
      expect(evaluation, findsOneWidget);
      expect(tester.getSize(together).width, tester.getSize(evaluation).width);
      expect(
        tester.getTopLeft(evaluation).dy - tester.getBottomLeft(together).dy,
        greaterThanOrEqualTo(8),
      );
      expect(find.byType(RatingStars), findsNothing);
      expect(find.widgetWithText(TextField, 'Sinopse'), findsNothing);
      expect(find.text('Sinopse completa, somente leitura'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Autor(a)'), findsNothing);
      expect(find.widgetWithText(TextField, 'Título'), findsNothing);
      expect(find.widgetWithText(TextField, 'Páginas lidas'), findsNothing);
      final share = posterButton('Compartilhar obra');
      await tester.ensureVisible(share);
      await tester.tap(share);
      await tester.pumpAndSettle();
      expect(find.text('Compartilhar link'), findsOneWidget);
      expect(find.text('Compartilhar card'), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tester.ensureVisible(evaluation);
      await tester.tap(evaluation);
      await tester.pumpAndSettle();
      expect(find.byType(RatingStars), findsOneWidget);
      await tester.tap(find.text('Cancelar').last);
      await tester.pumpAndSettle();
      final details = find.text('Mais detalhes');
      await tester.ensureVisible(details);
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Autor(a)'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Título'), findsOneWidget);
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
}
