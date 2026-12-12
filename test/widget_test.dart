import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('opens library and changes tabs', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    expect(find.text('Assistindo'), findsOneWidget);
    await tester.tap(find.text('Minha lista'));
    await tester.pumpAndSettle();
    expect(find.text('Quero assistir'), findsOneWidget);
  });
}
