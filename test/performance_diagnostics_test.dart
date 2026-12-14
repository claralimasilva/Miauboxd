import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/performance_diagnostics.dart';

void main() {
  test('active FPS ignores idle gaps and duplicate timestamps', () {
    final timestamps = [
      for (var i = 0; i < 10; i++) i * 16667,
      for (var i = 0; i < 10; i++) 1000000 + i * 16667,
      1000000,
    ];
    expect(PerformanceDiagnostics.activeFps(timestamps), closeTo(60, .01));
    expect(PerformanceDiagnostics.activeFps([0, 16667]), isNull);
    expect(PerformanceDiagnostics.activeFps([]), isNull);
  });

  test('process ticks parse names containing spaces and parentheses', () {
    final stat =
        '123 (miau (worker)) S '
        '1 2 3 4 5 6 7 8 9 10 120 30 0 0';
    expect(PerformanceDiagnostics.processTicks(stat), 150);
    expect(PerformanceDiagnostics.processTicks('invalid'), isNull);
  });

  test('reset clears navigation and frame metrics but preserves startup', () {
    PerformanceDiagnostics.startupMs = 123;
    PerformanceDiagnostics.navigationMs['Diário'] = 25;
    PerformanceDiagnostics.frames = 10;
    PerformanceDiagnostics.slowFrames = 2;
    PerformanceDiagnostics.reset();
    expect(PerformanceDiagnostics.frames, 0);
    expect(PerformanceDiagnostics.slowFrames, 0);
    expect(PerformanceDiagnostics.navigationMs, isEmpty);
    expect(PerformanceDiagnostics.estimatedFps, isNull);
    expect(PerformanceDiagnostics.startupMs, 123);
    PerformanceDiagnostics.startupMs = null;
  });

  test('native CPU normalizes process time across available cores', () {
    expect(
      PerformanceDiagnostics.cpuPercentage(
        {'cpuMs': 100, 'elapsedMs': 1000},
        {'cpuMs': 300, 'elapsedMs': 1500, 'cores': 4},
      ),
      10,
    );
    expect(
      PerformanceDiagnostics.cpuPercentage(
        {'cpuMs': 100, 'elapsedMs': 1000},
        {'cpuMs': 90, 'elapsedMs': 1500, 'cores': 4},
      ),
      isNull,
    );
    expect(PerformanceDiagnostics.cpuPercentage({}, {}), isNull);
  });
}
