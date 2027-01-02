// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miau_travel_handoff.dart';
import 'package:miauboxd/travel_media_receiver.dart';

String code(String kind, {String title = 'A Viagem'}) => TravelHandoff(
  action: TravelHandoffAction.boxd,
  title: title,
  mediaKind: kind,
).encode();

void main() {
  test(
    'exact sender contract maps four media kinds without local identity',
    () {
      expect(TravelMediaHint.decode(code('book')).kind, MediaKind.book);
      expect(TravelMediaHint.decode(code('movie')).kind, MediaKind.film);
      expect(TravelMediaHint.decode(code('series')).kind, MediaKind.series);
      expect(TravelMediaHint.decode(code('anime')).kind, MediaKind.anime);
      expect(
        TravelMediaHint.decode(code('book', title: 'À beira-mar 🐾')).title,
        'À beira-mar 🐾',
      );
    },
  );

  test(
    'rejects extra identity, credentials, other targets and duplicate fields',
    () {
      final raw = code('book');
      for (final invalid in [
        raw.replaceFirst('"title":', '"id":"x","title":'),
        raw.replaceFirst('"title":', '"token":"x","title":'),
        raw.replaceFirst('"title":', '"title":"hidden","title":'),
        raw.replaceFirst('miauboxd', 'miau-duo'),
        raw.replaceFirst('travel-media-selection', 'plan'),
        raw.replaceFirst('"version":1', '"version":2'),
        raw.replaceFirst('"book"', '"game"'),
        ' $raw',
        'x' * 4097,
      ]) {
        expect(() => TravelMediaHint.decode(invalid), throwsFormatException);
      }
    },
  );

  test(
    'local title results are candidates of same media type preserving IDs',
    () {
      final a = MediaEntry(
        id: 'first',
        title: 'A Viagem',
        kind: MediaKind.book,
        review: 'privado',
      );
      final b = MediaEntry(
        id: 'second',
        title: 'A Viagem',
        kind: MediaKind.book,
        favorite: true,
      );
      final c = MediaEntry(id: 'film', title: 'A Viagem', kind: MediaKind.film);
      final hint = TravelMediaHint.decode(code('book'));
      final matches = hint.localMatches([a, b, c]);
      expect(matches.map((m) => m.id), ['first', 'second']);
      expect(identical(matches.first, a), isTrue);
      expect(a.review, 'privado');
      expect(b.favorite, isTrue);
    },
  );

  testWidgets(
    'preview requires explicit paste and confirmation at 320dp 2x dark',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      int clipboardReads = 0;
      TravelMediaHint? returned;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            clipboardReads++;
            return {'text': code('anime')};
          }
          return null;
        },
      );
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  returned = await showTravelMediaPreview(context);
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      expect(clipboardReads, 0);
      expect(returned, isNull);
      final paste = find.text('Colar código');
      await tester.ensureVisible(paste);
      await tester.tap(paste);
      await tester.pumpAndSettle();
      expect(clipboardReads, 1);
      expect(find.text('Anime'), findsOneWidget);
      expect(returned, isNull);
      final next = find.text('Procurar obra');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(returned?.kind, MediaKind.anime);
      expect(tester.takeException(), isNull);
    },
  );
}
