// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'cloud_backup.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'web_push_bridge.dart';
import 'web_push_devices.dart';

class WebPushTile extends StatefulWidget {
  const WebPushTile({super.key, this.onEnabled});
  final Future<void> Function()? onEnabled;
  @override
  State<WebPushTile> createState() => _WebPushTileState();
}

class _WebPushTileState extends State<WebPushTile> {
  final client = http.Client();
  late final cloud = MiauCloud(client);
  SharedPreferences? _prefs;
  bool ready = false, wanted = false, subscribed = false, busy = false;
  String? _user;
  String message = 'Notificações no navegador e no app instalado.';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (!webPushEnabled || webPushPublicKey.isEmpty) {
      if (mounted) {
        setState(
          () => message = 'Notificações web aguardam ativação do serviço.',
        );
      }
      return;
    }
    try {
      await cloud.readSession();
      if (cloud.userId == null) {
        if (mounted) {
          setState(
            () => message = 'Entre na Conta Miau para receber notificações neste dispositivo.',
          );
        }
        return;
      }
      final user = cloud.userId!;
      _user = user;
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      final available = await prepareWebPush();
      final confirmed = available
          ? await WebPushDevices(cloud).reconcile()
          : false;
      if (mounted) {
        setState(() {
          ready = available;
          wanted = prefs.getBool(WebPushDevices.intentKey(user)) == true;
          subscribed = confirmed;
          message = available
              ? (wanted && !subscribed
                    ? 'Ativação pendente. Tente novamente quando houver conexão.'
                    : 'Ative ou desative neste dispositivo.')
              : 'No iPhone, instale o app pela Tela de Início (iOS 16.4 ou superior).';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => message = 'Notificações indisponíveis neste navegador.');
      }
    }
  }

  Future<void> retry() async {
    final user = _user;
    if (busy || !ready || user == null || !wanted) return;
    setState(() => busy = true);
    try {
      // This is explicitly tapped; the browser may need user activation again.
      final raw = await subscribeWebPush(webPushPublicKey);
      await WebPushDevices(cloud).accept(raw, user);
      final confirmed = await WebPushDevices(cloud).reconcile();
      if (mounted) {
        setState(() {
          subscribed = confirmed;
          message = confirmed
              ? 'Notificações ativadas neste dispositivo.'
              : 'Registro pendente. Verifique a conexão.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message =
              'Registro pendente. Verifique a conexão e as permissões.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> toggle() async {
    final prefs = _prefs;
    final user = _user;
    if (busy || !ready || prefs == null || user == null) return;
    setState(() => busy = true);
    try {
      if (wanted) {
        // Reflect explicit refusal even when server cleanup is offline.
        setState(() {
          wanted = false;
          subscribed = false;
        });
        await WebPushDevices(cloud).disableCurrent(expectedUser: user);
      } else {
        // Browser permission must start synchronously from this gesture.
        final raw = await subscribeWebPush(webPushPublicKey);
        await WebPushDevices(cloud).accept(raw, user);
        final confirmed = await WebPushDevices(cloud).reconcile();
        if (mounted) {
          setState(() {
            wanted = true;
            subscribed = confirmed;
          });
        }
        if (confirmed) await widget.onEnabled?.call();
      }
      if (mounted) {
        setState(
          () => message = subscribed
              ? 'Notificações ativadas neste dispositivo.'
              : wanted
              ? 'Ativação pendente. O registro será retomado ao abrir o app.'
              : 'Notificações desativadas.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message = wanted ? 'Ativação pendente. Confira a conexão.' : 'Avisos desativados neste navegador; confira a permissão se a remoção estiver pendente.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.notifications_outlined),
    title: const Text('Notificações Web'),
    subtitle: Text(message),
    trailing: ready
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (wanted && !subscribed)
                IconButton(
                  tooltip: 'Retomar ativação',
                  icon: const Icon(Icons.refresh),
                  onPressed: busy ? null : retry,
                ),
              Switch(value: wanted, onChanged: busy ? null : (_) => toggle()),
            ],
          )
        : null,
    onTap: ready && !busy
        ? (wanted && !subscribed ? retry : toggle)
        : !busy
        ? load
        : null,
  );
}
