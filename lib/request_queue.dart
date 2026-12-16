import 'dart:async';

class _Waiter {
  _Waiter(this.background, this.cancelled);
  final bool Function()? cancelled;
  final bool background;
  final ready = Completer<void>();
}

class RequestQueue {
  RequestQueue({required this.interval});
  final Duration interval;
  final _waiting = <_Waiter>[];
  bool _running = false;
  final _clock = Stopwatch()..start();
  Duration? _last;

  Future<void> acquire({bool background = false, bool Function()? cancelled}) {
    final item = _Waiter(background, cancelled);
    _waiting.add(item);
    unawaited(_drain());
    return item.ready.future;
  }

  Future<void> _drain() async {
    if (_running) return;
    _running = true;
    try {
      while (_waiting.isNotEmpty) {
        final last = _last;
        if (last != null) {
          final delay = interval - (_clock.elapsed - last);
          if (delay > Duration.zero) await Future<void>.delayed(delay);
        }
        for (final item
            in _waiting
                .where((item) => item.cancelled?.call() ?? false)
                .toList()) {
          _waiting.remove(item);
          item.ready.complete();
        }
        if (_waiting.isEmpty) break;
        final interactive = _waiting.indexWhere((item) => !item.background);
        final item = _waiting.removeAt(interactive < 0 ? 0 : interactive);
        _last = _clock.elapsed;
        item.ready.complete();
      }
    } finally {
      _running = false;
    }
  }
}
