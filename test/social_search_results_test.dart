// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_search_results.dart';
import 'package:miauboxd/social_connections.dart';

void main() {
  test('handle search selects users without opening another screen', () {
    expect(searchCategoryForQuery('@miau', 0), usersSearchCategory);
    expect(searchCategoryForQuery(' @miau', 2), usersSearchCategory);
    expect(searchCategoryForQuery('Miau', 0), 0);
    expect(
      searchCategoryForQuery('Miau', usersSearchCategory),
      usersSearchCategory,
    );
    expect(peopleSearchTerm(' @miau '), 'miau');
    expect(canSearchPeople('@mi'), isFalse);
    expect(canSearchPeople('@miau'), isTrue);
    expect(canSearchPeople('João Silva'), isTrue);
    expect(canSearchPeople('a,b'), isFalse);
  });

  test('people cache is bounded and invalidates on account changes', () {
    final cache = PeopleSearchCache()..bind('first');
    const person = SocialPerson(id: 'peer', username: 'miau', name: 'Miau');
    for (var i = 0; i <= PeopleSearchCache.maxEntries; i++) {
      cache.store('term$i', [person], false);
    }
    expect(cache.read('term0'), isNull);
    expect(cache.read('term1')?.$1.single.id, 'peer');
    cache.bind('second');
    expect(cache.read('term1'), isNull);
    cache.store('term', [person], true);
    expect(cache.read('term')?.$2, isTrue);
    cache.bind(null);
    expect(cache.read('term'), isNull);
  });

  testWidgets('users are a peer category alongside media', (tester) async {
    int? selected;
    var filters = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SearchCategoryBar(
            selected: 0,
            onChanged: (value) => selected = value,
            onFilter: () => filters++,
          ),
        ),
      ),
    );
    expect(find.text('Todos'), findsOneWidget);
    expect(find.text('Usuários'), findsNothing);
    await tester.tap(find.byTooltip('Filtros'));
    expect(filters, 1);
    await tester.tap(find.byTooltip('Escolher categoria'));
    await tester.pumpAndSettle();
    for (final name in searchCategories.skip(1)) {
      expect(find.text(name), findsOneWidget);
    }
    await tester.ensureVisible(find.text('Usuários'));
    await tester.tap(find.text('Usuários'));
    await tester.pumpAndSettle();
    expect(selected, usersSearchCategory);
  });
}
