import 'dart:async';

class _Waiter {
  _Waiter(this.background);
  final bool background;
  final ready = Completer<void>();
}

class RequestQueue {
  RequestQueue({required this.interval});
  final Duration interval;
  final _waiting = <_Waiter>[];
  bool _running = false;
  DateTime? _last;

  Future<void> acquire({bool background = false}) {
    final item = _Waiter(background);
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
          final delay = interval - DateTime.now().difference(last);
          if (delay > Duration.zero) await Future<void>.delayed(delay);
        }
        final interactive = _waiting.indexWhere((item) => !item.background);
        final item = _waiting.removeAt(interactive < 0 ? 0 : interactive);
        _last = DateTime.now();
        item.ready.complete();
      }
    } finally {
      _running = false;
    }
  }
}
