import 'dart:convert';

import 'package:http/http.dart' as http;

import 'catalog_screen.dart';
import 'psn_auth.dart';

class PsnSession {
  static const key = 'psn_authorization_v1';
  static const legacyKey = 'psn_access_token';
  static Future<String?>? _pending;

  static Future<String?> access(http.Client client) {
    return _pending ??= _access(client).whenComplete(() => _pending = null);
  }

  static Future<String?> _access(http.Client client) async {
    final raw = await storage.read(key: key);
    if (raw == null) return storage.read(key: legacyKey);
    final current = PsnAuthorization.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
    if (!current.expired) return current.accessToken;
    if (current.refreshToken.isEmpty) {
      throw StateError('Reconecte a conta PlayStation.');
    }
    final renewed = await PsnAuth(client).refresh(current.refreshToken);
    if (await storage.read(key: key) != raw) return null;
    await storage.write(key: key, value: jsonEncode(renewed.toJson()));
    return renewed.accessToken;
  }

  static Future<void> connect(PsnAuthorization auth) async {
    await storage.write(key: key, value: jsonEncode(auth.toJson()));
    await storage.delete(key: legacyKey);
  }

  static Future<void> disconnect() async {
    await storage.delete(key: key);
    await storage.delete(key: legacyKey);
  }
}
