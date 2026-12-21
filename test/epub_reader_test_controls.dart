import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> showEpubControls(WidgetTester tester) async {
  await tester.tapAt(tester.getCenter(find.byType(PageView)));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}
