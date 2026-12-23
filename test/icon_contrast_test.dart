import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/rating_stars.dart';
import 'package:shared_preferences/shared_preferences.dart';

double contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return (math.max(a, b) + .05) / (math.min(a, b) + .05);
}

void main() {
  test(
    'active icon roles remain visible in every palette and contrast mode',
    () async {
      SharedPreferences.setMockInitialValues({});
      final app = MiauboxdApp(prefs: await SharedPreferences.getInstance());
      for (final palette in MiauPalette.values) {
        for (final brightness in Brightness.values) {
          for (final highContrast in [false, true]) {
            final theme = app.theme(
              brightness,
              palette: palette,
              highContrast: highContrast,
            );
            final colors = theme.colorScheme;
            final card = theme.cardTheme.color!;
            final context =
                '${palette.label} / $brightness / highContrast=$highContrast';
            void check(Color fg, Color bg, String role) {
              expect(
                contrast(fg, bg),
                greaterThanOrEqualTo(3),
                reason: '$context: $role',
              );
            }

            check(
              theme.iconTheme.color!,
              theme.scaffoldBackgroundColor,
              'plain icon',
            );
            check(theme.iconTheme.color!, card, 'card icon');
            check(theme.listTileTheme.iconColor!, card, 'list action');
            check(
              theme.appBarTheme.iconTheme!.color!,
              colors.surface,
              'app bar',
            );
            check(
              theme.popupMenuTheme.iconColor!,
              colors.surfaceContainer,
              'menu',
            );
            check(
              theme.expansionTileTheme.collapsedIconColor!,
              card,
              'collapsed arrow',
            );
            final nav = theme.navigationBarTheme;
            check(
              nav.iconTheme!.resolve({WidgetState.selected})!.color!,
              nav.indicatorColor!,
              'selected navigation',
            );
            check(
              nav.iconTheme!.resolve({})!.color!,
              colors.surfaceContainer,
              'unselected navigation',
            );
            check(colors.onPrimary, colors.primary, 'filled action');
            check(
              colors.onSurfaceVariant,
              colors.surfaceContainerHighest,
              'saved action',
            );
            check(
              theme.floatingActionButtonTheme.foregroundColor!,
              theme.floatingActionButtonTheme.backgroundColor!,
              'floating action',
            );
            check(Colors.white, Color(palette.header), 'colored home header');
          }
        }
      }
    },
  );

  testWidgets('empty dark stars use the muted Miau artwork', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: RatingStars(rating: 0)),
      ),
    );
    final muted = find.byType(ColorFiltered);
    expect(muted, findsNWidgets(5));
    final art = tester.widgetList<Image>(
      find.descendant(of: muted, matching: find.byType(Image)),
    );
    expect(art.length, 5);
    expect(
      art.every(
        (star) =>
            ((star.image as ResizeImage).imageProvider as AssetImage)
                .assetName ==
            'assets/star.png',
      ),
      isTrue,
    );
    final opacity = tester.widgetList<Opacity>(
      find.ancestor(of: muted, matching: find.byType(Opacity)),
    );
    expect(opacity.where((widget) => widget.opacity == .55).length, 5);
  });
}
