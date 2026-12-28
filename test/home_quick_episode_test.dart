// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/episode_confirmation.dart';
import 'package:miauboxd/cloud_backup.dart' show cloudLocalOwnerKey, MiauCloud;
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_store.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/rating_stars.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'Home quick rating saves first episode despite refreshed entry and confirms it',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final entry = MediaEntry(
        id: 'manual:series:quick',
        title: 'Série de teste',
        kind: MediaKind.series,
        status: MediaStatus.active,
        total: 5,
      );
      final original = encodeLibrary([entry]);
      SharedPreferences.setMockInitialValues({
        LibraryStore.legacyKey: original,
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryScreen(prefs: prefs, initialEntries: [entry]),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byTooltip('Marcar progresso');
      final homeScroll = find
          .descendant(
            of: find.byKey(const PageStorageKey<int>(0)),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(button, 200, scrollable: homeScroll);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Como foi o episódio 1?'), findsOneWidget);
      final rating = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(RatingStars),
      );
      tester.widget<RatingStars>(rating).onChanged!(4.5);
      await tester.pump();

      // Simulate a list refresh replacing the object while the modal is open.
      // Its account, local identity, progress and history are unchanged.
      final dynamic state = tester.state(find.byType(LibraryScreen));
      final items = state.items as List<MediaEntry>;
      final refreshed = MediaEntry.fromJson({
        ...items.single.toJson(),
        'synopsis': 'Sinopse recebida durante a avaliação.',
      });
      items[0] = refreshed;
      await tester.tap(find.text('Salvar'));
      // Observe the confirmation animation before its 800ms timeout.
      for (
        var i = 0;
        i < 12 && find.byType(EpisodeConfirmation).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(find.byType(EpisodeConfirmation), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      final saved = decodeLibrary(prefs.getString(LibraryStore.legacyKey)!)
          .single;
      expect(saved.progress, 1);
      expect(saved.watchedEpisodes, {1});
      expect(saved.history, hasLength(1));
      expect(saved.history.single.episode, 1);
      expect(saved.subRatings['episode:1'], 4.5);
      expect(saved.synopsis, refreshed.synopsis);
      expect(find.text('Episódio assistido!'), findsOneWidget);

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Como foi o episódio 2?'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final afterCancel = decodeLibrary(
        prefs.getString(LibraryStore.legacyKey)!,
      ).single;
      expect(afterCancel.toJson(), saved.toJson());
      expect(tester.takeException(), isNull);
    },
  );
  for (final switchAccount in [false, true]) {
    testWidgets(
      'Home animation does not overwrite a replaced list (account switch: $switchAccount)',
      (tester) async {
        tester.view.physicalSize = const Size(430, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final revision = MiauCloud.localAccountRevision.value;
        final entry = MediaEntry(
          id: 'manual:series:snack',
          title: 'Série inicial',
          kind: MediaKind.series,
          status: MediaStatus.active,
          total: 5,
          source: 'tmdb',
          sourceUrl: 'https://www.themoviedb.org/tv/123',
          externalIds: const ['tmdb:tv:123'],
        );
        SharedPreferences.setMockInitialValues({
          LibraryStore.legacyKey: encodeLibrary([entry]),
          'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
          'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
        });
        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          MaterialApp(
            home: LibraryScreen(prefs: prefs, initialEntries: [entry]),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.byTooltip('Marcar progresso');
        final homeScroll = find
            .descendant(
              of: find.byKey(const PageStorageKey<int>(0)),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(button, 200, scrollable: homeScroll);
        await tester.tap(button);
        await tester.pumpAndSettle();
        final rating = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(RatingStars),
        );
        tester.widget<RatingStars>(rating).onChanged!(4.5);
        await tester.pump();
        final reviewButton = find.text('Resenhar');
        expect(reviewButton, findsOneWidget);
        await tester.tap(reviewButton);
        for (
          var i = 0;
          i < 12 && find.byType(EpisodeConfirmation).evaluate().isEmpty;
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 30));
        }
        expect(find.byType(EpisodeConfirmation), findsOneWidget);
        final committed = prefs.getString(LibraryStore.legacyKey)!;
        expect(decodeLibrary(committed).single.history, hasLength(1));
        final dynamic state = tester.state(find.byType(LibraryScreen));
        final items = state.items as List<MediaEntry>;
        final newer = MediaEntry(
          id: entry.id,
          kind: MediaKind.series,
          title: 'Nova ficha',
          status: MediaStatus.active,
          total: 5,
          progress: 3,
        );
        items[0] = newer;
        if (switchAccount) {
          await prefs.setString(cloudLocalOwnerKey, 'synthetic-new-owner');
          MiauCloud.localAccountRevision.value = revision + 1;
        }
        await tester.pump(const Duration(milliseconds: 900));
        await tester.pumpAndSettle();
        expect(items.single.toJson(), newer.toJson());
        expect(prefs.getString(LibraryStore.legacyKey), committed);
        expect(find.byType(EpisodeConfirmation), findsNothing);
        expect(find.text('Episódio assistido!'), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        if (switchAccount) MiauCloud.localAccountRevision.value = revision;
      },
    );
  }
}
