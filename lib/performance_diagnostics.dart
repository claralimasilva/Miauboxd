import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/scheduler.dart';

/// Bounded, session-local frame measurements. No per-frame UI updates.
class PerformanceDiagnostics {
  static final _frames = <double>[];
  static final _vsync = <int>[];
  static const capacity = 240;
  static int frames = 0;
  static int slowFrames = 0;
  static int? startupMs;
  static int? databaseMs;
  static double refreshRate = 60;
  static bool _attached = false;
  static final navigationMs = <String, int>{};

  static void attach() {
    if (_attached) return;
    _attached = true;
    SchedulerBinding.instance.addTimingsCallback(record);
  }

  static void record(List<FrameTiming> timings) {
    for (final frame in timings) {
      final ms =
          math.max(
            frame.buildDuration.inMicroseconds,
            frame.rasterDuration.inMicroseconds,
          ) /
          1000;
      frames++;
      if (ms > 1000 / refreshRate) slowFrames++;
      _frames.add(ms);
      _vsync.add(frame.timestampInMicroseconds(FramePhase.vsyncStart));
    }
    if (_frames.length > capacity) {
      final excess = _frames.length - capacity;
      _frames.removeRange(0, excess);
      _vsync.removeRange(0, excess);
    }
  }

  static double percentile(double fraction) {
    if (_frames.isEmpty) return 0;
    final ordered = [..._frames]..sort();
    return ordered[((ordered.length - 1) * fraction.clamp(0, 1)).ceil()];
  }

  /// Observed frame cadence during active rendering, excluding idle gaps.
  /// Not a measurement of the physical display's presentation rate.
  static double? activeFps(Iterable<int> timestamps) {
    final sorted = timestamps.toList()..sort();
    var elapsed = 0;
    var intervals = 0;
    for (var i = 1; i < sorted.length; i++) {
      final gap = sorted[i] - sorted[i - 1];
      if (gap <= 0 || gap > 250000) continue;
      elapsed += gap;
      intervals++;
    }
    if (intervals < 5 || elapsed == 0) return null;
    return intervals * 1000000 / elapsed;
  }

  static double? get estimatedFps => activeFps(_vsync);

  static int get sampleCount => _frames.length;

  static void reset() {
    _frames.clear();
    _vsync.clear();
    frames = 0;
    slowFrames = 0;
    navigationMs.clear();
  }

  /// Linux/Android process ticks, not whole-device CPU usage.
  static int? processTicks(String stat) {
    final end = stat.lastIndexOf(')');
    if (end < 0) return null;
    final fields = stat.substring(end + 1).trim().split(RegExp(r'\s+'));
    if (fields.length <= 12) return null;
    final user = int.tryParse(fields[11]);
    final system = int.tryParse(fields[12]);
    return user == null || system == null ? null : user + system;
  }

  static Future<double?> sampleCpu() async {
    if (!Platform.isAndroid) return null;
    try {
      final file = File('/proc/self/stat');
      final cpu = File('/proc/stat');
      Future<int?> totalTicks() async {
        final fields = (await cpu.readAsLines()).first.trim().split(
          RegExp(r'\s+'),
        );
        if (fields.first != 'cpu' || fields.length < 5) return null;
        var total = 0;
        for (final field in fields.skip(1).take(8)) {
          final ticks = int.tryParse(field);
          if (ticks == null) return null;
          total += ticks;
        }
        return total;
      }

      final before = processTicks(await file.readAsString());
      final totalBefore = await totalTicks();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final after = processTicks(await file.readAsString());
      final totalAfter = await totalTicks();
      if (before == null ||
          after == null ||
          totalBefore == null ||
          totalAfter == null ||
          totalAfter <= totalBefore ||
          after < before) {
        return null;
      }
      return 100 * (after - before) / (totalAfter - totalBefore);
    } catch (_) {
      return null;
    }
  }
}
