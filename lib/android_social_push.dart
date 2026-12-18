import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_updater.dart';
import 'cloud_backup.dart';
import 'platform_support.dart';

enum AndroidPushResult {
  registered('Este aparelho foi registrado.'),
  unsupported('Avisos na gaveta estão disponíveis somente no APK Android.'),
  configuration(
    'Este APK não contém a configuração do Firebase. Atualize o aplicativo.',
  ),
  account('Entre novamente na Conta Miau para ativar os avisos.'),
  disabled('Avisos sociais desativados neste aparelho.'),
  permission('Permita notificações do Miauboxd nas configurações do Android.'),
  channel('Ative o canal Comunidade Miauboxd nas configurações do Android.'),
  firebase(
    'Não foi possível obter o registro do Firebase. Verifique a conexão e o Google Play Services.',
  ),
  authorization(
    'O servidor recusou a autorização. Entre novamente na Conta Miau e tente de novo.',
  ),
  server(
    'Não foi possível registrar o aparelho no servidor. Tente novamente mais tarde.',
  ),
  binding(
    'Não foi possível confirmar a ativação neste aparelho. Tente novamente.',
  ),
  network(
    'Não foi possível conectar ao serviço de notificações. Verifique a internet.',
  );

  const AndroidPushResult(this.message);
  final String message;
  bool get success => this == registered;
  bool get needsSettings => this == permission || this == channel;

  static AndroidPushResult fromNativeCode(String code) => switch (code) {
    'firebase_config' => configuration,
    'permission' => permission,
    'channel' => channel,
    'firebase_token' => firebase,
    _ => binding,
  };

  static AndroidPushResult fromHttp(int status) =>
      status == 401 || status == 403 ? authorization : server;
}

/// Optional per-device push. No token is stored in Flutter preferences,
/// backup payloads or logs. Native delivery also verifies the bound account.
class AndroidSocialPush {
  static const preference = 'android_social_push_owner_v1';
  static String promptDecisionKey(String user) =>
      'android_social_push_prompt_decided_v1_$user';
  static String? _registered;
  static DateTime? _registeredAt;
  static Future<void> _queue = Future.value();
  static Future<AndroidPushResult>? _foregroundSync;

  static Future<Map<Object?, Object?>> state() async {
    if (!isAndroidNative) return {};
    try {
      final native = await androidServices.invokeMapMethod<Object?, Object?>(
        'socialPushState',
      );
      final prefs = await SharedPreferences.getInstance();
      return {...?native, 'registeredOwner': prefs.getString(preference)};
    } catch (_) {
      return {};
    }
  }

  static bool isRegistered(Map<Object?, Object?> state, String? user) =>
      user != null &&
      state['configured'] == true &&
      state['allowed'] == true &&
      state['channelAllowed'] != false &&
      state['owner'] == user &&
      state['registeredOwner'] == user &&
      state['device'] is String &&
      (state['device'] as String).isNotEmpty;

  static Future<void> openSettings() async {
    if (!isAndroidNative) return;
    await androidServices.invokeMethod<bool>('openNotificationSettings');
  }

  static Future<void> _delete(
    MiauCloud cloud,
    String user,
    String device,
  ) async {
    final headers = await cloud.headers(expectedUser: user);
    final response = await cloud.client
        .delete(
          Uri.parse('$cloudUrl/rest/v1/miauboxd_android_push_devices').replace(
            queryParameters: {'user_id': 'eq.$user', 'device_id': 'eq.$device'},
          ),
          headers: headers,
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const CloudFailure('Não foi possível remover o registro remoto.');
    }
  }

  static Future<void> _clear(MiauCloud cloud, SharedPreferences prefs) async {
    final old = await state();
    await androidServices.invokeMethod<void>('socialPushClear');
    _registered = null;
    _registeredAt = null;
    await prefs.remove(preference);
    final owner = old['owner'];
    final device = old['device'];
    if (owner is String && device is String && cloud.userId == owner) {
      try {
        await _delete(cloud, owner, device);
      } catch (_) {
        // Local binding is already gone; stale server registrations expire.
      }
    }
  }

  static Future<void> revoke(MiauCloud cloud) async {
    if (!isAndroidNative) return;
    final prefs = await SharedPreferences.getInstance();
    final work = _queue.then((_) => _clear(cloud, prefs));
    _queue = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    await work;
  }

  static Future<bool> sync({bool enable = false}) async =>
      (await syncDetailed(enable: enable)).success;

  static Future<AndroidPushResult> syncDetailed({
    bool enable = false,
    String? expectedUser,
  }) async {
    if (!isAndroidNative) return AndroidPushResult.unsupported;
    final automatic = !enable && expectedUser == null;
    final pending = _foregroundSync;
    if (automatic && pending != null) return pending;
    final work = _queue.then(
      (_) => _sync(enable: enable, expectedUser: expectedUser),
    );
    _queue = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    if (!automatic) return work;
    _foregroundSync = work;
    try {
      return await work;
    } finally {
      if (identical(_foregroundSync, work)) _foregroundSync = null;
    }
  }

  static Future<AndroidPushResult> _sync({
    required bool enable,
    String? expectedUser,
  }) async {
    final client = http.Client();
    try {
      final prefs = await SharedPreferences.getInstance();
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final user = cloud.userId;
      if (expectedUser != null && user != expectedUser) {
        return AndroidPushResult.account;
      }
      final local = await state();
      if (local.isEmpty) return AndroidPushResult.binding;
      if (local['configured'] != true) return AndroidPushResult.configuration;
      if (user == null ||
          (prefs.getString(cloudLocalOwnerKey) != null &&
              prefs.getString(cloudLocalOwnerKey) != user) ||
          (local['owner'] != null && local['owner'] != user)) {
        await _clear(cloud, prefs);
        return AndroidPushResult.account;
      }
      if (!enable && prefs.getString(preference) != user) {
        if (local['owner'] != null) await _clear(cloud, prefs);
        return AndroidPushResult.disabled;
      }
      if (enable) {
        final allowed = await androidServices.invokeMethod<bool>(
          'requestNotifications',
        );
        if (allowed != true) return AndroidPushResult.permission;
      } else if (local['allowed'] != true) {
        await _clear(cloud, prefs);
        return AndroidPushResult.permission;
      }
      if (local['channelAllowed'] == false) {
        return AndroidPushResult.channel;
      }
      final registration = await androidServices
          .invokeMapMethod<String, String>('socialPushToken')
          .timeout(const Duration(seconds: 15));
      final token = registration?['token'];
      final device = registration?['device'];
      if (token == null ||
          token.isEmpty ||
          device == null ||
          device.isEmpty ||
          token.length > 4096) {
        return AndroidPushResult.firebase;
      }
      final identity = '$user:$device:$token';
      if (!enable &&
          isRegistered(local, user) &&
          identity == _registered &&
          _registeredAt != null &&
          DateTime.now().difference(_registeredAt!) <
              const Duration(hours: 24)) {
        return AndroidPushResult.registered;
      }
      final headers = await cloud.headers(expectedUser: user);
      final response = await client
          .post(
            Uri.parse(
              '$cloudUrl/rest/v1/miauboxd_android_push_devices',
            ).replace(queryParameters: {'on_conflict': 'user_id,device_id'}),
            headers: {
              ...headers,
              'Prefer': 'resolution=merge-duplicates,return=minimal',
            },
            body: jsonEncode({
              'user_id': user,
              'device_id': device,
              'token': token,
            }),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return AndroidPushResult.fromHttp(response.statusCode);
      }
      await cloud.requireAccount(expectedUser: user);
      final bound = await androidServices.invokeMethod<bool>('socialPushBind', {
        'owner': user,
        'device': device,
      });
      if (bound != true) {
        // Avoid retaining an orphan registration if the channel or device
        // binding changed during the network request.
        try {
          await _delete(cloud, user, device);
        } catch (_) {
          // A remote registration cannot display a message without the
          // corresponding local account/device binding.
        }
        return AndroidPushResult.binding;
      }
      if (!await prefs.setString(preference, user)) {
        await _clear(cloud, prefs);
        return AndroidPushResult.binding;
      }
      _registered = identity;
      _registeredAt = DateTime.now();
      return AndroidPushResult.registered;
    } on PlatformException catch (error) {
      return AndroidPushResult.fromNativeCode(error.code);
    } on TimeoutException {
      return AndroidPushResult.network;
    } on http.ClientException {
      return AndroidPushResult.network;
    } on CloudFailure {
      return AndroidPushResult.authorization;
    } catch (_) {
      return AndroidPushResult.server;
    } finally {
      client.close();
    }
  }
}
