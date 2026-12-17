import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_updater.dart';
import 'cloud_backup.dart';
import 'platform_support.dart';

/// Optional per-device push. No token is stored in Flutter preferences,
/// backup payloads or logs. Native delivery also verifies the bound account.
class AndroidSocialPush {
  static const preference = 'android_social_push_owner_v1';
  static String? _registered;
  static DateTime? _registeredAt;
  static Future<void> _queue = Future.value();

  static Future<Map<Object?, Object?>> state() async {
    if (!isAndroidNative) return {};
    try {
      return await androidServices.invokeMapMethod<Object?, Object?>(
            'socialPushState',
          ) ??
          {};
    } catch (_) {
      return {};
    }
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

  static Future<bool> sync({bool enable = false}) async {
    if (!isAndroidNative) return false;
    final work = _queue.then((_) => _sync(enable: enable));
    _queue = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }

  static Future<bool> _sync({required bool enable}) async {
    final client = http.Client();
    try {
      final prefs = await SharedPreferences.getInstance();
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final user = cloud.userId;
      final local = await state();
      if (local['configured'] != true) return false;
      if (user == null ||
          (prefs.getString(cloudLocalOwnerKey) != null &&
              prefs.getString(cloudLocalOwnerKey) != user) ||
          (local['owner'] != null && local['owner'] != user)) {
        await _clear(cloud, prefs);
        return false;
      }
      if (!enable && prefs.getString(preference) != user) {
        if (local['owner'] != null) await _clear(cloud, prefs);
        return false;
      }
      if (enable) {
        final allowed = await androidServices.invokeMethod<bool>(
          'requestNotifications',
        );
        if (allowed != true) return false;
      } else if (local['allowed'] != true) {
        await _clear(cloud, prefs);
        return false;
      }
      final registration = await androidServices
          .invokeMapMethod<String, String>('socialPushToken')
          .timeout(const Duration(seconds: 15));
      final token = registration?['token'];
      final device = registration?['device'];
      if (token == null || device == null || token.length > 4096) return false;
      final identity = '$user:$device:$token';
      if (!enable &&
          identity == _registered &&
          _registeredAt != null &&
          DateTime.now().difference(_registeredAt!) <
              const Duration(hours: 24)) {
        return true;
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
      if (response.statusCode < 200 || response.statusCode >= 300) return false;
      await cloud.requireAccount(expectedUser: user);
      final bound = await androidServices.invokeMethod<bool>('socialPushBind', {
        'owner': user,
        'device': device,
      });
      if (bound != true) return false;
      if (!await prefs.setString(preference, user)) {
        await _clear(cloud, prefs);
        return false;
      }
      _registered = identity;
      _registeredAt = DateTime.now();
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }
}
