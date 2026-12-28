import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:crypto/crypto.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'api_diagnostics.dart';
import 'dev_events.dart';
import 'discover_evaluation.dart';
import 'miau_spacing.dart';
import 'performance_diagnostics.dart';
import 'benchmark_history.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter/services.dart';

import 'cache_store.dart';
import 'library_store.dart';
import 'catalog_screen.dart';

class MiauDevAccess {
  const MiauDevAccess({
    this.expectedHash = const String.fromEnvironment('MIAU_DEV_PASSWORD_HASH'),
  });
  final String expectedHash;

  bool get configured => RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(expectedHash);

  bool accepts(String password) {
    if (!configured || password.isEmpty) return false;
    final actual = sha256.convert(utf8.encode(password)).toString();
    final expected = expectedHash.toLowerCase();
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return diff == 0;
  }
}

Future<bool> requestMiauDev(
  BuildContext context, {
  MiauDevAccess access = const MiauDevAccess(),
}) async {
  if (!access.configured) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sobre o Miauboxd'),
        content: const Text(
          'O acesso de desenvolvimento não está configurado nesta versão. Verifique a configuração de build MIAU_DEV_PASSWORD_HASH e instale uma nova versão.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
    return false;
  }
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _DevPasswordDialog(access: access),
  );
  return result == true;
}

class _DevPasswordDialog extends StatefulWidget {
  const _DevPasswordDialog({required this.access});
  final MiauDevAccess access;
  @override
  State<_DevPasswordDialog> createState() => _DevPasswordDialogState();
}

class _DevPasswordDialogState extends State<_DevPasswordDialog> {
  final controller = TextEditingController();
  String? error;
  int attempts = 0;

  void unlock() {
    if (attempts >= 5) return;
    if (widget.access.accepts(controller.text)) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        attempts++;
        error = attempts >= 5
            ? 'Limite de tentativas nesta janela.'
            : 'Senha incorreta.';
        controller.clear();
      });
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Acesso de desenvolvimento'),
    content: TextField(
      controller: controller,
      autofocus: true,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      enabled: attempts < 5,
      onSubmitted: (_) => unlock(),
      decoration: InputDecoration(labelText: 'Senha', errorText: error),
    ),
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: attempts < 5 ? unlock : null,
        child: const Text('Entrar'),
      ),
    ],
  );
}

class MiauDevPage extends StatefulWidget {
  const MiauDevPage({super.key, this.store});
  final LibraryStore? store;
  @override
  State<MiauDevPage> createState() => _MiauDevPageState();
}

class _MiauDevPageState extends State<MiauDevPage> {
  String report = 'Toque em Atualizar para medir.';
  bool busy = false;
  Map<String, Object?>? latest;
  Map<String, dynamic>? previous;
  List<Map<String, dynamic>> history = [];
  String historyMetric = 'ram';
  bool savingReference = false;
  bool restoringReference = true;
  String? historyError;
  Map<String, Object?>? databaseHealth;
  bool checkingDatabase = false;
  bool databaseFailed = false;
  DiscoverOfflineEvaluation? discoverEvaluation;
  bool evaluatingDiscover = false;
  bool discoverEvaluationFailed = false;

  @override
  void initState() {
    super.initState();
    restoreBenchmark();
  }

  Future<void> restoreBenchmark() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rows = await BenchmarkHistory(prefs).read();
      if (mounted) {
        setState(() {
          history = rows;
          previous = rows.lastOrNull;
          historyError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => historyError =
              'Não foi possível ler o histórico. Os dados foram preservados.',
        );
      }
    } finally {
      if (mounted) setState(() => restoringReference = false);
    }
  }

  Future<void> saveBenchmark() async {
    final snapshot = latest;
    if (snapshot == null || savingReference || restoringReference) return;
    setState(() => savingReference = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final rows = await BenchmarkHistory(prefs)
          .append(Map<String, dynamic>.from(snapshot));
      if (mounted) {
        setState(() {
          history = rows;
          previous = rows.lastOrNull;
          historyError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar a medição.')),
        );
      }
    } finally {
      if (mounted) setState(() => savingReference = false);
    }
  }

  String comparison(String key, String unit) {
    final before = previous?[key];
    final after = latest?[key];
    if (before is! num || after is! num) return '—';
    final delta = after - before;
    return '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(1)} $unit';
  }

  Future<void> checkDatabase() async {
    final store = widget.store;
    if (store == null || checkingDatabase) return;
    setState(() {
      checkingDatabase = true;
      databaseFailed = false;
    });
    try {
      final result = await store.inspectHealth();
      if (mounted) setState(() => databaseHealth = result);
    } catch (_) {
      if (mounted) {
        setState(() {
          databaseHealth = null;
          databaseFailed = true;
        });
      }
    } finally {
      if (mounted) setState(() => checkingDatabase = false);
    }
  }

  Future<void> evaluateRecommendations() async {
    final store = widget.store;
    if (store == null || evaluatingDiscover) return;
    final revision = store.revision;
    setState(() {
      evaluatingDiscover = true;
      discoverEvaluation = null;
      discoverEvaluationFailed = false;
    });
    try {
      final entries = await store.read();
      if (!mounted) return;
      if (store.revision != revision) {
        throw StateError('Library changed during evaluation');
      }
      final evaluation = evaluateDiscoverOffline(entries);
      if (store.revision != revision) {
        throw StateError('Library changed during evaluation');
      }
      if (mounted) setState(() => discoverEvaluation = evaluation);
    } catch (_) {
      if (mounted) setState(() => discoverEvaluationFailed = true);
    } finally {
      if (mounted) setState(() => evaluatingDiscover = false);
    }
  }

  Widget discoverEvaluationCard() {
    final evaluation = discoverEvaluation;
    String percent(double value) =>
        '${(value * 100).toStringAsFixed(1).replaceFirst('.', ',')}%';
    return Card(
      child: ExpansionTile(
        title: const Text('Avaliação offline das recomendações'),
        subtitle: const Text('Ranking de obras avaliadas · somente local'),
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              'Compara o ranking adaptativo e o básico por categoria, '
              'retirando do treino parte das obras avaliadas (nota ≥ 4 '
              'ou ≤ 2,5). Usa somente conteúdo já salvo, sem artistas, '
              'favoritos, histórico ou consultas. A amostra é estratificada '
              'pelas notas e exclui identidades e títulos exatos repetidos; '
              'não mede recomendações futuras no catálogo.',
            ),
          ),
          if (widget.store == null)
            const ListTile(
              title: Text('Biblioteca local indisponível nesta sessão.'),
            ),
          if (discoverEvaluationFailed)
            const ListTile(
              title: Text('Avaliação indisponível. Tente novamente.'),
            ),
          if (evaluation != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                '${evaluation.restrictedRated} avaliações excluídas por fonte '
                'restrita · ${evaluation.ambiguousRated} por identidade '
                'repetida ou ambígua.',
              ),
            ),
            for (final row in evaluation.categories)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.category.label,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      '${row.liked} aprovadas · ${row.disliked} rejeitadas'
                      '${row.sample < row.eligible ? ' · amostra limitada: ${row.sample}/${row.eligible}' : ''}',
                    ),
                    if (row.eligible == 0)
                      const Text('Sem avaliações elegíveis.')
                    else if (!row.available && row.heldOut == 0)
                      const Text(
                        'Amostra insuficiente: são necessárias pelo menos '
                        '8 aprovadas e 8 rejeitadas, de obras distintas.',
                      )
                    else if (!row.available)
                      const Text('Ranking indisponível para esta amostra.')
                    else ...[
                      Text(
                        'Treino: ${row.training} · teste: ${row.heldOut} '
                        '(${row.heldOutLiked} aprovadas)',
                      ),
                      Text(
                        'Top 5 adaptativo: ${row.adaptiveHits}/5 aprovadas '
                        '· precisão no Top 5 ${percent(row.precision!)}',
                      ),
                      Text(
                        'Cobertura das aprovadas no teste (recall): '
                        '${row.adaptiveHits}/${row.heldOutLiked} '
                        '(${percent(row.recall!)})',
                      ),
                      Text(
                        'Top 5 básico: ${row.fallbackHits}/5 · base aleatória: '
                        '${row.expectedRandomHits!.toStringAsFixed(1).replaceFirst('.', ',')}/5 esperadas',
                      ),
                      if (row.lowSample)
                        const Text(
                          'Amostra pequena; o resultado é apenas exploratório.',
                        ),
                    ],
                  ],
                ),
              ),
          ],
          TextButton.icon(
            onPressed: widget.store == null || evaluatingDiscover
                ? null
                : evaluateRecommendations,
            icon: const Icon(Icons.assessment_outlined),
            label: Text(
              evaluatingDiscover ? 'Avaliando…' : 'Avaliar biblioteca local',
            ),
          ),
        ],
      ),
    );
  }

  Map<String, Object?> diagnosticReport() => {
    'performance': latest,
    'databaseHealth': databaseHealth,
    'databaseCheckFailed': databaseFailed,
    'apis': {
      for (final row in ApiDiagnostics.metrics.entries)
        row.key: {
          'network': row.value.network,
          'cacheHits': row.value.cacheHits,
          'staleHits': row.value.staleHits,
          'errors': row.value.errors,
          'averageMs': row.value.averageMilliseconds,
        },
    },
    'events': DevEvents.events,
  };

  Future<void> copyReport() async {
    try {
      await Clipboard.setData(
        ClipboardData(
          text: const JsonEncoder.withIndent('  ').convert(diagnosticReport()),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Relatório de diagnóstico copiado.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível copiar o relatório.')),
        );
      }
    }
  }

  Widget metricSummary() {
    final snapshot = latest;
    String value(String key, String unit) {
      final raw = snapshot?[key];
      return raw is num ? '${raw.toStringAsFixed(1)} $unit' : '—';
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final metric in const [
          ('RAM', 'ram', 'MiB'),
          ('CPU', 'cpu', '%'),
          ('FPS estimado', 'fpsEstimate', 'fps'),
          ('P95', 'p95', 'ms'),
          ('Cache', 'cacheRate', '%'),
          ('Inicialização', 'startup', 'ms'),
        ])
          SizedBox(
            width: 140,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      metric.$1,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    Text(
                      value(metric.$2, metric.$3),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> inspect() async {
    if (busy) return;
    setState(() => busy = true);
    final timer = Stopwatch()..start();
    try {
      final cache = await CacheStore.ready();
      final db = widget.store?.db;
      final rows = db == null
          ? null
          : await db.rawQuery('SELECT COUNT(*) AS total FROM library');
      final cacheRows = cache == null
          ? null
          : await cache.db.rawQuery(
              'SELECT namespace, COUNT(*) AS total FROM cache GROUP BY namespace',
            );
      final rss = kIsWeb ? null : ProcessInfo.currentRss / 1048576;
      final peakRss = kIsWeb ? null : ProcessInfo.maxRss / 1048576;
      final cpu = await PerformanceDiagnostics.sampleCpu();
      final native = await PerformanceDiagnostics.nativeMetrics();
      final images = PaintingBinding.instance.imageCache;
      final fps = PerformanceDiagnostics.estimatedFps;
      final version = await PackageInfo.fromPlatform();
      final metrics = ApiDiagnostics.metrics.values;
      final network = metrics.fold<int>(0, (sum, row) => sum + row.network);
      final hits = metrics.fold<int>(0, (sum, row) => sum + row.cacheHits);
      final failures = metrics.fold<int>(0, (sum, row) => sum + row.errors);
      final snapshot = <String, Object?>{
        'version': version.version,
        'build': version.buildNumber,
        'date': DateTime.now().toIso8601String(),
        'ram': rss,
        'peakRam': peakRss,
        'cpu': cpu,
        'cpuMethod': 'androidProcessTimeNormalized',
        'nativeMemory': native,
        'imageCacheBytes': images.currentSizeBytes,
        'imageCacheLimitBytes': images.maximumSizeBytes,
        'imageCacheCount': images.currentSize,
        'liveImages': images.liveImageCount,
        'pendingImages': images.pendingImageCount,
        'libraryCount': rows?.first['total'],
        'startup': PerformanceDiagnostics.startupMs,
        'database': PerformanceDiagnostics.databaseMs,
        'fpsEstimate': fps,
        'refreshRate': PerformanceDiagnostics.refreshRate,
        'frameSamples': PerformanceDiagnostics.sampleCount,
        'frames': PerformanceDiagnostics.frames,
        'slowFrames': PerformanceDiagnostics.slowFrames,
        'p95': PerformanceDiagnostics.sampleCount == 0
            ? null
            : PerformanceDiagnostics.percentile(.95),
        'cacheRate': network + hits == 0 ? null : 100 * hits / (network + hits),
        'network': network,
        'cacheHits': hits,
        'failures': failures,
        'navigation': Map<String, int>.from(
          PerformanceDiagnostics.navigationMs,
        ),
      };
      if (!mounted) return;
      setState(() {
        latest = snapshot;
        report = [
          'RAM do processo: ${rss == null ? 'indisponível' : '${rss.toStringAsFixed(1)} MiB'}',
          'Pico de RAM: ${peakRss == null ? 'indisponível' : '${peakRss.toStringAsFixed(1)} MiB'}',
          'CPU (fração da capacidade total): ${cpu == null ? 'indisponível' : '${cpu.toStringAsFixed(2)}%'}',
          'Cache de imagens: ${(images.currentSizeBytes / 1048576).toStringAsFixed(1)} / ${(images.maximumSizeBytes / 1048576).toStringAsFixed(0)} MiB',
          'Imagens em cache: ${images.currentSize} · vivas: ${images.liveImageCount} · pendentes: ${images.pendingImageCount}',
          if (native != null) ...[
            for (final row in const {
              'pssKiB': 'PSS total',
              'nativePssKiB': 'PSS nativa',
              'dalvikPssKiB': 'PSS Java/ART',
              'otherPssKiB': 'PSS outras',
            }.entries)
              if (native[row.key] != null)
                '${row.value}: ${(native[row.key]! / 1024).toStringAsFixed(1)} MiB',
            if (native['nativeHeapBytes'] != null)
              'Heap nativo alocado: ${(native['nativeHeapBytes']! / 1048576).toStringAsFixed(1)} MiB',
            if (native['javaHeapBytes'] != null)
              'Heap Java usado: ${(native['javaHeapBytes']! / 1048576).toStringAsFixed(1)} MiB',
          ],
          'Heap Dart isolado: não disponível em release.',
          'Primeiro frame: ${PerformanceDiagnostics.startupMs ?? '—'} ms',
          'Leitura da biblioteca: ${PerformanceDiagnostics.databaseMs ?? '—'} ms',
          'FPS estimado em atividade: ${fps?.toStringAsFixed(1) ?? '—'}',
          'Frames medidos: ${PerformanceDiagnostics.frames}',
          'Frames lentos: ${PerformanceDiagnostics.slowFrames}',
          'P95 de build/raster: ${snapshot['p95'] == null ? '—' : PerformanceDiagnostics.percentile(.95).toStringAsFixed(2)} ms',
          'Tela: ${PerformanceDiagnostics.refreshRate.toStringAsFixed(0)} Hz',
          'Cache: $hits / ${network + hits} · Falhas: $failures',
          for (final row in PerformanceDiagnostics.navigationMs.entries)
            '${row.key}: ${row.value} ms',
          'Obras no SQLite: ${rows?.first['total'] ?? 'indisponível'}',
          'Episódios no cache em RAM: ${cache?.memorySize ?? 0}',
          for (final row in cacheRows ?? <Map<String, Object?>>[])
            '${row['namespace']}: ${row['total']}',
          'Tempo da inspeção: ${timer.elapsedMilliseconds} ms',
        ].join('\n');
      });
    } catch (_) {
      if (mounted) setState(() => report = 'Diagnóstico indisponível.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Miau Dev'),
      actions: [
        IconButton(
          tooltip: 'Bloquear Miau Dev',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.lock_rounded),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Desempenho e armazenamento',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                metricSummary(),
                if (busy) const LinearProgressIndicator(),
                ExpansionTile(
                  title: const Text('Detalhes da medição'),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: SelectableText(report),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: busy ? null : inspect,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Atualizar'),
                ),
              ],
            ),
          ),
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Benchmark entre versões',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (historyError != null) Text(historyError!),
                if (previous == null)
                  const Text('Salve uma medição de referência.')
                else ...[
                  DropdownButton<Map<String, dynamic>>(
                    isExpanded: true,
                    value: history.contains(previous) ? previous : null,
                    hint: const Text('Escolher referência'),
                    items: [
                      for (final row in history.reversed)
                        DropdownMenuItem(
                          value: row,
                          child: Text(
                            '${row['version']} · ${row['date'].toString().replaceFirst('T', ' ').split('.').first}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (row) => setState(() => previous = row),
                  ),
                  Text('RAM: ${comparison('ram', 'MiB')}'),
                  Text('Inicialização: ${comparison('startup', 'ms')}'),
                  Text('FPS estimado: ${comparison('fpsEstimate', 'fps')}'),
                  Text('P95: ${comparison('p95', 'ms')}'),
                  Text('Cache: ${comparison('cacheRate', 'p.p.')}'),
                ],
                Wrap(
                  spacing: MiauSpacing.buttonGap,
                  runSpacing: MiauSpacing.buttonGap,
                  children: [
                    TextButton(
                      onPressed:
                          latest == null ||
                              savingReference ||
                              restoringReference ||
                              busy
                          ? null
                          : saveBenchmark,
                      child: const Text('Salvar referência'),
                    ),
                    TextButton(
                      onPressed: latest == null
                          ? null
                          : () async {
                              await Clipboard.setData(
                                ClipboardData(
                                  text: const JsonEncoder.withIndent('  ')
                                      .convert(latest),
                                ),
                              );
                            },
                      child: const Text('Copiar JSON'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (history.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Histórico de benchmarks',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('${history.length} medições locais · todas as versões'),
                  DropdownButton<String>(
                    value: historyMetric,
                    items: const [
                      DropdownMenuItem(value: 'ram', child: Text('RAM (MiB)')),
                      DropdownMenuItem(
                        value: 'startup',
                        child: Text('Inicialização (ms)'),
                      ),
                      DropdownMenuItem(
                        value: 'fpsEstimate',
                        child: Text('FPS estimado'),
                      ),
                      DropdownMenuItem(value: 'p95', child: Text('P95 (ms)')),
                      DropdownMenuItem(
                        value: 'cacheRate',
                        child: Text('Cache (%)'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => historyMetric = value);
                    },
                  ),
                  BenchmarkHistoryChart(rows: history, metric: historyMetric),
                  TextButton(
                    onPressed: () => Clipboard.setData(
                      ClipboardData(text: jsonEncode(history)),
                    ),
                    child: const Text('Copiar histórico JSON'),
                  ),
                  const Text(
                    'Compare sessões com a mesma carga. PSS, RSS e heaps não devem ser somados.',
                  ),
                ],
              ),
            ),
          ),
        Card(
          child: ExpansionTile(
            title: const Text('Integridade do SQLite'),
            subtitle: Text(
              databaseHealth == null
                  ? 'Verificação somente leitura'
                  : databaseHealth!['integrityOk'] == true &&
                        databaseHealth!['foreignKeyViolations'] == 0
                  ? 'Nenhum problema detectado'
                  : 'Verifique os resultados',
            ),
            children: [
              if (widget.store == null)
                const ListTile(title: Text('SQLite indisponível nesta sessão')),
              if (databaseFailed)
                const ListTile(
                  title: Text('Falha na inspeção. Tente novamente.'),
                ),
              if (databaseHealth != null)
                for (final pair in const {
                  'schema': 'Versão do banco',
                  'integrityOk': 'Integridade',
                  'foreignKeyViolations': 'Violações de referência',
                  'works': 'Obras',
                  'activities': 'Atividades indexadas',
                }.entries)
                  ListTile(
                    dense: true,
                    title: Text(pair.value),
                    trailing: Text('${databaseHealth![pair.key]}'),
                  ),
              TextButton.icon(
                onPressed: checkingDatabase || widget.store == null
                    ? null
                    : checkDatabase,
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(
                  checkingDatabase ? 'Verificando…' : 'Verificar integridade',
                ),
              ),
            ],
          ),
        ),
        Card(
          child: ExpansionTile(
            title: const Text('Falhas da sessão'),
            subtitle: Text('${DevEvents.events.length} registros locais'),
            children: [
              if (DevEvents.events.isEmpty)
                const ListTile(title: Text('Nenhuma falha registrada.')),
              for (final event in DevEvents.events.reversed)
                ListTile(
                  dense: true,
                  title: Text('${event['area']} · ${event['category']}'),
                  subtitle: Text('${event['source']} · ${event['date']}'),
                ),
              Wrap(
                spacing: MiauSpacing.buttonGap,
                runSpacing: MiauSpacing.buttonGap,
                children: [
                  TextButton(
                    onPressed: () => setState(() {}),
                    child: const Text('Atualizar registros'),
                  ),
                  TextButton(
                    onPressed: () => setState(DevEvents.clear),
                    child: const Text('Limpar registros'),
                  ),
                ],
              ),
            ],
          ),
        ),
        discoverEvaluationCard(),
        const CatalogSettings(developerOnly: true),
        Card(
          child: ListTile(
            leading: const Icon(Icons.copy_all_rounded),
            title: const Text('Copiar relatório de diagnóstico'),
            subtitle: const Text(
              'Desempenho, APIs, SQLite e falhas; sem credenciais ou obras.',
            ),
            onTap: copyReport,
          ),
        ),
        Card(
          child: ListTile(
            title: const Text('Limpar métricas da sessão'),
            subtitle: const Text('Não altera a biblioteca nem as credenciais'),
            onTap: busy
                ? null
                : () {
                    ApiDiagnostics.reset();
                    PerformanceDiagnostics.reset();
                    setState(() {
                      latest = null;
                      report = 'Toque em Atualizar para medir.';
                    });
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Métricas limpas.')),
                    );
                  },
          ),
        ),
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text(
            'Diagnósticos locais. O modo é bloqueado ao sair desta tela.',
          ),
        ),
      ],
    ),
  );
}

class BenchmarkHistoryChart extends StatelessWidget {
  const BenchmarkHistoryChart({
    super.key,
    required this.rows,
    required this.metric,
  });
  final List<Map<String, dynamic>> rows;
  final String metric;

  @override
  Widget build(BuildContext context) {
    final valid = rows.where((row) => row[metric] is num).toList();
    if (valid.isEmpty) return const Text('Sem medições para este indicador.');
    final maxValue = valid
        .map((row) => (row[metric] as num).toDouble())
        .fold<double>(1, (a, b) => a > b ? a : b);
    return Column(
      children: [
        for (final row in valid.reversed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 100,
                  child: Text(
                    '${row['version'] ?? '—'}\n${row['date']?.toString().split('T').first ?? ''}',
                  ),
                ),
                Expanded(
                  child: LinearProgressIndicator(
                    value: ((row[metric] as num) / maxValue)
                        .clamp(0, 1)
                        .toDouble(),
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 8),
                Text((row[metric] as num).toStringAsFixed(1)),
              ],
            ),
          ),
      ],
    );
  }
}
