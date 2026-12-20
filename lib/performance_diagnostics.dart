import 'platform_support.dart';

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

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

  static const _channel = MethodChannel('com.clara.miauboxd/app');

  static Future<Map<String, num>?> nativeMetrics() async {
    if (!isAndroidNative) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'processMetrics',
      );
      if (raw == null) return null;
      return {
        for (final row in raw.entries)
          if (row.value is num) row.key: row.value as num,
      };
    } catch (_) {
      return null;
    }
  }

  static double? cpuPercentage(
    Map<String, num> before,
    Map<String, num> after,
  ) {
    final start = before['cpuMs'];
    final end = after['cpuMs'];
    final wallStart = before['elapsedMs'];
    final wallEnd = after['elapsedMs'];
    final cores = after['cores'];
    if (start == null ||
        end == null ||
        wallStart == null ||
        wallEnd == null ||
        cores == null ||
        cores <= 0 ||
        end < start ||
        wallEnd <= wallStart) {
      return null;
    }
    return (100 * (end - start) / ((wallEnd - wallStart) * cores))
        .clamp(0, 100)
        .toDouble();
  }

  static Future<double?> sampleCpu() async {
    final before = await nativeMetrics();
    if (before == null) return null;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final after = await nativeMetrics();
    return after == null ? null : cpuPercentage(before, after);
  }
}
