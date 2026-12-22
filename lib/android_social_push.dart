import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_updater.dart';
import 'cloud_backup.dart';
import 'platform_support.dart';
import 'notification_defaults.dart';
import 'push_retry_policy.dart';
import 'social_notifications.dart';
import 'price_alerts.dart';

enum AndroidPushResult {
  registered('Este aparelho foi registrado.'),
  unsupported('Avisos na gaveta estão disponíveis somente no APK Android.'),
  configuration(
    'Este APK não contém a configuração do Firebase. Atualize o aplicativo.',
  ),
  account('Entre novamente na Conta Miau para ativar os avisos.'),
  disabled('Avisos da conta desativados nas preferências ou neste aparelho.'),
  permission('Permita notificações do Miauboxd nas configurações do Android.'),
  channel('Ative as categorias desejadas nas configurações do Android.'),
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
  pending(
    'Ativação aceita. Registro pendente; tentaremos novamente ao abrir o app.',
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
  static String choiceKey(String user) => 'android_social_push_choice_v2_$user';
  static String _retryKey(String user) => 'android_push_retry_v2_$user';
  static String _cleanupKey(String user) => 'android_push_cleanup_v2_$user';

  static Future<void> _queueCleanup(
    SharedPreferences prefs,
    String owner,
    String device,
  ) async {
    if (!RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(device)) return;
    final old = prefs.getStringList(_cleanupKey(owner)) ?? [];
    if (!old.contains(device)) {
      await prefs.setStringList(_cleanupKey(owner), [...old.take(7), device]);
    }
  }

  static Future<void> _flushCleanup(
    MiauCloud cloud,
    SharedPreferences prefs,
    String owner, {
    String? currentDevice,
  }) async {
    final retryKey = 'android_push_cleanup_retry_v2_$owner';
    final retry = PushRetryPolicy.decode(prefs.getString(retryKey));
    if (retry.waiting(DateTime.now())) return;
    final old = prefs.getStringList(_cleanupKey(owner)) ?? [];
    for (final device in old.take(2)) {
      try {
        if (device != currentDevice) await _delete(cloud, owner, device);
        final current = prefs.getStringList(_cleanupKey(owner)) ?? [];
        await prefs.setStringList(
          _cleanupKey(owner),
          current.where((d) => d != device).toList(),
        );
      } catch (_) {
        await prefs.setString(retryKey, retry.failed(DateTime.now()).encode());
        return;
      }
    }
    await prefs.remove(retryKey);
  }

  static String _weeklyDefaultKey(String user) =>
      'android_weekly_default_initialized_v1_$user';
  static String? _weeklyAttemptUser;
  static DateTime? _weeklyAttemptAt;

  static bool wanted(SharedPreferences prefs, String user) =>
      NotificationDefaults.deviceWanted(
        explicitChoice: prefs.getBool(choiceKey(user)),
        legacyDecision: prefs.getBool(promptDecisionKey(user)) == true,
        previouslyRegistered: prefs.getString(preference) == user,
      );

  /// A permission already granted before an upgrade counts as consent too.
  /// The marker only defaults in-app preferences; it never bypasses Android.
  static Future<void> notePermissionGranted() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(NotificationDefaults.androidPermissionKey) != true) {
      await prefs.setBool(NotificationDefaults.androidPermissionKey, true);
    }
  }

  static Future<bool> requestPermissionAndReconcile() async {
    if (!isAndroidNative) return false;
    final allowed =
        await androidServices.invokeMethod<bool>('requestNotifications') ==
        true;
    if (allowed) {
      await notePermissionGranted();
      // A pre-grant foreground check may still be finishing. Queue this
      // exact post-grant attempt rather than coalescing it with that result.
      unawaited(syncDetailed(force: true));
    }
    return allowed;
  }

  static Future<void> _ensureWeeklyDefault(
    MiauCloud cloud,
    SharedPreferences prefs,
    String user,
  ) async {
    if (prefs.getBool(_weeklyDefaultKey(user)) == true) return;
    final now = DateTime.now();
    if (_weeklyAttemptUser == user &&
        _weeklyAttemptAt != null &&
        now.difference(_weeklyAttemptAt!) < const Duration(hours: 1)) {
      return;
    }
    _weeklyAttemptUser = user;
    _weeklyAttemptAt = now;
    try {
      // Atomic SQL insert-if-missing. An explicit false from any device wins.
      await SocialNotifications(cloud).defaultWeekly(user);
      await cloud.requireAccount(expectedUser: user);
      await prefs.setBool(_weeklyDefaultKey(user), true);
    } catch (_) {
      // Older servers or offline devices may retry on a later foreground.
    }
  }

  static bool _registeredSocialAllowed = false;
  static String? _registered;
  static DateTime? _registeredAt;

  static Future<bool> _backendAllowsPush(
    MiauCloud cloud,
    SharedPreferences prefs,
    String user,
  ) async {
    _registeredSocialAllowed = await SocialNotifications(cloud).enabled(user);
    if (_registeredSocialAllowed) {
      await _ensureWeeklyDefault(cloud, prefs, user);
    }
    // Price watches are individually opted in and independent of the
    // community switch. Do not create watches or reactivate social notices.
    final existingWatch =
        !_registeredSocialAllowed &&
        priceAlertsEnabled &&
        await PriceAlerts(cloud).hasEnabledWatch(user);
    return NotificationDefaults.backendAllowsPush(
      socialEnabled: _registeredSocialAllowed,
      priceWatchEnabled: existingWatch,
    );
  }

  static Future<void> _queue = Future.value();
  static Future<AndroidPushResult>? _foregroundSync;

  static Future<Map<Object?, Object?>> state({String? user}) async {
    if (!isAndroidNative) return {};
    try {
      final native = await androidServices.invokeMapMethod<Object?, Object?>(
        'socialPushState',
      );
      final prefs = await SharedPreferences.getInstance();
      return {
        ...?native,
        'registeredOwner': prefs.getString(preference),
        'wanted': user != null && wanted(prefs, user),
        'masterEnabled': prefs.getBool(NotificationDefaults.masterKey) ?? true,
      };
    } catch (_) {
      return {};
    }
  }

  static bool isRegistered(Map<Object?, Object?> state, String? user) =>
      user != null &&
      state['configured'] == true &&
      state['allowed'] == true &&
      state['masterEnabled'] != false &&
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
    final registeredOwner = prefs.getString(preference);
    // Preserve an old confirmed registration on logout or system permission
    // changes. Never replace an explicit new opt-out.
    if (registeredOwner != null &&
        prefs.getBool(choiceKey(registeredOwner)) == null) {
      await prefs.setBool(choiceKey(registeredOwner), true);
    }
    final oldOwner = old['owner'];
    final oldDevice = old['device'];
    if (oldOwner is String && oldDevice is String) {
      await _queueCleanup(prefs, oldOwner, oldDevice);
    }
    await androidServices.invokeMethod<void>('socialPushClear');
    _registered = null;
    _registeredAt = null;
    _registeredSocialAllowed = false;
    await prefs.remove(preference);
    final owner = old['owner'];
    final device = old['device'];
    if (owner is String && device is String && cloud.userId == owner) {
      try {
        await _flushCleanup(cloud, prefs, owner);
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

  static Future<void> disable(MiauCloud cloud, String expectedUser) async {
    if (!isAndroidNative) return;
    final prefs = await SharedPreferences.getInstance();
    await cloud.requireAccount(expectedUser: expectedUser);
    if (!await prefs.setBool(choiceKey(expectedUser), false)) {
      throw const CloudFailure('Não foi possível desativar os avisos.');
    }
    // Drop the local native binding before waiting for any queued registration.
    final local = await state();
    if (local['owner'] == expectedUser ||
        prefs.getString(preference) == expectedUser) {
      final device = local['device'];
      if (device is String) await _queueCleanup(prefs, expectedUser, device);
      await androidServices.invokeMethod<void>('socialPushClear');
    }
    final work = _queue.then((_) async {
      await cloud.requireAccount(expectedUser: expectedUser);
      final newer = await state();
      if (newer['owner'] == expectedUser ||
          prefs.getString(preference) == expectedUser) {
        await _clear(cloud, prefs);
      }
      await _flushCleanup(cloud, prefs, expectedUser);
    });
    _queue = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    await work;
  }

  static Future<bool> sync({bool enable = false}) async =>
      (await syncDetailed(enable: enable)).success;

  static Future<AndroidPushResult> syncDetailed({
    bool enable = false,
    bool force = false,
    String? expectedUser,
  }) async {
    if (!isAndroidNative) return AndroidPushResult.unsupported;
    final automatic = !enable && !force && expectedUser == null;
    final pending = _foregroundSync;
    if (automatic && pending != null) return pending;
    final work = _queue.then(
      (_) => _sync(enable: enable, force: force, expectedUser: expectedUser),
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
    required bool force,
    String? expectedUser,
  }) async {
    final client = http.Client();
    SharedPreferences? retryPrefs;
    String? retryUser;
    Future<AndroidPushResult> finish(AndroidPushResult result) async {
      final prefs = retryPrefs;
      final user = retryUser;
      if (prefs != null && user != null) {
        if (result == AndroidPushResult.registered) {
          await prefs.remove(_retryKey(user));
        } else if ([
          AndroidPushResult.network,
          AndroidPushResult.server,
          AndroidPushResult.firebase,
          AndroidPushResult.binding,
        ].contains(result)) {
          final retry = PushRetryPolicy.decode(
            prefs.getString(_retryKey(user)),
          );
          await prefs.setString(
            _retryKey(user),
            retry.failed(DateTime.now()).encode(),
          );
        }
      }
      return result;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final user = cloud.userId;
      if (expectedUser != null && user != expectedUser) {
        return AndroidPushResult.account;
      }
      var local = await state();
      if (local.isEmpty) return await finish(AndroidPushResult.binding);
      if (local['allowed'] == true) await notePermissionGranted();
      final localOwner = prefs.getString(cloudLocalOwnerKey);
      final matchingAccount =
          prefs.getBool(cloudResetPendingKey) != true &&
          (localOwner == null || localOwner == user);
      if (user == null || !matchingAccount) {
        if (local['owner'] != null ||
            local['device'] != null ||
            prefs.getString(preference) != null) {
          await _clear(cloud, prefs);
        }
        return AndroidPushResult.account;
      }
      retryPrefs = prefs;
      retryUser = user;
      // Clear an obsolete binding before ever requesting a new token.
      if ((local['owner'] != null && local['owner'] != user) ||
          (prefs.getString(preference) != null &&
              prefs.getString(preference) != user)) {
        await _clear(cloud, prefs);
        await cloud.requireAccount(expectedUser: user);
        local = await state();
        if (local.isEmpty) return await finish(AndroidPushResult.binding);
      }
      if (enable && !await prefs.setBool(choiceKey(user), true)) {
        return await finish(AndroidPushResult.binding);
      }
      final masterEnabled =
          prefs.getBool(NotificationDefaults.masterKey) ?? true;
      if (!NotificationDefaults.shouldReconcile(
        signedIn: true,
        matchingAccount: matchingAccount,
        masterEnabled: masterEnabled,
        deviceWanted: wanted(prefs, user),
      )) {
        if (local['owner'] != null ||
            local['device'] != null ||
            prefs.getString(preference) != null) {
          await _clear(cloud, prefs);
        }
        await _flushCleanup(cloud, prefs, user);
        return AndroidPushResult.disabled;
      }
      if (local['configured'] != true) return AndroidPushResult.configuration;
      if (local['allowed'] != true) {
        if (enable) {
          // Only an explicit user action can request permission here.
          final allowed = await androidServices.invokeMethod<bool>(
            'requestNotifications',
          );
          if (allowed != true) return AndroidPushResult.permission;
          await notePermissionGranted();
          local = await state();
        } else {
          if (local['owner'] != null || local['device'] != null) {
            await _clear(cloud, prefs);
          }
          return AndroidPushResult.permission;
        }
      }
      if (!NotificationDefaults.mayRequestToken(
        systemPermission: local['allowed'] == true,
        allowedChannel: local['channelAllowed'] != false,
      )) {
        return local['allowed'] != true
            ? AndroidPushResult.permission
            : AndroidPushResult.channel;
      }
      if (!enable &&
          PushRetryPolicy.decode(prefs.getString(_retryKey(user)))
              .waiting(DateTime.now())) {
        return AndroidPushResult.pending;
      }
      final recent =
          !enable &&
          !force &&
          isRegistered(local, user) &&
          _registered != null &&
          _registeredAt != null &&
          DateTime.now().difference(_registeredAt!) < const Duration(hours: 24);
      if (!recent) {
        // Check the account preference before creating a Firebase token for
        // an unregistered device. A refusal never changes server settings.
        if (!await _backendAllowsPush(cloud, prefs, user)) {
          if (local['owner'] != null || local['device'] != null) {
            await _clear(cloud, prefs);
          }
          return AndroidPushResult.disabled;
        }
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
        return await finish(AndroidPushResult.firebase);
      }
      final identity = '$user:$device:$token';
      if (!enable &&
          isRegistered(local, user) &&
          identity == _registered &&
          _registeredAt != null &&
          DateTime.now().difference(_registeredAt!) <
              const Duration(hours: 24)) {
        // The server rechecks social opt-out before every delivery. A
        // preference change in this app revokes immediately. Retry a failed
        // default-only weekly request no more than once per hour.
        if (recent && _registeredSocialAllowed) {
          await _ensureWeeklyDefault(cloud, prefs, user);
        }
        return await finish(AndroidPushResult.registered);
      }
      if (recent) {
        // Firebase rotated a token since our cached confirmation.
        if (!await _backendAllowsPush(cloud, prefs, user)) {
          await _clear(cloud, prefs);
          return AndroidPushResult.disabled;
        }
      }
      await _flushCleanup(cloud, prefs, user, currentDevice: device);
      final headers = await cloud.headers(expectedUser: user);
      final response = await client
          .post(
            Uri.parse('$cloudUrl/rest/v1/miauboxd_android_push_devices')
                .replace(queryParameters: {'on_conflict': 'user_id,device_id'}),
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
        return await finish(AndroidPushResult.fromHttp(response.statusCode));
      }
      await cloud.requireAccount(expectedUser: user);
      if (!wanted(prefs, user) ||
          prefs.getBool(NotificationDefaults.masterKey) == false) {
        await _queueCleanup(prefs, user, device);
        await _clear(cloud, prefs);
        await _flushCleanup(cloud, prefs, user);
        return AndroidPushResult.disabled;
      }
      final bound = await androidServices.invokeMethod<bool>('socialPushBind', {
        'owner': user,
        'device': device,
      });
      if (bound != true) {
        await _queueCleanup(prefs, user, device);
        // Avoid retaining an orphan registration if the channel or device
        // binding changed during the network request.
        try {
          await _delete(cloud, user, device);
        } catch (_) {
          // A remote registration cannot display a message without the
          // corresponding local account/device binding.
        }
        return await finish(AndroidPushResult.binding);
      }
      if (!await prefs.setString(preference, user)) {
        await _clear(cloud, prefs);
        return await finish(AndroidPushResult.binding);
      }
      _registered = identity;
      _registeredAt = DateTime.now();
      return await finish(AndroidPushResult.registered);
    } on PlatformException catch (error) {
      return await finish(AndroidPushResult.fromNativeCode(error.code));
    } on TimeoutException {
      return await finish(AndroidPushResult.network);
    } on http.ClientException {
      return await finish(AndroidPushResult.network);
    } on CloudFailure {
      return AndroidPushResult.authorization;
    } catch (_) {
      return await finish(AndroidPushResult.server);
    } finally {
      client.close();
    }
  }
}
