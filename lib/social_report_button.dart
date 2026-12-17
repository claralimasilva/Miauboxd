import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';

/// Wire scope: 0 review, 1 review reply, 2 activity reply, 3 activity, 4 profile.
class SocialReportButton extends StatefulWidget {
  const SocialReportButton({
    super.key,
    required this.user,
    required this.target,
    required this.scope,
    this.allowDenounce = true,
    this.onSpoiler,
    this.spoilerMarked = false,
  });
  final String user, target;
  final int scope;
  final bool allowDenounce, spoilerMarked;
  final Future<void> Function()? onSpoiler;
  @override
  State<SocialReportButton> createState() => _SocialReportButtonState();
}

class _SocialReportButtonState extends State<SocialReportButton> {
  bool _busy = false, _sent = false;
  Future<void> _report() async {
    if (_busy || _sent || !widget.allowDenounce) return;
    final reason = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(
          widget.scope == 4 ? 'Denunciar perfil' : 'Denunciar conteúdo',
        ),
        children: [
          for (final (code, label) in const [
            (0, 'Assédio ou discriminação'),
            (1, 'Spam'),
            (2, 'Conteúdo impróprio'),
            (3, 'Spoiler não sinalizado'),
            (4, 'Outro motivo'),
          ])
            if (code != 3 || widget.onSpoiler == null)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, code),
                child: Text(label),
              ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
    if (!mounted || reason == null || _busy || _sent) return;
    setState(() => _busy = true);
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      final headers = await cloud.headers(expectedUser: widget.user);
      final response =
          await IntegrationHttp(client, const Duration(seconds: 20)).post(
            Uri.parse('$cloudUrl/rest/v1/rpc/miauboxd_social_report'),
            headers: headers,
            body: jsonEncode({
              'content_scope': widget.scope,
              'content_id': widget.target,
              'reason_code': reason,
            }),
          );
      await cloud.requireAccount(expectedUser: widget.user);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw CloudFailure(
          AppFailure.message(
            AppFailure.fromStatus(response.statusCode, account: true),
          ),
        );
      }
      if (mounted) {
        setState(() => _sent = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Denúncia registrada para análise.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is CloudFailure
                  ? error.message
                  : AppFailure.describe(error),
            ),
          ),
        );
      }
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose(String value) async {
    if (_busy) return;
    if (value == 'report') {
      await _report();
      return;
    }
    final spoiler = widget.onSpoiler;
    if (spoiler == null || widget.spoilerMarked) return;
    setState(() => _busy = true);
    try {
      await spoiler();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (widget.onSpoiler != null) {
      return PopupMenuButton<String>(
        tooltip: 'Opções de moderação',
        enabled: !_busy,
        icon: Icon(
          widget.spoilerMarked || _sent
              ? Icons.flag_rounded
              : Icons.flag_outlined,
          color: colors.onSurface,
          size: 20,
        ),
        onSelected: _choose,
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'spoiler',
            enabled: !widget.spoilerMarked,
            child: Text(
              widget.spoilerMarked
                  ? 'Marcado como spoiler'
                  : 'Marcar como spoiler',
            ),
          ),
          if (widget.allowDenounce)
            PopupMenuItem(
              value: 'report',
              enabled: !_sent,
              child: Text(_sent ? 'Denúncia registrada' : 'Denunciar'),
            ),
        ],
      );
    }
    return IconButton(
      tooltip: _sent ? 'Denúncia registrada' : 'Denunciar',
      visualDensity: VisualDensity.compact,
      color: colors.onSurface,
      disabledColor: colors.onSurfaceVariant,
      icon: Icon(_sent ? Icons.flag_rounded : Icons.flag_outlined, size: 18),
      onPressed: _busy || _sent ? null : _report,
    );
  }
}
