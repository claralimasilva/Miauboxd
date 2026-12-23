// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'miau_spacing.dart';

class ApiMetrics {
  int network = 0;
  int cacheHits = 0;
  int staleHits = 0;
  int errors = 0;
  int totalMilliseconds = 0;
  int get averageMilliseconds =>
      network == 0 ? 0 : totalMilliseconds ~/ network;
}

class ApiDiagnostics {
  static final Map<String, ApiMetrics> _metrics = {};
  static Map<String, ApiMetrics> get metrics => Map.unmodifiable(_metrics);

  static ApiMetrics _for(String host) =>
      _metrics.putIfAbsent(host, ApiMetrics.new);

  static void network(String host, Duration elapsed, {required bool failed}) {
    final row = _for(host);
    row.network++;
    row.totalMilliseconds += elapsed.inMilliseconds;
    if (failed) row.errors++;
  }

  static void cache(String host, {bool stale = false}) {
    final row = _for(host);
    row.cacheHits++;
    if (stale) row.staleHits++;
  }

  static void reset() => _metrics.clear();
}

Future<void> showApiDiagnostics(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => StatefulBuilder(
    builder: (context, refresh) => AlertDialog(
      title: const Text('Diagnóstico das APIs'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Métricas desta sessão, sem URLs, chaves ou dados pessoais.',
              ),
              if (ApiDiagnostics.metrics.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('Nenhuma consulta registrada.'),
                ),
              for (final item in ApiDiagnostics.metrics.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.key),
                  subtitle: Text(
                    'Rede: ${item.value.network} · Cache: ${item.value.cacheHits} · Offline: ${item.value.staleHits}\nFalhas: ${item.value.errors} · Média: ${item.value.averageMilliseconds} ms',
                  ),
                ),
            ],
          ),
        ),
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () => refresh(ApiDiagnostics.reset),
          child: const Text('Limpar'),
        ),
        TextButton(
          onPressed: () => refresh(() {}),
          child: const Text('Atualizar'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    ),
  ),
);
