// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/book_catalog.dart';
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

void main() {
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
    await tester.tap(find.text('Limpar resumo'));
    await tester.pumpAndSettle();
    expect(queue.updated, isEmpty);
    expect(queue.rows.length, 3);
    await tester.pumpWidget(const SizedBox());
    queue.dispose();
  });
}
