import 'dart:convert';

/// Bounded jitter-free delay (at least 30s, at most one hour), stored per user.
/// Clock rollback cannot lock a device indefinitely.
class PushRetryPolicy {
  const PushRetryPolicy(this.attempts, this.until);
  final int attempts;
  final int until;
  static const initial = PushRetryPolicy(0, 0);

  factory PushRetryPolicy.decode(String? raw) {
    try {
      final data = jsonDecode(raw ?? '') as List;
      final count = data[0] as int;
      final until = data[1] as int;
      if (count >= 0 && count <= 8 && until >= 0) {
        return PushRetryPolicy(count, until);
      }
    } catch (_) {}
    return initial;
  }

  String encode() => jsonEncode([attempts, until]);
  bool waiting(DateTime now) {
    final delta = until - now.millisecondsSinceEpoch;
    return delta > 0 && delta <= const Duration(hours: 1).inMilliseconds;
  }

  PushRetryPolicy failed(DateTime now) {
    final count = (attempts + 1).clamp(1, 8).toInt();
    final seconds = (30 * (1 << (count - 1))).clamp(30, 3600).toInt();
    return PushRetryPolicy(
      count,
      now.add(Duration(seconds: seconds)).millisecondsSinceEpoch,
    );
  }
}
