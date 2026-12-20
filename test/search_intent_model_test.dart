import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/search_intent_model.dart';

void main() {
  test('cold start uses available text evidence without hiding categories', () {
    final model = SearchIntentModel();
    expect(model.rank('Obra', relevance: {2: 2}).first, 2);
    expect(model.rank('Obra', relevance: {2: 2}).toSet(), {
      1,
      2,
      3,
      4,
      5,
      6,
      7,
    });
  });

  test(
    'memoized ranks invalidate on training and do not leak mutable lists',
    () {
      final model = SearchIntentModel();
      model.rank('Jessy').clear();
      expect(model.rank('Jessy'), [1, 2, 3, 4, 5, 6, 7]);
      for (var i = 0; i < 12; i++) {
        model.observe('Jessy', 6);
      }
      expect(model.rank('Jessy').first, 6);
    },
  );

  test(
    'concurrent learning serializes updates across local store instances',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final a = SearchIntentStore(prefs, 'scope');
      final b = SearchIntentStore(prefs, 'scope');
      await Future.wait([
        for (var i = 0; i < 20; i++) (i.isEven ? a : b).observe('Jessy', 6),
      ]);
      expect(a.read().rank('Jessy').first, 6);
      expect(identical(a.read(), a.read()), isTrue);
      await b.reset();
      expect(a.read().rank('Jessy'), [1, 2, 3, 4, 5, 6, 7]);
    },
  );

  test(
    'cold start preserves all categories and explicit handles prioritize users',
    () {
      final model = SearchIntentModel();
      expect(model.rank('Jessy'), [1, 2, 3, 4, 5, 6, 7]);
      expect(model.rank('@Jessy').first, 5);
    },
  );

  test(
    'learns ambiguous artist and user intent with normalized words and decay',
    () {
      final model = SearchIntentModel();
      for (var i = 0; i < 20; i++) {
        model.observe('Jessý', 6);
        model.observe('Clara', 5);
      }
      expect(model.rank('JESSY').first, 6);
      expect(model.rank('Clára').first, 5);
      expect(model.rank('Jess').first, 6);
      expect(model.rank('Unknown'), [1, 2, 3, 4, 5, 6, 7]);
      for (var i = 0; i < 200; i++) {
        model.observe('Jessy', 5);
      }
      expect(model.rank('Jessy').first, 5);
      expect(model.rank('Jessy').toSet(), {1, 2, 3, 4, 5, 6, 7});
    },
  );

  test(
    'round trip is bounded and stores hashed features rather than raw terms',
    () {
      final model = SearchIntentModel();
      for (var i = 0; i < 300; i++) {
        model.observe('Jessy', 6);
      }
      final encoded = model.encode();
      expect(encoded.contains('Jessy'), isFalse);
      expect(SearchIntentModel.decode(encoded).rank('Jessy').first, 6);
      expect(SearchIntentModel.decode('bad').rank('Jessy'), [
        1,
        2,
        3,
        4,
        5,
        6,
        7,
      ]);
      expect(encoded.length, lessThan(300000));
    },
  );

  test('per-account learning, opt-out and reset are independent', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final a = SearchIntentStore(prefs, 'a');
    final b = SearchIntentStore(prefs, 'b');
    for (var i = 0; i < 10; i++) {
      await a.observe('Jessy', 6);
      await b.observe('Jessy', 5);
    }
    expect(a.read().rank('Jessy').first, 6);
    expect(b.read().rank('Jessy').first, 5);
    await a.setEnabled(false);
    final old = a.read().encode();
    await a.observe('Jessy', 5);
    expect(a.read().encode(), old);
    await a.reset();
    expect(a.read().rank('Jessy'), [1, 2, 3, 4, 5, 6, 7]);
    expect(b.read().rank('Jessy').first, 5);
  });
}
