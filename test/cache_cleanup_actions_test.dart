import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/main.dart' show CacheCleanupActions;

void main() {
  testWidgets('cache locks both actions, recovers after failure and retries', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final gate = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: ListView(
              children: [
                CacheCleanupActions(
                  clearEpisodes: () async {
                    fail('unexpected clear');
                  },
                  clearCovers: () async {
                    if (++calls == 1) await gate.future;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Limpar cache de capas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('Limpar cache de capas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Limpar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Limpando cache de capas…'), findsOneWidget);
    for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
      expect(tile.onTap, isNull);
    }
    gate.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('Tentar novamente').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Tentar novamente'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Limpar'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('Cache de capas limpo.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
