// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart'
    as reader_gestures
    show PointerDeviceKind, PointerDownEvent, PointerEvent, PointerMoveEvent;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderParagraph, ScrollDirection;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'archive_epub.dart';
import 'epub_renderer_snapshot.dart';
import 'epub_renderer_host_android.dart';
import 'epub_renderer_host_stub.dart'
    if (dart.library.js_interop) 'epub_renderer_host_web.dart';
import 'cloud_backup.dart';
import 'epub_reading_viewport.dart';
import 'epub_viewport_route.dart';
import 'kosync_connection.dart';
import 'kosync_progress_preview.dart';
import 'kosync_viewport_session.dart';
import 'local_book_css.dart';
import 'local_epub.dart';
import 'local_epub_store.dart';
import 'local_pdf_format.dart';
import 'local_pdf_reader.dart';
import 'miau_spacing.dart';
import 'miau_estante_actions.dart';
import 'miau_estante_delivery.dart';
import 'reader_volume_keys.dart';

/// A picked file stays in memory until the work is saved.
class LocalReadingAttachment {
  LocalReadingAttachment._(
    this.filename,
    this._bytes,
    this.metadata,
    this._pages,
    this._ownerRevision,
  );

  final String filename;
  final Uint8List _bytes;
  final LocalBookFileMetadata metadata;
  final int? _pages;
  final int _ownerRevision;

  static Future<LocalReadingAttachment?> pick(bool Function() stillOpen) async {
    final ownerRevision = MiauCloud.localAccountRevision.value;
    bool isActive() =>
        stillOpen() && ownerRevision == MiauCloud.localAccountRevision.value;
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['epub', 'html', 'htm', 'pdf'],
      withData: false,
      withReadStream: true,
    );
    final source = result?.files.single;
    if (source == null || !isActive()) return null;
    final isHtml = LocalEpub.isHtmlFilename(source.name);
    final maxBytes = isHtml
        ? LocalEpub.maxHtmlBytes
        : LocalEpubStore.maxFileBytes;
    final sizeMessage = isHtml
        ? 'Escolha um HTML de até 2 MiB.'
        : 'Escolha um EPUB ou PDF de até 32 MiB.';
    if (source.size <= 0 || source.size > maxBytes) {
      throw FormatException(sizeMessage);
    }
    final stream = source.readStream;
    if (stream == null) {
      throw const FormatException(
        'Não foi possível ler o arquivo selecionado.',
      );
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (!isActive()) return null;
      if (data.length + chunk.length > maxBytes) {
        throw FormatException(sizeMessage);
      }
      data.add(chunk);
    }
    final bytes = data.takeBytes();
    if (isLocalPdfName(source.name)) {
      await validateLocalPdf(bytes);
      if (!isActive()) return null;
      return LocalReadingAttachment._(
        source.name,
        bytes,
        const LocalBookFileMetadata(),
        null,
        ownerRevision,
      );
    }

    final document = await compute(LocalEpub.parseAttachment, (
      source.name,
      bytes,
    ));
    if (!isActive()) return null;
    return LocalReadingAttachment._(
      source.name,
      bytes,
      document.metadata,
      document.numberedPages,
      ownerRevision,
    );
  }

  Future<bool> save(String bookId) async {
    if (_ownerRevision != MiauCloud.localAccountRevision.value) return false;
    final storageKey = await EpubShelf.key(bookId, fresh: true);
    if (_ownerRevision != MiauCloud.localAccountRevision.value) return false;
    await EpubShelf.store.save(
      storageKey,
      _bytes,
      filename: filename,
      numberedPages: _pages ?? 0,
    );
    EpubShelf.revision.value++;
    return true;
  }
}

/// Attachment files and detailed locators are not part of MediaEntry.
class EpubRemovalTarget {
  const EpubRemovalTarget._(
    this.bookId,
    this.storageKey,
    this.accountRevision,
    this.header,
  );

  final String bookId;
  final String storageKey;
  final int accountRevision;
  final LocalEpubHeader header;
}

class EpubShelf {
  static final store = LocalEpubStore();
  static final revision = ValueNotifier<int>(0);
  static int _scopeRevision = -1;
  static Future<String>? _scope;

  static Future<String> key(String bookId, {bool fresh = false}) async {
    final current = MiauCloud.localAccountRevision.value;
    if (current != _scopeRevision) {
      _scopeRevision = current;
      _scope = null;
    }
    final owner = await (fresh ? _loadOwner() : (_scope ??= _loadOwner()));
    if (current != MiauCloud.localAccountRevision.value) {
      return key(bookId, fresh: fresh);
    }
    return sha256.convert(utf8.encode(jsonEncode([owner, bookId]))).toString();
  }

  static Future<String> _loadOwner() async {
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final user = cloud.userId;
      return user == null ? 'guest' : 'account:$user';
    } finally {
      client.close();
    }
  }

  /// Capture exactly the current local file before any confirmation.
  static Future<EpubRemovalTarget?> removalTarget(
    String bookId, {
    bool epubOnly = true,
  }) async {
    final account = MiauCloud.localAccountRevision.value;
    try {
      final storageKey = await key(bookId, fresh: true);
      if (account != MiauCloud.localAccountRevision.value) return null;
      final header = await store.header(storageKey);
      if (header == null ||
          (epubOnly && !header.filename.toLowerCase().endsWith('.epub')) ||
          account != MiauCloud.localAccountRevision.value ||
          await key(bookId, fresh: true) != storageKey ||
          account != MiauCloud.localAccountRevision.value) {
        return null;
      }
      return EpubRemovalTarget._(bookId, storageKey, account, header);
    } catch (_) {
      return null;
    }
  }

  /// Never resolve the key of a replacement or another account for deletion.
  static Future<bool> removeCaptured(
    EpubRemovalTarget target, {
    required bool Function() stillEligible,
  }) async {
    Future<bool> current() async =>
        stillEligible() &&
        target.accountRevision == MiauCloud.localAccountRevision.value &&
        await key(target.bookId, fresh: true) == target.storageKey &&
        target.accountRevision == MiauCloud.localAccountRevision.value &&
        stillEligible();
    if (!await current()) return false;
    final deleted = await store.deleteIfUnchanged(
      target.storageKey,
      target.header.attachmentToken,
      current: current,
    );
    if (deleted) revision.value++;
    return deleted;
  }

  static Future<Uint8List?> readCover(String bookId) async {
    try {
      final storageKey = await key(bookId);
      final bytes =
          await store.readBookCover(storageKey) ??
          await store.readFanficCover(storageKey) ??
          await store.readCover(storageKey);
      return await key(bookId) == storageKey ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> contains(String bookId) async {
    try {
      return await store.contains(await key(bookId));
    } catch (_) {
      return false;
    }
  }

  static Future<Uri?> fanficAo3Link(String bookId) async {
    final scopeRevision = MiauCloud.localAccountRevision.value;
    try {
      final storageKey = await key(bookId, fresh: true);
      if (scopeRevision != MiauCloud.localAccountRevision.value) return null;
      final saved = await store.read(storageKey);
      if (saved == null || isLocalPdfName(saved.filename)) return null;
      final book = await compute(LocalEpub.parseAttachment, (
        saved.filename,
        saved.bytes,
      ));
      if (scopeRevision != MiauCloud.localAccountRevision.value) return null;
      return book.metadata.ao3WorkUrl;
    } catch (_) {
      return null;
    }
  }

  // Older attachments did not store derived navigation metadata. Inspect them
  // in an isolate only on their details page, never while building the shelf.
  static Future<({bool hasFile, int? pages, bool isHtml, bool isEpub})>
  pagination(String bookId) async {
    var hasFile = false;
    var isHtml = false;
    var isEpub = false;
    try {
      final storageKey = await key(bookId);
      final info = await store.pagination(storageKey);
      if (info == null) {
        return (hasFile: false, pages: null, isHtml: false, isEpub: false);
      }
      hasFile = true;
      isHtml = LocalEpub.isHtmlFilename(info.filename);
      if (isHtml) {
        return (hasFile: true, pages: null, isHtml: true, isEpub: false);
      }
      if (isLocalPdfName(info.filename)) {
        return (hasFile: true, pages: null, isHtml: false, isEpub: false);
      }
      isEpub = info.filename.toLowerCase().endsWith('.epub');
      final recorded = info.numberedPages;
      if (recorded != null) {
        return (
          hasFile: true,
          pages: recorded > 0 ? recorded : null,
          isHtml: false,
          isEpub: isEpub,
        );
      }
      final saved = await store.read(storageKey);
      if (saved == null) {
        return (hasFile: false, pages: null, isHtml: false, isEpub: false);
      }
      final epub = await compute(LocalEpub.parse, saved.bytes);
      return (
        hasFile: true,
        pages: epub.numberedPages,
        isHtml: false,
        isEpub: isEpub,
      );
    } catch (_) {
      return (hasFile: hasFile, pages: null, isHtml: isHtml, isEpub: isEpub);
    }
  }

  // The build flag only exposes a per-open Android experiment; there is no
  // shared preference or silent activation on other books or platforms.
  static bool get androidFontPreviewAvailable =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      const bool.fromEnvironment('MIAU_EPUB_ANDROID_FONT_PILOT');

  /// Same account, same book and same file as when it was read.
  @visibleForTesting
  static Future<bool> attachmentUnchanged(
    String bookId, {
    required String storageKey,
    required String attachmentToken,
    required int accountRevision,
  }) async {
    bool sameAccount() =>
        accountRevision == MiauCloud.localAccountRevision.value;
    return sameAccount() &&
        await key(bookId, fresh: true) == storageKey &&
        (await store.header(storageKey))?.attachmentToken == attachmentToken &&
        sameAccount();
  }

  static Future<EpubReadOutcome?> open(
    BuildContext context, {
    required String bookId,
    required String title,
    Future<void> Function(int percent)? onCheckpoint,
    (String, KoSyncPreview)? requestedPosition,
    KoSyncCredentials? requestedConnection,
    int? requestedConnectionRevision,
    bool useLegacyReader = false,
    @visibleForTesting KoSyncViewportManualAccess? manualKoSyncForTesting,
    EpubIsolatedSectionHost? experimentalIsolatedHost,
    @visibleForTesting
    Widget Function(ValueChanged<int> created)? viewportViewForTesting,
  }) async {
    const webFontPilot = bool.fromEnvironment('MIAU_EPUB_WEB_FONT_PILOT');
    final isolatedHost =
        experimentalIsolatedHost ??
        (kIsWeb && webFontPilot ? buildIsolatedEpubWebSection : null);
    final openingRevision = revision.value;
    final ownerRevision = MiauCloud.localAccountRevision.value;
    final storageKey = await key(bookId, fresh: true);
    final saved = await store.read(storageKey);
    if (saved == null ||
        !context.mounted ||
        await key(bookId, fresh: true) != storageKey) {
      return null;
    }
    final pdf = isLocalPdfName(saved.filename);
    final isEpub = !pdf && !LocalEpub.isHtmlFilename(saved.filename);
    Future<bool> unchanged() => attachmentUnchanged(
      bookId,
      storageKey: storageKey,
      attachmentToken: saved.attachmentToken,
      accountRevision: ownerRevision,
    );
    var fellBack = false;
    var initialLocation = saved.location;
    final epub = pdf
        ? null
        : await compute(LocalEpub.parseAttachmentForRenderer, (
            saved.filename,
            saved.bytes,
            isolatedHost != null,
          ));
    if (!context.mounted || await key(bookId, fresh: true) != storageKey) {
      return null;
    }
    bool current() =>
        ownerRevision == MiauCloud.localAccountRevision.value &&
        openingRevision == revision.value;
    Future<LocalEpub?> loadAndroidPreview() async {
      if (!current() || !isEpub) return null;
      final parsed = await compute(LocalEpub.parseAttachmentForAndroidPreview, (
        saved.filename,
        saved.bytes,
      ));
      return current() ? parsed : null;
    }

    // A preview supplied by the work details is used at most once. A
    // subsequent explicit lookup in the reader must GET the fresh marker.
    var initialPreview = requestedPosition;
    Future<KoSyncDestination?> lookup() async {
      final requested = initialPreview;
      initialPreview = null;
      if (!current() || epub == null || epub.spine.isEmpty) return null;
      final prefs = await SharedPreferences.getInstance();
      final owner = prefs.getString(cloudLocalOwnerKey);
      final settings = KoSyncLocalSettings(owner ?? 'device');
      final revision = settings.mutationRevision;
      final credentials = await settings.read();
      if (credentials == null || !current()) return null;
      if (requested != null &&
          (requestedConnection == null ||
              requestedConnectionRevision != revision ||
              !credentials.sameConnection(requestedConnection))) {
        return null;
      }
      bool contextValid() =>
          current() &&
          prefs.getString(cloudLocalOwnerKey) == owner &&
          (requested == null || settings.isStableAt(revision));
      Future<bool> attachmentValid() async =>
          contextValid() &&
          await key(bookId, fresh: true) == storageKey &&
          (await store.header(storageKey))?.attachmentToken ==
              saved.attachmentToken &&
          contextValid();
      Future<bool> connectionValid() async {
        if (!await attachmentValid()) return false;
        final fresh = await settings.read();
        return fresh != null &&
            fresh.server == credentials.server &&
            fresh.user == credentials.user &&
            fresh.key == credentials.key &&
            contextValid();
      }

      final document = await compute(koSyncDocumentId, saved.bytes);
      if (!await connectionValid()) return null;
      final KoSyncPreview preview;
      if (requested != null) {
        if (requested.$1 != document) return null;
        preview = requested.$2;
      } else {
        final client = http.Client();
        try {
          preview = await KoSyncProgressPreview(client)
              .fetch(credentials, document);
        } finally {
          client.close();
        }
      }
      if (!current() || preview.status != KoSyncPreviewStatus.found) {
        return null;
      }
      final pointer = preview.pointer;
      final anchor = pointer == null
          ? null
          : await compute(resolveKoSyncAnchor, (
              saved.bytes,
              epub.spine,
              pointer,
            ));
      if (!await connectionValid()) return null;
      return (anchor: anchor, fraction: preview.fraction!);
    }

    Future<KoSyncSendDraft?> prepareSend(
      EpubAnchor anchor,
      double fraction,
      bool Function() stillValid,
    ) async {
      if (epub == null || epub.spine.isEmpty || !current() || !stillValid()) {
        return null;
      }
      final prefs = await SharedPreferences.getInstance();
      final owner = prefs.getString(cloudLocalOwnerKey);
      final settings = KoSyncLocalSettings(owner ?? 'device');
      bool contextValid() =>
          current() &&
          stillValid() &&
          prefs.getString(cloudLocalOwnerKey) == owner;
      Future<bool> attachmentValid() async =>
          contextValid() &&
          await key(bookId, fresh: true) == storageKey &&
          (await store.header(storageKey))?.attachmentToken ==
              saved.attachmentToken &&
          contextValid();
      final credentials = await settings.read();
      if (credentials == null || !await attachmentValid()) return null;
      final document = await compute(koSyncDocumentId, saved.bytes);
      final pointer = await compute(encodeKoSyncAnchor, (
        saved.bytes,
        epub.spine,
        anchor,
      ));
      return prepareKoSyncProgressSend(
        credentials: credentials,
        document: document,
        pointer: pointer,
        fraction: fraction,
        stillValid: contextValid,
        attachmentValid: attachmentValid,
        readCredentials: settings.read,
        readDeviceId: settings.deviceId,
        openClient: () => http.Client(),
      );
    }

    EpubReadOutcome? outcome;
    Future<void> pending = Future.value();
    Future<void> checkpointChain = Future.value();
    int? lastCheckpoint;
    Future<void> checkpoint() {
      checkpointChain = checkpointChain.catchError((Object _) {}).then((
        _,
      ) async {
        await pending;
        final recorded = outcome?.percent;
        if (recorded == null ||
            recorded == lastCheckpoint ||
            ownerRevision != MiauCloud.localAccountRevision.value ||
            await key(bookId, fresh: true) != storageKey ||
            (await store.header(storageKey))?.attachmentToken !=
                saved.attachmentToken ||
            ownerRevision != MiauCloud.localAccountRevision.value) {
          return;
        }
        await onCheckpoint?.call(recorded);
        lastCheckpoint = recorded;
      });
      return checkpointChain;
    }

    Future<void> remember(String location, int? percent) {
      pending = pending.catchError((Object _) {}).then((_) async {
        if (ownerRevision != MiauCloud.localAccountRevision.value ||
            await key(bookId, fresh: true) != storageKey ||
            ownerRevision != MiauCloud.localAccountRevision.value) {
          return;
        }
        final written = await store.updateLocation(
          storageKey,
          location,
          expectedAttachmentToken: saved.attachmentToken,
        );
        if (written &&
            percent != null &&
            ownerRevision == MiauCloud.localAccountRevision.value) {
          outcome = EpubReadOutcome(percent);
        }
      });
      return pending;
    }

    // Manual KOSync uses the new reader when available. Only the explicit
    // old-reader action or unsupported platform/format selects the old route.
    if ((epubViewportRouteAvailable || viewportViewForTesting != null) &&
        !useLegacyReader &&
        isEpub &&
        epub != null &&
        context.mounted) {
      final pages = _paginate(epub);
      final start = _legacyViewportStart(pages, saved.location);
      if (start != null) {
        // This opt-in applies to the official viewport only. No KOSync
        // network call is made from an inactive account/attachment session.
        KoSyncViewportAccess? koSync;
        KoSyncViewportManualAccess? manualKoSync = manualKoSyncForTesting;
        if (viewportViewForTesting == null && epub.spine.isNotEmpty) {
          try {
            final prefs = await SharedPreferences.getInstance();
            final owner = prefs.getString(cloudLocalOwnerKey);
            final settings = KoSyncLocalSettings(owner ?? 'device');
            final settingsRevision = settings.mutationRevision;
            final credentials = await settings.read();
            final token = credentials?.autoResumeToken;
            if (requestedPosition != null &&
                requestedConnection != null &&
                requestedConnectionRevision == settingsRevision &&
                credentials != null &&
                credentials.sameConnection(requestedConnection)) {
              bool liveManual() =>
                  current() &&
                  prefs.getString(cloudLocalOwnerKey) == owner &&
                  settings.isStableAt(settingsRevision);
              Future<bool> eligibleManual() async {
                if (!liveManual() || !await unchanged()) return false;
                final fresh = await settings.read();
                return fresh != null &&
                    fresh.sameConnection(credentials) &&
                    liveManual();
              }

              final document = await compute(koSyncDocumentId, saved.bytes);
              if (document == requestedPosition.$1 && await eligibleManual()) {
                manualKoSync = KoSyncViewportManualAccess(
                  preview: requestedPosition.$2,
                  current: eligibleManual,
                  active: liveManual,
                  resolve: (pointer) => compute(resolveKoSyncAnchor, (
                    saved.bytes,
                    epub.spine,
                    pointer,
                  )),
                  encode: (anchor) => compute(encodeKoSyncAnchor, (
                    saved.bytes,
                    epub.spine,
                    anchor,
                  )),
                );
              }
            }
            if (credentials != null && token != null) {
              bool live() =>
                  current() &&
                  prefs.getString(cloudLocalOwnerKey) == owner &&
                  settings.isStableAt(settingsRevision);
              Future<bool> eligible() async {
                if (!live() || !await unchanged()) return false;
                final fresh = await settings.read();
                return fresh != null &&
                    fresh.sameConnection(credentials) &&
                    fresh.autoResumeToken == token &&
                    fresh.sendOnClose == credentials.sendOnClose &&
                    live();
              }

              final document = await compute(koSyncDocumentId, saved.bytes);
              if (await eligible()) {
                koSync = KoSyncViewportAccess(
                  token: token,
                  document: document,
                  current: eligible,
                  active: live,
                  fetch: () async {
                    final client = http.Client();
                    try {
                      return await KoSyncProgressPreview(client)
                          .fetch(credentials, document, fresh: true);
                    } finally {
                      client.close();
                    }
                  },
                  resolve: (pointer) => compute(resolveKoSyncAnchor, (
                    saved.bytes,
                    epub.spine,
                    pointer,
                  )),
                  encode: (anchor) => compute(encodeKoSyncAnchor, (
                    saved.bytes,
                    epub.spine,
                    anchor,
                  )),
                  sendOnClose: !credentials.sendOnClose
                      ? null
                      : (pointer, fraction, validate, active) async {
                          final id = await settings.deviceId();
                          if (!await validate()) return KoSyncPushStatus.stale;
                          final client = http.Client();
                          try {
                            return await KoSyncProgressPush(client).send(
                              credentials,
                              document,
                              pointer: pointer,
                              fraction: fraction,
                              deviceId: id,
                              stillValid: active,
                            );
                          } finally {
                            client.close();
                          }
                        },
                );
              }
            }
          } catch (_) {
            // Failure to read settings must not prevent local reading.
          }
        }
        if (!await unchanged() || !context.mounted) return null;
        if (requestedPosition != null && manualKoSync == null) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
              content: Text(
                'KOSync: a conexão ou a posição mudou. Posição local preservada.',
              ),
            ),
          );
          return null;
        }
        final bridge = EpubViewportLegacyBridge(
          book: epub,
          location: saved.location,
          revision: saved.markerRevision,
          initial: start,
          markerCurrent: (location, revision) async =>
              await unchanged() &&
              await store.matchesViewportLocation(
                storageKey,
                saved.attachmentToken,
                location,
                revision,
              ) &&
              await unchanged(),
          locationFor: (anchor) {
            final index = _legacyViewportIndex(pages, anchor);
            return index == null ? null : 'epub-v1:$index';
          },
          write: (location, expected, revision) async {
            if (!await unchanged()) return null;
            final written = await store.updateViewportLocation(
              storageKey,
              location,
              attachmentToken: saved.attachmentToken,
              expectedLocation: expected,
              expectedRevision: revision,
            );
            if (written == null || !await unchanged()) return null;
            // Preserve the legacy percentage rules; a turn inside one old
            // chunk records an exact local position, not a new legacy percent.
            if (location != expected) {
              final index = int.parse(location.substring('epub-v1:'.length));
              outcome = EpubReadOutcome(100 * index ~/ pages.length);
              await checkpoint();
            }
            return written;
          },
        );
        final shown = await openEpubViewport(
          context,
          title: title,
          bytes: saved.bytes,
          scope: '$storageKey|${saved.attachmentToken}',
          current: unchanged,
          changes: Listenable.merge([MiauCloud.localAccountRevision, revision]),
          bridge: bridge,
          koSync: koSync,
          manualKoSync: manualKoSync,
          androidControls: viewportViewForTesting == null,
          viewForTesting: viewportViewForTesting,
        );
        if (!await unchanged() || !context.mounted) return null;
        if (shown) {
          await checkpoint();
          return outcome;
        }
        if (requestedPosition != null) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
              content: Text(
                'Não foi possível abrir a posição KOSync no leitor novo.',
              ),
            ),
          );
          return null;
        }
        // A failed renderer may have already saved a valid legacy checkpoint.
        // Never reopen the stale marker captured before that reading session.
        final fresh = await store.read(storageKey);
        if (fresh?.attachmentToken != saved.attachmentToken ||
            !await unchanged() ||
            !context.mounted) {
          return null;
        }
        initialLocation = fresh!.location;
        fellBack = true;
      }
    }

    if (requestedPosition != null &&
        !useLegacyReader &&
        isEpub &&
        ((!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ||
            viewportViewForTesting != null)) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível abrir a posição KOSync no leitor novo.',
            ),
          ),
        );
      }
      return null;
    }
    final volumeKey = ReaderVolumeKeys.supported
        ? 'reader_volume_keys_v1:${await key('reader-volume-preferences')}'
        : null;
    if (!context.mounted ||
        MiauCloud.localAccountRevision.value != ownerRevision ||
        (await store.header(storageKey))?.attachmentToken !=
            saved.attachmentToken ||
        !context.mounted ||
        MiauCloud.localAccountRevision.value != ownerRevision) {
      return null;
    }
    // Last check after the experimental reader gave up; nothing awaits after it.
    if (fellBack && (!await unchanged() || !context.mounted)) return null;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => epub == null
            ? LocalPdfReadingPage(
                title: title,
                bytes: saved.bytes,
                sourceId: sha256.convert(saved.bytes).toString(),
                initialLocation: initialLocation,
                onBackground: checkpoint,
                onChange: remember,
                volumePreferenceKey: volumeKey,
                volumeOwnerRevision: ownerRevision,
              )
            : EpubReadingPage(
                title: title,
                book: epub,
                lookupPosition: epub.spine.isEmpty ? null : lookup,
                prepareSendPosition: epub.spine.isEmpty ? null : prepareSend,
                positionStillValid: current,
                experimentalIsolatedHost: isolatedHost,
                loadAndroidPreviewBook: isEpub && androidFontPreviewAvailable
                    ? loadAndroidPreview
                    : null,
                initialLocation: initialLocation,
                onBackground: checkpoint,
                onChange: remember,
                volumePreferenceKey: volumeKey,
                volumeOwnerRevision: ownerRevision,
              ),
      ),
    );
    await checkpoint();
    return outcome;
  }
}

class EpubReadOutcome {
  const EpubReadOutcome(this.percent);
  final int percent;
}

/// An opted-in EPUB cover; the catalog cover remains the device-independent one.
class EpubLocalCover extends StatefulWidget {
  const EpubLocalCover({
    super.key,
    required this.bookId,
    required this.child,
    this.imageBuilder,
  });

  /// The details viewer may use exactly the local provider as its thumbnail.
  /// Regular cards retain the existing overlay path.
  final Widget Function(ImageProvider<Object>? provider)? imageBuilder;

  final String? bookId;
  final Widget child;

  @override
  State<EpubLocalCover> createState() => _EpubLocalCoverState();
}

class _EpubLocalCoverState extends State<EpubLocalCover> {
  late Future<Uint8List?>? _art = _load();

  Future<Uint8List?>? _load() {
    final id = widget.bookId;
    return id == null ? null : EpubShelf.readCover(id);
  }

  void _refresh() {
    if (!mounted) return;
    final art = _load();
    setState(() {
      _art = art;
    });
  }

  @override
  void initState() {
    super.initState();
    EpubShelf.revision.addListener(_refresh);
    MiauCloud.localAccountRevision.addListener(_refresh);
  }

  @override
  void didUpdateWidget(covariant EpubLocalCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bookId != oldWidget.bookId) _art = _load();
  }

  @override
  void dispose() {
    EpubShelf.revision.removeListener(_refresh);
    MiauCloud.localAccountRevision.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: _art,
    builder: (context, snapshot) {
      final image = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      final builder = widget.imageBuilder;
      if (builder != null) {
        return builder(image == null ? null : MemoryImage(image));
      }
      if (image == null) return widget.child;
      return Stack(
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  image,
                  fit: BoxFit.cover,
                  semanticLabel: 'Capa local do livro',
                  errorBuilder: (context, error, stack) =>
                      const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

Future<Uint8List?> _bookCoverPreview(
  Uint8List original, {
  bool requireStill = false,
}) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(original);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    if (width <= 0 || height <= 0 || width * height > 16000000) return null;
    codec = await descriptor.instantiateCodec(
      targetWidth: width >= height && width > 420 ? 420 : null,
      targetHeight: height > width && height > 420 ? 420 : null,
    );
    if (requireStill && codec.frameCount != 1) return null;
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null || data.lengthInBytes > LocalEpubStore.maxCoverBytes) {
      return null;
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// Pick and preview without sending the image or attaching it to MediaEntry.
class FanficLocalCoverActions extends StatefulWidget {
  const FanficLocalCoverActions({super.key, required this.bookId});
  final String bookId;

  @override
  State<FanficLocalCoverActions> createState() =>
      _FanficLocalCoverActionsState();
}

class _FanficLocalCoverActionsState extends State<FanficLocalCoverActions> {
  static const _maxInput = 8 * 1024 * 1024;
  bool _busy = false;

  Future<void> _edit({bool remove = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final bookId = widget.bookId;
    final owner = MiauCloud.localAccountRevision.value;
    bool active() =>
        mounted &&
        widget.bookId == bookId &&
        owner == MiauCloud.localAccountRevision.value;
    try {
      final key = await EpubShelf.key(bookId, fresh: true);
      if (!active()) return;
      Uint8List? preview;
      if (remove) {
        if (await EpubShelf.store.readFanficCover(key) == null || !active()) {
          if (active()) _message('Esta fanfic não tem capa personalizada.');
          return;
        }
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
          withData: false,
          withReadStream: true,
        );
        final file = result?.files.single;
        if (!active() || file == null) return;
        final stream = file.readStream;
        if (stream == null || file.size <= 0 || file.size > _maxInput) {
          throw const FormatException(
            'Escolha um JPG, PNG ou WebP de até 8 MiB.',
          );
        }
        final input = BytesBuilder(copy: false);
        await for (final chunk in stream) {
          if (!active()) return;
          if (chunk.length > _maxInput - input.length) {
            throw const FormatException('A imagem ultrapassa 8 MiB.');
          }
          input.add(chunk);
        }
        final bytes = input.takeBytes();
        if (!_supportedFanficCover(bytes)) {
          throw const FormatException('A imagem precisa ser JPG, PNG ou WebP.');
        }
        preview = await _bookCoverPreview(bytes, requireStill: true);
        if (preview == null) {
          throw const FormatException(
            'Não foi possível preparar esta imagem. Tente uma menor.',
          );
        }
      }
      if (!mounted || !active()) return;
      final image = preview;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            remove ? 'Remover capa personalizada?' : 'Prévia da capa',
          ),
          content: image == null
              ? const Text(
                  'O arquivo de leitura e o progresso não serão alterados.',
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.memory(image, height: 180, fit: BoxFit.contain),
                    const Text(
                      'A capa fica só neste dispositivo, nesta conta.',
                    ),
                  ],
                ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(remove ? 'Remover capa' : 'Aplicar'),
            ),
          ],
        ),
      );
      if (!active() ||
          confirmed != true ||
          await EpubShelf.key(bookId, fresh: true) != key ||
          !active()) {
        return;
      }
      await EpubShelf.store.writeFanficCover(key, preview);
      if (active()) {
        EpubShelf.revision.value++;
        _message(
          remove ? 'Capa personalizada removida.' : 'Capa personalizada salva.',
        );
      }
    } on FormatException catch (error) {
      if (active()) _message(error.message.toString());
    } catch (_) {
      if (active()) {
        _message('Não foi possível salvar a capa neste dispositivo.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: MiauSpacing.buttonGap,
    runSpacing: MiauSpacing.buttonGap,
    alignment: WrapAlignment.center,
    children: [
      TextButton.icon(
        onPressed: _busy ? null : _edit,
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('Escolher capa da fanfic'),
      ),
      TextButton(
        onPressed: _busy ? null : () => _edit(remove: true),
        child: const Text('Remover capa personalizada'),
      ),
    ],
  );
}

bool _supportedFanficCover(Uint8List bytes) {
  bool has(int offset, List<int> signature) =>
      bytes.length >= offset + signature.length &&
      List.generate(
        signature.length,
        (i) => bytes[offset + i],
      ).asMap().entries.every((entry) => entry.value == signature[entry.key]);
  return has(0, const [0xff, 0xd8, 0xff]) ||
      has(0, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) ||
      (has(0, const [0x52, 0x49, 0x46, 0x46]) &&
          has(8, const [0x57, 0x45, 0x42, 0x50]));
}

/// A small local-availability badge, with no remote check or EPUB read.
class EpubCoverBadge extends StatefulWidget {
  const EpubCoverBadge({super.key, required this.bookId, required this.child});
  final String bookId;
  final Widget child;

  @override
  State<EpubCoverBadge> createState() => _EpubCoverBadgeState();
}

class _EpubCoverBadgeState extends State<EpubCoverBadge> {
  late Future<bool> _available = EpubShelf.contains(widget.bookId);

  @override
  void initState() {
    super.initState();
    EpubShelf.revision.addListener(_refresh);
    MiauCloud.localAccountRevision.addListener(_refresh);
  }

  void _refresh() {
    if (!mounted) return;
    final available = EpubShelf.contains(widget.bookId);
    setState(() {
      _available = available;
    });
  }

  @override
  void didUpdateWidget(EpubCoverBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId) {
      _available = EpubShelf.contains(widget.bookId);
    }
  }

  @override
  void dispose() {
    EpubShelf.revision.removeListener(_refresh);
    MiauCloud.localAccountRevision.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.topRight,
    children: [
      EpubLocalCover(bookId: widget.bookId, child: widget.child),
      Positioned(
        top: 3,
        right: 3,
        child: FutureBuilder<bool>(
          future: _available,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done ||
                snapshot.data != true) {
              return const SizedBox.shrink();
            }
            final colors = Theme.of(context).colorScheme;
            return Tooltip(
              message: 'Tem ebook neste dispositivo',
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    border: Border.all(color: colors.surface, width: 1.5),
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      Icons.menu_book_rounded,
                      size: 13,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ],
  );
}

bool isArchiveBookSource(String name, String url) =>
    ArchiveEpub.isArchiveSource(name, url);

class EpubDetailsActions extends StatefulWidget {
  const EpubDetailsActions({
    super.key,
    required this.bookId,
    required this.title,
    required this.saved,
    this.ensureSaved,
    this.archiveSource = '',
    this.archiveAuthor = '',
    this.showArchiveAction = true,
    this.centered = false,
    this.onRead,
    this.onMetadata,
    this.fanfic = false,
    this.estanteDelivery,
    this.estantePairing = false,
    this.estanteAuthor,
    this.actionLayout,
    this.archiveActionEnabled = true,
  });

  final String bookId;
  final String title;
  final bool saved;
  final String archiveSource;
  final String archiveAuthor;
  final bool showArchiveAction;
  final bool centered;
  final Future<bool> Function()? ensureSaved;
  final Future<void> Function(int percent)? onRead;
  final void Function(LocalBookFileMetadata)? onMetadata;
  final bool fanfic;
  // Deliberately absent until authenticated HTTPS/S3 integration is validated.
  final MiauEstanteDelivery? estanteDelivery;
  final bool estantePairing;
  final String? estanteAuthor;
  final Widget Function(Widget primary, List<Widget> options, bool hasFile)?
  actionLayout;
  final bool archiveActionEnabled;

  @override
  State<EpubDetailsActions> createState() => EpubDetailsActionsState();
}

class EpubDetailsActionsState extends State<EpubDetailsActions> {
  late Future<({bool hasFile, int? pages, bool isHtml, bool isEpub})>
  _available = EpubShelf.pagination(widget.bookId);
  late Future<Uri?>? _ao3Link = widget.fanfic
      ? EpubShelf.fanficAo3Link(widget.bookId)
      : null;
  bool _busy = false;
  bool _archiveFeedback = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    EpubShelf.revision.addListener(_refresh);
    MiauCloud.localAccountRevision.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) {
      setState(() {
        _available = EpubShelf.pagination(widget.bookId);
        _ao3Link = widget.fanfic
            ? EpubShelf.fanficAo3Link(widget.bookId)
            : null;
      });
    }
  }

  @override
  void didUpdateWidget(EpubDetailsActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId ||
        oldWidget.fanfic != widget.fanfic ||
        oldWidget.archiveSource != widget.archiveSource ||
        oldWidget.archiveAuthor != widget.archiveAuthor ||
        oldWidget.title != widget.title) {
      _archiveLink = null;
      _archiveOffer = null;
      _available = EpubShelf.pagination(widget.bookId);
      _ao3Link = widget.fanfic ? EpubShelf.fanficAo3Link(widget.bookId) : null;
    }
  }

  @override
  void dispose() {
    EpubShelf.revision.removeListener(_refresh);
    MiauCloud.localAccountRevision.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool archiveFeedback = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _archiveFeedback = archiveFeedback;
      _notice = null;
    });
    try {
      await action();
    } on FormatException catch (error) {
      if (mounted) setState(() => _notice = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _notice = 'Não foi possível acessar o arquivo neste aparelho.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String message, String label) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(message),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(label),
            ),
          ],
        ),
      ) ??
      false;

  Uri? _archiveLink;
  ArchiveEpubOffer? _archiveOffer;
  bool get _archiveDownloadSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Shared entry point for the visible button and the work's actions menu.
  Future<void> verifyInternetArchive() async {
    if (widget.fanfic || _busy || !widget.archiveActionEnabled) return;
    await _fromArchive();
  }

  Future<void> _fromArchive() => _run(() async {
    final bookId = widget.bookId;
    final owner = MiauCloud.localAccountRevision.value;
    final title = widget.title;
    final author = widget.archiveAuthor;
    bool active() =>
        mounted &&
        widget.bookId == bookId &&
        widget.title == title &&
        widget.archiveAuthor == author &&
        !widget.fanfic &&
        owner == MiauCloud.localAccountRevision.value;
    setState(() {
      _archiveLink = null;
      _archiveOffer = null;
    });
    if (title.trim().isEmpty || author.trim().isEmpty) {
      setState(
        () => _notice = 'Informe título e autoria para verificar o catálogo.',
      );
      return;
    }
    final client = http.Client();
    try {
      final archive = ArchiveEpub(
        client,
        maxBytes: LocalEpubStore.maxFileBytes,
      );
      final matches = await archive.search(title, author);
      if (!mounted || !active()) return;
      if (matches.isEmpty) {
        setState(
          () => _notice = 'Não foi encontrada uma edição correspondente por título e autoria no catálogo.',
        );
        return;
      }
      final known = ArchiveEpub.identifierFromSource(widget.archiveSource);
      final match = matches.length == 1
          ? matches.single
          : await showDialog<ArchiveCatalogMatch>(
              context: context,
              builder: (context) => SimpleDialog(
                title: const Text('Edições encontradas no Internet Archive'),
                children: [
                  for (final edition in matches)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, edition),
                      child: Text(
                        '${edition.title} · ${edition.author}\n${edition.identifier}${edition.identifier == known ? " · fonte cadastrada" : ""}',
                      ),
                    ),
                ],
              ),
            );
      if (!mounted || !active() || match == null) return;
      setState(() {
        _archiveLink = ArchiveEpub.source(match.identifier);
        _notice = 'Edição encontrada. Verificando se há EPUB aberto…';
      });
      ArchiveEpubOffer? offer;
      try {
        offer = await archive.lookup(match.identifier);
      } catch (_) {
        if (active()) {
          setState(
            () => _notice = 'Edição encontrada, mas não foi possível verificar o EPUB aberto. Consulte a edição oficial.',
          );
        }
        return;
      }
      if (!active()) return;
      final verified =
          offer != null &&
          ArchiveEpub.sameBook(title, author, offer.title, offer.author);
      setState(() {
        _archiveOffer = verified ? offer : null;
        _notice = verified
            ? (_archiveDownloadSupported
                  ? 'Edição encontrada com EPUB de acesso aberto confirmado.'
                  : 'Edição encontrada com EPUB de acesso aberto confirmado. Abra a edição oficial.')
            : 'Edição encontrada, mas sem EPUB de acesso aberto confirmado. Consulte a edição oficial.';
      });
    } finally {
      client.close();
    }
  }, archiveFeedback: true);

  Future<void> _downloadArchive() => _run(() async {
    final offer = _archiveOffer;
    if (offer == null || !_archiveDownloadSupported || !widget.saved) return;
    final bookId = widget.bookId;
    final owner = MiauCloud.localAccountRevision.value;
    bool active() =>
        mounted &&
        widget.bookId == bookId &&
        widget.saved &&
        !widget.fanfic &&
        _archiveOffer == offer &&
        owner == MiauCloud.localAccountRevision.value;
    final key = await EpubShelf.key(bookId, fresh: true);
    if (!active()) return;
    final client = http.Client();
    try {
      final archive = ArchiveEpub(
        client,
        maxBytes: LocalEpubStore.maxFileBytes,
      );
      final id = offer.identifier;
      final replacing = await EpubShelf.store.contains(key);
      if (!mounted || !active()) return;
      final found = [
        offer.title,
        if (offer.author.isNotEmpty) offer.author,
        'Edição: $id',
        'Arquivo: ${offer.filename} (${(offer.size / (1024 * 1024)).toStringAsFixed(1)} MiB)',
        'Licença: ${offer.license}',
        if (replacing)
          'Isto troca o ebook local e reinicia a posição salva neste arquivo.',
        'A cópia fica neste aparelho e não entra no backup.',
      ].join('\n');
      if (!await _confirm(
            replacing
                ? 'Trocar pelo EPUB do Internet Archive?'
                : 'Anexar edição aberta?',
            found,
            replacing ? 'Baixar e trocar' : 'Baixar e anexar',
          ) ||
          !active()) {
        return;
      }
      // The offer can remain visible while the source changes. Revalidate
      // license, identity and exact file immediately before downloading.
      final refreshed = await archive.lookup(id);
      if (!active()) return;
      if (refreshed == null ||
          refreshed.filename != offer.filename ||
          refreshed.size != offer.size ||
          refreshed.license != offer.license ||
          !ArchiveEpub.sameBook(
            widget.title,
            widget.archiveAuthor,
            refreshed.title,
            refreshed.author,
          )) {
        setState(() {
          _archiveOffer = null;
          _notice = 'A edição mudou. Verifique a disponibilidade novamente.';
        });
        return;
      }
      final bytes = await archive.download(refreshed);
      if (!active()) return;
      if (bytes == null) {
        setState(
          () => _notice = 'O EPUB não está disponível para download. Consulte a edição oficial.',
        );
        return;
      }
      final document = await compute(LocalEpub.parseAttachment, (
        offer.filename,
        bytes,
      ));
      final stillInAccount = await EpubShelf.key(bookId, fresh: true) == key;
      if (!active() || !stillInAccount) return;
      if (!replacing && await EpubShelf.store.contains(key)) {
        if (active()) {
          setState(
            () => _notice = 'Já há um ebook anexado. Tente novamente para confirmar a troca.',
          );
        }
        return;
      }
      if (!active()) return;
      await EpubShelf.store.save(
        key,
        bytes,
        filename: offer.filename,
        numberedPages: document.numberedPages,
      );
      EpubShelf.revision.value++;
      if (active()) setState(() => _notice = 'EPUB anexado neste aparelho.');
    } finally {
      client.close();
    }
  }, archiveFeedback: true);

  Future<void> _choose({required bool replacing}) => _run(() async {
    final bookId = widget.bookId;
    final storageKey = await EpubShelf.key(bookId, fresh: true);
    if (!mounted) return;
    if (replacing &&
        !await _confirm(
          'Trocar ebook?',
          'A posição salva neste arquivo volta ao início.',
          'Trocar',
        )) {
      return;
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['epub', 'html', 'htm', 'pdf'],
      withData: false,
      withReadStream: true,
    );
    final source = result?.files.single;
    if (source == null || !mounted) return;
    final isHtml = LocalEpub.isHtmlFilename(source.name);
    final maxBytes = isHtml
        ? LocalEpub.maxHtmlBytes
        : LocalEpubStore.maxFileBytes;
    final sizeMessage = isHtml
        ? 'Escolha um HTML de até 2 MiB.'
        : 'Escolha um EPUB ou PDF de até 32 MiB.';
    if (source.size <= 0 || source.size > maxBytes) {
      throw FormatException(sizeMessage);
    }
    final stream = source.readStream;
    if (stream == null) {
      throw const FormatException(
        'Não foi possível ler o arquivo selecionado.',
      );
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (!mounted) return;
      if (data.length + chunk.length > maxBytes) {
        throw FormatException(sizeMessage);
      }
      data.add(chunk);
    }
    final bytes = data.takeBytes();
    final pdf = isLocalPdfName(source.name);
    if (pdf) await validateLocalPdf(bytes);
    final document = pdf
        ? null
        : await compute(LocalEpub.parseAttachment, (source.name, bytes));
    if (!mounted || widget.bookId != bookId) return;
    Uint8List? chosenCover;
    if (!isHtml && !pdf) {
      final embedded = await compute(LocalEpub.readEmbeddedCover, bytes);
      final preview = embedded == null
          ? null
          : await _bookCoverPreview(embedded);
      if (!mounted || await EpubShelf.key(bookId, fresh: true) != storageKey) {
        return;
      }
      if (!mounted) return;
      if (preview != null && await _confirmEmbeddedCover(preview)) {
        chosenCover = preview;
      }
    }
    // The owner can change while the cover confirmation is open. Recheck
    // before creating a library entry, not just before writing the local file.
    final stillInAccount =
        await EpubShelf.key(bookId, fresh: true) == storageKey;
    if (!mounted || !stillInAccount || widget.bookId != bookId) return;
    if (!widget.saved && !(await widget.ensureSaved?.call() ?? false)) return;
    if (!mounted || await EpubShelf.key(bookId, fresh: true) != storageKey) {
      return;
    }
    await EpubShelf.store.save(
      storageKey,
      bytes,
      filename: source.name,
      numberedPages: document?.numberedPages ?? 0,
      cover: chosenCover,
    );
    if (mounted &&
        document != null &&
        widget.bookId == bookId &&
        await EpubShelf.key(bookId, fresh: true) == storageKey &&
        mounted) {
      widget.onMetadata?.call(document.metadata);
    }
    EpubShelf.revision.value++;
  });

  Future<bool> _confirmEmbeddedCover(Uint8List preview) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Usar a capa do EPUB?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.memory(
                preview,
                height: 140,
                fit: BoxFit.contain,
                semanticLabel: 'Prévia da capa encontrada no EPUB',
              ),
              const SizedBox(height: 12),
              const Text('A capa fica só neste dispositivo.'),
            ],
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Só anexar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Usar capa'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _read({bool useLegacyReader = false}) => _run(() async {
    await EpubShelf.open(
      context,
      bookId: widget.bookId,
      title: widget.title,
      onCheckpoint: widget.onRead,
      useLegacyReader: useLegacyReader,
    );
  });

  Future<void> _lookupKoSync() => _run(() async {
    final id = widget.bookId;
    final accountRevision = MiauCloud.localAccountRevision.value;
    final shelfRevision = EpubShelf.revision.value;
    bool stillCurrent() =>
        mounted &&
        widget.bookId == id &&
        MiauCloud.localAccountRevision.value == accountRevision &&
        EpubShelf.revision.value == shelfRevision;

    final prefs = await SharedPreferences.getInstance();
    final owner = prefs.getString(cloudLocalOwnerKey);
    final settings = KoSyncLocalSettings(owner ?? 'device');
    final connectionRevision = settings.mutationRevision;
    final credentials = await settings.read();
    if (!stillCurrent() || !settings.isStableAt(connectionRevision)) return;
    if (credentials == null) {
      setState(() => _notice = 'Conecte o KOSync nos ajustes primeiro.');
      return;
    }
    final key = await EpubShelf.key(id, fresh: true);
    final saved = await EpubShelf.store.read(key);
    if (!stillCurrent()) return;
    if (saved == null || !saved.filename.toLowerCase().endsWith('.epub')) {
      setState(() => _notice = 'Anexe o mesmo arquivo EPUB usado no leitor.');
      return;
    }
    await compute(LocalEpub.parse, saved.bytes);
    final document = await compute(koSyncDocumentId, saved.bytes);
    if (!stillCurrent() ||
        prefs.getString(cloudLocalOwnerKey) != owner ||
        await EpubShelf.key(id, fresh: true) != key) {
      return;
    }
    if (!stillCurrent()) return;
    final client = http.Client();
    late final KoSyncPreview preview;
    try {
      preview = await KoSyncProgressPreview(client)
          .fetch(credentials, document);
    } finally {
      client.close();
    }
    if (!mounted ||
        !stillCurrent() ||
        !settings.isStableAt(connectionRevision)) {
      return;
    }
    final freshConnection = await settings.read();
    if (!mounted ||
        !stillCurrent() ||
        !settings.isStableAt(connectionRevision) ||
        freshConnection == null ||
        !freshConnection.sameConnection(credentials)) {
      return;
    }
    if (preview.status == KoSyncPreviewStatus.found &&
        preview.pointer != null) {
      await EpubShelf.open(
        context,
        bookId: id,
        title: widget.title,
        onCheckpoint: widget.onRead,
        requestedPosition: (document, preview),
        requestedConnection: credentials,
        requestedConnectionRevision: connectionRevision,
      );
      return;
    }
    final date = preview.updatedAt == null
        ? null
        : MaterialLocalizations.of(context)
              .formatMediumDate(preview.updatedAt!.toLocal());
    final message = switch (preview.status) {
      KoSyncPreviewStatus.found =>
        'No KOSync: ${(preview.fraction! * 100).toStringAsFixed(1).replaceAll('.', ',')}%${date == null ? '' : ' ($date)'}. '
            'A ficha e a posição deste aparelho não foram alteradas.',
      KoSyncPreviewStatus.empty => 'Nenhum progresso encontrado. Use a mesma cópia do EPUB e a identificação por conteúdo no leitor.',
      KoSyncPreviewStatus.account =>
        'O KOSync não aceitou o login. Confira a conexão nos ajustes.',
      KoSyncPreviewStatus.incompatible =>
        'O servidor não devolveu um progresso compatível para este EPUB.',
      KoSyncPreviewStatus.unavailable =>
        'Não foi possível consultar o KOSync agora.',
    };
    setState(() => _notice = message);
  });

  Future<EstanteEpub?> _readEstanteEpub() async {
    final bookId = widget.bookId;
    final account = MiauCloud.localAccountRevision.value;
    final attachment = EpubShelf.revision.value;
    final title = widget.title;
    final author = widget.estanteAuthor;
    if (!widget.saved || widget.fanfic || widget.estanteDelivery == null) {
      return null;
    }
    final key = await EpubShelf.key(bookId, fresh: true);
    final saved = await EpubShelf.store.read(key);
    if (!mounted ||
        widget.bookId != bookId ||
        account != MiauCloud.localAccountRevision.value ||
        attachment != EpubShelf.revision.value ||
        saved == null ||
        !saved.filename.toLowerCase().endsWith('.epub')) {
      return null;
    }
    return (workId: bookId, title: title, author: author, bytes: saved.bytes);
  }

  Future<void> _pairEstante() => _run(() async {
    final account = MiauCloud.localAccountRevision.value;
    final delivery = widget.estanteDelivery;
    if (delivery == null || !widget.estantePairing) return;
    final device = await showMiauEstantePairing(
      context: context,
      delivery: delivery,
      current: () => mounted && account == MiauCloud.localAccountRevision.value,
    );
    if (mounted && device != null) {
      setState(() => _notice = 'Leitor vinculado à Conta Miau.');
    }
  });

  Future<void> _remove() => _run(() async {
    final bookId = widget.bookId;
    final target = await EpubShelf.removalTarget(bookId, epubOnly: false);
    if (!mounted ||
        target == null ||
        !await _confirm(
          'Remover ebook?',
          'A obra continua na estante. Só a cópia local do arquivo e a posição neste arquivo serão removidas.',
          'Remover',
        )) {
      return;
    }
    if (!mounted) return;
    final removed = await EpubShelf.removeCaptured(
      target,
      stillEligible: () => mounted && widget.bookId == bookId,
    );
    if (!removed && mounted) {
      setState(
        () => _notice = 'O arquivo ou a conta mudou. Nada foi removido.',
      );
    }
  });

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<({bool hasFile, int? pages, bool isHtml, bool isEpub})>(
    future: _available,
    builder: (context, snapshot) {
      final hasFile =
          snapshot.connectionState == ConnectionState.done &&
          snapshot.data?.hasFile == true;
      final pages = hasFile ? snapshot.data?.pages : null;
      final read = FilledButton.tonalIcon(
        onPressed: _busy ? null : _read,
        icon: const Icon(Icons.menu_book_rounded),
        label: const Text('Ler ebook'),
      );
      final attach = OutlinedButton.icon(
        onPressed: _busy || (!widget.saved && widget.ensureSaved == null)
            ? null
            : () => _choose(replacing: hasFile),
        icon: const Icon(Icons.attach_file_rounded),
        label: Text(hasFile ? 'Trocar ebook' : 'Anexar ebook'),
      );
      final deviceActions = <Widget>[
        if (widget.saved && !widget.fanfic && widget.estanteDelivery != null)
          MiauEstanteActions(
            delivery: widget.estanteDelivery!,
            workId: widget.bookId,
            readEpub: _readEstanteEpub,
            scopeRevision: MiauCloud.localAccountRevision,
            attachmentRevision: EpubShelf.revision,
            canSend: hasFile && snapshot.data?.isEpub == true,
            disabled: _busy,
          ),
        if (widget.saved &&
            !widget.fanfic &&
            widget.estanteDelivery != null &&
            widget.estantePairing)
          TextButton(
            onPressed: _busy ? null : _pairEstante,
            child: const Text('Vincular leitor'),
          ),
      ];
      final archiveActions = <Widget>[
        if (!widget.fanfic &&
            widget.showArchiveAction &&
            widget.actionLayout == null)
          TextButton.icon(
            onPressed: _busy || !widget.archiveActionEnabled
                ? null
                : verifyInternetArchive,
            icon: const Icon(Icons.local_library_outlined),
            label: const Text('Verificar no Internet Archive'),
          ),
        if (!widget.fanfic && _archiveLink != null)
          TextButton(
            onPressed: _busy
                ? null
                : () => _run(() async {
                    await launchUrl(
                      _archiveLink!,
                      mode: LaunchMode.externalApplication,
                    );
                  }, archiveFeedback: true),
            child: const Text('Abrir edição oficial'),
          ),
        if (widget.saved &&
            !widget.fanfic &&
            _archiveDownloadSupported &&
            _archiveOffer != null)
          TextButton.icon(
            onPressed: _busy ? null : _downloadArchive,
            icon: const Icon(Icons.download_rounded),
            label: const Text('Baixar EPUB aberto'),
          ),
      ];
      final additionalActions = <Widget>[
        if (hasFile && snapshot.data?.isEpub == true)
          OutlinedButton.icon(
            onPressed: _busy ? null : _lookupKoSync,
            icon: const Icon(Icons.sync_rounded),
            label: const Text('Buscar progresso no KOSync'),
          ),
        if (hasFile &&
            snapshot.data?.isEpub == true &&
            epubViewportRouteAvailable)
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _read(useLegacyReader: true),
            icon: const Icon(Icons.menu_book_outlined),
            label: const Text('Leitor anterior (KOSync)'),
          ),
        if (hasFile && widget.fanfic && _ao3Link != null)
          FutureBuilder<Uri?>(
            future: _ao3Link,
            builder: (context, snapshot) {
              final url = snapshot.connectionState == ConnectionState.done
                  ? snapshot.data
                  : null;
              return url == null
                  ? const SizedBox.shrink()
                  : TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              if (!await launchUrl(
                                url,
                                mode: LaunchMode.externalApplication,
                              )) {
                                throw const FormatException(
                                  'Não foi possível abrir o AO3.',
                                );
                              }
                            }),
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: const Text('Abrir no AO3'),
                    );
            },
          ),
      ];
      final information = ExpansionTile(
        tilePadding: EdgeInsets.zero,
        dense: true,
        title: const Text('Informações do ebook'),
        children: [
          if (snapshot.data?.isEpub == true)
            Text(
              pages == null
                  ? 'EPUB sem páginas numeradas fixas.'
                  : 'EPUB: $pages páginas numeradas.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          Text(
            'A cópia fica neste dispositivo, fora do backup da Conta Miau.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
      final layout = widget.actionLayout;
      Widget actions(List<Widget> items) => Wrap(
        alignment: widget.centered ? WrapAlignment.center : WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: items,
      );
      final feedback = <Widget>[
        if (_busy) const LinearProgressIndicator(),
        if (_notice case final notice?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(notice, style: Theme.of(context).textTheme.bodySmall),
          ),
      ];
      return Column(
        crossAxisAlignment: widget.centered
            ? CrossAxisAlignment.stretch
            : CrossAxisAlignment.start,
        children: [
          if (layout != null)
            layout(actions([hasFile ? read : attach]), [
              if (!widget.fanfic) ...[
                ListTile(
                  leading: const Icon(Icons.local_library_outlined),
                  title: const Text('Verificar no Internet Archive'),
                  enabled: !_busy && widget.archiveActionEnabled,
                  onTap: _busy || !widget.archiveActionEnabled
                      ? null
                      : verifyInternetArchive,
                ),
                if (_archiveFeedback)
                  Padding(
                    key: const ValueKey('archive-details-feedback'),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: feedback,
                    ),
                  ),
                ...archiveActions,
              ],
              actions([
                ...deviceActions,
                if (hasFile) attach,
                ...additionalActions,
              ]),
              if (hasFile)
                ListTile(
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: const Text('Remover ebook local'),
                  subtitle: const Text('A obra permanece na biblioteca'),
                  enabled: !_busy,
                  onTap: _busy ? null : _remove,
                ),
              if (hasFile) information,
            ], hasFile)
          else
            actions([
              if (hasFile) read,
              ...deviceActions,
              attach,
              ...archiveActions,
              ...additionalActions,
              if (hasFile)
                IconButton(
                  tooltip: 'Remover ebook deste dispositivo',
                  onPressed: _busy ? null : _remove,
                  style: IconButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
            ]),
          if (layout == null || !_archiveFeedback) ...feedback,
          if (layout == null && hasFile) information,
        ],
      );
    },
  );
}

enum _KoSyncReaderAction { lookup, send }

typedef KoSyncDestination = ({EpubAnchor? anchor, double fraction});

typedef KoSyncPrepareSend = Future<KoSyncSendDraft?> Function(
  EpubAnchor anchor,
  double fraction,
  bool Function() stillValid,
);

/// Stays out of the default reader. A host must preserve selectable text,
/// notify user scroll, and keep the provided Flutter widget as its fallback.
typedef EpubIsolatedSectionHost = Widget Function(
  BuildContext context,
  EpubRendererSnapshot snapshot,
  Widget fallback,
  VoidCallback onUserScroll,
  ValueChanged<Offset> onSingleTap,
);

class EpubReadingPage extends StatefulWidget {
  /// Supplies the experimental renderer with the same sanitized section model
  /// used by the existing Flutter reader. No reader invokes this by default.
  /// A caller must supply parser-vetted per-document assets, not arbitrary
  /// user input. The independent Web host rechecks the permission bytes.
  static EpubRendererSnapshot? snapshotForIsolatedRenderer(
    LocalEpub book,
    int section, {
    Map<String, EpubTemporaryAsset>? temporaryAssets,
    EpubSectionTarget? target,
    bool strictAndroidPreview = false,
    EpubSnapshotTheme? theme,
  }) {
    final pages = _paginate(book);
    if (section < 0 || section >= pages.length) return null;
    return _snapshotForSanitizedPage(
      pages[section],
      temporaryAssets ?? book.temporaryFonts,
      target,
      strictFontAssets: strictAndroidPreview,
      theme: theme,
    );
  }

  static EpubRendererSnapshot? _snapshotForSanitizedPage(
    _EpubPage page,
    Map<String, EpubTemporaryAsset> temporaryAssets,
    EpubSectionTarget? target, {
    bool strictFontAssets = false,
    EpubSnapshotTheme? theme,
    EpubSnapshotBlockStyle Function(
      LocalEpubBlock block,
      Map<String, Object> css,
    )?
    styleForBlock,
  }) {
    final parts = <EpubSanitizedPart>[];
    final genericFamilies = <int, String>{};
    for (final (text, block, css) in page.parts) {
      final role = switch (block) {
        LocalEpubBlock.prose => EpubSnapshotRole.prose,
        LocalEpubBlock.heading => EpubSnapshotRole.heading,
        LocalEpubBlock.quotation => EpubSnapshotRole.quote,
        LocalEpubBlock.listItem || LocalEpubBlock.verse => null,
      };
      // Lists/verse require layout and selection parity before switching.
      if (role == null) return null;
      final weight =
          css['font-weight'] as int? ??
          (block == LocalEpubBlock.heading ? 700 : 400);
      final assetKey = css['font-family'] as String?;
      if (strictFontAssets &&
          assetKey != null &&
          (assetKey.startsWith('miau-file-') ||
              assetKey.startsWith('miau-temp-')) &&
          !temporaryAssets.containsKey(assetKey)) {
        return null;
      }
      final generic =
          [assetKey, ...?css[LocalBookCss.fontFallbacksKey] as List<String>?]
              .whereType<String>()
              .where(EpubRendererSnapshot.genericFamilies.contains)
              .firstOrNull;
      if (generic != null) genericFamilies[parts.length] = generic;
      parts.add((
        text: text,
        role: role,
        assetKey: assetKey,
        weight: weight,
        style: styleForBlock?.call(block, css),
      ));
    }
    return EpubRendererSnapshot.build(
      parts,
      temporaryAssets,
      fallbackFamilies: genericFamilies,
      target: target,
      theme: theme,
    );
  }

  const EpubReadingPage({
    super.key,
    required this.title,
    required this.book,
    required this.initialLocation,
    required this.onChange,
    this.onBackground,
    this.volumePreferenceKey,
    this.volumeOwnerRevision,
    this.registerFontForTesting,
    this.lookupPosition,
    this.prepareSendPosition,
    this.positionStillValid,
    this.experimentalIsolatedHost,
    this.loadAndroidPreviewBook,
    this.androidPreviewHostForTesting,
    this.strictAndroidPreview = false,
  });

  final String title;
  final LocalEpub book;
  final Future<KoSyncDestination?> Function()? lookupPosition;
  final KoSyncPrepareSend? prepareSendPosition;
  final bool Function()? positionStillValid;
  final EpubIsolatedSectionHost? experimentalIsolatedHost;
  final Future<LocalEpub?> Function()? loadAndroidPreviewBook;
  @visibleForTesting
  final Widget Function(
    BuildContext,
    EpubRendererSnapshot,
    Widget,
    VoidCallback,
    ValueChanged<Offset>,
    ValueChanged<String>,
  )?
  androidPreviewHostForTesting;
  final bool strictAndroidPreview;
  final String? volumePreferenceKey;
  final int? volumeOwnerRevision;
  final String? initialLocation;
  final Future<void> Function(String location, int? percent) onChange;
  final Future<void> Function()? onBackground;

  /// Overrides local font registration only for deterministic widget tests.
  @visibleForTesting
  final Future<bool> Function(String alias, Uint8List bytes)?
  registerFontForTesting;

  @override
  State<EpubReadingPage> createState() => _EpubReadingPageState();
}

class _EpubPage {
  const _EpubPage(
    this.chapter,
    this.text, [
    this.parts = const [],
    this.starts = const [],
  ]);
  final List<(int, int)> starts;
  final int chapter;
  final String text;
  final List<(String, LocalEpubBlock, Map<String, Object>)> parts;
}

List<_EpubPage> _paginate(LocalEpub book) {
  final pages = <_EpubPage>[];
  const target = 2000;
  for (final (index, chapter) in book.chapters.indexed) {
    var buffer = StringBuffer();
    var parts = <(String, LocalEpubBlock, Map<String, Object>)>[];
    var starts = <(int, int)>[];
    void flush() {
      if (buffer.isNotEmpty) {
        pages.add(_EpubPage(index, buffer.toString().trim(), parts, starts));
      }
      buffer = StringBuffer();
      parts = [];
      starts = [];
    }

    void append(String text, LocalEpubBlock style, Map<String, Object> css) {
      if (text.isEmpty) return;
      if (buffer.length + text.length + 2 > target) flush();
      if (buffer.isNotEmpty) buffer.write('\n\n');
      buffer.write(text);
      parts.add((text, style, css));
    }

    for (final (paragraphIndex, paragraph) in chapter.paragraphs.indexed) {
      final runes = paragraph.runes.toList(growable: false);
      for (var offset = 0; offset < runes.length;) {
        var end = (offset + target).clamp(0, runes.length);
        if (end < runes.length) {
          var space = end;
          while (space > end - 80 && runes[space] != 32) {
            space--;
          }
          if (space > end - 80) end = space + 1;
        }
        append(
          String.fromCharCodes(runes.getRange(offset, end)),
          chapter.blocks[paragraphIndex],
          offset == 0
              ? chapter.css[paragraphIndex]
              : ({...chapter.css[paragraphIndex], 'miau-continuation': true}
                  ..remove('text-indent')
                  ..remove('margin-top')),
        );
        starts.add((paragraphIndex, offset));
        offset = end;
      }
    }
    flush();
  }
  return pages.isEmpty ? [const _EpubPage(0, '')] : pages;
}

// Old pages are stable 2,000-rune chunks, not actual rendered pages.
// The start is known exactly; the position within a legacy chunk is not.
EpubAnchor? _legacyViewportStart(List<_EpubPage> pages, String? location) {
  final match = RegExp(r'^epub-v1:([0-9]{1,8})$').firstMatch(location ?? '');
  final index = location == null ? 0 : int.tryParse(match?.group(1) ?? '');
  if (index == null || index < 0 || index >= pages.length) return null;
  final page = pages[index];
  if (page.starts.isEmpty) return null;
  return (
    chapter: page.chapter,
    paragraph: page.starts.first.$1,
    offset: page.starts.first.$2,
  );
}

int? _legacyViewportIndex(List<_EpubPage> pages, EpubAnchor anchor) {
  int? index;
  for (final (i, page) in pages.indexed) {
    if (page.chapter != anchor.chapter || page.starts.isEmpty) continue;
    final start = page.starts.first;
    if (start.$1 > anchor.paragraph ||
        (start.$1 == anchor.paragraph && start.$2 > anchor.offset)) {
      break;
    }
    index = i;
  }
  return index;
}

// Flutter has no public unload API. Deduplicate exact bytes in this process
// and cap it; there is no disk/cloud cache, and other books cannot refer to
// these aliases through their CSS names.
// Retain terminal results, not completed Futures. A late Future listener
// needs the origin zone to keep running; the engine's registered face does not.
final _registeredBookFonts = <String, FutureOr<bool>>{};

Future<bool> _registerEpubFont(String alias, Uint8List bytes) async {
  try {
    final loader = FontLoader(alias)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
    return true;
  } catch (_) {
    return false;
  }
}

class _ToggleEpubControls extends Intent {
  const _ToggleEpubControls();
}

class _EpubReadingPageState extends State<EpubReadingPage>
    with WidgetsBindingObserver {
  late final List<_EpubPage> _basePages = _paginate(widget.book);
  LocalEpub? _previewBook;
  List<_EpubPage>? _previewPages;
  bool _androidFontPreview = false;
  int _previewGeneration = 0;
  int? _previewAnchorRevision;
  (int, int, int)? _previewEntryAnchor;
  int? _previewEntryRevision;
  int? _nativeKeysPage;
  final _nativeBlockKeys = <int, GlobalKey>{};

  Key? _nativeBlockKey(int index, int part) {
    if (index != _page || widget.loadAndroidPreviewBook == null) return null;
    if (_nativeKeysPage != index) {
      _nativeBlockKeys.clear();
      _nativeKeysPage = index;
    }
    return _nativeBlockKeys.putIfAbsent(part, GlobalKey.new);
  }

  bool _nativeViewportScrolling() {
    if (_nativeKeysPage != _page) return false;
    for (final key in _nativeBlockKeys.values) {
      final ctx = key.currentContext;
      if (ctx == null) continue;
      final scroll = Scrollable.maybeOf(ctx, axis: Axis.vertical)?.position;
      if (scroll?.isScrollingNotifier.value == true) return true;
    }
    return false;
  }

  (int, int, int)? _visibleNativeBlock() {
    if (_nativeKeysPage != _page) return null;
    int? block;
    for (final entry in _nativeBlockKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null) continue;
      final render = ctx.findRenderObject();
      final scroll = Scrollable.maybeOf(ctx, axis: Axis.vertical)?.position;
      if (render is! RenderBox ||
          !render.hasSize ||
          scroll == null ||
          !scroll.hasContentDimensions) {
        continue;
      }
      final top = RenderAbstractViewport.of(render)
          .getOffsetToReveal(render, 0)
          .offset;
      if (top <= scroll.pixels + 1) block = entry.key;
    }
    return block == null ? null : (_page, block, 0);
  }

  final _previewStatus = ValueNotifier<String>('');
  void _reportPreview(int index, int generation, String status) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          index == _page &&
          generation == _previewGeneration &&
          _androidFontPreview &&
          _previewStatus.value != status) {
        _previewStatus.value = status;
      }
    });
  }

  void _clearPreview() {
    _previewGeneration++;
    _androidFontPreview = false;
    _previewBook = null;
    _previewPages = null;
    _previewEntryAnchor = null;
    _previewEntryRevision = null;
  }

  void _invalidatePreview() {
    if (!mounted ||
        !_androidFontPreview ||
        widget.positionStillValid?.call() != false) {
      return;
    }
    setState(_clearPreview);
    _previewStatus.value = 'Prévia encerrada: a leitura mudou.';
  }

  LocalEpub get _activeBook =>
      _androidFontPreview && _previewBook != null ? _previewBook! : widget.book;

  List<_EpubPage> get _pages =>
      _androidFontPreview &&
          _previewPages != null &&
          _previewPages!.length == _basePages.length
      ? _previewPages!
      : _basePages;

  late int _page = _start();
  late final PageController _controller = PageController(initialPage: _page);
  int? _indexTarget;
  static const _appearanceKey = 'epub_reader_appearance_v1';
  double _font = 18;
  double _spacing = 1.65;
  String _appearance = 'app';
  bool _bookStyle = true;
  bool _originalFonts = true;
  bool _previewAttempted = false;
  bool get _usesOriginalFonts =>
      _bookStyle &&
      (_originalFonts || widget.book.spine.isEmpty) &&
      _family == 'auto';
  bool _fileColors = true;
  bool _spacingOverride = false;
  bool _leftAlign = false;
  static const _defaultSideMargin = 18.0;
  static const _defaultTopMargin = 8.0;
  static const _defaultBottomMargin = 32.0;
  double _sideMargin = _defaultSideMargin;
  double _topMargin = _defaultTopMargin;
  double _bottomMargin = _defaultBottomMargin;
  static const _focusBarsChannel = MethodChannel(
    'com.clara.miauboxd/reader_system_bars',
  );
  static int _nextFocusBarsScope = 0;
  late final _focusBarsScope = ++_nextFocusBarsScope;
  bool _androidBarsHidden = false;
  ModalRoute<dynamic>? _readerRoute;
  bool _readerKeyboardVisible = false;

  void _syncAndroidBars({bool restore = false}) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final hide =
        !restore &&
        !_controlsVisible &&
        !_readerKeyboardVisible &&
        _readerRoute?.isCurrent == true &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (hide == _androidBarsHidden) return;
    _androidBarsHidden = hide;
    unawaited(_sendAndroidBars(hide));
  }

  Future<void> _sendAndroidBars(bool hide) async {
    try {
      await _focusBarsChannel.invokeMethod<void>(
        hide ? 'hide' : 'restore',
        _focusBarsScope,
      );
    } catch (_) {
      // The reader remains usable on Android builds without the bridge.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _readerRoute = ModalRoute.of(context);
    _readerKeyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    _syncAndroidBars();
  }

  String _family = 'auto';
  bool _appearanceTouched = false;
  final _availableBookFonts = <String>{};

  Future<void> _setAndroidFontPreview(
    bool enabled,
    VoidCallback refreshSheet,
  ) async {
    final loader = widget.loadAndroidPreviewBook;
    if (loader == null) return;
    if (!enabled) {
      if (!mounted) return;
      setState(_clearPreview);
      _previewStatus.value = '';
      refreshSheet();
      return;
    }
    if (_previewAttempted || widget.positionStillValid?.call() == false) return;
    _previewAttempted = true;
    final generation = ++_previewGeneration;
    final loadingTurns = _turns;
    final loadingVerticalRevision = _verticalPositionRevision;
    _previewStatus.value = 'Carregando fontes incorporadas…';
    setState(() => _androidFontPreview = true);
    refreshSheet();
    LocalEpub? loaded;
    try {
      loaded = await loader();
    } catch (_) {
      loaded = null;
    }
    if (!mounted || generation != _previewGeneration) return;
    // Never replace the native viewport with a delayed renderer while the
    // reader is moving. _turns also catches a turn away and back.
    if (loadingTurns != _turns ||
        loadingVerticalRevision != _verticalPositionRevision ||
        (_touchPointer != null && _touchMoved) ||
        _nativeViewportScrolling() ||
        (_controller.hasClients &&
            _controller.position.isScrollingNotifier.value)) {
      setState(_clearPreview);
      _previewStatus.value = 'Você mudou de posição. Leitura normal mantida; reative a fonte original para tentar novamente.';
      refreshSheet();
      return;
    }
    // The native layout may not have been available when the async load began.
    // Capture the current anchor only at the safe swap point.
    _previewEntryAnchor = _visibleNativeBlock();
    _previewEntryRevision = _verticalPositionRevision;
    final nextPages = loaded == null ? null : _paginate(loaded);
    final compatible =
        loaded != null &&
        nextPages != null &&
        nextPages.length == _basePages.length &&
        nextPages.indexed.every(
          (entry) =>
              entry.$2.chapter == _basePages[entry.$1].chapter &&
              entry.$2.text == _basePages[entry.$1].text,
        ) &&
        (widget.positionStillValid?.call() ?? true);
    setState(() {
      if (compatible) {
        _previewBook = loaded;
        _previewPages = nextPages;
      } else {
        _androidFontPreview = false;
      }
    });
    _previewStatus.value = compatible
        ? 'Aguardando confirmação do renderizador…'
        : 'Não foi possível preparar as fontes; leitura normal mantida.';
    if (compatible && _androidFontPreview) _loadBookFonts();
    refreshSheet();
  }

  void _loadBookFonts() {
    if (!mounted || !_usesOriginalFonts) return;
    final book = _activeBook;
    final registerForTest = widget.registerFontForTesting;
    for (final entry in book.embeddedFonts.entries) {
      if (_availableBookFonts.contains(entry.key)) continue;
      void apply(bool loaded) {
        if (!loaded ||
            !mounted ||
            !_usesOriginalFonts ||
            (!identical(book, widget.book) && !identical(book, _previewBook)) ||
            _availableBookFonts.contains(entry.key)) {
          return;
        }
        setState(() => _availableBookFonts.add(entry.key));
      }

      final FutureOr<bool>? registration;
      if (registerForTest != null) {
        registration = Future<bool>.sync(
          () => registerForTest(entry.key, entry.value),
        );
      } else {
        final existing = _registeredBookFonts[entry.key];
        registration =
            existing ??
            (_registeredBookFonts.length >= 12
                ? null
                : _registeredBookFonts.putIfAbsent(
                    entry.key,
                    () => _registerEpubFont(entry.key, entry.value).then((
                      loaded,
                    ) {
                      _registeredBookFonts[entry.key] = loaded;
                      return loaded;
                    }),
                  ));
      }
      // Apply each face independently so a pending/failed heading cannot
      // suppress a good body face, or vice versa.
      if (registration is bool) {
        apply(registration);
      } else if (registration is Future<bool>) {
        unawaited(
          registration.then<void>(
            apply,
            onError: (Object _, StackTrace _) {
              // An optional font must not stop rendering.
            },
          ),
        );
      }
    }
  }

  bool _edgeTurns = true;
  bool _controlsVisible = false;
  Timer? _centerToggle;
  final _selectionKeys = <int, GlobalKey<SelectionAreaState>>{};

  void _toggleControls(BuildContext context) {
    if (!mounted ||
        ModalRoute.of(context)?.isCurrent != true ||
        _selectedSections.contains(_page)) {
      return;
    }
    setState(() => _controlsVisible = !_controlsVisible);
    _syncAndroidBars();
  }

  Widget _readingActions(BuildContext context, Widget child) => Semantics(
    container: true,
    explicitChildNodes: true,
    customSemanticsActions: {
      CustomSemanticsAction(
        label: _controlsVisible
            ? 'Ocultar controles de leitura'
            : 'Mostrar controles de leitura',
      ): () =>
          _toggleControls(context),
      CustomSemanticsAction(label: 'Voltar'): () {
        if (ModalRoute.of(context)?.isCurrent == true) {
          unawaited(Navigator.maybePop(context).then<void>((_) {}));
        }
      },
    },
    child: child,
  );

  int? _touchPointer;
  int? _touchSection;
  Offset? _touchStart;
  Timer? _touchHold;
  bool _touchCanSelect = false;
  bool _touchMoved = false;

  void _watchTouchDown(reader_gestures.PointerDownEvent event) {
    if (event.kind != reader_gestures.PointerDeviceKind.touch) return;
    _touchHold?.cancel();
    _touchPointer = event.pointer;
    _touchSection = _page;
    _touchStart = event.position;
    _touchCanSelect = false;
    _touchMoved = false;
    // The framework still owns the actual (longer) long-press recognition.
    _touchHold = Timer(const Duration(milliseconds: 445), () {
      if (_touchPointer == event.pointer && !_touchMoved) {
        _touchCanSelect = true;
      }
    });
  }

  void _watchTouchMove(reader_gestures.PointerMoveEvent event) {
    final start = _touchStart;
    if (_touchPointer != event.pointer ||
        start == null ||
        (event.position - start).distance <= 18) {
      return;
    }
    _touchMoved = true;
    _touchHold?.cancel();
  }

  void _clearSelectionSoon(int section) {
    // The framework can report a selection inside its own update. Clear after
    // that callback unwinds, before the next frame can paint a tap selection.
    scheduleMicrotask(() {
      if (mounted) {
        _selectionKeys[section]?.currentState?.selectableRegion
            .clearSelection();
      }
    });
  }

  void _finishTouch(
    reader_gestures.PointerEvent event, {
    bool canceled = false,
  }) {
    if (_touchPointer != event.pointer) return;
    _touchHold?.cancel();
    final section = _touchSection;
    if (!canceled && !_touchCanSelect && !_touchMoved && section != null) {
      _clearSelectionSoon(section);
    }
    // Widgets below may still receive this same pointer-up.
    scheduleMicrotask(() {
      if (_touchPointer != event.pointer) return;
      _touchPointer = null;
      _touchSection = null;
      _touchStart = null;
    });
  }

  final _selectedSections = <int>{};

  void _selectionChanged(int section, bool selected) {
    if (!mounted) return;
    if (selected &&
        _touchSection == section &&
        !_touchCanSelect &&
        !_selectedSections.contains(section)) {
      _clearSelectionSoon(section);
      return;
    }
    if (selected) {
      _selectedSections.add(section);
    } else {
      _selectedSections.remove(section);
    }
  }

  Future<void> _loadAppearance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_appearanceKey);
      if (!mounted || _appearanceTouched || raw == null) return;
      final value = jsonDecode(raw);
      if (value is! Map<String, dynamic>) return;
      setState(() {
        final appearance = value['appearance'];
        if (appearance is String &&
            const [
              'app',
              'light',
              'dark',
              'sepia',
              'amoled',
            ].contains(appearance)) {
          _appearance = appearance;
        }
        final font = value['font'];
        final spacing = value['spacing'];
        if (font is num) _font = font.toDouble().clamp(14.0, 34.0).toDouble();
        if (spacing is num) {
          _spacing = spacing.toDouble().clamp(1.2, 2.2).toDouble();
        }
        _bookStyle = value['bookStyle'] != false;
        _originalFonts = value['originalFonts'] != false;
        _fileColors = value['fileColors'] != false;
        _leftAlign = value['leftAlign'] == true;
        _edgeTurns = value['edgeTurns'] != false;
        double margin(String key, double fallback, double min, double max) {
          final saved = value[key];
          return saved is num && saved.isFinite
              ? saved.toDouble().clamp(min, max).toDouble()
              : fallback;
        }

        _sideMargin = margin('sideMargin', _defaultSideMargin, 4, 52);
        _topMargin = margin('topMargin', _defaultTopMargin, 0, 72);
        _bottomMargin = margin('bottomMargin', _defaultBottomMargin, 0, 72);
        _spacingOverride =
            value['spacingOverride'] == true ||
            (value['spacingOverride'] == null && _spacing != 1.65);
        final family = value['family'];
        if (family is String &&
            const {
              'auto',
              'serif',
              'sans-serif',
              'monospace',
            }.contains(family)) {
          _family = family;
        }
      });
    } catch (_) {
      // A broken local preference must not prevent reading.
    }
  }

  Future<void> _saveAppearance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      await prefs.setString(
        _appearanceKey,
        jsonEncode({
          'appearance': _appearance,
          'font': _font,
          'spacing': _spacing,
          'bookStyle': _bookStyle,
          'originalFonts': _originalFonts,
          'fileColors': _fileColors,
          'leftAlign': _leftAlign,
          'edgeTurns': _edgeTurns,
          'sideMargin': _sideMargin,
          'topMargin': _topMargin,
          'bottomMargin': _bottomMargin,
          'spacingOverride': _spacingOverride,
          'family': _family,
        }),
      );
    } catch (_) {
      // Reading continues with the current session's appearance.
    }
  }

  void _editAppearance(VoidCallback edit) {
    _appearanceTouched = true;
    setState(edit);
    unawaited(_saveAppearance());
    _refreshOriginalFonts();
  }

  void _refreshOriginalFonts([VoidCallback? refreshSheet]) {
    if (!mounted) return;
    _loadBookFonts();
    if (_usesOriginalFonts && !_previewAttempted) {
      unawaited(_setAndroidFontPreview(true, refreshSheet ?? () {}));
    }
  }

  Future<void> _chooseAppearance() async {
    final action = await showModalBottomSheet<_KoSyncReaderAction>(
      context: context,
      // Preserve the normal sheet; the preview needs more room.
      isScrollControlled: widget.loadAndroidPreviewBook != null,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          void change(VoidCallback edit) {
            if (!mounted) return;
            _editAppearance(edit);
            refresh(() {});
          }

          Widget marginSlider(
            String label,
            double value,
            double min,
            double max,
            ValueChanged<double> update,
          ) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$label: ${value.round()}'),
              Semantics(
                label: label,
                child: Slider(
                  key: ValueKey(label),
                  value: value,
                  min: min,
                  max: max,
                  divisions: ((max - min) / 2).round(),
                  onChanged: (value) => change(() => update(value)),
                ),
              ),
            ],
          );

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Aparência da leitura',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (widget.lookupPosition != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.cloud_download_outlined),
                      title: const Text('Buscar posição no KOSync'),
                      enabled: !_lookingUpPosition && !_sendingPosition,
                      onTap: _lookingUpPosition || _sendingPosition
                          ? null
                          : () => Navigator.pop(
                              context,
                              _KoSyncReaderAction.lookup,
                            ),
                    ),
                  if (widget.prepareSendPosition != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.cloud_upload_outlined),
                      title: const Text('Enviar posição ao KOSync'),
                      subtitle: const Text(
                        'Envio manual para proteger a posição de outros aparelhos.',
                      ),
                      enabled: !_sendingPosition && !_lookingUpPosition,
                      onTap: _sendingPosition || _lookingUpPosition
                          ? null
                          : () => Navigator.pop(
                              context,
                              _KoSyncReaderAction.send,
                            ),
                    ),
                  DropdownButton<String>(
                    isExpanded: true,
                    value: _appearance,
                    items: const [
                      DropdownMenuItem(
                        value: 'app',
                        child: Text('Igual ao app'),
                      ),
                      DropdownMenuItem(value: 'light', child: Text('Claro')),
                      DropdownMenuItem(value: 'dark', child: Text('Escuro')),
                      DropdownMenuItem(value: 'sepia', child: Text('Sépia')),
                      DropdownMenuItem(
                        value: 'amoled',
                        child: Text('Preto AMOLED'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) change(() => _appearance = value);
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Estilo do livro'),
                    subtitle: const Text(
                      'Usa a formatação compatível do arquivo. Desative para ler no estilo do app.',
                    ),
                    value: _bookStyle,
                    onChanged: (value) => change(() => _bookStyle = value),
                  ),
                  if (_bookStyle && widget.book.spine.isNotEmpty)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Fonte original do EPUB'),
                      subtitle: const Text(
                        'Usa as fontes compatíveis de títulos e corpo do livro.',
                      ),
                      value: _originalFonts,
                      onChanged: (value) {
                        if (!value) {
                          _previewAttempted = false;
                          unawaited(_setAndroidFontPreview(false, () {}));
                        }
                        _appearanceTouched = true;
                        setState(() => _originalFonts = value);
                        unawaited(_saveAppearance());
                        _refreshOriginalFonts(() {
                          if (context.mounted) refresh(() {});
                        });
                        refresh(() {});
                      },
                    ),
                  if (_usesOriginalFonts &&
                      widget.loadAndroidPreviewBook != null)
                    ValueListenableBuilder<String>(
                      valueListenable: _previewStatus,
                      builder: (context, status, _) => status.isEmpty
                          ? const SizedBox.shrink()
                          : Text(status),
                    ),
                  if (_bookStyle)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Cores do arquivo'),
                      subtitle: const Text(
                        'Disponíveis no modo claro quando o contraste é suficiente.',
                      ),
                      value: _fileColors,
                      onChanged: (value) => change(() => _fileColors = value),
                    ),
                  if (_bookStyle)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Evitar espaços largos entre palavras'),
                      subtitle: const Text(
                        'Alinha parágrafos justificados à esquerda, sem mudar títulos centralizados.',
                      ),
                      value: _leftAlign,
                      onChanged: (value) => change(() => _leftAlign = value),
                    ),
                  DropdownButton<String>(
                    isExpanded: true,
                    value: _family,
                    items: [
                      DropdownMenuItem(
                        value: 'auto',
                        child: Text(
                          _bookStyle ? 'Padrão do livro' : 'Padrão do app',
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'serif',
                        child: Text('Com serifa'),
                      ),
                      const DropdownMenuItem(
                        value: 'sans-serif',
                        child: Text('Sem serifa'),
                      ),
                      const DropdownMenuItem(
                        value: 'monospace',
                        child: Text('Monoespaçada'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) change(() => _family = value);
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Virar trecho tocando nas laterais'),
                    subtitle: const Text(
                      'Toque na margem esquerda para voltar ou na direita para avançar.',
                    ),
                    value: _edgeTurns,
                    onChanged: (value) => change(() => _edgeTurns = value),
                  ),
                  if (_bookStyle && _originalFonts && !_androidFontPreview)
                    Text(
                      _family != 'auto'
                          ? 'Sua fonte manual substitui a fonte do livro.'
                          : _pages[_page].parts.any((part) {
                              final requested =
                                  part.$3['font-family'] as String?;
                              return part.$2 == LocalEpubBlock.heading &&
                                  _availableBookFonts.contains(requested);
                            })
                          ? 'O título deste trecho usa uma fonte incorporada.'
                          : _pages[_page].parts.any((part) {
                              final requested =
                                  part.$3['font-family'] as String?;
                              return _availableBookFonts.contains(requested);
                            })
                          ? 'O texto usa uma fonte incorporada; o título pode usar a fonte do app.'
                          : 'Não há fonte incorporada compatível em uso neste trecho.',
                    ),
                  marginSlider(
                    'Margem lateral',
                    _sideMargin,
                    4,
                    52,
                    (value) => _sideMargin = value,
                  ),
                  marginSlider(
                    'Margem superior',
                    _topMargin,
                    0,
                    72,
                    (value) => _topMargin = value,
                  ),
                  marginSlider(
                    'Margem inferior',
                    _bottomMargin,
                    0,
                    72,
                    (value) => _bottomMargin = value,
                  ),
                  TextButton(
                    onPressed: () => change(() {
                      _sideMargin = _defaultSideMargin;
                      _topMargin = _defaultTopMargin;
                      _bottomMargin = _defaultBottomMargin;
                    }),
                    child: const Text('Restaurar margens'),
                  ),
                  Text('Tamanho do texto: ${_font.round()}'),
                  Slider(
                    value: _font,
                    min: 14,
                    max: 34,
                    divisions: 10,
                    onChanged: (value) => change(() => _font = value),
                  ),
                  Text('Espaçamento: ${_spacing.toStringAsFixed(2)}'),
                  Slider(
                    value: _spacing,
                    min: 1.2,
                    max: 2.2,
                    divisions: 20,
                    onChanged: (value) => change(() {
                      _spacing = value;
                      _spacingOverride = true;
                    }),
                  ),
                  if (_spacingOverride)
                    TextButton(
                      onPressed: () => change(() {
                        _spacing = 1.65;
                        _spacingOverride = false;
                      }),
                      child: const Text('Restaurar espaçamento automático'),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    if (action == _KoSyncReaderAction.send) {
      await _sendKoSyncPosition();
    } else if (action == _KoSyncReaderAction.lookup) {
      await _offerPosition(manual: true);
    }
  }

  bool _saving = false;
  bool _saveError = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    MiauCloud.localAccountRevision.addListener(_invalidatePreview);
    EpubShelf.revision.addListener(_invalidatePreview);
    unawaited(_loadAppearance().whenComplete(_refreshOriginalFonts));
    if (widget.lookupPosition != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_offerPosition());
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _sendGeneration++;
    }
    if (state != AppLifecycleState.resumed) {
      _centerToggle?.cancel();
      _touchHold?.cancel();
      _touchPointer = null;
      _touchSection = null;
      _touchStart = null;
    }
    _syncAndroidBars();
    final checkpoint = widget.onBackground;
    if (checkpoint == null ||
        (state != AppLifecycleState.hidden &&
            state != AppLifecycleState.paused)) {
      return;
    }
    unawaited(checkpoint().catchError((Object _) {}));
  }

  final _syncText = GlobalKey();
  (int, int, int)? _syncTarget;
  int _turns = 0;
  int _verticalPositionRevision = 0;

  (int, int, int)? _findPosition(EpubAnchor anchor) {
    for (final (i, page) in _pages.indexed) {
      if (page.chapter != anchor.chapter) continue;
      for (final (j, start) in page.starts.indexed) {
        if (start.$1 != anchor.paragraph) continue;
        final delta = anchor.offset - start.$2;
        final text = page.parts[j].$1;
        if (delta >= 0 && delta < text.runes.length) {
          return (i, j, String.fromCharCodes(text.runes.take(delta)).length);
        }
      }
    }
    return null;
  }

  bool _sendingPosition = false;
  int _sendGeneration = 0;

  Future<void> _sendKoSyncPosition() async {
    final prepare = widget.prepareSendPosition;
    if (prepare == null ||
        _sendingPosition ||
        _lookingUpPosition ||
        _saving ||
        _saveError) {
      return;
    }
    final turns = _turns;
    final verticalRevision = _verticalPositionRevision;
    final previewGeneration = _previewGeneration;
    final sendGeneration = _sendGeneration;
    final pageIndex = _page;
    final page = _basePages[pageIndex];
    if (page.starts.isEmpty) return;
    final (paragraph, offset) = page.starts.first;
    final anchor = (
      chapter: page.chapter,
      paragraph: paragraph,
      offset: offset,
    );
    final fraction = pageIndex / _basePages.length;
    bool valid() =>
        mounted &&
        _turns == turns &&
        _verticalPositionRevision == verticalRevision &&
        _previewGeneration == previewGeneration &&
        _sendGeneration == sendGeneration &&
        _page == pageIndex &&
        ModalRoute.of(context)?.isCurrent == true &&
        (widget.positionStillValid?.call() ?? true);
    String percent(double value) =>
        (value * 100).toStringAsFixed(1).replaceAll('.', ',');
    void notice(String message) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(message)));
      }
    }

    if (!valid()) return;
    setState(() => _sendingPosition = true);
    try {
      final draft = await prepare(anchor, fraction, valid);
      if (!valid()) return;
      if (draft == null) {
        notice(
          'Não foi possível conferir o KOSync. Verifique a conexão nos ajustes.',
        );
        return;
      }
      final remote = draft.remote;
      if (remote.status != KoSyncPreviewStatus.found &&
          remote.status != KoSyncPreviewStatus.empty) {
        notice('Não foi possível conferir a posição no KOSync.');
        return;
      }
      final remoteDetail = remote.status == KoSyncPreviewStatus.found
          ? 'Posição no KOSync: ${percent(remote.fraction!)}%. '
                'O envio substitui esse marcador, mesmo que esteja mais adiante.'
          : 'Ainda não há posição para este EPUB no KOSync.';
      _centerToggle?.cancel();
      if (!mounted || !valid()) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Enviar posição ao KOSync?'),
          content: Text(
            'Início do trecho ${pageIndex + 1} de ${_basePages.length} '
            '(${percent(fraction)}%). A rolagem dentro do trecho não é enviada.\n\n'
            '$remoteDetail'
            '${draft.exact ? '' : '\n\nNão foi possível localizar o marcador exato. Você pode enviar apenas o percentual aproximado.'}',
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(
                draft.exact ? 'Enviar posição' : 'Enviar só percentual',
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !valid()) return;
      final result = await draft.submit(!draft.exact);
      if (!valid()) return;
      notice(switch (result) {
        KoSyncPushStatus.sent => 'Posição enviada ao KOSync.',
        KoSyncPushStatus.account =>
          'O KOSync não aceitou o login. Confira a conexão nos ajustes.',
        KoSyncPushStatus.stale =>
          'A posição ou conexão mudou. Confira novamente antes de enviar.',
        KoSyncPushStatus.incompatible => 'O KOSync não aceitou esta posição.',
        KoSyncPushStatus.unconfirmed => 'Não foi possível confirmar o envio. Confira a posição antes de tentar novamente.',
      });
    } catch (_) {
      if (valid()) notice('Não foi possível confirmar a posição no KOSync.');
    } finally {
      if (mounted) setState(() => _sendingPosition = false);
    }
  }

  bool _lookingUpPosition = false;

  Future<void> _offerPosition({bool manual = false}) async {
    if (widget.lookupPosition == null ||
        _lookingUpPosition ||
        _sendingPosition ||
        widget.positionStillValid?.call() == false) {
      return;
    }
    setState(() => _lookingUpPosition = true);
    try {
      await _lookupAndOfferPosition(manual: manual);
    } finally {
      if (mounted) setState(() => _lookingUpPosition = false);
    }
  }

  ScrollPosition? _nativeSectionScroll(int index) {
    final nativeContext = _selectionKeys[index]?.currentContext;
    if (nativeContext == null || !nativeContext.mounted) return null;
    return Scrollable.maybeOf(nativeContext, axis: Axis.vertical)?.position;
  }

  Future<void> _lookupAndOfferPosition({required bool manual}) async {
    final turns = _turns;
    final verticalRevision = _verticalPositionRevision;
    final generation = _sendGeneration;
    bool valid(int expectedTurns) =>
        mounted &&
        !_sendingPosition &&
        _turns == expectedTurns &&
        _verticalPositionRevision == verticalRevision &&
        _sendGeneration == generation &&
        ModalRoute.of(context)?.isCurrent == true &&
        (widget.positionStillValid?.call() ?? true);
    if (!valid(turns)) return;
    KoSyncDestination? remote;
    try {
      remote = await widget.lookupPosition!();
    } catch (_) {
      // Local reading remains available offline.
    }
    if (!mounted || !valid(turns)) return;
    if (remote == null) {
      if (manual) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Nenhuma posição disponível. Confira a conexão e o EPUB no KOSync.',
            ),
          ),
        );
      }
      return;
    }
    final anchor = remote.anchor;
    final target = anchor == null ? null : _findPosition(anchor);
    final percent = (100 * remote.fraction)
        .toStringAsFixed(1)
        .replaceAll('.', ',');
    if (target == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'KOSync em $percent%. Não foi possível localizar o trecho neste EPUB.',
          ),
        ),
      );
      return;
    }
    if (target == (_page, 0, 0)) {
      // The current section alone cannot establish the vertical position.
      // Keep automatic opening unchanged; manual lookup needs evidence that
      // this native viewport is actually at its start. With an isolated
      // renderer (or no measurable viewport), ask before moving instead.
      if (!manual) return;
      final scroll =
          _androidFontPreview || widget.experimentalIsolatedHost != null
          ? null
          : _nativeSectionScroll(_page);
      if (scroll != null &&
          scroll.hasContentDimensions &&
          !scroll.isScrollingNotifier.value &&
          scroll.pixels <= scroll.minScrollExtent + 0.5) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Você já está na posição do KOSync.')),
        );
        return;
      }
    }
    _centerToggle?.cancel();
    final move = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Continuar de onde parou?'),
        content: Text(
          'Você está no trecho ${_page + 1} de ${_pages.length}.\n'
          'KOSync em $percent% · trecho ${target.$1 + 1}.',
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
    );
    if (move != true || !valid(turns) || !_controller.hasClients) return;
    final changesSection = _page != target.$1;
    _previewAnchorRevision = _verticalPositionRevision;
    setState(() => _syncTarget = target);
    if (changesSection) {
      _indexTarget = target.$1;
      _go(target.$1);
    }
    // Beginning of the current section has an exact native scroll boundary.
    // After consent, reveal it while the existing viewport is mounted instead
    // of depending on the keyed text's render object or another dialog frame.
    if (!changesSection && target.$2 == 0 && target.$3 == 0) {
      final scroll = _nativeSectionScroll(_page);
      if (scroll != null && scroll.hasContentDimensions) {
        scroll.jumpTo(scroll.minScrollExtent);
        return;
      }
    }
    final revealTurns = turns + (changesSection ? 1 : 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (valid(revealTurns)) _revealPosition(target);
    });
  }

  void _revealPosition((int, int, int) target) {
    if (!mounted || _page != target.$1 || _syncTarget != target) return;
    if (target.$2 == 0 && target.$3 == 0) {
      final scroll = _nativeSectionScroll(_page);
      if (scroll != null && scroll.hasContentDimensions) {
        scroll.jumpTo(scroll.minScrollExtent);
        return;
      }
    }
    final ctx = _syncText.currentContext;
    if (ctx == null) return;
    final paragraph = ctx.findRenderObject();
    if (paragraph is! RenderParagraph || !paragraph.hasSize) return;
    final page = _pages[_page];
    var offset = target.$3;
    if (_bookStyle) {
      final part = page.parts[target.$2];
      if (part.$2 == LocalEpubBlock.listItem) offset += 2;
      if (((part.$3['text-indent'] as num?) ?? 0) > 0) offset++;
    } else {
      for (final part in page.parts.take(target.$2)) {
        offset += part.$1.length + 2;
      }
    }
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: offset, extentOffset: offset + 1),
    );
    final scroll = Scrollable.maybeOf(ctx, axis: Axis.vertical)?.position;
    if (scroll == null || !scroll.hasContentDimensions) return;
    final rect = boxes.isEmpty ? null : boxes.first.toRect();
    final top = RenderAbstractViewport.of(paragraph)
        .getOffsetToReveal(paragraph, rect == null ? 0 : .15, rect: rect)
        .offset;
    scroll.jumpTo(
      top.clamp(scroll.minScrollExtent, scroll.maxScrollExtent).toDouble(),
    );
  }

  int _start() {
    final value = widget.initialLocation ?? '';
    final match = RegExp(r'^epub-v1:([0-9]{1,8})$').firstMatch(value);
    return (int.tryParse(match?.group(1) ?? '') ?? 0).clamp(
      0,
      _pages.length - 1,
    );
  }

  Future<void> _write(int? percent) async {
    if (!mounted) return;
    setState(() {
      _saving = true;
      _saveError = false;
    });
    try {
      await widget.onChange('epub-v1:$_page', percent);
    } catch (_) {
      if (mounted) setState(() => _saveError = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _changed(int index) {
    if (index == _page) return;
    _turns++;
    if (index != _syncTarget?.$1) _syncTarget = null;
    final fromIndex = index == _indexTarget;
    _indexTarget = null;
    _centerToggle?.cancel();
    _selectedSections.clear();
    setState(() => _page = index);
    if (_androidFontPreview) {
      _previewStatus.value = 'Aguardando confirmação do renderizador…';
    }
    // Opening a page is not the same as reading it. Record completed pages;
    // 100% requires the explicit Finish button.
    unawaited(_write(fromIndex ? null : (100 * index ~/ _pages.length)));
  }

  void _go(int index) {
    if (index < 0 || index >= _pages.length || index == _page) return;
    _controller.jumpToPage(index);
  }

  Future<void> _chooseChapter() async {
    final first = <int, int>{};
    for (final (index, page) in _pages.indexed) {
      first.putIfAbsent(page.chapter, () => index);
    }
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          children: [
            const ListTile(title: Text('Capítulos')),
            for (final chapter in first.entries)
              ListTile(
                title: Text(widget.book.chapters[chapter.key].title),
                onTap: () => Navigator.pop(context, chapter.value),
              ),
          ],
        ),
      ),
    );
    if (!mounted || chosen == null || chosen == _page) return;
    _indexTarget = chosen;
    _go(chosen);
  }

  @override
  void dispose() {
    _syncAndroidBars(restore: true);
    WidgetsBinding.instance.removeObserver(this);
    MiauCloud.localAccountRevision.removeListener(_invalidatePreview);
    EpubShelf.revision.removeListener(_invalidatePreview);
    _previewGeneration++;
    _previewStatus.dispose();
    _centerToggle?.cancel();
    _touchHold?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = Theme.of(context);
    final palette = switch (_appearance) {
      'dark' => (
        Brightness.dark,
        const Color(0xFF151419),
        const Color(0xFFF3EEF5),
      ),
      'light' => (
        Brightness.light,
        const Color(0xFFFFFBFE),
        const Color(0xFF241A22),
      ),
      'amoled' => (
        Brightness.dark,
        const Color(0xFF000000),
        const Color(0xFFF5F5F5),
      ),
      'sepia' => (
        Brightness.light,
        const Color(0xFFF5E8CB),
        const Color(0xFF392B21),
      ),
      _ => null,
    };
    if (palette == null) return _reader(context);
    final (brightness, surface, foreground) = palette;
    final theme = ThemeData(
      useMaterial3: current.useMaterial3,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: current.colorScheme.primary,
            brightness: brightness,
          ).copyWith(
            surface: surface,
            onSurface: foreground,
            surfaceContainer: _appearance == 'amoled' ? surface : null,
            surfaceTint: _appearance == 'amoled' ? Colors.transparent : null,
          ),
      scaffoldBackgroundColor: surface,
    );
    return Theme(
      data: theme,
      child: Builder(builder: _reader),
    );
  }

  Widget _pageText(BuildContext context, int index) {
    final page = _pages[index];
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyLarge?.copyWith(
      fontSize: _font,
      height: _spacing,
      fontFamily: _family == 'auto' ? null : _family,
    );
    final allowColors =
        _fileColors &&
        theme.brightness == Brightness.light &&
        _appearance != 'sepia' &&
        !MediaQuery.highContrastOf(context);
    return SelectionArea(
      key: _selectionKeys.putIfAbsent(index, GlobalKey<SelectionAreaState>.new),
      onSelectionChanged: (selection) =>
          _selectionChanged(index, selection?.plainText.isNotEmpty == true),
      child: !_bookStyle || page.parts.isEmpty
          ? Text(
              page.text,
              style: style,
              key: _syncTarget?.$1 == index ? _syncText : null,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (part, (text, role, css)) in page.parts.indexed)
                  KeyedSubtree(
                    key: _nativeBlockKey(index, part),
                    child: _styledBlock(
                      text,
                      role,
                      css,
                      style,
                      theme.colorScheme,
                      allowColors,
                      _syncTarget?.$1 == index && _syncTarget?.$2 == part
                          ? _syncText
                          : null,
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _styledBlock(
    String text,
    LocalEpubBlock role,
    Map<String, Object> css,
    TextStyle? style,
    ColorScheme scheme,
    bool allowColors,
    Key? syncKey,
  ) {
    final ink = css['color'] as int?;
    final paper = css['background-color'] as int?;
    final baseInk = style?.color ?? scheme.onSurface;
    final candidateInk = ink == null ? baseInk : Color(ink);
    final candidatePaper = paper == null ? scheme.surface : Color(paper);
    final honorsColor =
        allowColors &&
        (ink != null || paper != null) &&
        _readable(candidateInk, candidatePaper);
    final alignment = switch (css['text-align']) {
      'left' => TextAlign.left,
      'right' => TextAlign.right,
      'center' => TextAlign.center,
      'justify' => _leftAlign ? TextAlign.left : TextAlign.justify,
      'end' => TextAlign.end,
      _ => TextAlign.start,
    };
    final indent = (css['text-indent'] as num?)?.toDouble() ?? 0;
    final families = _usesOriginalFonts
        ? [
                css['font-family'] as String?,
                ...?css[LocalBookCss.fontFallbacksKey] as List<String>?,
              ]
              .whereType<String>()
              .where(
                (family) =>
                    EpubRendererSnapshot.genericFamilies.contains(family) ||
                    _availableBookFonts.contains(family),
              )
              .toList()
        : const <String>[];
    final weight =
        css['font-weight'] as int? ??
        (role == LocalEpubBlock.heading ? 700 : null);
    final textStyle = style?.copyWith(
      color: honorsColor ? candidateInk : null,
      fontSize: role == LocalEpubBlock.heading ? _font * 1.25 : _font,
      fontWeight: weight == null
          ? null
          : FontWeight.values[(weight ~/ 100) - 1],
      fontStyle: role == LocalEpubBlock.quotation ? FontStyle.italic : null,
      fontFamily: _family == 'auto'
          ? families.firstOrNull ??
                (role == LocalEpubBlock.verse ? 'monospace' : null)
          : _family,
      fontFamilyFallback: families.length > 1 ? families.sublist(1) : null,
      height: _spacingOverride
          ? _spacing
          : (css['line-height'] as num?)?.toDouble() ?? _spacing,
    );
    double margin(String edge, [double fallback = 0]) =>
        (css['margin-$edge'] as num?)?.toDouble() ?? fallback;
    final displayed = role == LocalEpubBlock.listItem ? '• $text' : text;
    final isProse = role == LocalEpubBlock.prose;
    final continuation = css['miau-continuation'] == true;
    final blockBottom = margin('bottom', _font * 0.65);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        isProse ? 0 : margin('left').clamp(0.0, 12.0).toDouble(),
        margin('top'),
        isProse ? 0 : margin('right').clamp(0.0, 12.0).toDouble(),
        continuation
            ? 0
            : (isProse && blockBottom < _font * 0.25
                  ? _font * 0.25
                  : blockBottom),
      ),
      child: ColoredBox(
        color: honorsColor && paper != null
            ? candidatePaper
            : Colors.transparent,
        child: indent <= 0
            ? Text(
                displayed,
                key: syncKey,
                style: textStyle,
                textAlign: alignment,
              )
            : LayoutBuilder(
                builder: (context, constraints) => Text.rich(
                  TextSpan(
                    children: [
                      // The spacer is laid out only on the first line. Flutter
                      // selects the text fragments, not this empty widget.
                      WidgetSpan(
                        child: SizedBox(
                          width: indent
                              .clamp(0.0, constraints.maxWidth / 4)
                              .toDouble(),
                        ),
                      ),
                      TextSpan(text: displayed),
                    ],
                  ),
                  key: syncKey,
                  style: textStyle,
                  textAlign: alignment,
                ),
              ),
      ),
    );
  }

  static bool _readable(Color ink, Color paper) {
    final a = ink.computeLuminance();
    final b = paper.computeLuminance();
    return (a >= b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05)) >= 4.5;
  }

  Widget _reader(BuildContext context) => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.escape): _ToggleEpubControls(),
    },
    child: Actions(
      actions: {
        _ToggleEpubControls: CallbackAction<_ToggleEpubControls>(
          onInvoke: (_) {
            _toggleControls(context);
            return null;
          },
        ),
      },
      child: Focus(
        autofocus:
            !ReaderVolumeKeys.supported || widget.volumePreferenceKey == null,
        child: ReaderVolumeKeys(
          preferenceKey: widget.volumePreferenceKey,
          ownerRevision: widget.volumeOwnerRevision,
          onTurn: (delta) {
            if (_controller.hasClients) _go(_page + delta);
          },
          builder: _readerScaffold,
        ),
      ),
    ),
  );

  Widget _touchReadingAreas(BuildContext context, Widget pages) {
    final system = MediaQuery.systemGestureInsetsOf(context);
    final insets = MediaQuery.viewPaddingOf(context);
    final safeLeft = system.left > insets.left ? system.left : insets.left;
    final safeRight = system.right > insets.right ? system.right : insets.right;
    return LayoutBuilder(
      builder: (context, viewport) {
        final edges =
            _edgeTurns && viewport.maxWidth >= safeLeft + safeRight + 220;
        Widget tapTarget({required int direction, required Widget child}) {
          // These translucent siblings enter the arena before the text, but
          // accept only taps. The text below still gets native long presses,
          // drag selection on desktop, and scroll recognition.
          return GestureDetector(
            key: switch (direction) {
              -1 => const ValueKey('epub-turn-left'),
              1 => const ValueKey('epub-turn-right'),
              _ => null,
            },
            behavior: HitTestBehavior.translucent,
            supportedDevices: const {reader_gestures.PointerDeviceKind.touch},
            excludeFromSemantics: true,
            onTapUp: (details) {
              if (ModalRoute.of(context)?.isCurrent != true) return;
              if (_selectedSections.contains(_page)) {
                _selectionKeys[_page]?.currentState?.selectableRegion
                    .clearSelection();
                return;
              }
              if (direction != 0) {
                _centerToggle?.cancel();
                if (_controller.hasClients) _go(_page + direction);
                return;
              }
              final width = edges
                  ? viewport.maxWidth - safeLeft - safeRight - 32
                  : viewport.maxWidth;
              final dx = details.localPosition.dx / width;
              final dy = details.localPosition.dy / viewport.maxHeight;
              if (dx < 0.27 || dx > 0.73 || dy < 0.15 || dy > 0.85) return;
              if (_centerToggle?.isActive == true) {
                _centerToggle?.cancel();
                return;
              }
              _centerToggle = Timer(const Duration(milliseconds: 280), () {
                if (mounted) _toggleControls(context);
              });
            },
            child: child,
          );
        }

        return Listener(
          onPointerDown: _watchTouchDown,
          onPointerMove: _watchTouchMove,
          onPointerUp: _finishTouch,
          onPointerCancel: (event) => _finishTouch(event, canceled: true),
          child: Stack(
            fit: StackFit.expand,
            children: [
              pages,
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                textDirection: TextDirection.ltr,
                children: [
                  if (edges) SizedBox(width: safeLeft),
                  if (edges)
                    tapTarget(direction: -1, child: const SizedBox(width: 16)),
                  Expanded(
                    child: tapTarget(
                      direction: 0,
                      child: const SizedBox.expand(),
                    ),
                  ),
                  if (edges)
                    tapTarget(direction: 1, child: const SizedBox(width: 16)),
                  if (edges) SizedBox(width: safeRight),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _bookPages() => PageView.builder(
    controller: _controller,
    itemCount: _pages.length,
    onPageChanged: _changed,
    itemBuilder: (context, index) => LayoutBuilder(
      key: ValueKey('epub-section-$index'),
      builder: (context, constraints) {
        final side = _sideMargin
            .clamp(0.0, constraints.maxWidth / 6)
            .toDouble();
        final fallback = EpubReadingViewport(
          child: NotificationListener<ScrollNotification>(
            onNotification: (notice) {
              if (notice.depth == 0 &&
                  index == _page &&
                  notice.metrics.axis == Axis.vertical &&
                  ((notice is ScrollUpdateNotification &&
                          notice.dragDetails != null) ||
                      (notice is UserScrollNotification &&
                          notice.direction != ScrollDirection.idle))) {
                _verticalPositionRevision++;
              }
              return false;
            },
            child: SingleChildScrollView(
              key: PageStorageKey('epub-text-$index'),
              padding: EdgeInsets.fromLTRB(side, _topMargin, side, 0),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: _pageText(context, index),
                  ),
                ),
              ),
            ),
          ),
        );
        final androidPreviewActive =
            _usesOriginalFonts && _androidFontPreview && _previewBook != null;
        final host = widget.experimentalIsolatedHost;
        final generation = _previewGeneration;
        if (index != _page) return fallback;
        if (!androidPreviewActive &&
            (host == null ||
                !_usesOriginalFonts ||
                !_fileColors ||
                _appearance != 'app' ||
                _font != 18 ||
                _spacingOverride ||
                _leftAlign ||
                _sideMargin != _defaultSideMargin ||
                _topMargin != _defaultTopMargin ||
                _bottomMargin != _defaultBottomMargin)) {
          return fallback;
        }
        if (androidPreviewActive &&
            MediaQuery.textScalerOf(context).scale(_font) != _font) {
          _reportPreview(
            index,
            generation,
            'Escala de acessibilidade ativa; leitura normal mantida.',
          );
          return fallback;
        }
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final allowColors =
            _fileColors &&
            theme.brightness == Brightness.light &&
            _appearance != 'sepia' &&
            !MediaQuery.highContrastOf(context);
        final baseInk = theme.textTheme.bodyLarge?.color ?? scheme.onSurface;
        final maxIndent = math.max(0.0, (constraints.maxWidth - 2 * side) / 4);
        EpubSnapshotBlockStyle blockStyle(
          LocalEpubBlock role,
          Map<String, Object> css,
        ) {
          final ink = css['color'] as int?;
          final paper = css['background-color'] as int?;
          final candidateInk = ink == null ? baseInk : Color(ink);
          final candidatePaper = paper == null ? scheme.surface : Color(paper);
          final honorsColor =
              allowColors &&
              (ink != null || paper != null) &&
              _readable(candidateInk, candidatePaper);
          final rawAlign = css['text-align'] as String?;
          final align = rawAlign == 'justify' && _leftAlign ? 'left' : rawAlign;
          final rawIndent = (css['text-indent'] as num?)?.toDouble() ?? 0;
          final indent = rawIndent <= 0
              ? 0.0
              : rawIndent.clamp(0.0, maxIndent).toDouble();
          double edgeMargin(String edge, [double defaultValue = 0]) =>
              (css['margin-$edge'] as num?)?.toDouble() ?? defaultValue;
          final isProse = role == LocalEpubBlock.prose;
          final continuation = css['miau-continuation'] == true;
          final blockBottom = edgeMargin('bottom', _font * 0.65);
          final bottomMargin = continuation
              ? 0.0
              : (isProse && blockBottom < _font * 0.25
                    ? _font * 0.25
                    : blockBottom);
          final lineHeight = _spacingOverride
              ? _spacing
              : (css['line-height'] as num?)?.toDouble();
          return (
            align: align,
            indent: indent,
            topMargin: edgeMargin('top').clamp(0.0, 96.0).toDouble(),
            rightMargin: isProse
                ? 0.0
                : edgeMargin('right').clamp(0.0, 12.0).toDouble(),
            bottomMargin: bottomMargin.clamp(0.0, 96.0).toDouble(),
            leftMargin: isProse
                ? 0.0
                : edgeMargin('left').clamp(0.0, 12.0).toDouble(),
            lineHeight: lineHeight?.clamp(1.2, 2.2).toDouble(),
            ink: honorsColor ? candidateInk.toARGB32() : null,
            paper: honorsColor && paper != null
                ? candidatePaper.toARGB32()
                : null,
          );
        }

        final sync =
            !androidPreviewActive ||
                _previewAnchorRevision == _verticalPositionRevision
            ? _syncTarget
            : _previewEntryRevision == _verticalPositionRevision
            ? _previewEntryAnchor
            : null;
        final activeBook = _activeBook;
        final section = EpubReadingPage._snapshotForSanitizedPage(
          _pages[index],
          activeBook.temporaryFonts,
          sync == null || sync.$1 != index
              ? null
              : (block: sync.$2, utf16: sync.$3),
          strictFontAssets: widget.strictAndroidPreview || androidPreviewActive,
          theme: androidPreviewActive
              ? (
                  fontSize: _font,
                  lineHeight: _spacing,
                  sideMargin: side,
                  topMargin: _topMargin,
                  ink: baseInk.toARGB32(),
                  paper: theme.scaffoldBackgroundColor.toARGB32(),
                  dark: theme.brightness == Brightness.dark,
                )
              : null,
          styleForBlock: androidPreviewActive ? blockStyle : null,
        );
        if (section == null) {
          if (androidPreviewActive) {
            _reportPreview(
              index,
              generation,
              'Fontes indisponíveis ou incompatíveis neste trecho; leitura normal mantida.',
            );
          }
          return fallback;
        }
        return ListenableBuilder(
          listenable: Listenable.merge([
            MiauCloud.localAccountRevision,
            EpubShelf.revision,
          ]),
          builder: (context, _) {
            if (widget.positionStillValid?.call() == false) return fallback;
            void onScroll() {
              if (mounted && index == _page) _verticalPositionRevision++;
            }

            void onTap(Offset fraction) {
              if (!mounted ||
                  index != _page ||
                  ModalRoute.of(context)?.isCurrent != true ||
                  widget.positionStillValid?.call() == false) {
                return;
              }
              final width = constraints.maxWidth;
              final insets = MediaQuery.viewPaddingOf(context);
              final system = MediaQuery.systemGestureInsetsOf(context);
              final left = math.max(insets.left, system.left);
              final right = math.max(insets.right, system.right);
              final x = fraction.dx * width;
              final edges = _edgeTurns && width >= left + right + 220;
              if (edges && (x < left || x >= width - right)) return;
              final direction = !edges
                  ? 0
                  : x < left + 16
                  ? -1
                  : x >= width - right - 16
                  ? 1
                  : 0;
              if (direction != 0) {
                _centerToggle?.cancel();
                if (_controller.hasClients) _go(_page + direction);
                return;
              }
              final normalized = edges
                  ? (x - left - 16) / (width - left - right - 32)
                  : fraction.dx;
              if (normalized >= .27 &&
                  normalized <= .73 &&
                  fraction.dy >= .15 &&
                  fraction.dy <= .85) {
                _toggleControls(context);
              }
            }

            if (androidPreviewActive) {
              void onStatus(String status) =>
                  _reportPreview(index, generation, status);
              final testHost = widget.androidPreviewHostForTesting;
              if (testHost != null) {
                return testHost(
                  context,
                  section,
                  fallback,
                  onScroll,
                  onTap,
                  onStatus,
                );
              }
              if (host != null) {
                return host(context, section, fallback, onScroll, onTap);
              }
              return buildIsolatedEpubAndroidSection(
                context,
                section,
                fallback,
                onScroll,
                onTap,
                onStatus: onStatus,
              );
            }
            return host?.call(context, section, fallback, onScroll, onTap) ??
                fallback;
          },
        );
      },
    ),
  );

  Widget _animatedReadingBar(
    BuildContext context, {
    required bool top,
    required Widget child,
  }) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      key: ValueKey(top ? 'epub-chrome-header' : 'epub-chrome-footer'),
      tween: Tween<double>(begin: 0, end: _controlsVisible ? 1 : 0),
      duration: reduced ? Duration.zero : const Duration(milliseconds: 170),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, visible, child) {
        if (visible <= 0) return const SizedBox.shrink();
        final interactive = _controlsVisible && visible >= 0.995;
        return ClipRect(
          child: Align(
            alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
            heightFactor: visible,
            child: IgnorePointer(
              ignoring: !interactive,
              child: ExcludeSemantics(
                excluding: !interactive,
                child: Opacity(opacity: visible, child: child),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _readerScaffold(BuildContext context, Widget? volumeSettings) {
    final end = _page == _pages.length - 1;
    final chapterIndex = _pages[_page].chapter;
    final theme = Theme.of(context);
    final parts = _pages[_page].parts;
    String headingKey(String value) =>
        value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    final isFirstSection =
        _page == 0 || _pages[_page - 1].chapter != chapterIndex;
    final bodyRepeatsHeading =
        isFirstSection &&
        parts.isNotEmpty &&
        parts.first.$2 == LocalEpubBlock.heading &&
        headingKey(parts.first.$1) ==
            headingKey(widget.book.chapters[chapterIndex].title);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) => Column(
            children: [
              _animatedReadingBar(
                context,
                top: true,
                child: Material(
                  color: theme.colorScheme.surface,
                  elevation: 2,
                  child: Column(
                    children: [
                      SizedBox(
                        height: kToolbarHeight,
                        child: AppBar(
                          primary: false,
                          backgroundColor: _appearance == 'amoled'
                              ? Colors.black
                              : null,
                          surfaceTintColor: _appearance == 'amoled'
                              ? Colors.transparent
                              : null,
                          title: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          actions: [
                            ?volumeSettings,
                            IconButton(
                              tooltip: 'Aparência da leitura',
                              onPressed: _chooseAppearance,
                              icon: const Icon(Icons.text_format_rounded),
                            ),
                            IconButton(
                              tooltip: 'Capítulos',
                              onPressed: _chooseChapter,
                              icon: const Icon(
                                Icons.format_list_numbered_rounded,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (viewport.maxHeight >= 220 &&
                          widget.book.chapters.isNotEmpty &&
                          !bodyRepeatsHeading)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: Text(
                            widget.book.chapters[chapterIndex].title,
                            style: theme.textTheme.titleSmall,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_saving) const LinearProgressIndicator(minHeight: 2),
              if (_saveError)
                const Text(
                  'Não foi possível salvar a posição neste dispositivo.',
                ),
              Expanded(
                key: const ValueKey('epub-content-viewport'),
                child: _readingActions(
                  context,
                  Padding(
                    key: const ValueKey('epub-fixed-bottom-margin'),
                    padding: EdgeInsets.only(
                      bottom: _bottomMargin
                          .clamp(0.0, viewport.maxHeight / 4)
                          .toDouble(),
                    ),
                    child: _touchReadingAreas(context, _bookPages()),
                  ),
                ),
              ),
              _animatedReadingBar(
                context,
                top: false,
                child: Material(
                  color: theme.colorScheme.surface,
                  elevation: 2,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Página anterior',
                          onPressed: _page == 0 ? null : () => _go(_page - 1),
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Expanded(
                          child: Text(
                            'Trecho ${_page + 1} de ${_pages.length}',
                            textAlign: TextAlign.center,
                          ),
                        ),
                        if (end)
                          Flexible(
                            child: TextButton(
                              onPressed: _saving
                                  ? null
                                  : () async {
                                      await _write(100);
                                      if (context.mounted && !_saveError) {
                                        Navigator.pop(context);
                                      }
                                    },
                              child: const Text(
                                'Concluir leitura',
                                textAlign: TextAlign.end,
                              ),
                            ),
                          )
                        else
                          IconButton(
                            tooltip: 'Próxima página',
                            onPressed: () => _go(_page + 1),
                            icon: const Icon(Icons.chevron_right_rounded),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
