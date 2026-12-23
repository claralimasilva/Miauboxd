import 'platform_support.dart';

import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_updater.dart';
import 'catalog_screen.dart';
import 'library.dart';
import 'web_push_schedule.dart';
import 'home_widgets.dart';
import 'releases.dart';
import 'release_agenda_page.dart';
import 'release_inbox.dart';
import 'api_cache.dart';

class ReleaseCalendarController extends ChangeNotifier {
  ReleaseCalendarController(this.prefs) : inbox = ReleaseInbox(prefs);
  final SharedPreferences prefs;
  final ReleaseInbox inbox;
  bool busy = false;
  bool disposed = false;
  http.Client? _refreshClient;
  List<MediaEntry>? _queuedEntries;
  List<MediaEntry>? _latestSchedule;
  int _scheduleGeneration = 0;
  List<EpisodeRelease> releases = [];
  bool get enabled => prefs.getBool('notifications_enabled') ?? true;
  int get hour => prefs.getInt('release_reminder_hour') ?? 18;
  Set<String> get muted => (prefs.getStringList('release_muted') ?? []).toSet();

  void restore() {
    try {
      final data =
          jsonDecode(prefs.getString('release_calendar') ?? '[]') as List;
      releases = data
          .map((row) => EpisodeRelease.fromJson(row as Map<String, dynamic>))
          .toList();
    } catch (_) {
      releases = [];
    }
  }

  Future<void> syncInbox(List<MediaEntry> entries) async {
    if (disposed) return;
    try {
      await inbox.reconcile(
        releases,
        entries,
        now: DateTime.now(),
        enabled: enabled,
        muted: muted,
        reminderHour: hour,
      );
    } catch (_) {
      // Local notification storage must not prevent library writes.
    }
  }

  Future<void> schedule(List<MediaEntry> entries) async {
    if (disposed) return;
    final ticket = ++_scheduleGeneration;
    final snapshot = List<MediaEntry>.of(entries);
    _latestSchedule = snapshot;
    await syncInbox(snapshot);
    if (disposed || ticket != _scheduleGeneration) return;
    if (isWebRuntime) {
      await WebPushSchedule.sync(
        'episode',
        webEpisodeEvents(
          snapshot,
          releases,
          DateTime.now(),
          enabled: enabled,
          muted: muted,
        ),
        prefs,
      );
      return;
    }
    if (!isAndroidNative) return;
    if (disposed || ticket != _scheduleGeneration) return;
    final rows = [
      for (final release in releaseNoticeEvents(
        eligibleReleases(
          releases,
          snapshot,
          now: DateTime.now(),
          enabled: enabled,
          muted: muted,
          recoverRecent: true,
        ),
        reminderHour: hour,
      ))
        {...release.toJson(), 'key': release.key},
    ];
    try {
      await androidServices.invokeMethod<bool>('scheduleReleases', {
        'json': jsonEncode(rows),
      });
    } catch (_) {
      // Android permissions and alarms remain subject to system settings.
    }
    if (!disposed && ticket == _scheduleGeneration) {
      await publishHomeWidgets(snapshot, releases, prefs);
    }
  }

  Future<void> refresh(List<MediaEntry> entries, {bool manual = false}) async {
    if (disposed) return;
    final now = DateTime.now();
    final tracked = entries
        .where((entry) => releaseTracked(entry, now))
        .toList();
    final ids = tracked.map((entry) => entry.id).toSet().toList()..sort();
    final completedIds =
        tracked
            .where(
              (entry) =>
                  entry.episodic && entry.status == MediaStatus.completed,
            )
            .map((entry) => entry.id)
            .toSet()
            .toList()
          ..sort();
    final signature = jsonEncode(ids);
    final completedSignature = jsonEncode(completedIds);
    final last = prefs.getInt('release_catalog_checked_at_v1') ?? 0;
    final elapsed = now.millisecondsSinceEpoch - last;
    final same = prefs.getString('release_catalog_checked_ids_v1') == signature;
    final lastCompleted = prefs.getInt('release_completed_checked_at_v1') ?? 0;
    final elapsedCompleted = now.millisecondsSinceEpoch - lastCompleted;
    final sameCompleted =
        prefs.getString('release_completed_checked_ids_v1') ==
        completedSignature;
    final completedDue =
        manual ||
        !sameCompleted ||
        elapsedCompleted < 0 ||
        elapsedCompleted >= const Duration(hours: 24).inMilliseconds;
    if (same &&
        !completedDue &&
        elapsed >= 0 &&
        elapsed < Duration(minutes: manual ? 5 : 120).inMilliseconds) {
      return;
    }
    if (busy) {
      _queuedEntries = entries;
      return;
    }
    busy = true;
    notifyListeners();
    final client = ApiCacheClient(
      http.Client(),
      prefs,
      background: true,
      isCancelled: () => disposed,
    );
    _refreshClient = client;
    try {
      String tmdb = '';
      String rawg = '';
      try {
        tmdb = await storage.read(key: 'tmdb') ?? '';
        rawg = await storage.read(key: 'rawg') ?? '';
      } catch (_) {
        // Other providers remain available.
      }
      final next = await fetchReleases(
        client,
        List.of(entries),
        now: DateTime.now(),
        tmdb: tmdb,
        rawg: rawg,
        reminderHour: hour,
        previous: releases,
        includeCompleted: completedDue,
      );
      if (disposed) return;

      releases = next
          .where((release) => ids.contains(release.entryId))
          .toList();
      await prefs.setString(
        'release_calendar',
        jsonEncode(releases.map((release) => release.toJson()).toList()),
      );
      await prefs.setString('release_catalog_checked_ids_v1', signature);
      await prefs.setInt(
        'release_catalog_checked_at_v1',
        now.millisecondsSinceEpoch,
      );
      if (completedDue) {
        await prefs.setString(
          'release_completed_checked_ids_v1',
          completedSignature,
        );
        await prefs.setInt(
          'release_completed_checked_at_v1',
          now.millisecondsSinceEpoch,
        );
      }
      if (!disposed) await schedule(_latestSchedule ?? entries);
    } finally {
      client.close();
      _refreshClient = null;
      busy = false;
      if (!disposed) {
        notifyListeners();
        final queued = _queuedEntries;
        _queuedEntries = null;
        if (queued != null) await refresh(queued);
      }
    }
  }

  Future<void> toggle(String id, List<MediaEntry> entries) async {
    final next = muted;
    if (!next.remove(id)) next.add(id);
    await prefs.setStringList('release_muted', next.toList());
    if (disposed) return;
    notifyListeners();
    await schedule(entries);
  }

  Future<void> changeHour(int value, List<MediaEntry> entries) async {
    await prefs.setInt('release_reminder_hour', value);
    if (disposed) return;
    releases = [
      for (final release in releases)
        if (release.exactTime)
          release
        else
          EpisodeRelease(
            entryId: release.entryId,
            title: release.title,
            episode: release.episode,
            at: DateTime(
              release.at.toLocal().year,
              release.at.toLocal().month,
              release.at.toLocal().day,
              value,
            ),
            exactTime: false,
            wholeWork: release.wholeWork,
            targetId: release.targetId,
          ),
    ];
    notifyListeners();
    await prefs.setString(
      'release_calendar',
      jsonEncode(releases.map((release) => release.toJson()).toList()),
    );
    await schedule(entries);
    await refresh(entries);
  }

  @override
  void dispose() {
    disposed = true;
    _queuedEntries = null;
    _refreshClient?.close();
    inbox.dispose();
    super.dispose();
  }
}

class ReleaseCalendarPage extends StatefulWidget {
  const ReleaseCalendarPage({
    super.key,
    required this.controller,
    required this.entries,
    required this.onOpen,
  });
  final ReleaseCalendarController controller;
  final List<MediaEntry> entries;
  final Future<void> Function(MediaEntry) onOpen;

  @override
  State<ReleaseCalendarPage> createState() => _ReleaseCalendarPageState();
}

class _ReleaseCalendarPageState extends State<ReleaseCalendarPage> {
  ReleaseCalendarController get controller => widget.controller;
  List<MediaEntry> get entries => widget.entries;
  Future<void> onOpen(MediaEntry entry) async {
    await widget.onOpen(entry);
    if (mounted) setState(() {});
  }

  Future<void> _openAgenda() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReleaseAgendaPage(
          controller: controller,
          entries: () => entries,
          onOpen: onOpen,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final now = DateTime.now();
      final active = entries
          .where((entry) => releaseTracked(entry, now))
          .toList();
      final byId = {for (final entry in active) entry.id: entry};
      final releases =
          controller.releases
              .where(
                (release) =>
                    byId.containsKey(release.entryId) &&
                    release.at.isAfter(now),
              )
              .toList()
            ..sort((a, b) => a.at.compareTo(b.at));
      final known = releases.map((release) => release.entryId).toSet();
      final unconfirmed = active
          .where(
            (entry) =>
                !known.contains(entry.id) &&
                (!entry.episodic || entry.status != MediaStatus.completed),
          )
          .toList();
      final muted = controller.muted;
      final localizations = MaterialLocalizations.of(context);
      return Scaffold(
        appBar: AppBar(
          title: const Text('Próximos lançamentos'),
          actions: [
            IconButton(
              tooltip: 'Abrir calendário',
              onPressed: _openAgenda,
              icon: const Icon(Icons.calendar_month_outlined),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: () => controller.busy
              ? Future<void>.value()
              : controller.refresh(entries, manual: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (controller.busy) const LinearProgressIndicator(),
              if (!controller.enabled)
                const Text('Notificações desativadas nos Ajustes.'),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.schedule_rounded),
                  title: const Text('Horário do lembrete sem hora oficial'),
                  subtitle: const Text(
                    'Usado apenas quando o catálogo informa a data.',
                  ),
                  trailing: DropdownButton<int>(
                    value: controller.hour,
                    items: [
                      for (var hour = 0; hour < 24; hour++)
                        DropdownMenuItem(
                          value: hour,
                          child: Text('${hour.toString().padLeft(2, '0')}:00'),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) controller.changeHour(value, entries);
                    },
                  ),
                ),
              ),
              for (var i = 0; i < releases.length; i++) ...[
                if (i == 0 ||
                    !DateUtils.isSameDay(
                      releases[i - 1].at.toLocal(),
                      releases[i].at.toLocal(),
                    ))
                  Padding(
                    padding: const EdgeInsets.only(top: 16, bottom: 4),
                    child: Text(
                      releaseCountdown(releases[i].at, now),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                Card(
                  child: ListTile(
                    leading: SizedBox(
                      width: 44,
                      child: MediaPoster(
                        url: byId[releases[i].entryId]!.poster,
                        height: 60,
                      ),
                    ),
                    title: Text(releases[i].title),
                    subtitle: Text(
                      '${releases[i].episode} · ${localizations.formatShortDate(releases[i].at.toLocal())}\n${releases[i].exactTime ? localizations.formatTimeOfDay(TimeOfDay.fromDateTime(releases[i].at.toLocal())) : 'Hora oficial não informada'}',
                    ),
                    onTap: () => onOpen(byId[releases[i].entryId]!),
                    trailing: IconButton(
                      tooltip: muted.contains(releases[i].entryId)
                          ? 'Ativar aviso'
                          : 'Desativar aviso',
                      onPressed: () =>
                          controller.toggle(releases[i].entryId, entries),
                      icon: Icon(
                        muted.contains(releases[i].entryId)
                            ? Icons.notifications_off_outlined
                            : Icons.notifications_active_outlined,
                      ),
                    ),
                  ),
                ),
              ],
              if (unconfirmed.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'Sem data confirmada',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                for (final entry in unconfirmed)
                  Card(
                    child: ListTile(
                      title: Text(entry.title),
                      subtitle: const Text(
                        'Nenhum próximo lançamento informado.',
                      ),
                      onTap: () => onOpen(entry),
                      trailing: IconButton(
                        tooltip: muted.contains(entry.id)
                            ? 'Ativar aviso'
                            : 'Desativar aviso',
                        icon: Icon(
                          muted.contains(entry.id)
                              ? Icons.notifications_off_outlined
                              : Icons.notifications_outlined,
                        ),
                        onPressed: () => controller.toggle(entry.id, entries),
                      ),
                    ),
                  ),
              ],
              if (releases.isEmpty && unconfirmed.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Acompanhe ou conclua séries e animes, ou adicione filmes e jogos com ano de estreia previsto à lista para ver seus lançamentos.',
                  ),
                ),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Datas previstas pelos catálogos, sujeitas a mudanças. O Android pode atrasar lembretes em economia de bateria. Atualize a agenda ao abrir o app.',
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
