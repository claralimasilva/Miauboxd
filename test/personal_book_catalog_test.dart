// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/personal_book_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('keeps a plain local catalog URL without sending the title', () {
    final result = personalBookCatalogUri(
      'http://192.168.1.10:8743/',
      'Meu livro',
    );
    expect(result.toString(), 'http://192.168.1.10:8743/');
  });

  test('encodes the title without creating extra query parameters', () {
    final result = personalBookCatalogUri(
      'https://catalogo.example/search?q={titulo}&lang=pt',
      'Ação & arte=#1',
    );
    expect(result?.queryParameters, {'q': 'Ação & arte=#1', 'lang': 'pt'});
  });

  test('rejects custom schemes, credentials and unsafe templates', () {
    for (final address in [
      'javascript:alert(1)',
      'file:///tmp/index.html',
      'https://nome:senha@catalogo.example/',
      'http://catalogo.example:99999/',
      'https://{titulo}.example/?q=x',
      'https://catalogo.example/{titulo}',
      'https://catalogo.example/?{titulo}=x',
      'https://catalogo.example/?q=x#{titulo}',
      'https://catalogo.example/?q=%xx',
    ]) {
      expect(personalBookCatalogUri(address, 'livro'), isNull, reason: address);
    }
  });

  testWidgets('saves the catalog locally and shows the details shortcut', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PersonalBookCatalogSettings(prefs: prefs)),
      ),
    );
    await tester.tap(find.text('Meu catálogo de livros'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField),
      'http://192.168.1.10:8743/',
    );
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(
      prefs.getString(personalBookCatalogKey),
      'http://192.168.1.10:8743/',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PersonalBookCatalogActions(prefs: prefs, title: 'Meu livro'),
        ),
      ),
    );
    expect(find.text('Buscar no meu catálogo'), findsOneWidget);
    expect(find.byTooltip('Copiar título para pesquisar'), findsOneWidget);
  });
}
