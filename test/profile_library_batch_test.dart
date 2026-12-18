// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/social_profile_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _tap(WidgetTester tester, Finder thing) async {
  await Scrollable.ensureVisible(tester.element(thing), alignment: .4);
  await tester.pumpAndSettle();
  await tester.tap(thing);
  await tester.pumpAndSettle();
}

Future<void> _works(WidgetTester tester) async {
  await _tap(tester, find.text('Assistindo / Jogando'));
  await _tap(tester, find.widgetWithText(ListTile, 'Jogos'));
  expect(find.text('Assistindo / Jogando · Jogos'), findsOneWidget);
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('Perfil → Biblioteca applies a confirmed batch on local works', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 1250);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final entries = [
      MediaEntry(
        id: 'uno',
        title: 'Primeiro Jogo',
        kind: MediaKind.game,
        status: MediaStatus.active,
        rating: 4,
      ),
      MediaEntry(
        id: 'dos',
        title: 'Segundo Jogo',
        kind: MediaKind.game,
        status: MediaStatus.active,
      ),
      MediaEntry(
        id: 'film',
        title: 'Filme de Controle',
        kind: MediaKind.film,
        status: MediaStatus.active,
      ),
    ];
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      'library_v1': encodeLibrary(entries),
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(NavigationDestination, 'Perfil'));
    await _works(tester);

    await tester.longPress(find.text('Primeiro Jogo'));
    await tester.pumpAndSettle();
    expect(find.text('1 selecionada'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('profile-batch-dos')));
    expect(find.text('2 selecionadas'), findsOneWidget);
    await _tap(tester, find.byTooltip('Ações em lote'));
    expect(find.text('Excluir'), findsNothing);
    await _tap(tester, find.text('Favoritar'));
    await _tap(tester, find.text('Cancelar'));
    expect(
      decodeLibrary(
        prefs.getString('library_v1')!,
      ).where((work) => work.favorite),
      isEmpty,
    );
    expect(find.text('2 selecionadas'), findsOneWidget);
    await _tap(tester, find.byTooltip('Ações em lote'));
    await _tap(tester, find.text('Favoritar'));
    await _tap(tester, find.text('Aplicar'));
    final saved = decodeLibrary(prefs.getString('library_v1')!);
    expect(saved.where((work) => work.favorite).map((work) => work.id), [
      'uno',
      'dos',
    ]);
    expect(saved.first.rating, 4);
    expect(find.text('Assistindo / Jogando · Jogos'), findsOneWidget);

    await _tap(tester, find.byTooltip('Selecionar obras'));
    await _tap(tester, find.byKey(const ValueKey('profile-batch-dos')));
    await _tap(tester, find.byTooltip('Ações em lote'));
    await _tap(tester, find.text('Fixar no Início'));
    await _tap(tester, find.text('Aplicar'));
    expect(prefs.getStringList('library_pinned_ids'), ['dos']);

    await _tap(tester, find.byTooltip('Selecionar obras'));
    await _tap(tester, find.byKey(const ValueKey('profile-batch-uno')));
    await _tap(tester, find.byTooltip('Ações em lote'));
    await _tap(tester, find.text('Pausar'));
    await _tap(tester, find.text('Aplicar'));
    expect(find.text('Primeiro Jogo'), findsNothing);
    expect(find.text('Segundo Jogo'), findsOneWidget);
    final moved = decodeLibrary(prefs.getString('library_v1')!);
    expect(moved.first.status, MediaStatus.paused);
    expect(moved.first.favorite, true);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile without owner capability keeps works read-only', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              SocialProfileView(
                name: 'Visitante',
                entries: [
                  MediaEntry(
                    id: 'game',
                    title: 'Jogo Compartilhado',
                    kind: MediaKind.game,
                    status: MediaStatus.active,
                  ),
                ],
                onOpen: (_) => opened++,
              ),
            ],
          ),
        ),
      ),
    );
    await _works(tester);
    expect(find.byTooltip('Selecionar obras'), findsNothing);
    await tester.longPress(find.text('Jogo Compartilhado'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.byTooltip('Ações em lote'), findsNothing);
    final previous = opened;
    await _tap(tester, find.text('Jogo Compartilhado'));
    expect(opened, previous + 1);
  });
}
