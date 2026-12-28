import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library.dart';
import 'miauyomi_chapter_history.dart';

const miauyomiHistoryEnabled = bool.fromEnvironment(
  'MIAUYOMI_CHAPTER_HISTORY_ENABLED',
);

/// Read only on explicit expansion, never from an app-wide scan.
/// A production build without the approved flag makes no calls.
Future<MiauyomiHistoryResult> fetchMiauyomiHistory({
  required MediaEntry entry,
  required String ownerId,
  required bool Function() current,
}) async {
  if (!miauyomiHistoryEnabled || !current()) {
    throw StateError('Monitor indisponível.');
  }
  final client = http.Client();
  try {
    final cloud = MiauCloud(client);
    await cloud.readSession();
    if (!current() ||
        cloud.userId != ownerId ||
        cloud.oauth == null ||
        cloud.session?['oauth_client_id'] != cloud.oauth!.clientId) {
      throw StateError('Conta Miau indisponível.');
    }
    final headers = await cloud.headers(expectedUser: ownerId);
    if (!current()) throw StateError('Conta alterada.');
    final response = await IntegrationHttp(client, const Duration(seconds: 20))
        .post(
          Uri.parse('$cloudUrl/rest/v1/rpc/miauboxd_miauyomi_history_v1'),
          headers: headers,
          body: jsonEncode({
            'p_record_id': entry.id,
            'p_incarnation_id': entry.incarnationId,
            'p_identity': MiauyomiChapterHistory.identity(entry),
          }),
        );
    await cloud.requireAccount(expectedUser: ownerId);
    if (!current() ||
        cloud.session?['oauth_client_id'] != cloud.oauth!.clientId ||
        response.statusCode != 200 ||
        response.bodyBytes.length > 128 * 1024) {
      // Missing consent/link/route and errors are never displayed as zero.
      throw StateError('Monitor indisponível.');
    }
    return MiauyomiHistoryResult.parse(
      jsonDecode(response.body),
      ownerId: ownerId,
      entry: entry,
    );
  } finally {
    client.close();
  }
}

class MiauyomiChapterHistoryPanel extends StatefulWidget {
  const MiauyomiChapterHistoryPanel({
    super.key,
    required this.entry,
    required this.ownerId,
    required this.current,
  });
  final MediaEntry entry;
  final String ownerId;
  final bool Function() current;

  @override
  State<MiauyomiChapterHistoryPanel> createState() =>
      _MiauyomiChapterHistoryPanelState();
}

class _MiauyomiChapterHistoryPanelState
    extends State<MiauyomiChapterHistoryPanel> {
  int _epoch = 0;
  bool _busy = false;
  bool _failed = false;
  MiauyomiHistoryResult? _result;

  @override
  void dispose() {
    _epoch++;
    _result?.history.dispose();
    super.dispose();
  }

  Future<void> _changed(bool open) async {
    final epoch = ++_epoch;
    setState(() {
      _result?.history.dispose();
      _result = null;
      _failed = false;
      _busy = open;
    });
    if (!open) return;
    bool current() => mounted && epoch == _epoch && widget.current();
    try {
      final result = await fetchMiauyomiHistory(
        entry: widget.entry,
        ownerId: widget.ownerId,
        current: current,
      );
      if (!current()) {
        result.history.dispose();
        return;
      }
      setState(() {
        _result = result;
        _busy = false;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _failed = true;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: MiauCloud.localAccountRevision,
    builder: (context, _, _) {
      if (!widget.current()) return const SizedBox.shrink();
      final result = _result;
      final chapters =
          result?.history.forWork(
            [widget.entry],
            activeOwner: widget.ownerId,
            id: widget.entry.id,
          ) ??
          const <MiauyomiChapterRead>[];
      return ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Capítulos lidos no Miauyomi'),
        onExpansionChanged: _changed,
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_failed)
            const ListTile(
              title: Text(
                'Monitor indisponível. Verifique o vínculo e a Conta Miau.',
              ),
            ),
          if (result != null && chapters.isEmpty)
            const ListTile(
              title: Text('Nenhum capítulo registrado neste vínculo.'),
            ),
          for (final chapter in chapters)
            ListTile(
              leading: const Icon(Icons.check_circle_outline),
              title: Text(chapter.label),
              subtitle: Text(
                'Registrado em ${MaterialLocalizations.of(context).formatShortDate(chapter.at.toLocal())}',
              ),
            ),
          if (result?.truncated == true)
            const ListTile(
              title: Text(
                'Exibindo os 100 capítulos registrados mais recentes.',
              ),
            ),
        ],
      );
    },
  );
}
