import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backup.dart';
import 'android_social_push.dart';
import 'game_prices.dart';
import 'library.dart';

/// Roll out only after the private SQL, OAuth allowlist and price worker are
/// deployed and verified. Old installations must not query missing tables.
const priceAlertsEnabled = bool.fromEnvironment('MIAU_PRICE_ALERTS_ENABLED');

class PriceWatch {
  const PriceWatch({required this.enabled, this.targetCents});
  final bool enabled;
  final int? targetCents;
}

class PriceNotice {
  const PriceNotice({
    required this.id,
    required this.appId,
    required this.current,
    required this.regular,
    required this.discount,
    required this.at,
    required this.seen,
    this.expiry,
  });
  final String id;
  final int appId, current, regular, discount;
  final DateTime at;
  final DateTime? expiry;
  final bool seen;

  factory PriceNotice.fromJson(Map row) => PriceNotice(
    id: row['id'] as String,
    appId: row['app_id'] as int,
    current: row['price_cents'] as int,
    regular: row['regular_cents'] as int,
    discount: row['discount'] as int,
    at: DateTime.parse(row['created_at'] as String),
    expiry: DateTime.tryParse(row['expires_at'] as String? ?? ''),
    seen: row['seen'] == true,
  );
}

int? parsePriceTarget(String value) {
  final text = value.trim();
  if (!RegExp(r'^\d{1,7}(?:[,.]\d{1,2})?$').hasMatch(text)) return null;
  final parts = text.replaceAll(',', '.').split('.');
  return int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
}

class PriceAlerts {
  PriceAlerts(this.cloud);
  final MiauCloud cloud;
  static const watches = 'miauboxd_price_watches';
  static const notices = 'miauboxd_price_notices';

  Future<dynamic> _request(
    String table,
    String user, {
    required String method,
    Map<String, String> query = const {},
    Map<String, Object?>? body,
    String? prefer,
  }) async {
    final headers = await cloud.headers(expectedUser: user);
    final uri = Uri.parse('$cloudUrl/rest/v1/$table').replace(
      queryParameters: {...query, if (method != 'POST') 'user_id': 'eq.$user'},
    );
    final response = await (() {
      final h = {
        ...headers,
        'Content-Type': 'application/json',
        'Prefer': ?prefer,
      };
      switch (method) {
        case 'POST':
          return cloud.client.post(uri, headers: h, body: jsonEncode(body));
        case 'PATCH':
          return cloud.client.patch(uri, headers: h, body: jsonEncode(body));
        default:
          return cloud.client.get(uri, headers: h);
      }
    })().timeout(const Duration(seconds: 20));
    await cloud.requireAccount(expectedUser: user);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const CloudFailure('Não foi possível acessar os alertas de preço.');
    }
    return response.body.isEmpty ? null : jsonDecode(response.body);
  }

  Future<bool> hasEnabledWatch(String user) async {
    if (!priceAlertsEnabled) return false;
    final rows = await _request(
      watches,
      user,
      method: 'GET',
      query: {'select': 'app_id', 'enabled': 'eq.true', 'limit': '1'},
    );
    return rows is List && rows.isNotEmpty;
  }

  Future<PriceWatch> read(String user, int appId) async {
    final rows = await _request(
      watches,
      user,
      method: 'GET',
      query: {
        'select': 'enabled,target_cents',
        'app_id': 'eq.$appId',
        'limit': '1',
      },
    ) as List;
    if (rows.isEmpty) return const PriceWatch(enabled: false);
    final row = rows.single as Map;
    return PriceWatch(
      enabled: row['enabled'] == true,
      targetCents: row['target_cents'] as int?,
    );
  }

  Future<void> save(String user, int appId, PriceWatch watch) async {
    if (appId < 1 ||
        appId > 4294967295 ||
        (watch.targetCents != null &&
            (watch.targetCents! < 0 || watch.targetCents! > 999999999))) {
      throw const FormatException('Preferência inválida.');
    }
    final updated = await _request(
      watches,
      user,
      method: 'PATCH',
      query: {'app_id': 'eq.$appId', 'select': 'app_id'},
      prefer: 'return=representation',
      body: {'enabled': watch.enabled, 'target_cents': watch.targetCents},
    ) as List;
    if (updated.isEmpty) {
      await _request(
        watches,
        user,
        method: 'POST',
        prefer: 'return=minimal',
        body: {
          'user_id': user,
          'app_id': appId,
          'enabled': watch.enabled,
          'target_cents': watch.targetCents,
        },
      );
    }
    // A watch can be the only desired push category on this device.
    unawaited(AndroidSocialPush.syncDetailed(force: true, expectedUser: user));
  }

  /// Removing a watch also removes its state and old notices via FK cascade.
  Future<void> cancel(String user, Iterable<int> ids) async {
    final apps = ids.toSet().toList();
    for (var start = 0; start < apps.length; start += 50) {
      final group = apps.skip(start).take(50).join(',');
      final headers = await cloud.headers(expectedUser: user);
      final uri = Uri.parse('$cloudUrl/rest/v1/$watches').replace(
        queryParameters: {'user_id': 'eq.$user', 'app_id': 'in.($group)'},
      );
      final response = await cloud.client
          .delete(uri, headers: headers)
          .timeout(const Duration(seconds: 20));
      await cloud.requireAccount(expectedUser: user);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const CloudFailure(
          'Não foi possível cancelar os alertas de preço.',
        );
      }
    }
  }

  Future<List<PriceNotice>> inbox(String user) async {
    final rows = await _request(
      notices,
      user,
      method: 'GET',
      query: {
        'select': 'id,app_id,price_cents,regular_cents,discount,created_at,expires_at,seen',
        'order': 'created_at.desc,id.desc',
        'limit': '100',
      },
    ) as List;
    return rows.map((row) => PriceNotice.fromJson(row as Map)).toList();
  }

  Future<void> mark(String user, {String? id}) async {
    await _request(
      notices,
      user,
      method: 'PATCH',
      query: {if (id != null) 'id': 'eq.$id', 'seen': 'eq.false'},
      body: {'seen': true},
      prefer: 'return=minimal',
    );
  }
}

Set<int> plannedSteamIds(Iterable<MediaEntry> entries) => {
  for (final entry in entries)
    if (entry.status == MediaStatus.planned) ?steamPriceAppId(entry),
};

/// Only cancel IDs explicitly removed from the committed local wishlist.
/// Never replace all remote watches using a possibly stale/offline snapshot.
class PriceWatchCancellation {
  static const ownerKey = 'price_watch_local_owner_v1';
  static String pendingKey(String user) =>
      'price_watch_pending_cancel_v1:$user';
  static Future<void> _tail = Future.value();

  static Future<void> _serial(Future<void> Function() task) {
    final next = _tail.then((_) => task());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  static Future<void> enqueue(
    SharedPreferences prefs,
    Set<int> before,
    Set<int> after,
  ) async {
    if (!priceAlertsEnabled) return;
    final removed = before.difference(after);
    if (removed.isEmpty) return;
    final user = prefs.getString(ownerKey);
    final libraryOwner = prefs.getString(cloudLocalOwnerKey);
    if (user == null || (libraryOwner != null && libraryOwner != user)) return;
    final client = http.Client();
    try {
      await MiauCloud(client).requireAccount(expectedUser: user);
    } on CloudFailure {
      return;
    } finally {
      client.close();
    }
    await _serial(() async {
      final key = pendingKey(user);
      final pending = {
        ...?prefs.getStringList(key),
        ...removed.map((id) => '$id'),
      };
      if (!await prefs.setStringList(key, pending.toList())) {
        throw StateError('Fila de cancelamento indisponível.');
      }
    });
  }

  static Future<void> _flush(
    SharedPreferences prefs,
    PriceAlerts service,
    String user,
  ) async {
    final key = pendingKey(user);
    final raw = prefs.getStringList(key) ?? const [];
    if (raw.isEmpty) return;
    final ids = raw
        .map(int.tryParse)
        .whereType<int>()
        .where((id) => id > 0 && id <= 4294967295)
        .toSet();
    if (ids.isNotEmpty) await service.cancel(user, ids);
    await prefs.remove(key);
  }

  static Future<void> flush(SharedPreferences prefs) async {
    if (!priceAlertsEnabled) return;
    final user = prefs.getString(ownerKey);
    if (user == null ||
        (prefs.getStringList(pendingKey(user)) ?? const []).isEmpty) {
      return;
    }
    final client = http.Client();
    try {
      await _serial(() async {
        final cloud = MiauCloud(client);
        await cloud.requireAccount(expectedUser: user);
        await _flush(prefs, PriceAlerts(cloud), user);
      });
    } catch (_) {
      // Preserve the queue for the next foreground connection.
    } finally {
      client.close();
    }
  }

  static Future<void> save(
    SharedPreferences prefs,
    PriceAlerts service,
    String user,
    int appId,
    PriceWatch watch,
  ) => _serial(() async {
    final libraryOwner = prefs.getString(cloudLocalOwnerKey);
    if (libraryOwner != null && libraryOwner != user) {
      throw const CloudFailure('Biblioteca vinculada a outra conta.');
    }
    await service.cloud.requireAccount(expectedUser: user);
    await _flush(prefs, service, user);
    if (!await prefs.setString(ownerKey, user)) {
      throw StateError('Não foi possível vincular os alertas.');
    }
    await service.save(user, appId, watch);
  });
}

Future<void> showPriceWatch(BuildContext context, MediaEntry entry) async {
  final appId = steamPriceAppId(entry);
  if (!priceAlertsEnabled ||
      appId == null ||
      entry.status != MediaStatus.planned) {
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => _PriceWatchSheet(appId: appId, title: entry.title),
  );
}

class _PriceWatchSheet extends StatefulWidget {
  const _PriceWatchSheet({required this.appId, required this.title});
  final int appId;
  final String title;
  @override
  State<_PriceWatchSheet> createState() => _PriceWatchSheetState();
}

class _PriceWatchSheetState extends State<_PriceWatchSheet> {
  final _client = http.Client();
  late final _cloud = MiauCloud(_client);
  late final _service = PriceAlerts(_cloud);
  final _target = TextEditingController();
  String? _user;
  String? _error;
  bool _loading = true, _saving = false, _ready = false;
  bool _enabled = false, _custom = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final user = await _cloud.requireAccount();
      final watch = await _service.read(user, widget.appId);
      if (!mounted) return;
      setState(() {
        _user = user;
        _enabled = watch.enabled;
        _custom = watch.targetCents != null;
        if (watch.targetCents != null) {
          _target.text = (watch.targetCents! / 100)
              .toStringAsFixed(2)
              .replaceAll('.', ',');
        }
        _ready = true;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Entre na Conta Miau e confira sua conexão para configurar alertas.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    final user = _user;
    if (!_ready || _saving || user == null) return;
    final target = _custom ? parsePriceTarget(_target.text) : null;
    if (_enabled && _custom && target == null) {
      setState(() => _error = 'Informe um valor válido em reais.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await PriceWatchCancellation.save(
        await SharedPreferences.getInstance(),
        _service,
        user,
        widget.appId,
        PriceWatch(enabled: _enabled, targetCents: target),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Não foi possível salvar a preferência. Tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _target.dispose();
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      0,
      16,
      24 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Alertas de preço',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(widget.title),
          const Text('Steam • Brasil (R\$)'),
          if (_loading) const LinearProgressIndicator(),
          if (_ready) ...[
            SwitchListTile(
              title: const Text('Receber alertas'),
              value: _enabled,
              onChanged: _saving ? null : (v) => setState(() => _enabled = v),
            ),
            if (_enabled) ...[
              SwitchListTile(
                title: const Text('Definir preço-alvo'),
                subtitle: const Text(
                  'Desativado: avisa quando houver desconto.',
                ),
                value: _custom,
                onChanged: _saving ? null : (v) => setState(() => _custom = v),
              ),
              if (_custom)
                TextField(
                  controller: _target,
                  enabled: !_saving,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Preço-alvo em reais',
                    prefixText: 'R\$ ',
                  ),
                ),
            ],
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Salvando…' : 'Salvar'),
            ),
          ],
          if (_error != null) Text(_error!),
        ],
      ),
    ),
  );
}
