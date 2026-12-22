import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backup.dart';
import 'integration_http.dart';
import 'miau_awards_page.dart';
import 'library.dart';
import 'notification_defaults.dart';
import 'platform_support.dart';

class AwardNotice {
  const AwardNotice(this.year, this.phase);
  final int year;
  final String phase;
  String get id => '$year:$phase';
  String? get title => switch (phase) {
    'open' => 'A votação das premiações começou!',
    'deadline' => 'Últimos três dias para votar',
    'results' => 'Os vencedores das premiações foram divulgados!',
    _ => null,
  };
  static AwardNotice? parse(Object? json) {
    if (json is! Map || json['year'] is! int || json['phase'] is! String) {
      return null;
    }
    final row = AwardNotice(json['year'] as int, json['phase'] as String);
    return row.title == null ? null : row;
  }
}

/// Public metadata only; one bounded request per five minutes, no polling,
/// no API calls when the feature or the user's opt-in is disabled.
class AwardNoticeSource {
  static DateTime? _at;
  static AwardNotice? _cached;
  static Future<AwardNotice?>? _pending;
  static Future<AwardNotice?> read() {
    final pending = _pending;
    if (pending != null) return pending;
    if (_at != null &&
        DateTime.now().difference(_at!) < const Duration(minutes: 5)) {
      return Future.value(_cached);
    }
    final operation = _fetch();
    _pending = operation;
    return operation;
  }

  static Future<AwardNotice?> _fetch() async {
    final client = http.Client();
    try {
      final response =
          await IntegrationHttp(client, const Duration(seconds: 15)).post(
            Uri.parse('$cloudUrl/rest/v1/rpc/miauboxd_award_notice'),
            headers: {'apikey': cloudKey, 'Content-Type': 'application/json'},
            body: '{}',
          );
      if (response.statusCode != 200) throw StateError('Notice unavailable');
      _cached = AwardNotice.parse(jsonDecode(response.body));
      _at = DateTime.now();
      return _cached;
    } finally {
      client.close();
      _pending = null;
    }
  }
}

class AwardInboxTile extends StatefulWidget {
  const AwardInboxTile({
    super.key,
    this.user,
    this.showPreference = true,
    this.preferenceOnly = false,
    this.onOpenWork,
  });
  final Future<void> Function(MediaEntry)? onOpenWork;
  final bool showPreference;
  final bool preferenceOnly;
  final String? user;
  @override
  State<AwardInboxTile> createState() => _AwardInboxTileState();
}

class _AwardInboxTileState extends State<AwardInboxTile> {
  SharedPreferences? prefs;
  bool enabled = false, loading = false, failed = false, saving = false;
  AwardNotice? notice;
  String? seen;
  String get key => 'miau_award_notice_v1:${widget.user ?? 'local'}';
  @override
  void initState() {
    super.initState();
    restore();
  }

  Future<void> restore() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      prefs = p;
      enabled = NotificationDefaults.awardEnabled(
        explicitChoice: p.getBool(key),
        masterEnabled: p.getBool(NotificationDefaults.masterKey) ?? true,
        androidPermissionGranted:
            isAndroidNative &&
            p.getBool(NotificationDefaults.androidPermissionKey) == true,
      );
      seen = p.getString('$key:seen');
    });
    if (enabled && !widget.preferenceOnly) await load();
  }

  Future<void> load() async {
    if (!enabled || loading) return;
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      final row = await AwardNoticeSource.read();
      if (mounted && enabled) setState(() => notice = row);
    } catch (_) {
      if (mounted && enabled) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> toggle(bool value) async {
    if (prefs == null || saving) return;
    setState(() => saving = true);
    try {
      final ok = await prefs!.setBool(key, value);
      if (!ok) throw StateError('Preference unavailable');
      if (!mounted) return;
      setState(() {
        enabled = value;
        if (!value) {
          notice = null;
          failed = false;
        }
      });
      if (value && !widget.preferenceOnly) await load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível salvar a preferência.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> open(AwardNotice row) async {
    await prefs?.setString('$key:seen', row.id);
    if (!mounted) return;
    setState(() => seen = row.id);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MiauAwardsPage(onOpenWork: widget.onOpenWork),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (widget.showPreference)
        SwitchListTile(
          dense: true,
          title: const Text('Avisos das premiações'),
          subtitle: const Text('Abertura, prazo e resultados nesta central.'),
          value: enabled,
          onChanged: prefs == null || saving ? null : toggle,
        ),
      if (enabled && loading) const LinearProgressIndicator(),
      if (enabled && failed)
        TextButton(
          onPressed: load,
          child: const Text('Tentar consultar os avisos novamente'),
        ),
      if (enabled && notice != null)
        ListTile(
          leading: const Icon(Icons.emoji_events_outlined),
          title: Text(
            notice!.title!,
            style: TextStyle(
              fontWeight: seen == notice!.id
                  ? FontWeight.normal
                  : FontWeight.bold,
            ),
          ),
          subtitle: Text('Edição ${notice!.year}'),
          trailing: seen == notice!.id
              ? null
              : const Icon(Icons.circle, size: 9),
          onTap: () => open(notice!),
        ),
    ],
  );
}
