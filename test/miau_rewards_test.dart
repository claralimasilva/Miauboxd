import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miau_rewards.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('medals unlock once and persist across store instances', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final film = MediaEntry(
      id: 'f',
      title: 'Film',
      kind: MediaKind.film,
      status: MediaStatus.completed,
    );
    expect(
      (await MiauRewardStore(prefs).unlock([film])).map((reward) => reward.id),
      contains('film1'),
    );
    expect(await MiauRewardStore(prefs).unlock([film]), isEmpty);
    expect(MiauRewardStore(prefs).read(), contains('film1'));
  });
  test(
    'undoing a book removes its medal but keeps still eligible rewards',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = MiauRewardStore(prefs);
      final book = MediaEntry(
        id: 'book',
        title: 'Livro Teste',
        kind: MediaKind.book,
        status: MediaStatus.completed,
      );
      final second = MediaEntry(
        id: 'second',
        title: 'Outro Livro',
        kind: MediaKind.book,
        status: MediaStatus.completed,
      );
      final film = MediaEntry(
        id: 'film',
        title: 'Filme Teste',
        kind: MediaKind.film,
        status: MediaStatus.completed,
      );
      await store.unlock([book, second, film]);
      final filmDate = store.read()['film1'];
      final bookDate = store.read()['book1'];
      book.status = MediaStatus.active;
      expect(await store.unlock([book, second, film]), isEmpty);
      expect(store.read()['book1'], bookDate);
      second.status = MediaStatus.active;
      expect(
        store.readEligible([book, second, film]),
        isNot(contains('book1')),
      );
      expect(await store.unlock([book, second, film]), isEmpty);
      expect(store.read(), isNot(contains('book1')));
      expect(store.read()['film1'], filmDate);
      book.status = MediaStatus.completed;
      expect((await store.unlock([book, second, film])).map((r) => r.id), [
        'book1',
      ]);
    },
  );

  test('a goal relocks when its qualifying reading is removed', () async {
    SharedPreferences.setMockInitialValues({
      miauGoalsKey:
          '[{"id":"goal","title":"Ler","metric":"books","target":1,"start":"2026-01-01","end":"2027-01-01","annual":true}]',
    });
    final prefs = await SharedPreferences.getInstance();
    final book = MediaEntry(
      id: 'book',
      title: 'Livro Teste',
      kind: MediaKind.book,
      status: MediaStatus.completed,
      history: [ActivityRecord(DateTime(2026, 8, 1), null, 'Livro lido')],
    );
    expect((await unlockMiauGoals(prefs, [book])).map((g) => g.id), ['goal']);
    book.status = MediaStatus.active;
    await unlockMiauGoals(prefs, [book]);
    expect(completedMiauGoalIds(prefs), isEmpty);
  });

  test('annual metrics count only dated records within the period', () {
    final film = MediaEntry(
      id: 'f',
      title: 'Film',
      kind: MediaKind.film,
      status: MediaStatus.completed,
      history: [
        ActivityRecord(
          DateTime(2026, 1, 2),
          null,
          'Filme assistido',
          minutes: 120,
        ),
      ],
    );
    final progress = rewardProgress(
      [film],
      from: DateTime(2026),
      through: DateTime(2027),
    );
    expect(progress[RewardMetric.films], 1);
    expect(progress[RewardMetric.watchedHours], 2);
    expect(progress[RewardMetric.activeDays], 1);
    expect(rewardProgress([film], from: DateTime(2027))[RewardMetric.films], 0);
  });
  test(
    'only finished books earn book medals and count as completed works',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final books = [
        MediaEntry(
          id: 'b1',
          title: 'Livro lido',
          kind: MediaKind.book,
          status: MediaStatus.completed,
          history: [
            ActivityRecord(
              DateTime(2026, 1, 2),
              null,
              'Livro lido',
              minutes: 120,
            ),
          ],
        ),
        MediaEntry(
          id: 'b2',
          title: 'Livro em leitura',
          kind: MediaKind.book,
          status: MediaStatus.active,
        ),
        MediaEntry(
          id: 'b3',
          title: 'Livro sem data',
          kind: MediaKind.book,
          status: MediaStatus.completed,
        ),
      ];
      expect(rewardProgress(books)[RewardMetric.books], 2);
      expect(rewardProgress(books)[RewardMetric.works], 2);
      final annual = rewardProgress(
        books,
        from: DateTime(2026),
        through: DateTime(2027),
      );
      expect(annual[RewardMetric.books], 1);
      expect(annual[RewardMetric.works], 1);
      expect(annual[RewardMetric.watchedHours], 0);
      expect(annual[RewardMetric.activeDays], 1);
      final store = MiauRewardStore(prefs);
      expect((await store.unlock(books)).map((r) => r.id), ['book1']);
      expect(await store.unlock(books), isEmpty);
    },
  );
}
