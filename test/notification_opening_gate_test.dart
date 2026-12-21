import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/notification_opening_gate.dart';

void main() {
  test('one check on a genuine foreground opening', () {
    final gate = NotificationOpeningGate();
    expect(gate.onLifecycle(AppLifecycleState.inactive), isFalse);
    expect(gate.onLifecycle(AppLifecycleState.resumed), isFalse);
    expect(gate.onLifecycle(AppLifecycleState.paused), isFalse);
    expect(gate.onLifecycle(AppLifecycleState.resumed), isTrue);
    expect(gate.onLifecycle(AppLifecycleState.resumed), isFalse);
  });

  test('returning from permission does not start another prompt', () {
    final gate = NotificationOpeningGate();
    expect(gate.beginPrompt(), isTrue);
    expect(gate.beginPrompt(), isFalse);
    expect(gate.onLifecycle(AppLifecycleState.paused), isFalse);
    gate.endPrompt();
    expect(gate.onLifecycle(AppLifecycleState.resumed), isFalse);
  });

  test('returning from Android settings skips one opening', () {
    final gate = NotificationOpeningGate();
    expect(gate.beginPrompt(), isTrue);
    gate.openingSettings();
    gate.endPrompt();
    expect(gate.onLifecycle(AppLifecycleState.paused), isFalse);
    expect(gate.onLifecycle(AppLifecycleState.resumed), isFalse);
    expect(gate.onLifecycle(AppLifecycleState.paused), isFalse);
    expect(gate.onLifecycle(AppLifecycleState.resumed), isTrue);
  });
}
