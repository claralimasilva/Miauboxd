// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_search_results.dart';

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

  testWidgets('users are a peer category alongside media', (tester) async {
    int? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SearchCategoryBar(
            selected: 0,
            onChanged: (value) => selected = value,
          ),
        ),
      ),
    );
    for (final name in searchCategories) {
      expect(find.text(name), findsOneWidget);
    }
    await tester.ensureVisible(find.text('Usuários'));
    await tester.tap(find.text('Usuários'));
    expect(selected, usersSearchCategory);
  });
}
