import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import 'push_retry_policy.dart';

import 'cloud_backup.dart';
import 'web_push_bridge.dart';

const webPushPublicKey = String.fromEnvironment('MIAU_WEB_PUSH_PUBLIC_KEY');
const webPushEnabled = bool.fromEnvironment('MIAU_WEB_PUSH_ENABLED');

class WebPushDevices {
  WebPushDevices(this.cloud);
  final MiauCloud cloud;
  Uri get _table => Uri.parse('$cloudUrl/rest/v1/miau_web_push_devices');

  Future<void> register(String raw, {String? expectedUser}) async {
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
    final user = await cloud.requireAccount(expectedUser: expectedUser);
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

  static Future<void>? _pendingSync;

  static Future<void> syncCurrent() async {
    if (!kIsWeb ||
        !webAccountEnabled ||
        !webPushEnabled ||
        webPushPublicKey.isEmpty) {
      return;
    }
    final inflight = _pendingSync;
    if (inflight != null) return inflight;
    final client = http.Client();
    final work = () async {
      try {
        final cloud = MiauCloud(client);
        await WebPushDevices(cloud).reconcile();
      } catch (_) {
        // Retry only a previously accepted browser subscription.
      } finally {
        client.close();
      }
    }();
    _pendingSync = work;
    try {
      await work;
    } finally {
      if (identical(work, _pendingSync)) _pendingSync = null;
    }
  }

  static const _legacyOptIn = 'web_push_opt_in_v1';
  static const _ownerKey = 'web_push_bound_owner_v2';
  static String intentKey(String user) => 'web_push_intent_v2_$user';
  static String confirmedKey(String user) => 'web_push_confirmed_v2_$user';
  static String cleanupKey(String user) => 'web_push_cleanup_v2_$user';
  static String blockedKey(String user) => 'web_push_blocked_v2_$user';
  static String retryKey(String user) => 'web_push_retry_v2_$user';

  static String? endpointFromRaw(String raw) {
    try {
      final endpoint = (jsonDecode(raw) as Map)['endpoint'];
      if (endpoint is! String || endpoint.length > 2048) return null;
      final uri = Uri.parse(endpoint);
      return uri.scheme == 'https' &&
              uri.userInfo.isEmpty &&
              uri.port == 443 &&
              !uri.hasFragment
          ? endpoint
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _delete(String user, String endpoint) async {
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
      throw const CloudFailure('Remoção pendente do registro remoto.');
    }
  }

  Future<void> _queueCleanup(
    SharedPreferences prefs,
    String user,
    String endpoint,
  ) async {
    final old = prefs.getStringList(cleanupKey(user)) ?? [];
    if (!old.contains(endpoint)) {
      // Endpoint stays exclusively in device-local storage. No keys or token.
      await prefs.setStringList(cleanupKey(user), [...old.take(7), endpoint]);
    }
  }

  Future<void> _flushCleanup(SharedPreferences prefs, String user) async {
    final cleanupRetryKey = 'web_push_cleanup_retry_v2_$user';
    final retry = PushRetryPolicy.decode(prefs.getString(cleanupRetryKey));
    if (retry.waiting(DateTime.now())) return;
    final pending = prefs.getStringList(cleanupKey(user)) ?? [];
    for (final endpoint in pending.take(2)) {
      try {
        await _delete(user, endpoint);
        final current = prefs.getStringList(cleanupKey(user)) ?? [];
        await prefs.setStringList(
          cleanupKey(user),
          current.where((e) => e != endpoint).toList(),
        );
      } catch (_) {
        await prefs.setString(
          cleanupRetryKey,
          retry.failed(DateTime.now()).encode(),
        );
        return;
      }
    }
    await prefs.remove(cleanupRetryKey);
  }

  /// Only a user gesture may create the browser subscription. Subsequent
  /// attempts register an existing subscription; never request permission again.
  Future<void> accept(String raw, String user) async {
    await cloud.requireAccount(expectedUser: user);
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final previousOwner = prefs.getString(_ownerKey);
    if (previousOwner != null && previousOwner != user) {
      await unsubscribeWebPush();
      throw const CloudFailure(
        'Outra conta usava este navegador. Tente ativar novamente.',
      );
    }
    final endpoint = endpointFromRaw(raw);
    if (endpoint == null) throw const FormatException('Inscrição inválida.');
    if (!await prefs.setBool(intentKey(user), true)) {
      await unsubscribeWebPush();
      throw const CloudFailure('Não foi possível guardar a autorização.');
    }
    await prefs.setString(_ownerKey, user);
    await prefs.setBool(blockedKey(user), false);
    await prefs.remove(retryKey(user));
    await reconcile(force: true);
  }

  Future<bool> reconcile({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    await cloud.readSession();
    final user = cloud.userId;
    await prefs.reload();
    if (user == null) {
      await setWebPushDelivery(false);
      return false;
    }
    if (!await prepareWebPush()) return false;
    final raw = await currentWebPush();
    final endpoint = endpointFromRaw(raw);
    final owner = prefs.getString(_ownerKey);
    if (owner != null && owner != user) {
      if (endpoint != null) await _queueCleanup(prefs, owner, endpoint);
      // A browser subscription is shared by accounts. Never bind an endpoint
      // inherited from another session. Explicit action must create a new one.
      if (await unsubscribeWebPush()) await prefs.remove(_ownerKey);
      return false;
    }
    // Never infer the account for legacy unscoped opt-in. Keep the browser
    // subscription private by removing it; users can re-enable explicitly.
    if (owner == null && prefs.getBool(_legacyOptIn) == true) {
      if (await unsubscribeWebPush()) await prefs.remove(_legacyOptIn);
      return false;
    }
    if (prefs.getBool(intentKey(user)) != true ||
        owner != user ||
        prefs.getBool(blockedKey(user)) == true) {
      await setWebPushDelivery(false);
      if (endpoint != null) await unsubscribeWebPush();
      await _flushCleanup(prefs, user);
      return false;
    }
    if (endpoint == null) {
      await setWebPushDelivery(false);
      return false;
    }
    final epoch = await webPushDeliveryEpoch();
    await cloud.requireAccount(expectedUser: user);
    await prefs.reload();
    if (prefs.getBool(blockedKey(user)) == true ||
        prefs.getBool(intentKey(user)) != true ||
        prefs.getString(_ownerKey) != user) {
      return false;
    }
    final confirmed = prefs.getString(confirmedKey(user));
    if (confirmed == endpoint && !force) {
      if (!await setWebPushDelivery(true, epoch: epoch)) return false;
      await _flushCleanup(prefs, user);
      return true;
    }
    final retry = PushRetryPolicy.decode(prefs.getString(retryKey(user)));
    if (!force && retry.waiting(DateTime.now())) return false;
    try {
      // A newly confirmed active endpoint must never be deleted by a retry.
      final queued = prefs.getStringList(cleanupKey(user)) ?? [];
      await prefs.setStringList(
        cleanupKey(user),
        queued.where((e) => e != endpoint).toList(),
      );
      await register(raw, expectedUser: user);
      await cloud.requireAccount(expectedUser: user);
      await prefs.reload();
      if (prefs.getBool(blockedKey(user)) == true ||
          prefs.getBool(intentKey(user)) != true ||
          prefs.getString(_ownerKey) != user) {
        await _queueCleanup(prefs, user, endpoint);
        return false;
      }
      if (!await setWebPushDelivery(true, epoch: epoch)) {
        await _queueCleanup(prefs, user, endpoint);
        return false;
      }
      await prefs.setString(confirmedKey(user), endpoint);
      await prefs.remove(retryKey(user));
      await _flushCleanup(prefs, user);
      return true;
    } catch (_) {
      await prefs.setString(
        retryKey(user),
        retry.failed(DateTime.now()).encode(),
      );
      return false;
    }
  }

  Future<void> disableCurrent({
    String? expectedUser,
    bool preserveIntent = false,
  }) async {
    if (!kIsWeb || !webAccountEnabled) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final owner = prefs.getString(_ownerKey);
    final user = expectedUser ?? cloud.userId ?? owner;
    if (user == null || (owner != null && owner != user)) return;
    // Suppress delivery before writing preferences or attempting remote
    // cleanup. A failed local preference write must never leave a live gate.
    await setWebPushDelivery(false);
    if (!preserveIntent && !await prefs.setBool(intentKey(user), false)) {
      await unsubscribeWebPush();
      throw const CloudFailure('Não foi possível guardar a desativação.');
    }
    if (!await prefs.setBool(blockedKey(user), true)) {
      await unsubscribeWebPush();
      throw const CloudFailure('Não foi possível guardar a desativação.');
    }
    final confirmed = prefs.getString(confirmedKey(user));
    final available = await prepareWebPush();
    final raw = available ? await currentWebPush() : '';
    final endpoint = endpointFromRaw(raw) ?? confirmed;
    if (endpoint != null) await _queueCleanup(prefs, user, endpoint);
    // Local suppression/ unsubscribe ALWAYS precedes remote removal.
    await prefs.remove(confirmedKey(user));
    await prefs.remove(_legacyOptIn);
    final removed = !available || await unsubscribeWebPush();
    if (removed) await prefs.remove(_ownerKey);
    if (cloud.userId == user) await _flushCleanup(prefs, user);
    if (!removed) {
      throw const CloudFailure(
        'Desativação local pendente. Confira as permissões do navegador.',
      );
    }
  }
}
