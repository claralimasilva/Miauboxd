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
  bool ready = false, subscribed = false, busy = false;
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
            () => message =
                'Entre na Conta Miau para receber notificações neste dispositivo.',
          );
        }
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      final available = await prepareWebPush();
      final raw = available ? await currentWebPush() : '';
      if (mounted) {
        setState(() {
          ready = available;
          subscribed =
              raw.isNotEmpty && (prefs.getBool('web_push_opt_in_v1') ?? false);
          message = available
              ? 'Ative ou desative neste dispositivo.'
              : 'No iPhone, instale o app pela Tela de Início (iOS 16.4 ou superior).';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => message = 'Notificações indisponíveis neste navegador.');
      }
    }
  }

  Future<void> toggle() async {
    final prefs = _prefs;
    if (busy || !ready || prefs == null) return;
    setState(() => busy = true);
    try {
      if (subscribed) {
        await WebPushDevices(cloud).disableCurrent();
        await prefs.remove('web_push_opt_in_v1');
        if (mounted) setState(() => subscribed = false);
      } else {
        final raw = await subscribeWebPush(webPushPublicKey);
        try {
          await WebPushDevices(cloud).register(raw);
        } catch (_) {
          await unsubscribeWebPush();
          rethrow;
        }
        await prefs.setBool('web_push_opt_in_v1', true);
        if (mounted) setState(() => subscribed = true);
        await widget.onEnabled?.call();
      }
      if (mounted) {
        setState(
          () => message = subscribed
              ? 'Notificações ativadas neste dispositivo.'
              : 'Notificações desativadas.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message =
              'Não foi possível alterar as notificações. Confira as permissões e a conexão.',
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
        ? Switch(value: subscribed, onChanged: busy ? null : (_) => toggle())
        : null,
    onTap: ready && !busy
        ? toggle
        : !busy
        ? load
        : null,
  );
}
