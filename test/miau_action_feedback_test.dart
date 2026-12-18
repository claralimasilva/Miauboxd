// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/miau_action_feedback.dart';

void main() {
  testWidgets('compact feedback wraps without losing the three actions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                miauActionSnackBar(
                  context,
                  message: 'Sessão de jogo registrada!',
                  onUndo: () {},
                  onShare: () {},
                ),
              ),
              child: const Text('Mostrar'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Mostrar'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Desfazer').hitTestable(), findsOneWidget);
    expect(
      find.byTooltip('Compartilhar atividade').hitTestable(),
      findsOneWidget,
    );
    expect(find.byTooltip('Fechar aviso').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'feedback buttons are spaced and themed in ${brightness.name}',
      (tester) async {
        var undo = 0;
        var share = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: Colors.pink,
                brightness: brightness,
              ),
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                    miauActionSnackBar(
                      context,
                      message: 'Episódio assistido!',
                      onUndo: () {
                        undo++;
                      },
                      onShare: () {
                        share++;
                      },
                    ),
                  ),
                  child: const Text('Mostrar'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Mostrar'));
        await tester.pumpAndSettle();
        final undoButton = find.byTooltip('Desfazer');
        final shareButton = find.byTooltip('Compartilhar atividade');
        final closeButton = find.byTooltip('Fechar aviso');
        expect(find.byIcon(Icons.undo_rounded), findsOneWidget);
        expect(find.text('Desfazer'), findsNothing);
        for (final button in [shareButton, undoButton, closeButton]) {
          expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
        }
        expect(
          tester.getRect(undoButton).left - tester.getRect(shareButton).right,
          greaterThanOrEqualTo(8),
        );
        expect(
          tester.getRect(closeButton).left - tester.getRect(undoButton).right,
          greaterThanOrEqualTo(8),
        );
        final feedback = tester.widget<MiauFeedbackIcon>(
          find.widgetWithIcon(MiauFeedbackIcon, Icons.undo_rounded),
        );
        final colors = Theme.of(tester.element(undoButton)).colorScheme;
        expect(feedback.color, colors.onSurface);
        expect(
          tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor,
          colors.surfaceContainerHighest,
        );
        await tester.tap(undoButton);
        await tester.pumpAndSettle();
        expect(undo, 1);
        expect(share, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
