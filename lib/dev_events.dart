import 'package:flutter/foundation.dart';

/// Bounded in-memory diagnostics. Never records raw errors, stack traces,
/// titles, credentials, URLs or account information.
class DevEvents {
  static const capacity = 40;
  static final _events = <Map<String, String>>[];
  static bool _attached = false;
  static String _area = 'Inicialização';

  static List<Map<String, String>> get events => List.unmodifiable(
    _events.map((row) => Map<String, String>.unmodifiable(row)),
  );

  static void setTab(int tab) {
    const names = [
      'Início',
      'Descobrir',
      'Lista',
      'Diário',
      'Perfil',
      'Ajustes',
    ];
    if (tab >= 0 && tab < names.length) _area = names[tab];
  }

  static String classify(Object error) {
    final message = error.toString().toLowerCase();
    if (message.contains('pagestorage') ||
        message.contains('scrolloffset') ||
        message.contains('scrollposition')) {
      return 'Estado de rolagem';
    }
    if (message.contains('setstate() called after dispose') ||
        message.contains('deactivated widget')) {
      return 'Ciclo de vida de widget';
    }
    if (message.contains('overflow') || message.contains('renderflex')) {
      return 'Layout';
    }
    if (message.contains('type') && message.contains('subtype')) {
      return 'Incompatibilidade de tipos';
    }
    return 'Falha não classificada';
  }

  static void recordFlutter(Object error) => _add('Flutter', classify(error));
  static void recordAsync(Object error) => _add('Assíncrono', classify(error));

  static void _add(String source, String category) {
    _events.add({
      'date': DateTime.now().toIso8601String(),
      'source': source,
      'category': category,
      'area': _area,
    });
    if (_events.length > capacity) _events.removeAt(0);
  }

  static void clear() => _events.clear();

  static void attach() {
    if (_attached) return;
    _attached = true;
    final flutter = FlutterError.onError;
    FlutterError.onError = (details) {
      try {
        recordFlutter(details.exception);
      } catch (_) {
        // Diagnostics must not interfere with framework error handling.
      }
      flutter?.call(details);
    };
    final dispatcher = PlatformDispatcher.instance;
    final previous = dispatcher.onError;
    dispatcher.onError = (error, stack) {
      try {
        recordAsync(error);
      } catch (_) {
        // Keep the prior dispatcher behavior even if diagnostics fail.
      }
      return previous?.call(error, stack) ?? false;
    };
  }
}
