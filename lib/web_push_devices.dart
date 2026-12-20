import 'dart:convert';

import 'cloud_backup.dart';
import 'web_push_bridge.dart';

const webPushPublicKey = String.fromEnvironment('MIAU_WEB_PUSH_PUBLIC_KEY');
const webPushEnabled = bool.fromEnvironment('MIAU_WEB_PUSH_ENABLED');

class WebPushDevices {
  WebPushDevices(this.cloud);
  final MiauCloud cloud;
  Uri get _table => Uri.parse('$cloudUrl/rest/v1/miau_web_push_devices');

  Future<void> register(String raw) async {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final endpoint = data['endpoint'] as String;
    final keys = data['keys'] as Map;
    final uri = Uri.parse(endpoint);
    if (uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        uri.hasFragment ||
        endpoint.length > 2048 ||
        !RegExp(r'^[A-Za-z0-9_-]{87}$').hasMatch(keys['p256dh'] as String) ||
        !RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(keys['auth'] as String)) {
      throw const FormatException('Inscrição inválida.');
    }
    final user = await cloud.requireAccount();
    final headers = await cloud.headers(expectedUser: user);
    final response = await cloud.client
        .post(
          _table.replace(
            queryParameters: {'on_conflict': 'user_id,app_id,endpoint'},
          ),
          headers: {
            ...headers,
            'Prefer': 'resolution=merge-duplicates,return=minimal',
          },
          body: jsonEncode({
            'user_id': user,
            'app_id': 'miauboxd',
            'endpoint': endpoint,
            'p256dh': keys['p256dh'],
            'auth_key': keys['auth'],
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const CloudFailure('Não foi possível registrar notificações.');
    }
  }

  Future<void> disableCurrent() async {
    if (!await prepareWebPush()) return;
    final raw = await currentWebPush();
    if (raw.isEmpty) return;
    final endpoint = (jsonDecode(raw) as Map)['endpoint'] as String;
    final user = await cloud.requireAccount();
    final headers = await cloud.headers(expectedUser: user);
    final response = await cloud.client
        .delete(
          _table.replace(
            queryParameters: {
              'user_id': 'eq.$user',
              'app_id': 'eq.miauboxd',
              'endpoint': 'eq.$endpoint',
            },
          ),
          headers: headers,
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const CloudFailure(
        'Não foi possível remover as notificações deste dispositivo.',
      );
    }
    if (!await unsubscribeWebPush()) {
      throw const CloudFailure(
        'Não foi possível desativar as notificações do navegador.',
      );
    }
  }
}
