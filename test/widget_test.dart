import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/main.dart';

void main() {
  testWidgets('opens the app shell', (tester) async {
    await tester.pumpWidget(const MiauboxdApp());
    expect(find.text('Miauboxd'), findsOneWidget);
    expect(find.text('Meu diário de mídia'), findsOneWidget);
  });
}
