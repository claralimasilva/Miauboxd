import 'dart:async';
import 'dart:collection';

import 'package:miau_core/miau_core.dart';

import 'cloud_backup.dart';
import 'social_attachment_picker.dart';
import 'social_connections.dart';

typedef _Entry = ({SocialAttachmentDraft draft, DateTime at});

/// Attachments the server already authorized for this account, in memory only.
///
/// Nothing is written to disk. Changing account, follows or blocks drops
/// everything, and an entry is read again after [ttl] so that a post made
/// private or removed does not stay available for the whole session.
class SocialMediaCache {
  SocialMediaCache({
    this.maxBytes = 16 * 1024 * 1024,
    this.ttl = const Duration(minutes: 10),
    this.maxParallel = 3,
    this.clock = DateTime.now,
  });

  static final shared = SocialMediaCache();

  final int maxBytes, maxParallel;
  final Duration ttl;
  final DateTime Function() clock;

  // Insertion order is the use order: the first key is the oldest.
  final _entries = <String, _Entry>{};
  final _pixels = <String, (int, int)>{};
  final _waiting = Queue<Completer<void>>();
  var _inFlight = InFlight<SocialAttachmentDraft?>();
  int _bytes = 0, _running = 0;
  (int, int)? _scope;

  int get length => _entries.length;

  (int, int) get _currentScope =>
      (MiauCloud.localAccountRevision.value, SocialConnections.revision);

  void _checkScope() {
    final now = _currentScope;
    if (_scope == now) return;
    clear();
    _scope = now;
  }

  void clear() {
    _entries.clear();
    _pixels.clear();
    _bytes = 0;
    _inFlight = InFlight();
  }

  static String thumbKey(String id) => 'thumb:$id';
  static String fullKey(String id) => 'full:$id';

  SocialAttachmentDraft? peek(String key) {
    _checkScope();
    final hit = _entries[key];
    if (hit == null) return null;
    if (clock().difference(hit.at) >= ttl) {
      _entries.remove(key);
      _bytes -= hit.draft.bytes.length;
      return null;
    }
    return hit.draft;
  }

  void remove(String id) {
    for (final key in [id, thumbKey(id), fullKey(id)]) {
      final old = _entries.remove(key);
      if (old != null) _bytes -= old.draft.bytes.length;
    }
    _pixels.remove(id);
  }

  /// Decoded size seen before, used to reserve the exact space of a card.
  (int, int)? pixels(String id) {
    _checkScope();
    return _pixels[id];
  }

  void rememberPixels(String id, int width, int height) {
    _checkScope();
    if (width > 0 && height > 0) _pixels[id] = (width, height);
  }

  /// Returns null when the server says the attachment is not available, which
  /// is never cached. [wanted] is checked again after waiting in the queue, so
  /// cards that only passed by during a fast scroll do not download anything.
  Future<SocialAttachmentDraft?> load(
    String id,
    Future<SocialAttachmentDraft?> Function() fetch, {
    bool Function()? wanted,
  }) async {
    _checkScope();
    final hit = _entries.remove(id);
    if (hit != null) {
      if (clock().difference(hit.at) < ttl) {
        _entries[id] = hit; // Most recently used goes last.
        return hit.draft;
      }
      _bytes -= hit.draft.bytes.length;
    }
    final scope = _scope;
    if (_running >= maxParallel) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future; // The finishing request hands over its slot.
    } else {
      _running++;
    }
    try {
      if (wanted != null && !wanted()) throw const SocialMediaSkipped();
      _requireScope(scope);
      final again = _entries[id];
      if (again != null) return again.draft;
      final draft = await _inFlight.run(id, fetch);
      _requireScope(scope);
      if (draft != null && !_entries.containsKey(id)) _store(id, draft);
      return draft;
    } finally {
      if (_waiting.isEmpty) {
        _running--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }

  void _requireScope((int, int)? scope) {
    if (scope != _currentScope) {
      throw const CloudFailure('As permissões mudaram. Atualize novamente.');
    }
  }

  void _store(String id, SocialAttachmentDraft draft) {
    final size = draft.bytes.length;
    if (size > maxBytes) return;
    _entries[id] = (draft: draft, at: clock());
    _bytes += size;
    while (_bytes > maxBytes) {
      _bytes -= _entries.remove(_entries.keys.first)!.draft.bytes.length;
    }
  }
}

/// The card left the screen before its turn. Not a failure to show.
class SocialMediaSkipped implements Exception {
  const SocialMediaSkipped();
}
