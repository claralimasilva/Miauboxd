import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'book_catalog.dart';
import 'library.dart';
import 'social_notifications_page.dart';

/// Persisted per-account checkpoint for batch book cover recovery.
///
/// Stores only minimal public book identity fields (never notes, reviews,
/// progress, or full library entries) so pausing, stopping, or restarting the
/// app preserves real batch outcomes without re-querying resolved books or
/// mislabeling temporary failures as unrecognized.
class BookCoverRecoveryCheckpoint extends ChangeNotifier {
  static const prefsKey = 'book_cover_progress_local_v1';
  static const _maxPersistedEntries = 5000;

  final _completed = <String, List<String>>{};
  final _temporaryFailures = <String, List<String>>{};
  final _failureDiagnostics = <String, Set<BookCoverProviderFailure>>{};
  final _ignored = <String, List<String>>{};
  bool _pausedBySystemicFailure = false;
  DateTime? _cooldownUntil;

  static List<String> identity(MediaEntry book) => [
    book.id,
    book.title,
    book.bookAuthor,
    book.bookIsbn,
    book.bookPublisher,
    book.bookLanguage,
  ];

  static bool matchesIdentity(List<String>? stored, MediaEntry book) {
    if (stored == null || stored.length != 6) return false;
    return stored[0] == book.id &&
        stored[1] == book.title &&
        stored[2] == book.bookAuthor &&
        stored[3] == book.bookIsbn &&
        stored[4] == book.bookPublisher &&
        stored[5] == book.bookLanguage;
  }

  static bool isSystemicBatchFailure({
    required int processed,
    required int hardFailed,
    required int temporaryFailed,
    required int consecutiveAllFailedBatches,
  }) {
    if (processed <= 0) return false;
    if (hardFailed == processed) return true;
    return temporaryFailed == processed && consecutiveAllFailedBatches >= 2;
  }

  bool get pausedBySystemicFailure => _pausedBySystemicFailure;
  DateTime? get cooldownUntil => _cooldownUntil;
  bool isCooldownActive(DateTime now) =>
      _cooldownUntil != null && _cooldownUntil!.isAfter(now);

  bool get hasState =>
      _completed.isNotEmpty ||
      _temporaryFailures.isNotEmpty ||
      _ignored.isNotEmpty ||
      _pausedBySystemicFailure ||
      _cooldownUntil != null;

  bool isCompletedInSession(MediaEntry book) =>
      matchesIdentity(_completed[book.id], book);

  bool hasTemporaryFailure(MediaEntry book) =>
      matchesIdentity(_temporaryFailures[book.id], book);

  Set<BookCoverProviderFailure>? failureDiagnosticsFor(MediaEntry book) =>
      hasTemporaryFailure(book) ? _failureDiagnostics[book.id] : null;

  bool isIgnored(MediaEntry book) => matchesIdentity(_ignored[book.id], book);

  void recordBatchOutcome({
    Iterable<MediaEntry> updated = const [],
    Iterable<MediaEntry> reviewed = const [],
    Iterable<MediaEntry> temporaryFailures = const [],
    Map<String, Set<BookCoverProviderFailure>> failureDiagnostics = const {},
    bool systemicPause = false,
    DateTime? cooldownUntil,
  }) {
    var hadResolution = false;
    for (final book in updated) {
      _completed[book.id] = identity(book);
      _temporaryFailures.remove(book.id);
      _failureDiagnostics.remove(book.id);
      _ignored.remove(book.id);
      hadResolution = true;
    }
    for (final book in reviewed) {
      _temporaryFailures.remove(book.id);
      _failureDiagnostics.remove(book.id);
      _ignored.remove(book.id);
      hadResolution = true;
    }
    for (final book in temporaryFailures) {
      _temporaryFailures[book.id] = identity(book);
      final details = failureDiagnostics[book.id];
      if (details != null && details.isNotEmpty) {
        _failureDiagnostics[book.id] =
            Set<BookCoverProviderFailure>.unmodifiable(details);
      } else {
        _failureDiagnostics.remove(book.id);
      }
      _ignored.remove(book.id);
    }
    if (systemicPause) {
      _pausedBySystemicFailure = true;
      _cooldownUntil = cooldownUntil?.toUtc();
    } else if (hadResolution) {
      _pausedBySystemicFailure = false;
      _cooldownUntil = null;
    }
    notifyListeners();
  }

  void recordUpdated(MediaEntry book) {
    _completed[book.id] = identity(book);
    _temporaryFailures.remove(book.id);
    _failureDiagnostics.remove(book.id);
    _ignored.remove(book.id);
    notifyListeners();
  }

  void recordIgnored(MediaEntry book) {
    _ignored[book.id] = identity(book);
    _temporaryFailures.remove(book.id);
    _failureDiagnostics.remove(book.id);
    notifyListeners();
  }

  void clearPause() {
    if (!_pausedBySystemicFailure && _cooldownUntil == null) return;
    _pausedBySystemicFailure = false;
    _cooldownUntil = null;
    notifyListeners();
  }

  void clearCompleted() {
    if (_completed.isEmpty) return;
    _completed.clear();
    notifyListeners();
  }

  void prepareFullRetry(Iterable<MediaEntry> targets) {
    var changed = false;
    for (final book in targets) {
      if (_ignored.remove(book.id) != null) changed = true;
    }
    if (_pausedBySystemicFailure || _cooldownUntil != null) {
      _pausedBySystemicFailure = false;
      _cooldownUntil = null;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void reconcile(
    List<MediaEntry> library, {
    required bool Function(MediaEntry) isMissingCover,
    required BookCoverReviewQueue queue,
  }) {
    final byId = {for (final book in library) book.id: book};
    final inQueue = {
      for (final row in queue.rows)
        if (byId[row.book.id] != null && row.matches(byId[row.book.id]!))
          row.book.id,
    };
    var changed = false;

    for (final id in _completed.keys.toList()) {
      final book = byId[id];
      if (book == null ||
          book.kind != MediaKind.book ||
          book.isFanfic ||
          isMissingCover(book) ||
          !matchesIdentity(_completed[id], book)) {
        _completed.remove(id);
        changed = true;
      }
    }
    for (final id in _temporaryFailures.keys.toList()) {
      final book = byId[id];
      if (book == null ||
          book.kind != MediaKind.book ||
          book.isFanfic ||
          !isMissingCover(book) ||
          inQueue.contains(id) ||
          !matchesIdentity(_temporaryFailures[id], book)) {
        _temporaryFailures.remove(id);
        _failureDiagnostics.remove(id);
        changed = true;
      }
    }
    _failureDiagnostics.removeWhere(
      (id, _) => !_temporaryFailures.containsKey(id),
    );
    for (final id in _ignored.keys.toList()) {
      final book = byId[id];
      if (book == null ||
          book.kind != MediaKind.book ||
          book.isFanfic ||
          !isMissingCover(book) ||
          inQueue.contains(id) ||
          _temporaryFailures.containsKey(id) ||
          !matchesIdentity(_ignored[id], book)) {
        _ignored.remove(id);
        changed = true;
      }
    }
    if (_temporaryFailures.isEmpty &&
        (_pausedBySystemicFailure || _cooldownUntil != null)) {
      _pausedBySystemicFailure = false;
      _cooldownUntil = null;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  String serialize(String? owner) {
    final persistedFailures = _temporaryFailures.entries
        .take(_maxPersistedEntries)
        .toList();
    final persistedDiagnostics = <String, List<List<String>>>{
      for (final entry in persistedFailures)
        if (_failureDiagnostics[entry.key] case final details?
            when details.isNotEmpty)
          entry.key: [
            for (final item in details) [item.provider, item.kind.name],
          ],
    };
    return jsonEncode({
      'version': 1,
      'owner': owner,
      'completed': _completed.values.take(_maxPersistedEntries).toList(),
      'temporaryFailures': [for (final entry in persistedFailures) entry.value],
      if (persistedDiagnostics.isNotEmpty)
        'failureDiagnostics': persistedDiagnostics,
      'ignored': _ignored.values.take(_maxPersistedEntries).toList(),
      'pausedBySystemicFailure': _pausedBySystemicFailure,
      'cooldownUntil': _cooldownUntil?.toUtc().toIso8601String(),
    });
  }

  void restore(
    String? raw,
    String? owner,
    List<MediaEntry> library, {
    required bool Function(MediaEntry) isMissingCover,
    required BookCoverReviewQueue queue,
  }) {
    _completed.clear();
    _temporaryFailures.clear();
    _failureDiagnostics.clear();
    _ignored.clear();
    _pausedBySystemicFailure = false;
    _cooldownUntil = null;
    if (raw == null || raw.length > 4 * 1024 * 1024) return;
    try {
      final data = jsonDecode(raw);
      if (data is! Map || data['owner'] != owner) return;
      final byId = {for (final book in library) book.id: book};
      final inQueue = {
        for (final row in queue.rows)
          if (byId[row.book.id] != null && row.matches(byId[row.book.id]!))
            row.book.id,
      };
      MediaEntry? parseBook(dynamic value) {
        if (value is! List || value.length != 6) return null;
        if (value.any((part) => part is! String)) return null;
        final parts = value.cast<String>();
        final book = byId[parts.first];
        if (book == null || book.kind != MediaKind.book || book.isFanfic) {
          return null;
        }
        return matchesIdentity(parts, book) ? book : null;
      }

      for (final rawId in (data['completed'] as List? ?? []).take(
        _maxPersistedEntries,
      )) {
        final book = parseBook(rawId);
        if (book != null && !isMissingCover(book)) {
          _completed[book.id] = identity(book);
        }
      }
      for (final rawId in (data['temporaryFailures'] as List? ?? []).take(
        _maxPersistedEntries,
      )) {
        final book = parseBook(rawId);
        if (book != null &&
            isMissingCover(book) &&
            !inQueue.contains(book.id)) {
          _temporaryFailures[book.id] = identity(book);
        }
      }
      final rawDiagnostics = data['failureDiagnostics'];
      if (rawDiagnostics is Map) {
        final validProviders = BookCatalog.coverRecoveryProviders.toSet();
        final kindsByName = BookCoverFailureKind.values.asNameMap();
        for (final entry in rawDiagnostics.entries) {
          final id = entry.key;
          final rows = entry.value;
          if (id is! String ||
              !_temporaryFailures.containsKey(id) ||
              rows is! List) {
            continue;
          }
          final parsed = <BookCoverProviderFailure>{};
          for (final row in rows.take(16)) {
            if (row is! List || row.length != 2) continue;
            final provider = row[0];
            final kindName = row[1];
            if (provider is! String ||
                kindName is! String ||
                !validProviders.contains(provider)) {
              continue;
            }
            final kind = kindsByName[kindName];
            if (kind != null) {
              parsed.add(
                BookCoverProviderFailure(provider: provider, kind: kind),
              );
            }
          }
          if (parsed.isNotEmpty) {
            _failureDiagnostics[id] =
                Set<BookCoverProviderFailure>.unmodifiable(parsed);
          }
        }
      }
      for (final rawId in (data['ignored'] as List? ?? []).take(
        _maxPersistedEntries,
      )) {
        final book = parseBook(rawId);
        if (book != null &&
            isMissingCover(book) &&
            !inQueue.contains(book.id) &&
            !_temporaryFailures.containsKey(book.id)) {
          _ignored[book.id] = identity(book);
        }
      }
      if (_temporaryFailures.isNotEmpty) {
        _pausedBySystemicFailure = data['pausedBySystemicFailure'] == true;
        final rawCooldown = data['cooldownUntil'];
        if (rawCooldown is String) {
          _cooldownUntil = DateTime.tryParse(rawCooldown)?.toUtc();
        }
      }
    } catch (_) {
      _completed.clear();
      _temporaryFailures.clear();
      _failureDiagnostics.clear();
      _ignored.clear();
      _pausedBySystemicFailure = false;
      _cooldownUntil = null;
    }
  }

  void clear() {
    if (!hasState) return;
    _completed.clear();
    _temporaryFailures.clear();
    _failureDiagnostics.clear();
    _ignored.clear();
    _pausedBySystemicFailure = false;
    _cooldownUntil = null;
    notifyListeners();
  }
}

/// Mutually exclusive counts and queues for book cover recovery.
class BookCoverRecoverySnapshot {
  const BookCoverRecoverySnapshot({
    required this.updated,
    required this.ambiguous,
    required this.unrecognized,
    required this.temporaryFailures,
    required this.ignored,
    required this.notConsulted,
    required this.missing,
  });

  factory BookCoverRecoverySnapshot.compute({
    required List<MediaEntry> library,
    required bool Function(MediaEntry) isMissingCover,
    required BookCoverReviewQueue queue,
    required BookCoverRecoveryCheckpoint checkpoint,
  }) {
    final queueRows = {for (final row in queue.rows) row.book.id: row};
    final queueUpdated = {for (final book in queue.updated) book.id: book};

    final updated = <MediaEntry>[];
    final ambiguous = <MediaEntry>[];
    final unrecognized = <MediaEntry>[];
    final temporaryFailures = <MediaEntry>[];
    final ignored = <MediaEntry>[];
    final notConsulted = <MediaEntry>[];
    var missing = 0;

    for (final book in library) {
      if (book.kind != MediaKind.book || book.isFanfic) continue;
      if (!isMissingCover(book)) {
        final recordedUpdate = queueUpdated[book.id];
        final matchesUpdated =
            recordedUpdate != null &&
            BookCoverReview(recordedUpdate, const []).matches(book);
        if (checkpoint.isCompletedInSession(book) || matchesUpdated) {
          updated.add(book);
        }
        continue;
      }
      missing++;
      final review = queueRows[book.id];
      if (review != null && review.matches(book)) {
        if (review.options.length > 1) {
          ambiguous.add(book);
        } else {
          unrecognized.add(book);
        }
      } else if (checkpoint.hasTemporaryFailure(book)) {
        temporaryFailures.add(book);
      } else if (checkpoint.isIgnored(book)) {
        ignored.add(book);
      } else {
        notConsulted.add(book);
      }
    }

    return BookCoverRecoverySnapshot(
      updated: List.unmodifiable(updated),
      ambiguous: List.unmodifiable(ambiguous),
      unrecognized: List.unmodifiable(unrecognized),
      temporaryFailures: List.unmodifiable(temporaryFailures),
      ignored: List.unmodifiable(ignored),
      notConsulted: List.unmodifiable(notConsulted),
      missing: missing,
    );
  }

  final List<MediaEntry> updated;
  final List<MediaEntry> ambiguous;
  final List<MediaEntry> unrecognized;
  final List<MediaEntry> temporaryFailures;
  final List<MediaEntry> ignored;
  final List<MediaEntry> notConsulted;
  final int missing;

  int get updatedCount => updated.length;
  int get ambiguousCount => ambiguous.length;
  int get unrecognizedCount => unrecognized.length;
  int get temporaryFailureCount => temporaryFailures.length;
  int get ignoredCount => ignored.length;
  int get notConsultedCount => notConsulted.length;

  int get resolvedCount =>
      updatedCount + ambiguousCount + unrecognizedCount + ignoredCount;
  int get attemptedCount => resolvedCount + temporaryFailureCount;
  int get total => attemptedCount + notConsultedCount;

  bool get hasTemporaryFailures => temporaryFailures.isNotEmpty;
  bool get hasNotConsulted => notConsulted.isNotEmpty;

  String formatOutcomeCounts({bool includeNotConsulted = false}) {
    final parts = <String>[
      if (updatedCount > 0)
        '$updatedCount ${updatedCount == 1 ? 'capa atualizada' : 'capas atualizadas'}',
      if (ambiguousCount > 0) '$ambiguousCount para revisar',
      if (unrecognizedCount > 0) '$unrecognizedCount sem reconhecimento',
      if (temporaryFailureCount > 0)
        '$temporaryFailureCount ${temporaryFailureCount == 1 ? 'falha temporária' : 'falhas temporárias'}',
      if (includeNotConsulted && notConsultedCount > 0)
        '$notConsultedCount ${notConsultedCount == 1 ? 'ainda não consultado' : 'ainda não consultados'}',
    ];
    return parts.join(' · ');
  }
}
