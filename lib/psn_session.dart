import 'dart:convert';

import 'package:http/http.dart' as http;

import 'catalog_screen.dart';
import 'psn_auth.dart';

class PsnSession {
  static const key = 'psn_authorization_v1';
  static const legacyKey = 'psn_access_token';
  static Future<String?>? _pending;
  static int _generation = 0;

  static Future<String?> access(http.Client client) {
    final existing = _pending;
    if (existing != null) return existing;
    final generation = _generation;
    final operation = _access(client, generation);
    _pending = operation;
    return operation.whenComplete(() {
      if (identical(_pending, operation)) _pending = null;
    });
  }

  static Future<String?> _access(http.Client client, int generation) async {
    final raw = await storage.read(key: key);
    if (generation != _generation) return null;
    if (raw == null) {
      final legacy = await storage.read(key: legacyKey);
      return generation == _generation ? legacy : null;
    }
    final current = PsnAuthorization.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
    if (!current.expired) return current.accessToken;
    if (current.refreshToken.isEmpty) {
      throw StateError('Reconecte a conta PlayStation.');
    }
    final renewed = await PsnAuth(client).refresh(current.refreshToken);
    if (await storage.read(key: key) != raw || generation != _generation) {
      return null;
    }
    await storage.write(key: key, value: jsonEncode(renewed.toJson()));
    return renewed.accessToken;
  }

  static Future<void> connect(PsnAuthorization auth) async {
    _generation++;
    _pending = null;
    await storage.write(key: key, value: jsonEncode(auth.toJson()));
    await storage.delete(key: legacyKey);
  }

  static Future<void> disconnect() async {
    _generation++;
    _pending = null;
    await storage.delete(key: key);
    await storage.delete(key: legacyKey);
  }
}
