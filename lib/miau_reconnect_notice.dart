import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'cloud_backup.dart';
import 'miau_auth_dialog.dart';

/// Lives in the app state, not preferences, so dismissal lasts until restart.
class MiauReconnectNoticeSession {
  bool _offered = false;

  bool get offered => _offered;

  bool claim() {
    if (_offered) return false;
    _offered = true;
    return true;
  }
}

/// A nonmodal, local-only invitation for the old connected Android session.
class MiauLegacyReconnectNotice extends StatefulWidget {
  const MiauLegacyReconnectNotice({
    super.key,
    required this.session,
    required this.onConnected,
    this.visible = true,
    this.createCloud,
    this.reconnect,
  });

  final MiauReconnectNoticeSession session;
  final VoidCallback onConnected;
  final bool visible;
  final MiauCloud Function(http.Client)? createCloud;
  final Future<bool> Function(BuildContext, MiauCloud)? reconnect;

  @override
  State<MiauLegacyReconnectNotice> createState() =>
      _MiauLegacyReconnectNoticeState();
}

class _MiauLegacyReconnectNoticeState extends State<MiauLegacyReconnectNotice> {
  bool _shown = false;
  bool _busy = false;
  bool _error = false;
  String? _feedback;
  String? _owner;
  int _ownerRevision = 0;
  int _generation = 0;

  MiauCloud _cloud(http.Client client) =>
      widget.createCloud?.call(client) ?? MiauCloud(client);

  @override
  void initState() {
    super.initState();
    MiauCloud.localAccountRevision.addListener(_accountChanged);
    unawaited(_check());
  }

  @override
  void dispose() {
    _generation++;
    MiauCloud.localAccountRevision.removeListener(_accountChanged);
    super.dispose();
  }

  void _accountChanged() {
    _generation++;
    if (_shown) {
      setState(() {
        _shown = false;
        _owner = null;
      });
    }
    unawaited(_check());
  }

  Future<void> _check() async {
    if (widget.session.offered) return;
    final generation = ++_generation;
    final revision = MiauCloud.localAccountRevision.value;
    final client = http.Client();
    try {
      final cloud = _cloud(client);
      // Only secure local session state; opening the app starts no OAuth flow.
      await cloud.readSession();
      if (!mounted ||
          generation != _generation ||
          revision != MiauCloud.localAccountRevision.value ||
          !cloud.canReconnectOAuth ||
          !MiauAuthDialog.centralAvailable(cloud) ||
          !widget.session.claim()) {
        return;
      }
      setState(() {
        _shown = true;
        _owner = cloud.userId;
        _ownerRevision = revision;
      });
    } catch (_) {
      // Optional invitation must not prevent offline library access.
    } finally {
      client.close();
    }
  }

  void _dismiss() {
    if (_busy) return;
    setState(() {
      _shown = false;
      _owner = null;
    });
  }

  Future<void> _reconnect() async {
    if (_busy || !_shown || !widget.visible) return;
    if (cloudOperationBusy) {
      setState(() {
        _error = false;
        _feedback = 'Sincronização em andamento. Tente novamente em instantes.';
      });
      return;
    }
    final owner = _owner;
    final revision = _ownerRevision;
    if (owner == null || revision != MiauCloud.localAccountRevision.value) {
      _dismiss();
      return;
    }
    cloudOperationBusy = true;
    setState(() {
      _busy = true;
      _error = false;
      _feedback = null;
    });
    final client = http.Client();
    var connected = false;
    int? verifiedRevision;
    try {
      final cloud = _cloud(client);
      await cloud.readSession();
      if (!mounted ||
          revision != MiauCloud.localAccountRevision.value ||
          cloud.userId != owner ||
          !cloud.canReconnectOAuth ||
          !MiauAuthDialog.centralAvailable(cloud)) {
        if (mounted) setState(() => _shown = false);
        return;
      }
      final reconnect = widget.reconnect ?? showMiauReconnectDialog;
      final ok = await reconnect(context, cloud);
      if (!mounted) return;
      if (!ok) {
        if (_shown) {
          setState(() {
            _feedback =
                'Reconexão cancelada. Sua biblioteca continua no aparelho.';
          });
        }
        return;
      }
      verifiedRevision = MiauCloud.localAccountRevision.value;
      await cloud.requireAccount(expectedUser: owner);
      if (verifiedRevision != MiauCloud.localAccountRevision.value ||
          cloud.oauth == null ||
          cloud.session?['oauth_client_id'] != cloud.oauth!.clientId) {
        throw const CloudFailure('Não foi possível confirmar a reconexão.');
      }
      if (!mounted) return;
      connected = true;
      setState(() {
        _shown = false;
        _owner = null;
      });
    } catch (_) {
      if (mounted && _shown) {
        setState(() {
          _error = true;
          _feedback = 'Não foi possível reconectar. Sua biblioteca está no aparelho; tente novamente.';
        });
      }
    } finally {
      client.close();
      cloudOperationBusy = false;
      if (mounted) setState(() => _busy = false);
    }
    if (connected &&
        mounted &&
        verifiedRevision == MiauCloud.localAccountRevision.value) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'Conta Miau reconectada. Sua biblioteca foi preservada.',
          ),
        ),
      );
      widget.onConnected();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_shown || !widget.visible) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Reconecte a Conta Miau para usar recursos novos. Sua biblioteca permanece no aparelho.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurface,
          ),
        ),
        if (_busy) ...[
          const SizedBox(height: 4),
          Semantics(
            liveRegion: true,
            child: const Text('Reconectando sua conta…'),
          ),
          const LinearProgressIndicator(minHeight: 2),
        ],
        if (_feedback != null) ...[
          const SizedBox(height: 4),
          Semantics(
            liveRegion: true,
            child: Text(
              _feedback!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: _error ? theme.colorScheme.error : null,
              ),
            ),
          ),
        ],
      ],
    );
    final actions = Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: [
        TextButton(
          onPressed: _busy ? null : _dismiss,
          child: const Text('Depois'),
        ),
        FilledButton.tonal(
          onPressed: _busy ? null : _reconnect,
          child: const Text('Reconectar'),
        ),
      ],
    );
    return Material(
      key: const ValueKey('miau-legacy-reconnect-notice'),
      color: theme.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth < 620 ||
                MediaQuery.textScalerOf(context).scale(14) > 18;
            return compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [content, const SizedBox(height: 4), actions],
                  )
                : Row(
                    children: [
                      Expanded(child: content),
                      const SizedBox(width: 12),
                      actions,
                    ],
                  );
          },
        ),
      ),
    );
  }
}
