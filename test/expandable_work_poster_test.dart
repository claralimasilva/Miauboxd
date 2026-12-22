import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/library.dart';

void main() {
  testWidgets(
    'cover viewer reuses provider and preserves underlying draft and scroll',
    (tester) async {
      final provider = MemoryImage(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aS9sAAAAASUVORK5CYII=',
        ),
      );
      final scroll = ScrollController();
      final draft = TextEditingController(text: 'Rascunho');
      addTearDown(scroll.dispose);
      addTearDown(draft.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  TextField(controller: draft),
                  const SizedBox(height: 220),
                  ExpandableWorkPoster(
                    url: '',
                    kind: MediaKind.film,
                    title: 'Filme',
                    imageProvider: provider,
                  ),
                  const SizedBox(height: 800),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      scroll.jumpTo(140);
      await tester.pump();
      final offset = scroll.offset;
      final thumbnail = find.byKey(const ValueKey('expand-work-poster'));
      await tester.tap(thumbnail);
      await tester.pumpAndSettle();
      final expanded = find.byKey(const ValueKey('expanded-work-poster'));
      expect(expanded, findsOneWidget);
      final image = tester.widget<Image>(
        find.descendant(of: expanded, matching: find.byType(Image)),
      );
      expect(identical(image.image, provider), isTrue);
      expect(image.fit, BoxFit.contain);
      await tester.tap(expanded);
      await tester.pumpAndSettle();
      expect(expanded, findsNothing);
      expect(scroll.offset, offset);
      expect(draft.text, 'Rascunho');
      await tester.tap(thumbnail);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(expanded, findsNothing);
      expect(scroll.offset, offset);
      await tester.tap(thumbnail);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(expanded, findsNothing);
      expect(draft.text, 'Rascunho');
    },
  );

  testWidgets('missing cover stays a noninteractive placeholder', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ExpandableWorkPoster(
            url: '',
            kind: MediaKind.anime,
            title: 'Anime',
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('expand-work-poster')), findsNothing);
    expect(find.byType(MediaPoster), findsOneWidget);
  });

  testWidgets('editable placeholder opens enlarged cover and pencil beside X', (
    tester,
  ) async {
    var edits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ExpandableWorkPoster(
              url: '',
              kind: MediaKind.book,
              title: 'Livro sem capa',
              onEdit: () => edits++,
            ),
          ),
        ),
      ),
    );
    final preview = find.byKey(const ValueKey('expand-work-poster'));
    expect(preview, findsOneWidget);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    final edit = find.byTooltip('Editar capa');
    final close = find.byTooltip('Fechar capa ampliada');
    expect(edit, findsOneWidget);
    expect(close, findsOneWidget);
    expect(tester.getCenter(edit).dy, tester.getCenter(close).dy);
    expect(tester.getCenter(edit).dx, lessThan(tester.getCenter(close).dx));
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(edits, 1);
    expect(find.byKey(const ValueKey('expanded-work-poster')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('account change hides a private local cover already enlarged', (
    tester,
  ) async {
    final scope = ValueNotifier(0);
    final provider = MemoryImage(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGP4DwQACfsD/fteaysAAAAASUVORK5CYII=',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ExpandableWorkPoster(
            url: '',
            kind: MediaKind.book,
            title: 'Capa privada',
            imageProvider: provider,
            scopeRevision: scope,
            onEdit: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('expand-work-poster')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('expanded-work-poster')), findsOneWidget);
    scope.value++;
    await tester.pumpAndSettle();
    expect(find.text('A Conta Miau mudou.'), findsOneWidget);
    expect(find.byKey(const ValueKey('expanded-work-poster')), findsNothing);
    expect(find.byTooltip('Editar capa'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    scope.dispose();
  });
}
