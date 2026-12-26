// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_notifications_page.dart';

MediaEntry book(String id, {String poster = ''}) => MediaEntry(
  id: id,
  title: 'Livro $id',
  kind: MediaKind.book,
  bookAuthor: 'Ana Silva',
  poster: poster,
  review: 'private review text',
);

const candidate = BookEdition(
  id: 'google:one',
  title: 'Livro A',
  author: 'Ana Silva',
  provider: 'Google Books',
  coverUrl: 'https://books.google.com/books/content?id=one',
);

const secondCandidate = BookEdition(
  id: 'google:two',
  title: 'Livro A',
  author: 'Ana Silva',
  provider: 'Google Books',
  coverUrl: 'https://books.google.com/books/content?id=two',
);

/// Decodes only what fits the preview, keeping the proportion of the cover.
void expectPreviewDecode(WidgetTester tester, Finder images, double height) {
  final widgets = tester.widgetList<Image>(images);
  expect(widgets, isNotEmpty);
  for (final image in widgets) {
    final resized = image.image as ResizeImage;
    expect(resized.height, (height * tester.view.devicePixelRatio).round());
    expect(resized.width, isNull);
  }
}

void main() {
  for (final (width, scale) in [(420.0, 1.0), (320.0, 2.0), (1100.0, 1.0)]) {
    testWidgets(
      'review actions stack centrally at width $width and scale $scale',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final queue = BookCoverReviewQueue()
          ..add(BookCoverReview(book('A'), []));
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: SocialNotificationsPage(
              user: null,
              coverReviews: queue,
              onChooseCover: (_, _) async => false,
              onSearchReviewedBook: (_, _) async => false,
              onPickCoverGallery: (_, _) async => false,
              onOpenCoverReview: (_) async => false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Capas sem reconhecimento'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'Livro A'));
        await tester.pumpAndSettle();
        final actions = [
          for (final label in [
            'Buscar capa e sinopse',
            'Adicionar imagem',
            'Abrir ficha do livro',
            'Ignorar sugestão',
          ])
            find.ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate((w) => w is OutlinedButton),
            ),
        ];
        final rects = [for (final action in actions) tester.getRect(action)];
        final center = tester.getRect(find.byType(PageView)).center.dx;
        for (var i = 0; i < rects.length; i++) {
          expect(rects[i].width, closeTo(rects.first.width, 0.1));
          expect(rects[i].center.dx, closeTo(center, 0.1));
          expect(rects[i].height, greaterThanOrEqualTo(48));
          if (scale == 1) {
            expect(rects[i].height, closeTo(rects.first.height, 0.1));
          }
          if (i > 0) {
            expect(rects[i].top - rects[i - 1].bottom, closeTo(8, 0.1));
          }
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        queue.dispose();
      },
    );
  }

  test('persists only minimal identity and verified options per owner', () {
    final queue = BookCoverReviewQueue();
    final a = book('A');
    final b = book('B', poster: candidate.coverUrl);
    queue.add(BookCoverReview(a, [candidate]));
    queue.recordUpdated(b);
    final raw = queue.serialize('owner-a');
    expect(raw, isNot(contains('private review text')));
    final restored = BookCoverReviewQueue();
    restored.restore(raw, 'owner-b', [a, b]);
    expect(restored.hasNotices, isFalse);
    restored.restore(raw, 'owner-a', [a, b]);
    expect(restored.rows.single.options.single.coverUrl, candidate.coverUrl);
    expect(restored.updated.single.id, 'B');
    restored.clear();
    expect(restored.hasNotices, isFalse);
    restored.restore(raw, 'owner-a', [
      book('A', poster: candidate.coverUrl),
      b,
    ]);
    expect(restored.rows, isEmpty); // Never replace existing/manual cover.
    queue.dispose();
    restored.dispose();
  });

  test(
    'cached candidate synopsis survives restoration without a new lookup',
    () {
      const edition = BookEdition(
        id: 'google:one',
        title: 'Livro A',
        author: 'Ana Silva',
        provider: 'Google Books',
        coverUrl: 'https://books.google.com/books/content?id=one',
        description: 'Um&#xa0;livro &amp; uma história.',
      );
      final a = book('A');
      final queue = BookCoverReviewQueue()..add(BookCoverReview(a, [edition]));
      final restored = BookCoverReviewQueue();
      restored.restore(queue.serialize('owner-a'), 'owner-a', [a]);
      expect(
        restored.rows.single.options.single.description,
        'Um livro & uma história.',
      );
      queue.dispose();
      restored.dispose();
    },
  );

  testWidgets(
    'unrecognized review can search directly and advances only after cover save',
    (tester) async {
      final queue = BookCoverReviewQueue()
        ..add(BookCoverReview(book('A'), []))
        ..add(BookCoverReview(book('B'), []));
      var accept = false;
      final calls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: SocialNotificationsPage(
            user: null,
            coverReviews: queue,
            onSearchReviewedBook: (context, row) async {
              calls.add(row.book.id);
              if (!accept) return false;
              queue.recordUpdated(
                book(row.book.id, poster: candidate.coverUrl),
              );
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Capas sem reconhecimento'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Livro A'));
      await tester.pumpAndSettle();
      expect(find.text('Buscar capa e sinopse'), findsOneWidget);
      await tester.tap(find.text('Buscar capa e sinopse'));
      await tester.pumpAndSettle();
      expect(queue.contains('A'), isTrue);
      expect(find.text('Livro 1 de 2'), findsOneWidget);
      accept = true;
      await tester.tap(find.text('Buscar capa e sinopse'));
      await tester.pumpAndSettle();
      expect(queue.updated.single.id, 'A');
      expect(find.text('Livro 2 de 2'), findsOneWidget);
      expect(calls, ['A', 'A']);
      await tester.pumpWidget(const SizedBox());
      queue.dispose();
    },
  );

  testWidgets('one grouped card per type opens a list', (tester) async {
    final queue = BookCoverReviewQueue()
      ..add(BookCoverReview(book('A'), [candidate, secondCandidate]))
      ..add(BookCoverReview(book('C'), []))
      ..add(BookCoverReview(book('E'), [candidate]))
      ..recordUpdated(book('B', poster: candidate.coverUrl))
      ..recordUpdated(book('D', poster: candidate.coverUrl));
    await tester.pumpWidget(
      MaterialApp(
        home: SocialNotificationsPage(
          user: null,
          coverReviews: queue,
          onChooseCover: (_, _) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Capas atualizadas'), findsOneWidget);
    expect(find.text('Capas para revisar'), findsOneWidget);
    expect(find.text('Capas sem reconhecimento'), findsOneWidget);
    expect(queue.ambiguous.single.book.id, 'A');
    expect(queue.unrecognized.map((row) => row.book.id), ['C', 'E']);
    expect(find.text('Livro A'), findsNothing);
    await tester.tap(find.text('Capas para revisar'));
    await tester.pumpAndSettle();
    expect(find.text('Livro A'), findsOneWidget);
    expect(find.text('Livro C'), findsNothing);
    expect(find.text('Livro E'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Capas sem reconhecimento'));
    await tester.pumpAndSettle();
    expect(find.text('Livro C'), findsOneWidget);
    expect(find.text('Livro E'), findsOneWidget);
    expect(find.text('Livro A'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Capas atualizadas'));
    await tester.pumpAndSettle();
    expect(find.text('Livro B'), findsOneWidget);
    expect(find.text('Livro D'), findsOneWidget);
    expectPreviewDecode(tester, find.byType(Image), 56);
    await tester.tap(find.text('Limpar resumo'));
    await tester.pumpAndSettle();
    expect(queue.updated, isEmpty);
    expect(queue.rows.length, 3);
    await tester.pumpWidget(const SizedBox());
    queue.dispose();
  });

  testWidgets('desktop cover navigation has arrows outside the review', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final queue = BookCoverReviewQueue()
      ..add(BookCoverReview(book('A'), [candidate, secondCandidate]))
      ..add(BookCoverReview(book('B'), [candidate, secondCandidate]));
    await tester.pumpWidget(
      MaterialApp(
        home: SocialNotificationsPage(user: null, coverReviews: queue),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Capas para revisar'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Livro A'));
    await tester.pumpAndSettle();
    expectPreviewDecode(tester, find.byType(Image), 144);
    final previous = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Livro anterior',
    );
    final next = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == 'Próximo livro',
    );
    final pages = tester.getRect(find.byType(PageView));
    expect(tester.getRect(previous).right, lessThanOrEqualTo(pages.left));
    expect(tester.getRect(next).left, greaterThanOrEqualTo(pages.right));
    expect(tester.widget<IconButton>(previous).onPressed, isNull);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('Livro 2 de 2'), findsOneWidget);
    expect(tester.widget<IconButton>(next).onPressed, isNull);
    await tester.tap(previous);
    await tester.pumpAndSettle();
    expect(find.text('Livro 1 de 2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    queue.dispose();
  });

  testWidgets(
    'cover sequence advances after verified save, swipes, and stays on cancellation',
    (tester) async {
      final queue = BookCoverReviewQueue()
        ..add(BookCoverReview(book('A'), [candidate, secondCandidate]))
        ..add(BookCoverReview(book('B'), [candidate, secondCandidate]))
        ..add(BookCoverReview(book('C'), [candidate, secondCandidate]));
      var accept = false;
      var manual = false;
      final calls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: SocialNotificationsPage(
            user: null,
            coverReviews: queue,
            onChooseCover: (row, edition) async {
              calls.add(row.book.id);
              if (!accept) return false;
              if (edition == null) {
                queue.remove(row.book.id);
              } else {
                queue.recordUpdated(
                  book(row.book.id, poster: edition.coverUrl),
                );
              }
              return true;
            },
            onOpenCoverReview: (row) async {
              if (!manual) return false;
              queue.recordUpdated(
                book(row.book.id, poster: secondCandidate.coverUrl),
              );
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Capas para revisar'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Livro A'));
      await tester.pumpAndSettle();
      expect(find.text('Livro 1 de 3'), findsOneWidget);
      final choice = find.text('Aceitar sugestão').hitTestable();
      expect(choice, findsNWidgets(2));
      await tester.tap(choice.first);
      await tester.pumpAndSettle();
      expect(find.text('Livro 1 de 3'), findsOneWidget);
      expect(queue.contains('A'), isTrue);
      expect(calls, ['A']);
      accept = true;
      await tester.tap(choice.first);
      await tester.pumpAndSettle();
      expect(find.text('Livro 2 de 3'), findsOneWidget);
      expect(queue.updated.single.id, 'A');
      expect(calls, ['A', 'A']);
      await tester.tap(find.byTooltip('Livro anterior'));
      await tester.pumpAndSettle();
      expect(find.text('Livro 1 de 3'), findsOneWidget);
      expect(find.text('Capa atualizada.'), findsOneWidget);
      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('Livro 2 de 3'), findsOneWidget);
      await tester.ensureVisible(find.text('Abrir ficha do livro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir ficha do livro'));
      await tester.pumpAndSettle();
      expect(find.text('Livro 2 de 3'), findsOneWidget);
      expect(queue.contains('B'), isTrue);
      manual = true;
      await tester.ensureVisible(find.text('Abrir ficha do livro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir ficha do livro'));
      await tester.pumpAndSettle();
      expect(find.text('Livro 3 de 3'), findsOneWidget);
      expect(queue.updated.map((entry) => entry.id), ['A', 'B']);
      await tester.scrollUntilVisible(
        find.text('Ignorar sugestão'),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      final ignore = find.text('Ignorar sugestão');
      await tester.ensureVisible(ignore);
      await tester.pumpAndSettle();
      expect(ignore.hitTestable(), findsOneWidget);
      await tester.tap(ignore.hitTestable());
      await tester.pumpAndSettle();
      expect(queue.rows, isEmpty);
      expect(find.text('Sugestões ignoradas.'), findsOneWidget);
      expect(find.text('Depois'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      queue.dispose();
    },
  );

  testWidgets(
    'unrecognized list supports manual picker cancellation and bulk ignores',
    (tester) async {
      final queue = BookCoverReviewQueue()
        ..add(BookCoverReview(book('C'), []))
        ..add(BookCoverReview(book('E'), [candidate]))
        ..add(BookCoverReview(book('F'), []))
        ..add(BookCoverReview(book('R'), [candidate, secondCandidate]));
      final ignored = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: SocialNotificationsPage(
            user: null,
            coverReviews: queue,
            onChooseCover: (row, edition) async {
              expect(edition, isNull);
              ignored.add(row.book.id);
              queue.remove(row.book.id);
              return true;
            },
            onOpenCoverReview: (_) async => false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Capas sem reconhecimento'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Livro C'));
      await tester.pumpAndSettle();
      expect(find.text('Livro 1 de 3'), findsOneWidget);
      expect(find.textContaining('Não houve correspondência'), findsNothing);
      await tester.ensureVisible(find.text('Abrir ficha do livro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abrir ficha do livro'));
      await tester.pumpAndSettle();
      expect(find.text('Livro 1 de 3'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ignorar sugestões de Livro C'));
      await tester.pumpAndSettle();
      expect(ignored, ['C']);
      final boxes = find.byType(Checkbox);
      expect(boxes, findsNWidgets(2));
      await tester.tap(boxes.at(0));
      await tester.pumpAndSettle();
      await tester.tap(boxes.at(1));
      await tester.pumpAndSettle();
      expect(queue.unrecognized.length, 2); // Selecting is never a deletion.
      await tester.tap(find.text('Ignorar selecionados (2)'));
      await tester.pumpAndSettle();
      expect(ignored, ['C', 'E', 'F']);
      expect(queue.unrecognized, isEmpty);
      expect(queue.ambiguous.single.book.id, 'R');
      expect(queue.updated, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      queue.dispose();
    },
  );

  testWidgets('account revision invalidates an open cover sequence', (
    tester,
  ) async {
    final queue = BookCoverReviewQueue()
      ..add(BookCoverReview(book('A'), [candidate, secondCandidate]));
    var writes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SocialNotificationsPage(
          user: null,
          coverReviews: queue,
          onChooseCover: (_, _) async {
            writes++;
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Capas para revisar'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Livro A'));
    await tester.pumpAndSettle();
    MiauCloud.localAccountRevision.value++;
    await tester.pumpAndSettle();
    expect(find.text('A Conta Miau mudou.'), findsOneWidget);
    expect(find.text('Ignorar sugestão'), findsNothing);
    expect(writes, 0);
    await tester.pumpWidget(const SizedBox());
    queue.dispose();
  });

  test(
    'local cover markers restore only private presence, not bytes or paths',
    () {
      final queue = BookCoverReviewQueue();
      final a = book('A');
      queue.recordUpdated(a, local: true);
      final json = queue.serialize('owner-a');
      expect(json, isNot(contains('private review text')));
      final restored = BookCoverReviewQueue();
      restored.restore(json, 'owner-b', [a]);
      expect(restored.hasNotices, isFalse);
      restored.restore(json, 'owner-a', [a]);
      expect(restored.isLocalUpdated('A'), isTrue);
      expect(restored.updated.single.poster, isEmpty);
      restored.reconcileLocalCovers({'A'}, [a]);
      expect(restored.isLocalUpdated('A'), isTrue);
      restored.reconcileLocalCovers({}, [a]);
      expect(restored.hasNotices, isFalse);
      restored.add(BookCoverReview(a, []));
      restored.reconcileLocalCovers({'A'}, [a]);
      expect(restored.rows, isEmpty);
      expect(restored.isLocalUpdated('A'), isTrue);
      queue.dispose();
      restored.dispose();
    },
  );

  testWidgets('gallery cancel stays and verified private cover moves to next', (
    tester,
  ) async {
    final queue = BookCoverReviewQueue()
      ..add(BookCoverReview(book('A'), []))
      ..add(BookCoverReview(book('B'), [candidate]));
    var confirm = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SocialNotificationsPage(
          user: null,
          coverReviews: queue,
          onChooseCover: (_, _) async => false,
          onPickCoverGallery: (_, row) async {
            if (!confirm) return false;
            queue.recordUpdated(row.book, local: true);
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Capas sem reconhecimento'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Livro A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Adicionar imagem'));
    await tester.pumpAndSettle();
    expect(find.text('Livro 1 de 2'), findsOneWidget);
    expect(queue.contains('A'), isTrue);
    confirm = true;
    await tester.tap(find.text('Adicionar imagem'));
    await tester.pumpAndSettle();
    expect(find.text('Livro 2 de 2'), findsOneWidget);
    expect(queue.updated.single.poster, isEmpty);
    expect(queue.isLocalUpdated('A'), isTrue);
    expect(queue.contains('A'), isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    queue.dispose();
  });
}
