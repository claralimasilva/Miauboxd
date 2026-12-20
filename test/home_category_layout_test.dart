import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/home_section_order.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'no preferences preserves all current categories in default order',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final layout = readHomeCategoryLayout(prefs);
      expect(layout.visible, MediaKind.values);
      expect(layout.hidden, isEmpty);
      expect(layout.isDefault, isTrue);
    },
  );

  test(
    'reorders, hides and restores without changing per-category sort',
    () async {
      SharedPreferences.setMockInitialValues({
        homeOrderKey(MediaKind.game): HomeOrder.title.name,
      });
      final prefs = await SharedPreferences.getInstance();
      var layout = readHomeCategoryLayout(prefs);
      layout = layout
          .move(MediaKind.book, -1)
          .setVisible(MediaKind.film, false);
      expect(await saveHomeCategoryLayout(prefs, layout), isTrue);
      final loaded = readHomeCategoryLayout(prefs);
      expect(loaded.visible, [
        MediaKind.series,
        MediaKind.anime,
        MediaKind.book,
        MediaKind.game,
      ]);
      expect(loaded.hidden, {MediaKind.film});
      expect(await saveHomeCategoryLayout(prefs, HomeCategoryLayout()), isTrue);
      expect(prefs.containsKey(homeCategoryLayoutKey), isFalse);
      expect(readHomeCategoryLayout(prefs).visible, MediaKind.values);
      expect(readHomeOrder(prefs, MediaKind.game), HomeOrder.title);
    },
  );

  test(
    'migration ignores unknown duplicates and appends new book category',
    () async {
      SharedPreferences.setMockInitialValues({
        homeCategoryLayoutKey: jsonEncode({
          'order': ['film', 'series', 'film', 'unknown', 'anime', 'game'],
          'hidden': ['game', 'unknown'],
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final layout = readHomeCategoryLayout(prefs);
      expect(layout.order, [
        MediaKind.film,
        MediaKind.series,
        MediaKind.anime,
        MediaKind.game,
        MediaKind.book,
      ]);
      expect(layout.hidden, {MediaKind.game});
    },
  );

  test('all categories can be hidden; layout remains recoverable', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    expect(
      await saveHomeCategoryLayout(
        prefs,
        HomeCategoryLayout(hidden: MediaKind.values),
      ),
      isTrue,
    );
    expect(readHomeCategoryLayout(prefs).visible, isEmpty);
    expect(await saveHomeCategoryLayout(prefs, HomeCategoryLayout()), isTrue);
    expect(readHomeCategoryLayout(prefs).visible, MediaKind.values);
  });
}
