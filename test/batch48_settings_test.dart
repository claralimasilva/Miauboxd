// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('settings retain expansion state through repeated tab changes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    Future<void> go(String name) async {
      await tester.tap(find.widgetWithText(NavigationDestination, name));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    Future<void> openSettings() async {
      await tester.tap(find.byTooltip('Ajustes'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    Future<void> closeSettings() async {
      await tester.tap(find.byTooltip('Voltar'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await go('Perfil');
    await openSettings();
    final maintenance = find.widgetWithText(
      ExpansionTile,
      'Aplicativo e armazenamento',
    );
    final maintenanceTitle = find
        .text('Aplicativo e armazenamento')
        .hitTestable();
    await tester.scrollUntilVisible(maintenanceTitle, 100);
    expect(maintenance, findsOneWidget);
    await tester.tap(maintenanceTitle);
    await tester.pumpAndSettle();
    expect(find.text('Verificar atualizações'), findsOneWidget);
    await tester.tap(maintenanceTitle);
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('settings-scroll')),
      const Offset(0, 1200),
    );
    await tester.pumpAndSettle();
    final appearance = find.widgetWithText(ExpansionTile, 'Aparência');
    await tester.ensureVisible(appearance);
    await tester.tap(find.text('Aparência'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Claro'), findsOneWidget);
    for (final tab in ['Diário', 'Lista', 'Início', 'Descobrir']) {
      await closeSettings();
      await go(tab);
      await openSettings();
      expect(appearance, findsNothing);
      expect(
        find.text(tab == 'Lista' ? 'Ajustes da Lista' : 'Ajustes do $tab'),
        findsOneWidget,
      );
    }
    await closeSettings();
    await go('Perfil');
    await openSettings();
    await tester.ensureVisible(appearance);
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Escuro'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Escuro'));
    await tester.pumpAndSettle();
    expect(prefs.getString('theme_mode'), 'dark');
    await closeSettings();
    await go('Perfil');
    await openSettings();
    await tester.ensureVisible(appearance);
    expect(find.widgetWithText(ChoiceChip, 'Escuro'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile settings separate the account, catalog and local data', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Perfil'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ajustes'));
    await tester.pumpAndSettle();

    Future<void> toggle(String title) async {
      final group = find.widgetWithText(ExpansionTile, title);
      final heading = find.text(title).hitTestable();
      await tester.scrollUntilVisible(heading, 120);
      expect(group, findsOneWidget);
      await tester.tap(heading);
      // The account panel may keep animating while it loads its session.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await toggle('Conta Miau');
    expect(find.text('Exportar backup'), findsNothing);
    await toggle('Conta Miau');
    await toggle('Alertas e lembretes');
    expect(find.text('Lembretes por obra'), findsOneWidget);
    await toggle('Alertas e lembretes');
    await toggle('Catálogo e disponibilidade');
    expect(find.text('KOSync'), findsOneWidget);
    expect(find.text('Revisar capas e sinopses'), findsOneWidget);
    await toggle('Catálogo e disponibilidade');
    await toggle('Importar e exportar');
    expect(find.text('Exportar backup'), findsOneWidget);
    expect(find.text('Importar backup'), findsOneWidget);
    expect(find.text('Exportar CSV'), findsOneWidget);
    expect(find.text('Exportar livros para o Papel Amassado'), findsOneWidget);
    expect(find.text('Importar de outros serviços'), findsOneWidget);
    expect(find.text('Incluir chaves e credenciais'), findsOneWidget);
    expect(find.text('KOSync'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('catalog key validation distinguishes rate limit, invalid key and invalid response', () async {
    Future<CatalogKeyResult> check(
      int code,
      String body, {
      String provider = 'tmdb',
    }) async {
      final client = MockClient((_) async => http.Response(body, code));
      try {
        return await validateCatalogKey(client, provider, 'test');
      } finally {
        client.close();
      }
    }

    expect(await check(429, ''), CatalogKeyResult.rateLimited);
    expect(await check(401, ''), CatalogKeyResult.rejected);
    expect(await check(503, ''), CatalogKeyResult.unavailable);
    expect(await check(200, '<html>'), CatalogKeyResult.unavailable);
    expect(await check(200, '{"images":{}}'), CatalogKeyResult.valid);
    expect(
      await check(
        200,
        '{"Response":"False","Error":"Request limit reached!"}',
        provider: 'omdb',
      ),
      CatalogKeyResult.rateLimited,
    );
  });
}
