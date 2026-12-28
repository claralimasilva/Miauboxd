import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/episode_confirmation.dart';
import 'package:miauboxd/episode_preview.dart';
import 'package:miauboxd/cloud_backup.dart' show cloudLocalOwnerKey, MiauCloud;
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_store.dart';
import 'package:miauboxd/local_review_media.dart';
import 'package:miauboxd/social_attachment_picker.dart';
import 'package:miauboxd/social_media_widgets.dart';
import 'package:miauboxd/social_review_widgets.dart';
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

  testWidgets(
    'Home quick review sends a private attachment to the local writer',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final entry = MediaEntry(
        id: 'tvmaze:123',
        title: 'Série local',
        source: 'TVmaze',
        kind: MediaKind.series,
        status: MediaStatus.active,
        total: 5,
      );
      SharedPreferences.setMockInitialValues({
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final store = _QuickMediaStore(entry);
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryScreen(
            prefs: prefs,
            store: store,
            initialEntries: [entry],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final button = find.byTooltip('Marcar progresso');
      await tester.scrollUntilVisible(
        button,
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const PageStorageKey<int>(0)),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      final stars = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(RatingStars),
      );
      tester.widget<RatingStars>(stars).onChanged!(4.5);
      await tester.pump();
      await tester.tap(find.text('Resenhar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.pumpAndSettle();
      final visibility = find.byType(ReviewVisibilityButton);
      expect(visibility, findsOneWidget);
      tester.widget<ReviewVisibilityButton>(visibility).onChanged!(true);
      await tester.pumpAndSettle();
      final clip = find.byType(SocialMediaClip);
      expect(clip, findsOneWidget);
      final draft = SocialAttachmentDraft(
        base64Decode(
          'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
        ),
        'image/gif',
      );
      tester.widget<SocialMediaClip>(clip).onChanged(draft);
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Resenha rápida privada',
      );
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Salvar resenha');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(store.saved.watchedEpisodes, {1});
      expect(store.saved.history, hasLength(1));
      expect(store.saved.subRatings['episode:1'], 4.5);
      expect(store.saved.subReviews['episode:1'], 'Resenha rápida privada');
      expect(store.saved.privateEpisodeReviews, {1});
      expect(store.change?.episode, 1);
      expect(store.change?.owner, 'offline');
      expect(store.change?.action, LocalReviewMediaAction.replace);
      expect(store.change?.draft, same(draft));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('episode details save stars on Back without duplicate controls', (
    tester,
  ) async {
    final entry = MediaEntry(
      id: 'tvmaze:123',
      title: 'Série',
      kind: MediaKind.series,
      status: MediaStatus.active,
      total: 2,
      progress: 1,
      watchedEpisodes: {1},
    );
    double? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openEpisodeDetails(
                context,
                entry,
                Future.value(const EpisodeInfo('T1 E1', 'Episódio', '')),
                initialEpisode: 1,
                onReaction: (_, rating, _, _, _) async {
                  saved = rating;
                  return true;
                },
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Salvar avaliação'), findsNothing);
    expect(find.byType(ReviewVisibilityButton), findsNothing);
    tester.widget<RatingStars>(find.byType(RatingStars)).onChanged!(4.5);
    await tester.pump();
    expect(saved, isNull);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(saved, 4.5);
    expect(find.byType(EpisodeDetailsCard), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _QuickMediaStore implements LibraryStore {
  _QuickMediaStore(this.saved);
  MediaEntry saved;
  LocalReviewMediaChange? change;
  LocalReviewMedia? attachment;

  @override
  Future<bool> saveEntry(
    MediaEntry entry, {
    LocalReviewMediaChange? media,
    MediaEntry? previous,
  }) async {
    if (media != null) {
      if (!media.current()) return false;
      change = media;
      if (media.action == LocalReviewMediaAction.replace) {
        attachment = LocalReviewMedia('token', media.draft!);
      }
    }
    saved = MediaEntry.fromJson(entry.toJson());
    return true;
  }

  @override
  Future<List<MediaEntry>> read() async => [saved];

  @override
  Future<LocalReviewMediaSnapshot> readLocalReviewMedia(
    MediaEntry entry,
    int episode,
    String owner,
    bool Function() current,
  ) async {
    if (!current()) throw StateError('Conta alterada');
    return LocalReviewMediaSnapshot(
      'work-incarnation',
      'review-hash',
      attachment,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
