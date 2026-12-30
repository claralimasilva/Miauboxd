import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'epub_anchor_codec.dart';
import 'epub_viewport_book.dart';
import 'epub_viewport_page.dart';
import 'epub_viewport_reader.dart';
import 'kosync_progress_preview.dart';
import 'kosync_viewport_session.dart';
import 'local_epub.dart';
import 'miau_spacing.dart';

/// Enabled explicitly by the Android app build. Other builds keep the old
/// reader; no preference can turn this flag on.
bool get epubViewportRouteAvailable =>
    const bool.fromEnvironment('MIAU_EPUB_VIEWPORT_READER') &&
    !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.android;

/// Position and appearance of this reader only. Device-local and separate from
/// the attachment and its marker, which stay exactly as the current reader
/// left them.
class EpubViewportMemory {
  EpubViewportMemory(this._prefs, String scope)
    : _scope = '${sha256.convert(utf8.encode(scope))}';

  static const placesKey = 'epub_viewport_places_v1';
  static const choicesKey = 'epub_viewport_choices_v1';
  static const _syncKey = 'epub_viewport_kosync_clean_v1';
  static final _syncLeases = <String, Object>{};
  static const _limit = 60;
  final SharedPreferences _prefs;
  final String _scope;

  Map<String, Object?> _read(String key) {
    try {
      return (jsonDecode(_prefs.getString(key) ?? '{}') as Map)
          .cast<String, Object?>();
    } catch (_) {
      return {};
    }
  }

  EpubAnchor get place => switch (_read(placesKey)[_scope]) {
    [final int chapter, final int paragraph, final int offset]
        when chapter >= 0 && paragraph >= 0 && offset >= 0 =>
      (chapter: chapter, paragraph: paragraph, offset: offset),
    _ => (chapter: 0, paragraph: 0, offset: 0),
  };

  EpubAnchor? matchingPlace(
    String? location,
    String? revision,
    EpubAnchorCodec codec,
  ) => switch (_read(placesKey)[_scope]) {
    {
      'legacy': final String legacy,
      'revision': final String savedRevision,
      'anchor': final Object? anchor,
    }
        when legacy == location && savedRevision == revision =>
      switch (anchor) {
        final String value => codec.decode(value)?.anchor,
        [final int chapter, final int paragraph, final int offset] =>
          codec.decode('epub-v2:$chapter:$paragraph:$offset')?.anchor,
        _ => null,
      },
    _ => null,
  };

  Future<void> savePlace(EpubAnchor at) =>
      _savePlace([at.chapter, at.paragraph, at.offset]);

  Future<void> saveBridgedPlace(
    String semantic,
    String location,
    String revision,
  ) => _savePlace({
    'legacy': location,
    'revision': revision,
    'anchor': semantic,
  });

  Future<void> _savePlace(Object value) async {
    // Reinserting keeps the most recent books at the end.
    final all = _read(placesKey)..remove(_scope);
    while (all.length >= _limit) {
      all.remove(all.keys.first);
    }
    all[_scope] = value;
    if (!await _prefs.setString(placesKey, jsonEncode(all))) {
      throw StateError('Posição local não salva.');
    }
  }

  Object claimSyncLease() {
    final lease = Object();
    _syncLeases[_scope] = lease;
    return lease;
  }

  bool hasSyncLease(Object lease) => identical(_syncLeases[_scope], lease);

  void releaseSyncLease(Object lease) {
    if (hasSyncLease(lease)) _syncLeases.remove(_scope);
  }

  Future<KoSyncViewportCheckpoint?> takeSyncCheckpoint() async {
    final all = _read(_syncKey);
    final raw = all.remove(_scope);
    if (raw != null && !await _prefs.setString(_syncKey, jsonEncode(all))) {
      throw StateError('Checkpoint KOSync não invalidado.');
    }
    return KoSyncViewportCheckpoint.decode(raw);
  }

  Future<void> saveSyncCheckpoint(KoSyncViewportCheckpoint checkpoint) async {
    final all = _read(_syncKey)..remove(_scope);
    while (all.length >= _limit) {
      all.remove(all.keys.first);
    }
    all[_scope] = checkpoint.toJson();
    if (!await _prefs.setString(_syncKey, jsonEncode(all))) {
      throw StateError('Checkpoint KOSync não salvo.');
    }
  }

  EpubViewportChoices get choices {
    final saved = _read(choicesKey);
    const base = defaultEpubViewportChoices;
    double number(String key, double fallback, double min, double max) =>
        switch (saved[key]) {
          final num v when v >= min && v <= max => v.toDouble(),
          _ => fallback,
        };
    return (
      mode: EpubViewportMode.values.asNameMap()[saved['mode']] ?? base.mode,
      font: number('font', base.font, 14, 34),
      side: number('side', base.side, 4, 52),
      top: number('top', base.top, 0, 56),
      bottom: number('bottom', base.bottom, 0, 56),
      leading: saved['leading'] == null
          ? null
          : number('leading', 1.65, 1.2, 2.2),
      bookStyle: saved['bookStyle'] != false,
      justifyProse: saved['justifyProse'] == true,
      hyphenate: saved['hyphenate'] == true,
      language: epubViewportLanguages.containsKey(saved['language'])
          ? saved['language'] as String
          : base.language,
      showChapterPage: saved['showChapterPage'] == true,
      showClock: saved['showClock'] == true,
      animateTurns: saved['animateTurns'] != false,
      volumeKeys: saved['volumeKeys'] == true,
      paper: EpubViewportPaper.values.asNameMap()[saved['paper']] ?? base.paper,
    );
  }

  Future<void> saveChoices(EpubViewportChoices c) async {
    if (!await _prefs.setString(
      choicesKey,
      jsonEncode({
        'mode': c.mode.name,
        'font': c.font,
        'side': c.side,
        'top': c.top,
        'bottom': c.bottom,
        'leading': c.leading,
        'bookStyle': c.bookStyle,
        'justifyProse': c.justifyProse,
        'hyphenate': c.hyphenate,
        'language': c.language,
        'showChapterPage': c.showChapterPage,
        'showClock': c.showClock,
        'animateTurns': c.animateTurns,
        'volumeKeys': c.volumeKeys,
        'paper': c.paper.name,
      }),
    )) {
      throw StateError('Aparência local não salva.');
    }
  }
}

/// Writes values one at a time, and only while [_current] still holds. A newer
/// value replaces one that is waiting.
class EpubViewportSaver<T extends Object> {
  EpubViewportSaver(this._write, this._current);

  final Future<void> Function(T) _write;
  final Future<bool> Function() _current;
  T? _next;
  bool _busy = false;
  Completer<bool>? _idle;
  bool _saved = true;

  Future<bool> flush() => _idle?.future ?? Future<bool>.value(_saved);

  Future<void> save(T value) async {
    _next = value;
    if (_busy) return;
    _busy = true;
    _idle = Completer<bool>();
    _saved = false;
    try {
      while (_next != null) {
        _saved = false;
        final valid = await _current();
        final value = _next!;
        _next = null;
        if (!valid) {
          _next = null;
          return;
        }
        await _write(value);
        _saved = true;
      }
    } catch (_) {
      // Not being able to confirm the attachment is a reason not to write.
      _next = null;
      _saved = false;
    } finally {
      _busy = false;
      _idle?.complete(_saved);
      _idle = null;
    }
  }
}

/// Compatibility with the real attachment's legacy marker. A prior chunk
/// establishes only its beginning, never an exact glyph inside that chunk.
class EpubViewportLegacyBridge {
  const EpubViewportLegacyBridge({
    required this.book,
    required this.location,
    required this.revision,
    required this.initial,
    required this.locationFor,
    required this.write,
    this.markerCurrent,
  });
  final LocalEpub book;
  final String? location;
  final String? revision;
  final EpubAnchor initial;
  final Future<bool> Function(String? location, String? revision)?
  markerCurrent;
  final String? Function(EpubAnchor) locationFor;
  final Future<String?> Function(
    String location,
    String? expected,
    String? revision,
  )
  write;
}

bool _sameText(LocalEpub a, LocalEpub b) =>
    listEquals(a.spine, b.spine) &&
    a.chapters.length == b.chapters.length &&
    a.chapters.indexed.every(
      (row) => listEquals(row.$2.paragraphs, b.chapters[row.$1].paragraphs),
    );

/// Returns false when the book was not shown. The caller must check the
/// attachment again before it falls back to the current reader. [scope]
/// identifies account, book and attachment; [current] tells whether they are
/// still the ones [bytes] came from, and [changes] when to ask again. If they
/// are not, the screen closes and nothing more is written.
Future<bool> openEpubViewport(
  BuildContext context, {
  required String title,
  required Uint8List bytes,
  required String scope,
  required Future<bool> Function() current,
  required Listenable changes,
  EpubViewportLegacyBridge? bridge,
  KoSyncViewportAccess? koSync,
  KoSyncViewportManualAccess? manualKoSync,
  bool androidControls = false,
  Widget Function(ValueChanged<int> created)? viewForTesting,
}) async {
  final EpubViewportBook book;
  final EpubViewportMemory memory;
  try {
    book = EpubViewportBook(await compute(LocalEpub.parseForViewport, bytes));
    if (bridge != null && !_sameText(bridge.book, book.book)) return false;
    memory = EpubViewportMemory(await SharedPreferences.getInstance(), scope);
    if (!await current()) return false;
  } catch (_) {
    return false;
  }
  if (!context.mounted) return true;
  final refused = ValueNotifier(false);
  Future<bool> confirmed() async {
    if (refused.value) return false;
    final valid = await current();
    // A refused write also closes the screen, whatever the cause was.
    if (!valid) refused.value = true;
    return valid && !refused.value;
  }

  var legacy = bridge?.location;
  var markerRevision = bridge?.revision;
  final codec = EpubAnchorCodec(book.book);
  final exact = memory.matchingPlace(legacy, markerRevision, codec);
  final local = bridge == null
      ? memory.place
      : exact != null &&
            bridge.locationFor(exact) == legacy &&
            book.goMessage(exact) != null
      ? exact
      : bridge.initial;
  final lease = memory.claimSyncLease();
  Future<bool> markerCurrent() async =>
      memory.hasSyncLease(lease) &&
      await confirmed() &&
      (await bridge?.markerCurrent?.call(legacy, markerRevision) ?? false) &&
      memory.hasSyncLease(lease);
  KoSyncViewportDecision? sync;
  String? syncNotice;
  var initial = local;
  EpubAnchor? savedAnchor;
  EpubViewportCapture? closingMarker;
  var initialObserved = false;
  var sawNavigation = false;
  try {
    // Consuming before reading prevents a crash/dirty prior session from
    // masquerading as a clean checkpoint at the next open.
    final checkpoint = await memory.takeSyncCheckpoint();
    if (manualKoSync != null && bridge?.markerCurrent != null) {
      sync = await startManualKoSyncViewport(
        access: manualKoSync,
        local: local,
        visible: (anchor) =>
            codec.encode(anchor) != null && bridge?.locationFor(anchor) != null,
        markerCurrent: markerCurrent,
        confirmMove: (fraction) async {
          if (!context.mounted) return false;
          final percent = (100 * fraction)
              .toStringAsFixed(1)
              .replaceAll('.', ',');
          return await showDialog<bool>(
                context: context,
                builder: (dialog) => AlertDialog(
                  title: const Text('Continuar de onde parou?'),
                  content: Text(
                    'KOSync em $percent%. Ir para a posição exata no leitor?',
                  ),
                  actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('Ficar aqui'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: const Text('Ir para a posição'),
                    ),
                  ],
                ),
              ) ??
              false;
        },
      );
      initial = sync.initial;
      syncNotice = sync.notice;
    } else if (koSync != null && bridge?.markerCurrent != null) {
      sync = await startKoSyncViewport(
        access: koSync,
        local: local,
        location: legacy,
        revision: markerRevision,
        checkpoint: checkpoint,
        visible: (anchor) =>
            codec.encode(anchor) != null && bridge?.locationFor(anchor) != null,
        markerCurrent: markerCurrent,
      );
      initial = sync.initial;
      syncNotice = sync.notice;
    }
  } catch (_) {
    syncNotice = koSync == null && manualKoSync == null
        ? null
        : 'KOSync indisponível. Posição local preservada.';
  }
  if (!context.mounted ||
      !await confirmed() ||
      !context.mounted ||
      (bridge?.markerCurrent != null && !await markerCurrent())) {
    memory.releaseSyncLease(lease);
    return true;
  }
  final places = EpubViewportSaver<({EpubAnchor at, bool fromSync})>((
    place,
  ) async {
    final (at: anchor, :fromSync) = place;
    if (bridge == null) {
      await memory.savePlace(anchor);
      return;
    }
    if (bridge.markerCurrent != null && !await markerCurrent()) {
      refused.value = true;
      throw StateError('Posição local não confirmada.');
    }
    if (fromSync) {
      final valid = manualKoSync != null
          ? await manualKoSync.current()
          : koSync != null && await koSync.current();
      if (!valid) return;
    }
    final semantic = codec.encode(anchor);
    final location = bridge.locationFor(anchor);
    final revision = location == null || semantic == null
        ? null
        : await bridge.write(location, legacy, markerRevision);
    if (location == null || revision == null || semantic == null) {
      refused.value = true;
      throw StateError('Posição local não salva.');
    }
    legacy = location;
    markerRevision = revision;
    if (!await confirmed()) throw StateError('Posição local não confirmada.');
    if (!memory.hasSyncLease(lease)) {
      throw StateError('Sessão de leitura substituída.');
    }
    await memory.saveBridgedPlace(semantic, location, revision);
    savedAnchor = anchor;
  }, confirmed);
  final choices = EpubViewportSaver(memory.saveChoices, confirmed);
  final opening = sync?.remote;
  final maySendOnClose =
      koSync?.sendOnClose != null &&
      opening != null &&
      (manualKoSync == null || opening.updatedAt != null);
  final openingNotice = syncNotice;
  syncNotice = null;
  bool? shown;
  var routeReturned = false;
  try {
    if (!context.mounted) return true;
    shown = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => EpubViewportPage(
          title: title,
          book: book,
          initial: initial,
          initialNotice: openingNotice,
          choices: memory.choices,
          onPlace: bridge == null
              ? (anchor) => places.save((at: anchor, fromSync: false))
              : null,
          initialFallback: initial == local ? null : local,
          onInitialConfirmed:
              opening?.status != KoSyncPreviewStatus.found ||
                  (koSync == null && manualKoSync == null)
              ? null
              : (anchor) {
                  final active = manualKoSync?.active() ?? koSync!.active();
                  if (anchor != initial ||
                      sawNavigation ||
                      !active ||
                      !memory.hasSyncLease(lease)) {
                    return false;
                  }
                  initialObserved = true;
                  if (initial != local) {
                    unawaited(places.save((at: anchor, fromSync: true)));
                  }
                  return true;
                },
          onClosing: maySendOnClose ? (marker) => closingMarker = marker : null,
          onNavigation: bridge == null
              ? null
              : (anchor) {
                  sawNavigation = true;
                  unawaited(places.save((at: anchor, fromSync: false)));
                },
          volumeKeysAvailable: androidControls,
          fullscreenAvailable: androidControls,
          onChoices: choices.save,
          changes: Listenable.merge([changes, refused]),
          current: confirmed,
          viewForTesting: viewForTesting,
        ),
      ),
    );
    routeReturned = true;
    final placeSaved = await places.flush();
    final choicesSaved = await choices.flush();
    if ((!placeSaved || !choicesSaved) && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'Não foi possível salvar todas as alterações do leitor.',
          ),
        ),
      );
    }
    KoSyncPreview? checkpointRemote;
    EpubAnchor? checkpointAnchor;
    final captured = closingMarker;
    if (koSync != null && opening != null && shown != false && placeSaved) {
      if (maySendOnClose &&
          sawNavigation &&
          captured != null &&
          captured.anchor == savedAnchor &&
          (opening.status == KoSyncPreviewStatus.empty || initialObserved)) {
        final result = await finishKoSyncViewport(
          access: koSync,
          opening: opening,
          anchor: captured.anchor,
          fraction: captured.fraction,
          markerCurrent: markerCurrent,
          sessionActive: () => memory.hasSyncLease(lease) && !refused.value,
        );
        syncNotice = result.notice;
        checkpointRemote = result.confirmed;
        checkpointAnchor = captured.anchor;
      } else if (!sawNavigation &&
          opening.updatedAt != null &&
          initialObserved &&
          (savedAnchor == initial || exact == initial)) {
        checkpointRemote = opening;
        checkpointAnchor = initial;
      } else if (maySendOnClose && sawNavigation) {
        syncNotice =
            'KOSync: posição exata indisponível. Posição local preservada.';
      }
    }

    final location = legacy;
    final revision = markerRevision;
    if (koSync != null &&
        checkpointAnchor != null &&
        checkpointRemote?.status == KoSyncPreviewStatus.found &&
        location != null &&
        revision != null &&
        await koSync.current() &&
        await markerCurrent()) {
      await memory.saveSyncCheckpoint(
        KoSyncViewportCheckpoint(
          token: koSync.token,
          document: koSync.document,
          location: location,
          revision: revision,
          anchor: checkpointAnchor,
          remote: checkpointRemote!,
        ),
      );
    }
  } catch (_) {
    if (koSync != null && routeReturned) {
      syncNotice = 'KOSync indisponível. Posição local preservada.';
    } else {
      rethrow;
    }
  } finally {
    memory.releaseSyncLease(lease);
  }
  final notice = syncNotice;
  if (notice != null && context.mounted && await current() && context.mounted) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(notice)));
  }
  return shown ?? true;
}
