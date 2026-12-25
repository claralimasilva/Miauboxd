import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'miau_accept_decline.dart';
import 'miau_spacing.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_connections_page.dart';
import 'social_notifications.dart';
import 'social_profile_view.dart';
import 'social_remote_library.dart';
import 'social_review_thread.dart';
import 'community_posts.dart';
import 'community_reply_page.dart';
import 'release_inbox.dart';
import 'friends_work.dart';
import 'friends_work_auto_sync.dart';
import 'friends_contributions.dart';
import 'friends_work_page.dart';
import 'releases.dart';
import 'miau_award_notices.dart';
import 'miau_notification_row.dart';
import 'android_social_push.dart';
import 'platform_support.dart';
import 'library.dart';
import 'book_catalog.dart';
import 'catalog_synopsis.dart';
import 'local_epub_reader.dart' show EpubLocalCover;
import 'game_prices.dart';
import 'price_alerts.dart';

/// Local-only review queue for potential covers. The owning library clears
/// it on account changes. Nothing is sent to the social inbox.
class BookCoverReview {
  BookCoverReview(this.book, List<BookEdition> options)
    : options = List.unmodifiable(options);
  final MediaEntry book;
  final List<BookEdition> options;
  bool matches(MediaEntry entry) =>
      entry.id == book.id &&
      entry.title == book.title &&
      entry.bookAuthor == book.bookAuthor &&
      entry.bookIsbn == book.bookIsbn &&
      entry.bookPublisher == book.bookPublisher &&
      entry.bookLanguage == book.bookLanguage;
}

enum BookCoverNoticeKind { updated, unrecognized, ambiguous }

class BookCoverReviewQueue extends ChangeNotifier {
  final _rows = <String, BookCoverReview>{};
  final _updated = <String, MediaEntry>{};
  final _localUpdated = <String>{};
  final _dismissed = <BookCoverNoticeKind>{};
  final _noticeAt = <BookCoverNoticeKind, DateTime>{};

  List<MediaEntry> get updated => List.unmodifiable(_updated.values);
  bool get hasNotices => _rows.isNotEmpty || _updated.isNotEmpty;
  bool get hasVisibleNotices => BookCoverNoticeKind.values.any(isNoticeVisible);
  bool hasChoices(String id) => _rows[id]?.options.isNotEmpty == true;
  bool isLocalUpdated(String id) => _localUpdated.contains(id);
  bool isDismissed(BookCoverNoticeKind kind) => _dismissed.contains(kind);
  DateTime? noticeAt(BookCoverNoticeKind kind) => _noticeAt[kind];

  bool isNoticeVisible(BookCoverNoticeKind kind) => switch (kind) {
    BookCoverNoticeKind.updated =>
      _updated.isNotEmpty && !_dismissed.contains(kind),
    BookCoverNoticeKind.unrecognized =>
      unrecognized.isNotEmpty && !_dismissed.contains(kind),
    BookCoverNoticeKind.ambiguous =>
      ambiguous.isNotEmpty && !_dismissed.contains(kind),
  };

  /// Hides the aggregated inbox notice without erasing results, review queue
  /// entries or covers. New results for the same kind notify again.
  void dismissNotice(BookCoverNoticeKind kind) {
    if (_dismissed.add(kind)) notifyListeners();
  }

  void recordUpdated(MediaEntry book, {bool local = false, DateTime? at}) {
    _rows.remove(book.id);
    _updated[book.id] = book;
    if (local) {
      _localUpdated.add(book.id);
    } else {
      _localUpdated.remove(book.id);
    }
    _dismissed.remove(BookCoverNoticeKind.updated);
    _noticeAt[BookCoverNoticeKind.updated] = at ?? DateTime.now();
    notifyListeners();
  }

  /// Revalidate persisted local markers against the private database. Never
  /// infer local cover presence from a stale queue or publish its image bytes.
  void reconcileLocalCovers(Set<String> ids, List<MediaEntry> library) {
    final books = {for (final book in library) book.id: book};
    var changed = false;
    for (final id in _localUpdated.toList()) {
      final previous = _updated[id];
      final current = books[id];
      if (previous != null &&
          current != null &&
          BookCoverReview(previous, const []).matches(current) &&
          ids.contains(id)) {
        continue;
      }
      _localUpdated.remove(id);
      if (current == null ||
          previous == null ||
          !BookCoverReview(previous, const []).matches(current) ||
          current.poster.isEmpty) {
        _updated.remove(id);
      } else {
        _updated[id] = current;
      }
      changed = true;
    }
    for (final row in rows) {
      final book = books[row.book.id];
      if (book == null || !row.matches(book) || !ids.contains(book.id)) {
        continue;
      }
      _rows.remove(book.id);
      _updated[book.id] = book;
      _localUpdated.add(book.id);
      _dismissed.remove(BookCoverNoticeKind.updated);
      _noticeAt[BookCoverNoticeKind.updated] = DateTime.now();
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void clearUpdated() {
    _updated.clear();
    _localUpdated.clear();
    _dismissed.remove(BookCoverNoticeKind.updated);
    _noticeAt.remove(BookCoverNoticeKind.updated);
    notifyListeners();
  }

  int get length => _rows.length;
  List<BookCoverReview> get rows => List.unmodifiable(_rows.values);
  List<BookCoverReview> get ambiguous =>
      List.unmodifiable(_rows.values.where((row) => row.options.length > 1));
  List<BookCoverReview> get unrecognized =>
      List.unmodifiable(_rows.values.where((row) => row.options.length <= 1));
  bool contains(String id) => _rows.containsKey(id);
  bool containsReview(BookCoverReview review) =>
      identical(_rows[review.book.id], review);
  void add(BookCoverReview review, {DateTime? at}) {
    _rows[review.book.id] = review;
    final kind = review.options.length > 1
        ? BookCoverNoticeKind.ambiguous
        : BookCoverNoticeKind.unrecognized;
    _dismissed.remove(kind);
    _noticeAt[kind] = at ?? DateTime.now();
    notifyListeners();
  }

  void remove(String id) {
    if (_rows.remove(id) != null) notifyListeners();
  }

  static const prefsKey = 'book_cover_review_local_v1';
  static List<String> _identity(MediaEntry book) => [
    book.id,
    book.title,
    book.bookAuthor,
    book.bookIsbn,
    book.bookPublisher,
    book.bookLanguage,
  ];

  /// Only public candidate metadata and a minimal local identity are stored.
  /// Never serializes a review, notes, progress or the full library entry.
  String serialize(String? owner) {
    // Descriptions are optional cached public metadata. Bound the extra
    // bytes across this local queue, and never store a truncated synopsis.
    var remainingSynopsis = 512 * 1024;
    String boundedSynopsis(String text) {
      final cleaned = cleanCatalogSynopsis(text);
      if (cleaned.length > 12000 || cleaned.length > remainingSynopsis) {
        return '';
      }
      remainingSynopsis -= cleaned.length;
      return cleaned;
    }

    return jsonEncode({
      'owner': owner,
      'updated': _updated.values
          .where((book) => !_localUpdated.contains(book.id))
          .map(_identity)
          .toList(),
      'updatedLocal': _updated.values
          .where((book) => _localUpdated.contains(book.id))
          .map(_identity)
          .toList(),
      'dismissed': [for (final kind in _dismissed) kind.name],
      'noticeAt': {
        for (final MapEntry(key: kind, value: at) in _noticeAt.entries)
          kind.name: at.toUtc().toIso8601String(),
      },
      'reviews': [
        for (final review in rows)
          {
            'book': _identity(review.book),
            'options': [
              for (final option in review.options)
                {
                  'id': option.id,
                  'title': option.title,
                  'author': option.author,
                  'publisher': option.publisher,
                  'language': option.language,
                  'isbn': option.isbn,
                  'cover': option.coverUrl,
                  'provider': option.provider,
                  'description': boundedSynopsis(option.description),
                },
            ],
          },
      ],
    });
  }

  void restore(String? raw, String? owner, List<MediaEntry> library) {
    if (raw == null || raw.length > 8 * 1024 * 1024) return;
    try {
      final data = jsonDecode(raw);
      if (data is! Map || data['owner'] != owner) return;
      final byId = {for (final book in library) book.id: book};
      MediaEntry? current(dynamic identity) {
        if (identity is! List || identity.length != 6) return null;
        final book = byId[identity.first];
        if (book == null || book.kind != MediaKind.book || book.isFanfic) {
          return null;
        }
        return jsonEncode(identity) == jsonEncode(_identity(book))
            ? book
            : null;
      }

      for (final identity in (data['updated'] as List? ?? []).take(5000)) {
        final book = current(identity);
        if (book != null && book.poster.isNotEmpty) _updated[book.id] = book;
      }
      for (final identity in (data['updatedLocal'] as List? ?? []).take(5000)) {
        final book = current(identity);
        if (book != null) {
          _updated[book.id] = book;
          _localUpdated.add(book.id);
        }
      }
      for (final raw
          in (data['reviews'] as List? ?? []).take(5000).whereType<Map>()) {
        final book = current(raw['book']);
        if (book == null || book.poster.isNotEmpty) continue;
        final options = <BookEdition>[];
        for (final option
            in (raw['options'] as List? ?? []).take(5).whereType<Map>()) {
          final cover = option['cover'];
          if (cover is! String || !BookCatalog.isTrustedRecoveryCover(cover)) {
            continue;
          }
          String value(String key) =>
              option[key] is String ? option[key] as String : '';
          options.add(
            BookEdition(
              id: value('id'),
              title: value('title'),
              author: value('author'),
              publisher: value('publisher'),
              language: value('language'),
              isbn: value('isbn'),
              coverUrl: cover,
              provider: value('provider'),
              description: cleanCatalogSynopsis(value('description')),
            ),
          );
        }
        _rows[book.id] = BookCoverReview(book, options);
      }
      _dismissed.clear();
      for (final name
          in (data['dismissed'] as List? ?? []).whereType<String>()) {
        for (final kind in BookCoverNoticeKind.values) {
          if (kind.name == name) _dismissed.add(kind);
        }
      }
      _noticeAt.clear();
      final noticeAtRaw = data['noticeAt'];
      if (noticeAtRaw is Map) {
        for (final kind in BookCoverNoticeKind.values) {
          final rawAt = noticeAtRaw[kind.name];
          final parsed = rawAt is String ? DateTime.tryParse(rawAt) : null;
          if (parsed != null) _noticeAt[kind] = parsed;
        }
      }
    } catch (_) {
      _rows.clear();
      _updated.clear();
      _localUpdated.clear();
      _dismissed.clear();
      _noticeAt.clear();
    }
  }

  void clear() {
    if (!hasNotices && _dismissed.isEmpty && _noticeAt.isEmpty) return;
    _rows.clear();
    _updated.clear();
    _localUpdated.clear();
    _dismissed.clear();
    _noticeAt.clear();
    notifyListeners();
  }
}

typedef ChooseReviewedCover = Future<bool> Function(
  BookCoverReview,
  BookEdition?,
);
typedef PickReviewedCover = Future<bool> Function(
  BuildContext,
  BookCoverReview,
);
typedef SearchReviewedBook = Future<bool> Function(
  BuildContext,
  BookCoverReview,
);
typedef CoverRetrySummary = ({
  int checked,
  int updated,
  int ambiguous,
  int unrecognized,
  int failed,
});
typedef RetryUnrecognizedCovers = Future<CoverRetrySummary?> Function(
  List<String> bookIds,
);

/// The notification still opens its grouped list; entering a book starts a
/// bounded sequence of that category. Selection/ignore never removes a book.
class BookCoverReviewListPage extends StatefulWidget {
  const BookCoverReviewListPage({
    super.key,
    required this.queue,
    required this.updated,
    required this.unrecognized,
    required this.revision,
    this.choose,
    this.openManual,
    this.search,
    this.pickGallery,
    this.retryUnrecognized,
  });
  final BookCoverReviewQueue queue;
  final bool updated, unrecognized;
  final int revision;
  final ChooseReviewedCover? choose;
  final Future<bool> Function(BookCoverReview)? openManual;
  final SearchReviewedBook? search;
  final PickReviewedCover? pickGallery;
  final RetryUnrecognizedCovers? retryUnrecognized;

  @override
  State<BookCoverReviewListPage> createState() =>
      _BookCoverReviewListPageState();
}

class _BookCoverReviewListPageState extends State<BookCoverReviewListPage> {
  final _selected = <BookCoverReview>{};
  bool _busy = false;
  String? _error;
  String? _summary;
  bool get _sameAccount =>
      widget.revision == MiauCloud.localAccountRevision.value;

  @override
  void initState() {
    super.initState();
    MiauCloud.localAccountRevision.addListener(_accountChanged);
  }

  void _accountChanged() {
    if (mounted) {
      setState(() {
        _selected.clear();
        _error = null;
        _summary = null;
      });
    }
  }

  @override
  void dispose() {
    MiauCloud.localAccountRevision.removeListener(_accountChanged);
    super.dispose();
  }

  Future<void> _retryUnrecognized(List<BookCoverReview> reviews) async {
    if (_busy ||
        !_sameAccount ||
        !widget.unrecognized ||
        widget.retryUnrecognized == null ||
        reviews.isEmpty) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _summary = null;
    });
    try {
      final result = await widget.retryUnrecognized!([
        for (final row in reviews) row.book.id,
      ]);
      if (!mounted || !_sameAccount) return;
      if (result == null) {
        setState(
          () => _error =
              'Não foi possível iniciar a busca agora. Tente novamente.',
        );
        return;
      }
      final parts = <String>[
        if (result.updated > 0)
          '${result.updated} ${result.updated == 1 ? 'capa encontrada' : 'capas encontradas'}',
        if (result.ambiguous > 0) '${result.ambiguous} para revisar',
        if (result.unrecognized > 0)
          '${result.unrecognized} sem reconhecimento',
        if (result.failed > 0) '${result.failed} com erro de consulta',
      ];
      setState(() {
        _selected.removeWhere((row) => !widget.queue.containsReview(row));
        _summary = parts.isEmpty
            ? 'Nenhum livro pendente para nova busca.'
            : 'Nova busca (${result.checked}): ${parts.join(' · ')}.';
      });
    } catch (_) {
      if (mounted && _sameAccount) {
        setState(
          () => _error = 'Não foi possível buscar novamente. Tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _ignore(List<BookCoverReview> rows) async {
    final choose = widget.choose;
    if (_busy || !_sameAccount || choose == null || rows.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var failed = false;
    try {
      for (final row in rows) {
        if (!mounted || !_sameAccount) return;
        if (!widget.queue.containsReview(row)) continue;
        try {
          final result = await choose(row, null);
          if (!mounted || !_sameAccount) return;
          if (result && !widget.queue.contains(row.book.id)) {
            _selected.remove(row);
          } else {
            failed = true;
          }
        } catch (_) {
          failed = true;
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          if (failed && _sameAccount) {
            _error =
                'Não foi possível ignorar todas as sugestões selecionadas.';
          }
        });
      }
    }
  }

  Future<void> _open(List<BookCoverReview> reviews, BookCoverReview row) async {
    if (_busy || !_sameAccount || !widget.queue.containsReview(row)) return;
    final index = reviews.indexOf(row);
    if (index < 0) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _BookCoverReviewSequence(
          reviews: List.unmodifiable(reviews),
          initialPage: index,
          queue: widget.queue,
          choose: widget.choose,
          openManual: widget.openManual,
          search: widget.search,
          pickGallery: widget.pickGallery,
          revision: widget.revision,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          widget.updated
              ? 'Capas atualizadas'
              : widget.unrecognized
              ? 'Capas sem reconhecimento'
              : 'Capas para revisar',
        ),
      ),
      body: !_sameAccount
          ? const Center(child: Text('A Conta Miau mudou.'))
          : ListenableBuilder(
              listenable: widget.queue,
              builder: (_, _) {
                final reviews = widget.unrecognized
                    ? widget.queue.unrecognized
                    : widget.queue.ambiguous;
                final selected = reviews.where(_selected.contains).toList();
                return Column(
                  children: [
                    if (_busy) const LinearProgressIndicator(),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    if (_summary != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: Text(_summary!),
                      ),
                    if (!widget.updated &&
                        (selected.isNotEmpty ||
                            (widget.unrecognized &&
                                widget.retryUnrecognized != null &&
                                reviews.isNotEmpty)))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                        child: Wrap(
                          spacing: MiauSpacing.buttonGap,
                          runSpacing: MiauSpacing.buttonGap,
                          children: [
                            if (widget.unrecognized &&
                                widget.retryUnrecognized != null &&
                                reviews.isNotEmpty)
                              FilledButton.tonalIcon(
                                onPressed: _busy
                                    ? null
                                    : () => _retryUnrecognized(reviews),
                                icon: const Icon(Icons.refresh_rounded),
                                label: const Text('Buscar novamente'),
                              ),
                            if (selected.isNotEmpty)
                              FilledButton.icon(
                                onPressed: _busy
                                    ? null
                                    : () => _ignore(selected),
                                icon: const Icon(Icons.close_rounded),
                                label: Text(
                                  'Ignorar selecionados (${selected.length})',
                                ),
                              ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(12),
                        children: [
                          if (widget.updated) ...[
                            for (final book in widget.queue.updated)
                              ListTile(
                                leading: widget.queue.isLocalUpdated(book.id)
                                    ? SizedBox(
                                        width: 42,
                                        height: 56,
                                        child: EpubLocalCover(
                                          bookId: book.id,
                                          child: const Icon(
                                            Icons.image_outlined,
                                          ),
                                        ),
                                      )
                                    : BookCatalog.isTrustedRecoveryCover(
                                        book.poster,
                                      )
                                    ? SizedBox(
                                        width: 42,
                                        height: 56,
                                        child: Image.network(
                                          book.poster,
                                          cacheHeight:
                                              (56 *
                                                      MediaQuery.devicePixelRatioOf(
                                                        context,
                                                      ))
                                                  .round(),
                                          fit: BoxFit.contain,
                                          errorBuilder:
                                              (context, error, stack) =>
                                                  const Icon(
                                                    Icons.check_circle_outline,
                                                  ),
                                        ),
                                      )
                                    : const Icon(Icons.check_circle_outline),
                                title: Text(book.title),
                                subtitle: Text(book.bookAuthor),
                              ),
                            if (widget.queue.updated.isNotEmpty)
                              TextButton(
                                onPressed: widget.queue.clearUpdated,
                                child: const Text('Limpar resumo'),
                              ),
                          ] else ...[
                            for (final row in reviews)
                              ListTile(
                                leading: widget.choose == null
                                    ? const Icon(Icons.image_search_rounded)
                                    : Checkbox(
                                        semanticLabel:
                                            'Selecionar ${row.book.title}',
                                        value: _selected.contains(row),
                                        onChanged: _busy
                                            ? null
                                            : (value) => setState(() {
                                                if (value == true) {
                                                  _selected.add(row);
                                                } else {
                                                  _selected.remove(row);
                                                }
                                              }),
                                      ),
                                title: Text(row.book.title),
                                subtitle: row.options.isEmpty
                                    ? const Text('Buscar manualmente')
                                    : Text(
                                        '${row.options.length} ${row.options.length == 1 ? 'sugestão' : 'sugestões'}',
                                      ),
                                trailing: widget.choose == null
                                    ? null
                                    : IconButton(
                                        tooltip:
                                            'Ignorar sugestões de ${row.book.title}',
                                        icon: const Icon(Icons.close_rounded),
                                        onPressed: _busy
                                            ? null
                                            : () => _ignore([row]),
                                      ),
                                onTap: _busy
                                    ? null
                                    : selected.isNotEmpty
                                    ? () => setState(() {
                                        if (!_selected.remove(row)) {
                                          _selected.add(row);
                                        }
                                      })
                                    : () => _open(reviews, row),
                              ),
                            if (reviews.isEmpty)
                              const Center(
                                child: Text('Nenhum livro pendente.'),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
    ),
  );
}

/// Keep the snapshot order while reviews are removed. Swiping back to a
/// completed or externally changed row is read-only.
class _BookCoverReviewSequence extends StatefulWidget {
  const _BookCoverReviewSequence({
    required this.reviews,
    required this.initialPage,
    required this.queue,
    required this.revision,
    this.choose,
    this.openManual,
    this.search,
    this.pickGallery,
  });

  final List<BookCoverReview> reviews;
  final int initialPage, revision;
  final BookCoverReviewQueue queue;
  final ChooseReviewedCover? choose;
  final Future<bool> Function(BookCoverReview)? openManual;
  final SearchReviewedBook? search;
  final PickReviewedCover? pickGallery;

  @override
  State<_BookCoverReviewSequence> createState() =>
      _BookCoverReviewSequenceState();
}

class _BookCoverReviewSequenceState extends State<_BookCoverReviewSequence> {
  late int _page = widget.initialPage;
  late final _controller = PageController(initialPage: _page);
  final _resolved = <BookCoverReview, bool>{};
  bool _busy = false;
  String? _error;

  bool get _sameAccount =>
      MiauCloud.localAccountRevision.value == widget.revision;

  @override
  void initState() {
    super.initState();
    MiauCloud.localAccountRevision.addListener(_accountChanged);
  }

  void _accountChanged() {
    if (mounted) setState(() => _error = null);
  }

  @override
  void dispose() {
    MiauCloud.localAccountRevision.removeListener(_accountChanged);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _go(int index) async {
    if (!_sameAccount ||
        !_controller.hasClients ||
        index < 0 ||
        index >= widget.reviews.length) {
      return;
    }
    await _controller.animateToPage(
      index,
      duration: Duration(
        milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 250,
      ),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _apply(
    BookCoverReview review, {
    BookEdition? edition,
    bool manual = false,
    bool gallery = false,
    bool search = false,
  }) async {
    if (_busy ||
        !_sameAccount ||
        !widget.queue.containsReview(review) ||
        !identical(widget.reviews[_page], review)) {
      return;
    }
    if (gallery
        ? widget.pickGallery == null
        : search
        ? widget.search == null
        : manual
        ? widget.openManual == null
        : widget.choose == null) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = gallery
          ? await widget.pickGallery!(context, review)
          : search
          ? await widget.search!(context, review)
          : manual
          ? await widget.openManual!(review)
          : await widget.choose!(review, edition);
      if (!mounted || !_sameAccount) return;
      if (!saved) {
        // Closing the manual editor without a new cover is not an error.
        if (!manual &&
            !gallery &&
            !search &&
            (edition == null || edition.description.isEmpty)) {
          setState(
            () => _error = 'O livro mudou ou não foi possível salvar a capa.',
          );
        }
        return;
      }
      final coverSaved = widget.queue.updated.any(
        (book) =>
            review.matches(book) &&
            (book.poster.isNotEmpty || widget.queue.isLocalUpdated(book.id)),
      );
      final ignored = !manual && !gallery && !search && edition == null;
      // A replaced review or a no-op must not count as a successful save.
      if (widget.queue.contains(review.book.id) || (!ignored && !coverSaved)) {
        if (!manual && !gallery && !search) {
          setState(() => _error = 'Não foi possível confirmar a capa salva.');
        }
        return;
      }
      final index = widget.reviews.indexOf(review);
      setState(() => _resolved[review] = !ignored);
      // Prefer the next pending book. If this was the last, go to an earlier
      // pending book if one remains, rather than stranding the user.
      final pending = [
        for (var next = index + 1; next < widget.reviews.length; next++) next,
        for (var previous = index - 1; previous >= 0; previous--) previous,
      ];
      for (final next in pending) {
        if (widget.queue.containsReview(widget.reviews[next])) {
          await _go(next);
          break;
        }
      }
    } catch (_) {
      if (mounted && _sameAccount) {
        setState(() => _error = 'Não foi possível concluir. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _previousButton() => IconButton(
    tooltip: 'Livro anterior',
    onPressed: !_busy && _page > 0 ? () => _go(_page - 1) : null,
    icon: const Icon(Icons.chevron_left_rounded),
  );

  Widget _nextButton() => IconButton(
    tooltip: 'Próximo livro',
    onPressed: !_busy && _page + 1 < widget.reviews.length
        ? () => _go(_page + 1)
        : null,
    icon: const Icon(Icons.chevron_right_rounded),
  );

  Widget _pageBody(BookCoverReview review) {
    final resolved = _resolved[review];
    final pending = widget.queue.containsReview(review);
    final actionsEnabled = !_busy && pending && _sameAccount;
    final actionStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(0, 48),
    );
    return ListView(
      key: PageStorageKey(review.book.id),
      padding: const EdgeInsets.all(16),
      children: [
        Text(review.book.title, style: Theme.of(context).textTheme.titleLarge),
        if (review.book.bookAuthor.isNotEmpty) Text(review.book.bookAuthor),
        const SizedBox(height: 12),
        if (resolved != null || !pending)
          Text(
            resolved == true
                ? 'Capa atualizada.'
                : resolved == false
                ? 'Sugestões ignoradas.'
                : 'Este livro não está mais nesta lista.',
          )
        else ...[
          for (final edition in review.options)
            Card(
              margin: const EdgeInsets.only(bottom: 12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: actionsEnabled && widget.choose != null
                    ? () => _apply(review, edition: edition)
                    : null,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final cover = ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 96,
                          height: 144,
                          child: Image.network(
                            edition.coverUrl,
                            cacheHeight:
                                (144 * MediaQuery.devicePixelRatioOf(context))
                                    .round(),
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stack) =>
                                const Icon(Icons.broken_image_outlined),
                          ),
                        ),
                      );
                      final subtitle = [
                        edition.author,
                        edition.displayWorkYear,
                        if (edition.hasDistinctEditionYear)
                          'Edição ${edition.editionYear}',
                        edition.publisher,
                        edition.language,
                        edition.isbn,
                        edition.provider,
                      ].where((value) => value.isNotEmpty).join(' · ');
                      final details = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            edition.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          if (subtitle.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              subtitle,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                          if (widget.choose != null) ...[
                            const SizedBox(height: MiauSpacing.buttonGap),
                            FilledButton.icon(
                              onPressed: actionsEnabled
                                  ? () => _apply(review, edition: edition)
                                  : null,
                              icon: const Icon(Icons.check_rounded),
                              label: const Text('Aceitar sugestão'),
                            ),
                          ],
                        ],
                      );
                      final stackVertically =
                          constraints.maxWidth < 280 ||
                          MediaQuery.textScalerOf(context).scale(1) >= 1.75;
                      if (stackVertically) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Center(child: cover),
                            const SizedBox(height: 12),
                            details,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          cover,
                          const SizedBox(width: 12),
                          Expanded(child: details),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          const SizedBox(height: MiauSpacing.buttonGap),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: MiauSpacing.buttonGap,
                children: [
                  if (widget.search != null)
                    OutlinedButton.icon(
                      style: actionStyle,
                      onPressed: actionsEnabled
                          ? () => _apply(review, search: true)
                          : null,
                      icon: const Icon(Icons.manage_search_rounded),
                      label: const Text('Buscar capa e sinopse'),
                    ),
                  if (widget.pickGallery != null)
                    OutlinedButton.icon(
                      style: actionStyle,
                      onPressed: actionsEnabled
                          ? () => _apply(review, gallery: true)
                          : null,
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('Adicionar imagem'),
                    ),
                  if (widget.openManual != null)
                    OutlinedButton.icon(
                      style: actionStyle,
                      onPressed: actionsEnabled
                          ? () => _apply(review, manual: true)
                          : null,
                      icon: const Icon(Icons.image_search_rounded),
                      label: const Text('Abrir ficha do livro'),
                    ),
                  if (widget.choose != null)
                    OutlinedButton.icon(
                      style: actionStyle,
                      onPressed: actionsEnabled ? () => _apply(review) : null,
                      icon: const Icon(Icons.hide_image_outlined),
                      label: const Text('Ignorar sugestão'),
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.queue,
    builder: (_, _) => PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Revisar capa'),
          actions: [
            IconButton(
              tooltip: 'Fechar revisão',
              icon: const Icon(Icons.close_rounded),
              onPressed: _busy ? null : () => Navigator.pop(context),
            ),
          ],
        ),
        body: !_sameAccount
            ? const Center(child: Text('A Conta Miau mudou.'))
            : Column(
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final pages = PageView.builder(
                          controller: _controller,
                          physics: _busy
                              ? const NeverScrollableScrollPhysics()
                              : null,
                          itemCount: widget.reviews.length,
                          onPageChanged: (index) => setState(() {
                            _page = index;
                            _error = null;
                          }),
                          itemBuilder: (_, index) =>
                              _pageBody(widget.reviews[index]),
                        );
                        if (constraints.maxWidth < 760) return pages;
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 800),
                            child: Row(
                              key: const ValueKey(
                                'cover-review-side-navigation',
                              ),
                              children: [
                                _previousButton(),
                                Expanded(child: pages),
                                _nextButton(),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: MiauSpacing.buttonGap,
                        runSpacing: MiauSpacing.buttonGap,
                        children: [
                          if (MediaQuery.sizeOf(context).width < 760)
                            _previousButton(),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              'Livro ${_page + 1} de ${widget.reviews.length}',
                            ),
                          ),
                          if (MediaQuery.sizeOf(context).width < 760)
                            _nextButton(),
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => Navigator.pop(context),
                            child: const Text('Fechar'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    ),
  );
}

/// In-memory, account-scoped inbox cache. No notification content is persisted.
/// A different account or connection revision invalidates every snapshot.
class SocialInboxBadgeCache {
  (String, int, DateTime, bool)? _value;
  (String, int, Future<bool>)? _pending;
  (String, int, double)? _position;
  (
    String,
    int,
    DateTime,
    SocialInboxStatus,
    List<SocialNotice>,
    Map<String, bool>,
  )?
  _inbox;

  (SocialInboxStatus, List<SocialNotice>, Map<String, bool>)? readInbox(
    String user,
  ) {
    final value = _inbox;
    if (value == null ||
        value.$1 != user ||
        value.$2 != SocialConnections.revision ||
        DateTime.now().difference(value.$3) >= const Duration(seconds: 45)) {
      _inbox = null;
      return null;
    }
    return (value.$4, List.of(value.$5), Map.of(value.$6));
  }

  void storeInbox(
    String user,
    int revision,
    SocialInboxStatus status,
    List<SocialNotice> rows,
    Map<String, bool> following,
  ) {
    if (revision != SocialConnections.revision) return;
    _inbox = (
      user,
      revision,
      DateTime.now(),
      status,
      List.of(rows.take(SocialNotifications.pageSize)),
      Map.of(following),
    );
    store(user, revision, status.unread);
  }

  void invalidateInbox() {
    _inbox = null;
    _value = null;
  }

  double position(String user) {
    final value = _position;
    return value != null &&
            value.$1 == user &&
            value.$2 == SocialConnections.revision
        ? value.$3
        : 0;
  }

  void savePosition(String user, double offset) {
    _position = (user, SocialConnections.revision, offset);
  }

  Future<bool> resolve(
    String user,
    Future<bool> Function() load, {
    bool force = false,
  }) async {
    final revision = SocialConnections.revision;
    if (!force) {
      final cached = read(user);
      if (cached != null) return cached;
      final pending = _pending;
      if (pending != null && pending.$1 == user && pending.$2 == revision) {
        return pending.$3;
      }
    }
    final task = load();
    _pending = (user, revision, task);
    try {
      final value = await task;
      if (identical(_pending?.$3, task)) store(user, revision, value);
      return value;
    } finally {
      if (identical(_pending?.$3, task)) _pending = null;
    }
  }

  bool? read(String user) {
    final value = _value;
    if (value == null ||
        value.$1 != user ||
        value.$2 != SocialConnections.revision ||
        DateTime.now().difference(value.$3) >= const Duration(minutes: 1)) {
      _value = null;
      return null;
    }
    return value.$4;
  }

  void store(String user, int revision, bool unread) {
    if (revision == SocialConnections.revision) {
      _value = (user, revision, DateTime.now(), unread);
    }
  }

  void clear() {
    _value = null;
    _pending = null;
    _position = null;
    _inbox = null;
  }
}

class SocialInboxButton extends StatefulWidget {
  const SocialInboxButton({
    super.key,
    required this.user,
    this.onOpen,
    this.onOpenEpisode,
    this.badgeCache,
    this.activitiesCache,
    this.color,
    this.releaseInbox,
    this.refreshLocal,
    this.onOpenRelease,
    this.library = const [],
    this.autoSync,
    this.coverReviews,
    this.onChooseCover,
    this.onOpenCoverReview,
    this.onSearchReviewedBook,
    this.onPickCoverGallery,
    this.onRetryUnrecognizedCovers,
  });
  final Color? color;
  final SocialInboxBadgeCache? badgeCache;
  final SocialFeedCache? activitiesCache;
  final String? user;
  final SocialOpenWork? onOpen;
  final SocialOpenEpisode? onOpenEpisode;
  final ReleaseInbox? releaseInbox;
  final Future<void> Function()? refreshLocal;
  final Future<void> Function(String id)? onOpenRelease;
  final List<MediaEntry> library;
  final FriendsWorkAutoSync? autoSync;
  final BookCoverReviewQueue? coverReviews;
  final ChooseReviewedCover? onChooseCover;
  final Future<bool> Function(BookCoverReview)? onOpenCoverReview;
  final SearchReviewedBook? onSearchReviewedBook;
  final PickReviewedCover? onPickCoverGallery;
  final RetryUnrecognizedCovers? onRetryUnrecognizedCovers;
  @override
  State<SocialInboxButton> createState() => _SocialInboxButtonState();
}

class _SocialInboxButtonState extends State<SocialInboxButton>
    with WidgetsBindingObserver {
  bool _unread = false;
  bool _opening = false;
  int _generation = 0;
  DateTime? _lastCheck;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.releaseInbox?.addListener(_localChanged);
    widget.coverReviews?.addListener(_localChanged);
    _check();
  }

  void _localChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.releaseInbox?.removeListener(_localChanged);
    widget.coverReviews?.removeListener(_localChanged);
    _generation++;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        (_lastCheck == null ||
            DateTime.now().difference(_lastCheck!) >=
                const Duration(minutes: 1))) {
      _check();
    }
  }

  @override
  void didUpdateWidget(covariant SocialInboxButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.releaseInbox != widget.releaseInbox) {
      oldWidget.releaseInbox?.removeListener(_localChanged);
      widget.releaseInbox?.addListener(_localChanged);
    }
    if (oldWidget.coverReviews != widget.coverReviews) {
      oldWidget.coverReviews?.removeListener(_localChanged);
      widget.coverReviews?.addListener(_localChanged);
    }
    if (oldWidget.user != widget.user) {
      widget.badgeCache?.clear();
      _unread = false;
      _check();
    }
  }

  Future<void> _check({bool force = false}) async {
    final generation = ++_generation;
    final user = widget.user;
    if (user == null) {
      widget.badgeCache?.clear();
      return;
    }
    _lastCheck = DateTime.now();
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.requireAccount(expectedUser: user);
      if (!mounted || generation != _generation) return;
      Future<bool> load() async =>
          (await SocialNotifications(cloud).inboxStatus(user)).unread;
      final cache = widget.badgeCache;
      final unread = cache == null
          ? await load()
          : await cache.resolve(user, load, force: force);
      await cloud.requireAccount(expectedUser: user);
      if (mounted && generation == _generation) {
        setState(() => _unread = unread);
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        widget.badgeCache?.clear();
        setState(() => _unread = false);
      }
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Notificações',
    color: widget.color,
    icon: Badge(
      isLabelVisible:
          _unread ||
          (widget.releaseInbox?.unread ?? false) ||
          (widget.coverReviews?.hasVisibleNotices ?? false),
      child: const Icon(Icons.notifications_none_rounded),
    ),
    onPressed: _opening
        ? null
        : () async {
            if (_opening) return;
            setState(() => _opening = true);
            try {
              await widget.refreshLocal?.call();
              if (!context.mounted) return;
              await Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => SocialNotificationsPage(
                    user: widget.user,
                    selectUnreadOnOpen: true,
                    onOpen: widget.onOpen,
                    onOpenEpisode: widget.onOpenEpisode,
                    badgeCache: widget.badgeCache,
                    activitiesCache: widget.activitiesCache,
                    releaseInbox: widget.releaseInbox,
                    refreshLocal: widget.refreshLocal,
                    onOpenRelease: widget.onOpenRelease,
                    autoSync: widget.autoSync,
                    library: widget.library,
                    coverReviews: widget.coverReviews,
                    onChooseCover: widget.onChooseCover,
                    onOpenCoverReview: widget.onOpenCoverReview,
                    onSearchReviewedBook: widget.onSearchReviewedBook,
                    onPickCoverGallery: widget.onPickCoverGallery,
                    onRetryUnrecognizedCovers: widget.onRetryUnrecognizedCovers,
                  ),
                ),
              );
              if (mounted) await _check();
            } finally {
              if (mounted) setState(() => _opening = false);
            }
          },
  );
}

/// Home entry point: resolves the current session without retaining credentials.
class HomeSocialInboxButton extends StatefulWidget {
  const HomeSocialInboxButton({
    super.key,
    this.onOpen,
    this.onOpenEpisode,
    required this.onAccount,
    this.badgeCache,
    this.activitiesCache,
    this.releaseInbox,
    this.refreshLocal,
    this.onOpenRelease,
    this.library = const [],
    this.autoSync,
    this.coverReviews,
    this.onChooseCover,
    this.onOpenCoverReview,
    this.onSearchReviewedBook,
    this.onPickCoverGallery,
    this.onRetryUnrecognizedCovers,
  });
  final SocialOpenWork? onOpen;
  final SocialOpenEpisode? onOpenEpisode;
  final VoidCallback onAccount;
  final SocialInboxBadgeCache? badgeCache;
  final SocialFeedCache? activitiesCache;
  final ReleaseInbox? releaseInbox;
  final Future<void> Function()? refreshLocal;
  final Future<void> Function(String id)? onOpenRelease;
  final List<MediaEntry> library;
  final FriendsWorkAutoSync? autoSync;
  final BookCoverReviewQueue? coverReviews;
  final ChooseReviewedCover? onChooseCover;
  final Future<bool> Function(BookCoverReview)? onOpenCoverReview;
  final SearchReviewedBook? onSearchReviewedBook;
  final PickReviewedCover? onPickCoverGallery;
  final RetryUnrecognizedCovers? onRetryUnrecognizedCovers;

  @override
  State<HomeSocialInboxButton> createState() => _HomeSocialInboxButtonState();
}

class _HomeSocialInboxButtonState extends State<HomeSocialInboxButton> {
  late final Future<String?> _user = _readUser();

  Future<String?> _readUser() async {
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.readSession();
      return cloud.userId;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: _user,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return IconButton(
          tooltip: 'Notificações',
          color: Colors.white,
          onPressed: null,
          icon: Badge(
            isLabelVisible: widget.releaseInbox?.unread ?? false,
            child: const Icon(Icons.notifications_none_rounded),
          ),
        );
      }
      final user = snapshot.data;
      if (user != null || widget.releaseInbox != null) {
        return SocialInboxButton(
          user: user,
          onOpen: widget.onOpen,
          onOpenEpisode: widget.onOpenEpisode,
          badgeCache: widget.badgeCache,
          activitiesCache: widget.activitiesCache,
          color: Colors.white,
          releaseInbox: widget.releaseInbox,
          refreshLocal: widget.refreshLocal,
          onOpenRelease: widget.onOpenRelease,
          autoSync: widget.autoSync,
          library: widget.library,
          coverReviews: widget.coverReviews,
          onChooseCover: widget.onChooseCover,
          onOpenCoverReview: widget.onOpenCoverReview,
          onSearchReviewedBook: widget.onSearchReviewedBook,
          onPickCoverGallery: widget.onPickCoverGallery,
          onRetryUnrecognizedCovers: widget.onRetryUnrecognizedCovers,
        );
      }
      return IconButton(
        tooltip: 'Notificações sociais',
        color: Colors.white,
        onPressed: snapshot.connectionState == ConnectionState.done
            ? widget.onAccount
            : null,
        icon: const Icon(Icons.notifications_none_rounded),
      );
    },
  );
}

enum _InboxTab { releases, community, together }

enum InboxOpeningSection { notices, releases, activities }

/// Only evidence of unread, dated events can select a section.
InboxOpeningSection selectUnreadInboxSection({
  Iterable<DateTime> notices = const [],
  Iterable<DateTime> releases = const [],
  DateTime? digest,
}) {
  var section = InboxOpeningSection.notices;
  DateTime? newest;
  void consider(DateTime at, InboxOpeningSection candidate) {
    if (newest == null || at.isAfter(newest!)) {
      newest = at;
      section = candidate;
    }
  }

  for (final at in notices) {
    consider(at, InboxOpeningSection.notices);
  }
  for (final at in releases) {
    consider(at, InboxOpeningSection.releases);
  }
  if (digest != null) consider(digest, InboxOpeningSection.activities);
  return section;
}

class SocialNotificationsPage extends StatefulWidget {
  const SocialNotificationsPage({
    super.key,
    required this.user,
    this.initialPromotions = false,
    this.initialFriends = false,
    this.initialActivities = false,
    this.selectUnreadOnOpen = false,
    this.friendsFocus,
    this.friendsGroup,
    this.friendsService,
    this.settingsOnly = false,
    this.onOpen,
    this.onOpenEpisode,
    this.badgeCache,
    this.activitiesCache,
    this.releaseInbox,
    this.refreshLocal,
    this.onOpenRelease,
    this.library = const [],
    this.autoSync,
    this.coverReviews,
    this.onChooseCover,
    this.onOpenCoverReview,
    this.onSearchReviewedBook,
    this.onPickCoverGallery,
    this.onRetryUnrecognizedCovers,
  });
  final String? user;
  final bool initialPromotions;
  final bool initialFriends;
  final bool initialActivities;
  final bool selectUnreadOnOpen;
  final FriendsWorkReference? friendsFocus;

  /// Juntos group to open once loaded, from a tapped invitation.
  final String? friendsGroup;
  final FriendsWorkAccess? friendsService;
  final bool settingsOnly;
  final SocialOpenWork? onOpen;
  final SocialOpenEpisode? onOpenEpisode;
  final SocialInboxBadgeCache? badgeCache;
  final SocialFeedCache? activitiesCache;
  final ReleaseInbox? releaseInbox;
  final Future<void> Function()? refreshLocal;
  final Future<void> Function(String id)? onOpenRelease;
  final List<MediaEntry> library;
  final FriendsWorkAutoSync? autoSync;
  final BookCoverReviewQueue? coverReviews;
  final ChooseReviewedCover? onChooseCover;
  final Future<bool> Function(BookCoverReview)? onOpenCoverReview;
  final SearchReviewedBook? onSearchReviewedBook;
  final PickReviewedCover? onPickCoverGallery;
  final RetryUnrecognizedCovers? onRetryUnrecognizedCovers;
  @override
  State<SocialNotificationsPage> createState() =>
      _SocialNotificationsPageState();
}

class _SocialNotificationsPageState extends State<SocialNotificationsPage>
    with WidgetsBindingObserver {
  String get _user => _routeUser!;
  late final String? _localScope;
  late final String? _routeUser;
  bool _routeInvalidated = false;
  bool get _routeStillCurrent =>
      mounted &&
      !_routeInvalidated &&
      widget.user == _routeUser &&
      MiauCloud.localAccountRevision.value == _friendsRevision &&
      widget.releaseInbox?.scope == _localScope;
  List<ReleaseNotice> get _local => widget.releaseInbox?.scope == _localScope
      ? widget.releaseInbox?.notices ?? const []
      : const [];
  List<EpisodeRelease> get _upcoming =>
      widget.releaseInbox?.scope == _localScope
      ? widget.releaseInbox?.upcoming() ?? const []
      : const [];
  final _client = http.Client();
  late final _service = SocialNotifications(MiauCloud(_client));
  late final _connections = SocialConnections(MiauCloud(_client));
  final _rows = <SocialNotice>[];
  final _friendRequests = <FriendRequestNotice>[];
  final _resolvingFriends = <String>{};
  bool _friendBusy = false, _friendMore = false;
  String? _friendError;
  final _scroll = ScrollController();
  bool _restorePosition = true;
  bool get _showPreferences => widget.settingsOnly;
  late bool _selectOnOpen =
      widget.selectUnreadOnOpen &&
      !widget.settingsOnly &&
      !widget.initialPromotions &&
      !widget.initialFriends &&
      !widget.initialActivities &&
      widget.friendsFocus == null &&
      widget.friendsGroup == null;
  late _InboxTab _tab =
      widget.initialFriends ||
          widget.friendsFocus != null ||
          widget.friendsGroup != null
      ? _InboxTab.together
      : widget.initialPromotions || (widget.user == null && !_selectOnOpen)
      ? _InboxTab.releases
      : _InboxTab.community;
  bool get _communityTab => _tab == _InboxTab.community;
  late bool _activities = widget.initialActivities;
  bool get _activitiesVisible =>
      !widget.settingsOnly && _communityTab && _activities;
  late bool _visitedActivities = _activitiesVisible;
  bool get _togetherTab => _tab == _InboxTab.together;
  late bool _visitedTogether = _togetherTab;
  late FriendsWorkReference? _friendsFocus = widget.friendsFocus;
  late String? _friendsGroup = widget.friendsGroup;
  late final _friendsService =
      widget.friendsService ?? FriendsWorkService(MiauCloud(_client));
  late final _contributions = FriendsContributions(MiauCloud(_client));
  final _friendsRevision = MiauCloud.localAccountRevision.value;
  bool _communityStarted = false;
  late bool _promotionsTab = priceAlertsEnabled && widget.initialPromotions;
  bool _pricesBusy = false, _pricesLoaded = false;
  String? _pricesError;
  List<PriceNotice> _priceNotices = const [];
  late final _priceAlerts = PriceAlerts(MiauCloud(_client));
  final _following = <String, bool>{};
  bool? _enabled, _weeklyEnabled;
  WeeklyDigestNotice? _digest;
  bool _pushConfigured = false, _pushActive = false, _pushBusy = false;
  bool _pushChecked = false;
  bool _pushWanted = false;
  int _pushReadGeneration = 0;
  AndroidPushResult? _pushProblem;
  bool _busy = false, _more = false;
  int _offset = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_promotionsTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadPrices();
      });
    }
    WidgetsBinding.instance.addObserver(this);
    // Capture the library scope at route entry, not after an account change.
    _localScope = widget.releaseInbox?.scope;
    _routeUser = widget.user;
    widget.releaseInbox?.addListener(_localChanged);
    widget.coverReviews?.addListener(_localChanged);
    if (widget.user == null) _selectOpeningSection();
    if (widget.user != null) {
      if (widget.settingsOnly) {
        _load();
      } else if (!_togetherTab && !_activitiesVisible) {
        _startCommunity();
      }
      _readPush();
    }
  }

  void _startCommunity() {
    if (!_routeStillCurrent || _communityStarted || _routeUser == null) return;
    _communityStarted = true;
    _restoreInbox();
  }

  void _selectOpeningSection() {
    if (!_selectOnOpen) return;
    _selectOnOpen = false;
    if (!_routeStillCurrent) return;
    final queue = widget.coverReviews;
    final section = selectUnreadInboxSection(
      notices: [
        for (final row in _rows)
          if (!row.seen) row.at,
        if (queue != null)
          for (final kind in BookCoverNoticeKind.values)
            if (queue.isNoticeVisible(kind) && queue.noticeAt(kind) != null)
              queue.noticeAt(kind)!,
      ],
      releases: [
        for (final notice in _local)
          if (!notice.seen) notice.release.at,
      ],
      digest: _digest?.seen == false ? _digest!.at : null,
    );
    _tab = section == InboxOpeningSection.releases
        ? _InboxTab.releases
        : _InboxTab.community;
    _activities = section == InboxOpeningSection.activities;
    if (_activities) _visitedActivities = true;
    _restorePosition = false;
  }

  @override
  void didUpdateWidget(covariant SocialNotificationsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user != widget.user) {
      _selectOnOpen = false;
      _routeInvalidated = true;
    }
  }

  void _selectTab(_InboxTab tab) {
    _selectOnOpen = false;
    setState(() {
      _tab = tab;
      _promotionsTab = false;
      if (tab == _InboxTab.together) _visitedTogether = true;
    });
    if (_communityTab && !_activities) _startCommunity();
  }

  Widget _tabLabel(String label) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(label, maxLines: 1, softWrap: false),
  );

  Widget _tabs() => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
    child: Row(
      children: [
        Expanded(
          child: SegmentedButton<_InboxTab>(
            segments: [
              ButtonSegment(
                value: _InboxTab.releases,
                label: _tabLabel('Lançamentos'),
              ),
              ButtonSegment(
                value: _InboxTab.community,
                label: _tabLabel('Comunidade'),
              ),
              ButtonSegment(
                value: _InboxTab.together,
                label: _tabLabel('Juntos'),
              ),
            ],
            selected: {_tab},
            showSelectedIcon: false,
            onSelectionChanged: (value) => _selectTab(value.single),
          ),
        ),
      ],
    ),
  );

  Widget _communitySections() => Padding(
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
    child: Row(
      children: [
        Expanded(
          child: SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: _tabLabel('Avisos')),
              ButtonSegment(
                value: true,
                label: _tabLabel('Atividades dos amigos'),
              ),
            ],
            selected: {_activities},
            showSelectedIcon: false,
            onSelectionChanged: (value) {
              _selectOnOpen = false;
              setState(() {
                _activities = value.single;
                if (_activities) _visitedActivities = true;
              });
              if (!_activities) _startCommunity();
            },
          ),
        ),
      ],
    ),
  );

  Widget _activitiesPanel() {
    final user = widget.user;
    if (user == null) {
      return const Center(
        child: Text(
          'Entre na Conta Miau para acompanhar as atividades dos seus amigos.',
        ),
      );
    }
    return ValueListenableBuilder<int>(
      valueListenable: MiauCloud.localAccountRevision,
      builder: (context, revision, child) {
        if (revision != _friendsRevision) {
          return const Center(
            child: Text('A Conta Miau mudou. Reabra as notificações.'),
          );
        }
        return SocialFeedPage(
          user: user,
          onOpen: widget.onOpen,
          onOpenEpisode: widget.onOpenEpisode,
          library: widget.library,
          embedded: true,
          hideActivityConversation: true,
          cache: widget.activitiesCache,
        );
      },
    );
  }

  Widget _together() {
    if (widget.user == null) {
      return const Center(child: Text('Entre na Conta Miau para usar Juntos.'));
    }
    return ValueListenableBuilder<int>(
      valueListenable: MiauCloud.localAccountRevision,
      builder: (context, revision, child) {
        if (revision != _friendsRevision) {
          return const Center(
            child: Text('A Conta Miau mudou. Reabra as notificações.'),
          );
        }
        return FriendsWorkPanel(
          key: ValueKey(_friendsFocus?.key),
          service: _friendsService,
          user: _user,
          autoSync: widget.autoSync,
          library: widget.library,
          focus: _friendsFocus,
          openGroup: _friendsGroup,
          onOpenWork: widget.onOpen,
          loadContributions: widget.friendsService == null
              ? _contributions.list
              : null,
          openContribution: (context, work, target) =>
              _contributions.open(context, _user, work, target),
          onFocus: (next) => setState(() {
            _friendsFocus = next;
            _friendsGroup = null; // Going back must not open it again.
          }),
        );
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_routeStillCurrent &&
        state == AppLifecycleState.resumed &&
        !_pushBusy &&
        _routeUser != null) {
      _readPush();
    }
  }

  void _localChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.releaseInbox?.removeListener(_localChanged);
    widget.coverReviews?.removeListener(_localChanged);
    if (_routeStillCurrent &&
        _routeUser != null &&
        _enabled != null &&
        _scroll.hasClients) {
      widget.badgeCache?.savePosition(_user, _scroll.offset);
    }
    _scroll.dispose();
    _client.close();
    super.dispose();
  }

  String _message(Object error) =>
      error is CloudFailure ? error.message : AppFailure.describe(error);

  Future<void> _restoreInbox() async {
    if (!_routeStillCurrent) return;
    try {
      await MiauCloud(_client).requireAccount(expectedUser: _user);
      if (!_routeStillCurrent) return;
      final cached = widget.badgeCache?.readInbox(_user);
      if (cached == null) {
        await _load();
        return;
      }
      final (status, rows, following) = cached;
      setState(() {
        _enabled = status.socialEnabled;
        _weeklyEnabled = status.weeklyEnabled;
        _digest = status.digest;
        _rows.addAll(rows);
        _following.addAll(following);
        _offset = rows.length;
        _more = rows.length == SocialNotifications.pageSize;
        _selectOpeningSection();
      });
      _restoreScroll();
      await _loadFriendRequests();
    } catch (_) {
      if (_routeStillCurrent) await _load();
    }
  }

  void _restoreScroll() {
    if (!_restorePosition) return;
    _restorePosition = false;
    final position = widget.badgeCache?.position(_user) ?? 0.0;
    if (position <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_routeStillCurrent || !_scroll.hasClients) return;
      _scroll.jumpTo(
        position.clamp(0.0, _scroll.position.maxScrollExtent).toDouble(),
      );
    });
  }

  void _invalidateInbox() {
    if (_routeStillCurrent) widget.badgeCache?.invalidateInbox();
  }

  Future<void> _loadFriendRequests({bool append = false}) async {
    if (!_routeStillCurrent) return;
    if (_friendBusy || widget.user == null || _showPreferences) return;
    final user = _user;
    setState(() {
      _friendBusy = true;
      _friendError = null;
    });
    try {
      final rows = await _service.friendRequests(
        user,
        offset: append ? _friendRequests.length : 0,
      );
      if (!_routeStillCurrent || widget.user != user) return;
      setState(() {
        if (!append) _friendRequests.clear();
        for (final row in rows) {
          if (!_friendRequests.any((r) => r.id == row.id)) {
            _friendRequests.add(row);
          }
        }
        _friendMore = rows.length == SocialNotifications.friendRequestPageSize;
      });
    } catch (error) {
      if (!_routeStillCurrent || widget.user != user) return;
      setState(() {
        _friendRequests.clear();
        _friendMore = false;
        _friendError = _message(error);
      });
    } finally {
      if (_routeStillCurrent) setState(() => _friendBusy = false);
    }
  }

  Future<void> _resolveFriend(FriendRequestNotice request, bool accept) async {
    if (!_routeStillCurrent) return;
    _selectOnOpen = false;
    if (_friendBusy || _resolvingFriends.isNotEmpty) return;
    final user = _user;
    setState(() => _resolvingFriends.add(request.id));
    try {
      await _service.resolveFriendRequest(user, request, accept: accept);
      if (!_routeStillCurrent || widget.user != user) return;
      setState(() => _friendRequests.removeWhere((r) => r.id == request.id));
      _invalidateInbox();
      await _loadFriendRequests();
    } catch (error) {
      if (!_routeStillCurrent || widget.user != user) return;
      setState(() => _friendError = _message(error));
    } finally {
      if (_routeStillCurrent) {
        setState(() => _resolvingFriends.remove(request.id));
      }
    }
  }

  Future<void> _load({bool append = false}) async {
    if (!_routeStillCurrent) return;
    if (_busy || widget.user == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final revision = SocialConnections.revision;
    final friends = append ? Future<void>.value() : _loadFriendRequests();
    try {
      final status = append && _enabled != null
          ? SocialInboxStatus(
              socialEnabled: _enabled!,
              unread: _rows.any((r) => !r.seen),
              weeklyEnabled: _weeklyEnabled,
              digest: _digest,
            )
          : await _service.inboxStatus(_user);
      if (!_routeStillCurrent) return;
      final enabled = status.socialEnabled;
      if (widget.settingsOnly) {
        if (_routeStillCurrent) {
          setState(() {
            _enabled = enabled;
            _weeklyEnabled = status.weeklyEnabled;
          });
        }
        return;
      }
      final data = enabled
          ? await _service.list(_user, offset: append ? _offset : 0)
          : <SocialNotice>[];
      if (!_routeStillCurrent) return;
      final following = await _connections.followingStatusForIds(
        data.where((row) => row.kind <= 1).map((row) => row.actor),
        expectedUser: _user,
      );
      if (!_routeStillCurrent) return;
      setState(() {
        if (!append) {
          _rows.clear();
          _following.clear();
          _offset = 0;
        }
        _following.addAll(following);
        _enabled = enabled;
        _weeklyEnabled = status.weeklyEnabled;
        _digest = status.digest;
        _offset += data.length;
        _more = data.length == SocialNotifications.pageSize;
        for (final row in data) {
          if (!_rows.any((r) => r.id == row.id)) _rows.add(row);
        }
        if (!append) _selectOpeningSection();
      });
      if (!append) {
        widget.badgeCache?.storeInbox(
          _user,
          revision,
          status,
          _rows,
          _following,
        );
      }
      _restoreScroll();
    } catch (error) {
      if (_routeStillCurrent) {
        setState(() {
          _invalidateInbox();
          _error = _message(error);
          _rows.clear();
          _enabled = null;
          _weeklyEnabled = null;
          _digest = null;
          _more = false;
          _selectOpeningSection();
        });
      }
    } finally {
      await friends;
      if (_routeStillCurrent) setState(() => _busy = false);
    }
  }

  Future<void> _change(Future<void> Function() action) async {
    if (!_routeStillCurrent) return;
    _selectOnOpen = false;
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      _invalidateInbox();
      if (!_routeStillCurrent) return;
      setState(() => _busy = false);
      await _load();
    } catch (error) {
      if (_routeStillCurrent) {
        setState(() {
          _busy = false;
          _error = _message(error);
        });
      }
    }
  }

  Future<void> _followBack(SocialNotice row) async {
    if (!_routeStillCurrent) return;
    final status = await _connections.followingStatusForIds([
      row.actor,
    ], expectedUser: _user);
    if (!_routeStillCurrent) return;
    if (!status.containsKey(row.actor)) {
      await _connections.follow(row.actor, expectedUser: _user);
    }
  }

  Future<void> _accept(SocialNotice row) => _change(() async {
    await _connections.accept(row.actor, expectedUser: _user);
    if (!mounted || !_routeStillCurrent || _following.containsKey(row.actor)) {
      return;
    }
    final followBack = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Solicitação aceita'),
        content: Text('Deseja seguir @${row.username} de volta?'),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Agora não'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Seguir de volta'),
          ),
        ],
      ),
    );
    if (_routeStillCurrent && followBack == true) await _followBack(row);
  });

  Widget _followActions(SocialNotice row) {
    final status = _following[row.actor];
    if (row.kind == 0) {
      return MiauAcceptDecline(
        onAccept: _busy ? null : () => _accept(row),
        onDecline: _busy
            ? null
            : () => _change(
                () => _connections.remove(
                  row.actor,
                  expectedUser: _user,
                  incoming: true,
                ),
              ),
      );
    }
    return Wrap(
      children: [
        FilledButton.tonal(
          onPressed: _busy || status != null
              ? null
              : () => _change(() async {
                  await _followBack(row);
                  if (!_routeStillCurrent) return;
                  await _service.mark(_user, row.id);
                  _invalidateInbox();
                }),
          child: Text(
            status == true
                ? 'Seguindo'
                : status == false
                ? 'Solicitado'
                : 'Seguir de volta',
          ),
        ),
      ],
    );
  }

  Future<void> _markRead(SocialNotice row) async {
    if (!_routeStillCurrent) return;
    if (!row.seen) {
      await _service.mark(_user, row.id);
    } else {
      await MiauCloud(_client).requireAccount(expectedUser: _user);
    }
    if (!_routeStillCurrent) return;
    setState(() {
      final index = _rows.indexWhere((notice) => notice.id == row.id);
      if (index >= 0) _rows[index] = _rows[index].asSeen();
    });
  }

  Future<void> _open(SocialNotice row) async {
    if (!_routeStillCurrent) return;
    _selectOnOpen = false;
    if (_busy) return;
    setState(() => _busy = true);
    final revision = SocialConnections.revision;
    var revalidate = false;
    try {
      if (row.kind <= 2) {
        await _markRead(row);
        if (!mounted || !_routeStillCurrent) return;
        if (row.kind == 0) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => SocialConnectionsPage(
                expectedUser: _user,
                onOpen: widget.onOpen,
                openRequests: true,
              ),
            ),
          );
        } else {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => VisitorSocialProfilePage(
                profileId: row.actor,
                expectedUser: _user,
                onOpen: widget.onOpen,
              ),
            ),
          );
        }
      } else {
        final allowed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Revelar conversa?'),
            content: const Text('A conversa pode conter spoilers.'),
            actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Revelar'),
              ),
            ],
          ),
        );
        if (!_routeStillCurrent || allowed != true) return;
        if (row.post != null) {
          if (!await _service.visible(_user, row)) {
            throw const CloudFailure('A publicação não está mais disponível.');
          }
          if (!_routeStillCurrent) return;
          final posts = CommunityPosts(MiauCloud(_client));
          final post = await posts.readById(row.post!, user: _user);
          if (!_routeStillCurrent) return;
          if (post == null) {
            throw const CloudFailure('A publicação não está mais disponível.');
          }
          await _markRead(row);
          if (!mounted || !_routeStillCurrent) return;
          revalidate = true;
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => CommunityRepliesPage(
                post: post,
                service: posts,
                user: _user,
                showPost: true,
              ),
            ),
          );
          return;
        }
        final target = await _service.target(_user, row);
        if (!_routeStillCurrent) return;
        if (target == null) {
          throw const CloudFailure('A publicação não está mais disponível.');
        }
        await _markRead(row);
        if (!mounted || !_routeStillCurrent) return;
        revalidate = true;
        await showDialog<void>(
          context: context,
          builder: (_) => SocialReviewThreadDialog.fromNotice(
            root: target.root,
            author: target.author,
            handle: target.handle,
            user: _user,
            activity: target.activity,
            focus: target.focus,
            contextLabel: target.contextLabel,
          ),
        );
      }
    } catch (error) {
      revalidate = true;
      if (mounted && _routeStillCurrent) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_message(error))));
      }
    } finally {
      if (_routeStillCurrent) {
        setState(() => _busy = false);
        if (revalidate || revision != SocialConnections.revision) {
          _invalidateInbox();
          await _load();
        }
      }
    }
  }

  Future<void> _readPush({AndroidPushResult? failure}) async {
    if (!_routeStillCurrent) return;
    if (!isAndroidNative) return;
    final generation = ++_pushReadGeneration;
    final state = await AndroidSocialPush.state(user: _routeUser);
    if (!_routeStillCurrent || generation != _pushReadGeneration) return;
    setState(() {
      _pushChecked = true;
      _pushConfigured = state.isEmpty || state['configured'] == true;
      _pushActive = AndroidSocialPush.isRegistered(state, _routeUser);
      _pushWanted = state['wanted'] == true;
      _pushProblem =
          failure ??
          (state.isEmpty
              ? AndroidPushResult.binding
              : !_pushConfigured
              ? AndroidPushResult.configuration
              : state['allowed'] != true
              ? AndroidPushResult.permission
              : state['channelAllowed'] == false
              ? AndroidPushResult.channel
              : null);
    });
  }

  Future<void> _openPushSettings() async {
    try {
      await AndroidSocialPush.openSettings();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Abra as configurações de notificações do Android.'),
          ),
        );
      }
    }
  }

  Future<void> _togglePush(bool enabled) async {
    if (!_routeStillCurrent) return;
    if (_pushBusy || widget.user == null) return;
    setState(() => _pushBusy = true);
    AndroidPushResult? failure;
    try {
      if (enabled) {
        final result = await AndroidSocialPush.syncDetailed(
          enable: true,
          expectedUser: _routeUser,
        );
        if (!result.success) {
          failure = result;
        }
      } else {
        final cloud = MiauCloud(_client);
        await AndroidSocialPush.disable(cloud, _user);
      }
    } catch (_) {
      failure = AndroidPushResult.binding;
    } finally {
      await _readPush(failure: failure);
      if (_routeStillCurrent) {
        setState(() => _pushBusy = false);
      }
    }
  }

  Future<void> _markAll() async {
    if (!_routeStillCurrent) return;
    _selectOnOpen = false;
    final scope = _localScope;
    if (scope != null) {
      await widget.releaseInbox?.markAll(expectedScope: scope);
    }
    if (_routeStillCurrent && (_enabled == true || _digest?.seen == false)) {
      if (_busy) return;
      setState(() => _busy = true);
      try {
        if (_enabled == true) {
          await _service.markAll(_user);
          _invalidateInbox();
          if (!_routeStillCurrent) return;
          setState(() {
            for (var i = 0; i < _rows.length; i++) {
              _rows[i] = _rows[i].asSeen();
            }
          });
        }
        final digest = _digest;
        if (digest != null && !digest.seen) {
          await _service.markDigest(_user, id: digest.id);
          _invalidateInbox();
          if (!_routeStillCurrent) return;
          setState(() {
            _digest = WeeklyDigestNotice(digest.id, digest.at, true);
          });
        }
      } catch (error) {
        if (_routeStillCurrent) setState(() => _error = _message(error));
      } finally {
        if (_routeStillCurrent) setState(() => _busy = false);
      }
    }
  }

  Future<void> _openDigest() async {
    if (!_routeStillCurrent) return;
    _selectOnOpen = false;
    if (_busy || widget.user == null) return;
    final digest = _digest;
    if (digest == null) return;
    setState(() => _busy = true);
    try {
      if (!digest.seen) {
        await _service.markDigest(_user, id: digest.id);
      } else {
        await MiauCloud(_client).requireAccount(expectedUser: _user);
      }
      if (!_routeStillCurrent) return;
      setState(() {
        _digest = WeeklyDigestNotice(digest.id, digest.at, true);
        _tab = _InboxTab.community;
        _promotionsTab = false;
        _activities = true;
        _visitedActivities = true;
      });
    } catch (error) {
      if (mounted && _routeStillCurrent) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_message(error))));
      }
    } finally {
      if (_routeStillCurrent) {
        setState(() => _busy = false);
      }
    }
  }

  DateTime? _lastGestureRefresh;
  bool _refreshing = false;

  Future<void> _loadPrices() async {
    if (!_routeStillCurrent) return;
    if (!priceAlertsEnabled || widget.user == null || _pricesBusy) return;
    setState(() {
      _pricesBusy = true;
      _pricesError = null;
    });
    try {
      final rows = await _priceAlerts.inbox(_user);
      if (_routeStillCurrent) {
        setState(() {
          _priceNotices = rows;
          _pricesLoaded = true;
        });
      }
    } catch (_) {
      if (_routeStillCurrent) {
        setState(() {
          _priceNotices = const [];
          _pricesLoaded = false;
          _pricesError = 'Não foi possível carregar os alertas de preço.';
        });
      }
    } finally {
      if (_routeStillCurrent) setState(() => _pricesBusy = false);
    }
  }

  Future<void> _readPrices({PriceNotice? notice}) async {
    if (!_routeStillCurrent) return;
    if (_pricesBusy || widget.user == null) return;
    setState(() => _pricesBusy = true);
    try {
      await _priceAlerts.mark(_user, id: notice?.id);
      if (!_routeStillCurrent) return;
      setState(() {
        _priceNotices = [
          for (final row in _priceNotices)
            if (notice == null || notice.id == row.id)
              PriceNotice(
                id: row.id,
                appId: row.appId,
                current: row.current,
                regular: row.regular,
                discount: row.discount,
                at: row.at,
                seen: true,
                expiry: row.expiry,
              )
            else
              row,
        ];
      });
      if (notice != null) {
        final entry = widget.library
            .where(
              (item) =>
                  steamPriceAppId(item) == notice.appId &&
                  item.status == MediaStatus.planned,
            )
            .firstOrNull;
        if (entry != null) await widget.onOpen?.call(entry);
      }
    } catch (_) {
      if (_routeStillCurrent) {
        setState(() {
          _priceNotices = const [];
          _pricesLoaded = false;
          _pricesError = 'Não foi possível confirmar o alerta.';
        });
      }
    } finally {
      if (_routeStillCurrent) setState(() => _pricesBusy = false);
    }
  }

  Future<void> _refreshAll() async {
    if (!_routeStillCurrent) return;
    _selectOnOpen = false;
    if (_busy || _refreshing) return;
    final now = DateTime.now();
    final last = _lastGestureRefresh;
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _refreshing = true;
    _lastGestureRefresh = now;
    try {
      if (_promotionsTab) {
        await _loadPrices();
        return;
      }
      await widget.refreshLocal?.call();
      if (_routeStillCurrent && _routeUser != null) await _load();
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _openLocal(ReleaseNotice notice) async {
    if (!_routeStillCurrent) return;
    _selectOnOpen = false;
    final scope = _localScope;
    if (scope == null || widget.releaseInbox?.scope != scope) return;
    await widget.releaseInbox?.mark(notice.id, expectedScope: scope);
    if (_routeStillCurrent && widget.releaseInbox?.scope == scope) {
      await widget.onOpenRelease?.call(notice.release.entryId);
    }
  }

  String _releaseDate(EpisodeRelease release) {
    final d = release.at.toLocal();
    final date =
        '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    if (!release.exactTime) return date;
    return '$date · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  String _date(DateTime date) {
    final d = date.toLocal();
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: MiauCloud.localAccountRevision,
    builder: (context, revision, _) {
      if (!_routeStillCurrent || revision != _friendsRevision) {
        return Scaffold(
          appBar: AppBar(title: const Text('Notificações')),
          body: const Center(
            child: Text('A Conta Miau mudou. Reabra as notificações.'),
          ),
        );
      }
      return _buildInbox(context);
    },
  );

  Widget _buildInbox(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.settingsOnly ? 'Ajustes de notificações' : 'Notificações',
      ),
      actions: [
        if (!widget.settingsOnly && !_togetherTab && !_activitiesVisible)
          IconButton(
            tooltip: 'Marcar todas como lidas',
            onPressed: _promotionsTab
                ? (_pricesBusy || !_priceNotices.any((row) => !row.seen)
                      ? null
                      : () => _readPrices())
                : _busy ||
                      (_enabled != true &&
                          _digest?.seen != false &&
                          !_local.any((n) => !n.seen))
                ? null
                : _markAll,
            icon: const Icon(Icons.done_all_rounded),
          ),
      ],
    ),
    body: Column(
      children: [
        if (!widget.settingsOnly) _tabs(),
        if (!widget.settingsOnly && _communityTab) _communitySections(),
        Expanded(
          child: IndexedStack(
            index: _togetherTab
                ? 1
                : _activitiesVisible
                ? 2
                : 0,
            sizing: StackFit.expand,
            children: [
              ExcludeFocus(
                excluding: _togetherTab || _activitiesVisible,
                child: Listener(
                  onPointerDown: (_) => _selectOnOpen = false,
                  child: _notificationList(context),
                ),
              ),
              ExcludeFocus(
                excluding: !_togetherTab,
                child: _visitedTogether ? _together() : const SizedBox.shrink(),
              ),
              ExcludeFocus(
                excluding: !_activitiesVisible,
                child: _visitedActivities
                    ? _activitiesPanel()
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Future<void> _openCoverReviewList({
    required bool updated,
    bool unrecognized = false,
  }) async {
    if (!_routeStillCurrent) return;
    _selectOnOpen = false;
    final queue = widget.coverReviews;
    if (queue == null) return;
    final revision = MiauCloud.localAccountRevision.value;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BookCoverReviewListPage(
          queue: queue,
          updated: updated,
          unrecognized: unrecognized,
          revision: revision,
          choose: widget.onChooseCover,
          openManual: widget.onOpenCoverReview,
          search: widget.onSearchReviewedBook,
          pickGallery: widget.onPickCoverGallery,
          retryUnrecognized: widget.onRetryUnrecognizedCovers,
        ),
      ),
    );
  }

  List<({DateTime at, Widget widget})> _coverNoticeItems() {
    final queue = widget.coverReviews;
    if (queue == null || !queue.hasVisibleNotices) return const [];
    final items = <({DateTime at, Widget widget})>[];
    void addNotice(
      BookCoverNoticeKind kind, {
      required IconData icon,
      required String title,
      required int count,
      required VoidCallback onTap,
    }) {
      if (!queue.isNoticeVisible(kind)) return;
      final at = queue.noticeAt(kind) ?? DateTime.fromMillisecondsSinceEpoch(0);
      final countLabel = '$count ${count == 1 ? 'livro' : 'livros'}';
      final subtitle = queue.noticeAt(kind) == null
          ? countLabel
          : '$countLabel · ${_date(at)}';
      items.add((
        at: at,
        widget: MiauNotificationRow(
          key: ValueKey('cover-notice:${kind.name}'),
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: IconButton(
            tooltip: 'Dispensar $title',
            icon: const Icon(Icons.close_rounded),
            onPressed: () {
              if (!_routeStillCurrent) return;
              _selectOnOpen = false;
              queue.dismissNotice(kind);
            },
          ),
          onTap: onTap,
        ),
      ));
    }

    addNotice(
      BookCoverNoticeKind.updated,
      icon: Icons.check_circle_outline_rounded,
      title: 'Capas atualizadas',
      count: queue.updated.length,
      onTap: () => _openCoverReviewList(updated: true),
    );
    addNotice(
      BookCoverNoticeKind.unrecognized,
      icon: Icons.image_not_supported_outlined,
      title: 'Capas sem reconhecimento',
      count: queue.unrecognized.length,
      onTap: () => _openCoverReviewList(updated: false, unrecognized: true),
    );
    addNotice(
      BookCoverNoticeKind.ambiguous,
      icon: Icons.image_search_rounded,
      title: 'Capas para revisar',
      count: queue.ambiguous.length,
      onTap: () => _openCoverReviewList(updated: false),
    );
    items.sort((a, b) => b.at.compareTo(a.at));
    return items;
  }

  Widget _socialNoticeRow(SocialNotice row) => MiauNotificationRow(
    key: ValueKey(row.id),
    leading: SocialAvatar(index: row.avatar, photoPng: row.photoPng),
    title: Text(
      '@${row.username} ${row.label}',
      style: TextStyle(
        fontWeight: row.seen ? FontWeight.normal : FontWeight.bold,
      ),
    ),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Text(_date(row.at)), if (row.kind <= 1) _followActions(row)],
    ),
    unread: !row.seen,
    onTap: _busy ? null : () => _open(row),
  );

  Widget _friendRequestRow(FriendRequestNotice request) => MiauNotificationRow(
    key: ValueKey('friend:${request.id}'),
    leading: const Icon(Icons.person_add_alt_1_rounded),
    title: Text('${request.name} quer ser seu amigo(a)'),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_date(request.at)),
        MiauAcceptDecline(
          onAccept: _friendBusy || _resolvingFriends.isNotEmpty
              ? null
              : () => _resolveFriend(request, true),
          onDecline: _friendBusy || _resolvingFriends.isNotEmpty
              ? null
              : () => _resolveFriend(request, false),
        ),
      ],
    ),
  );

  Widget _digestRow(WeeklyDigestNotice digest) => MiauNotificationRow(
    key: ValueKey('weekly:${digest.id}'),
    leading: const Icon(Icons.dynamic_feed_rounded),
    title: Text(
      'Miau! Tem novidades de quem você segue.',
      style: TextStyle(
        fontWeight: digest.seen ? FontWeight.normal : FontWeight.bold,
      ),
    ),
    subtitle: Text('Veja as atividades · ${_date(digest.at)}'),
    unread: !digest.seen,
    onTap: _busy ? null : _openDigest,
  );

  Widget _noticeGroupTitle(BuildContext context, String title, int count) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Text(
          count == 0 ? title : '$title ($count)',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      );

  List<Widget> _groupedCommunityNotices(BuildContext context) {
    final friends = <({DateTime at, int order, Widget widget})>[];
    final other = <({DateTime at, int order, Widget widget})>[];
    var seq = 0;
    for (final request in _friendRequests) {
      friends.add((
        at: request.at,
        order: seq++,
        widget: _friendRequestRow(request),
      ));
    }
    final digest = _digest;
    if (digest != null) {
      friends.add((at: digest.at, order: seq++, widget: _digestRow(digest)));
    }
    for (final row in _rows) {
      (row.kind <= 2 ? friends : other).add((
        at: row.at,
        order: seq++,
        widget: _socialNoticeRow(row),
      ));
    }
    void sort(List<({DateTime at, int order, Widget widget})> items) {
      items.sort((a, b) {
        final cmp = b.at.compareTo(a.at);
        return cmp != 0 ? cmp : a.order.compareTo(b.order);
      });
    }

    sort(friends);
    sort(other);
    final covers = _coverNoticeItems();
    DateTime? newestCover;
    final queue = widget.coverReviews;
    if (queue != null) {
      for (final kind in BookCoverNoticeKind.values) {
        final at = queue.isNoticeVisible(kind) ? queue.noticeAt(kind) : null;
        if (at != null && (newestCover == null || at.isAfter(newestCover))) {
          newestCover = at;
        }
      }
    }
    final groups = <({DateTime? at, int order, List<Widget> rows})>[
      if (covers.isNotEmpty)
        (
          at: newestCover,
          order: 0,
          rows: [
            _noticeGroupTitle(
              context,
              'Busca de capas e correspondências',
              covers.length,
            ),
            for (final cover in covers) cover.widget,
          ],
        ),
      if (friends.isNotEmpty || _friendError != null || _friendMore)
        (
          at: friends.isEmpty ? null : friends.first.at,
          order: 1,
          rows: [
            _noticeGroupTitle(context, 'Amigos', friends.length),
            for (final item in friends) item.widget,
            if (_friendError != null)
              ListTile(
                title: Text(_friendError!),
                trailing: TextButton(
                  onPressed: _friendBusy ? null : () => _loadFriendRequests(),
                  child: const Text('Tentar novamente'),
                ),
              ),
            if (_friendMore)
              TextButton(
                onPressed: _friendBusy || _resolvingFriends.isNotEmpty
                    ? null
                    : () => _loadFriendRequests(append: true),
                child: const Text('Mais pedidos'),
              ),
          ],
        ),
      if (other.isNotEmpty)
        (
          at: other.first.at,
          order: 2,
          rows: [
            _noticeGroupTitle(context, 'Outros avisos', other.length),
            for (final item in other) item.widget,
          ],
        ),
    ];
    groups.sort((a, b) {
      final left = a.at, right = b.at;
      if (left != null && right != null) {
        final cmp = right.compareTo(left);
        if (cmp != 0) return cmp;
      } else if (left != null) {
        return -1;
      } else if (right != null) {
        return 1;
      }
      return a.order.compareTo(b.order);
    });
    return [for (final group in groups) ...group.rows];
  }

  Widget _notificationList(BuildContext context) => RefreshIndicator(
    onRefresh: _refreshAll,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      controller: _scroll,
      padding: const EdgeInsets.all(12),
      children: [
        if (_showPreferences) ...[
          if (const bool.fromEnvironment('MIAU_AWARDS_ENABLED'))
            AwardInboxTile(
              key: ValueKey('award-preference:${widget.user ?? 'local'}'),
              user: widget.user,
              showPreference: true,
              preferenceOnly: true,
            ),
          if (widget.user == null)
            const ListTile(
              title: Text(
                'Entre na Conta Miau para configurar avisos sociais.',
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            ListTile(
              title: Text(_error!),
              trailing: IconButton(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
              ),
            ),
          if (_enabled != null)
            SwitchListTile(
              dense: true,
              title: const Text('Notificações sociais'),
              subtitle: const Text(
                'Curtidas, respostas, menções e seguidores.',
              ),
              value: _enabled!,
              onChanged: _busy
                  ? null
                  : (value) => _change(() async {
                      await _service.setEnabled(_user, value);
                      if (!_routeStillCurrent) return;
                      if (isAndroidNative) {
                        // On disable clear the binding immediately, because
                        // a token already in the FCM queue must be ignored.
                        if (!value) {
                          final cloud = MiauCloud(_client);
                          await cloud.readSession();
                          if (!_routeStillCurrent) return;
                          if (cloud.userId == _routeUser) {
                            await AndroidSocialPush.revoke(cloud);
                          }
                        }
                        // A deliberately enabled price watch may still
                        // request a device token when community is off.
                        if (!_routeStillCurrent) return;
                        await AndroidSocialPush.syncDetailed(
                          force: true,
                          expectedUser: _routeUser,
                        );
                        await _readPush();
                      }
                    }),
            ),
          if (isAndroidNative && _enabled != null) ...[
            SwitchListTile(
              dense: true,
              title: const Text('Avisos da Conta Miau na gaveta'),
              subtitle: Text(
                _pushBusy
                    ? 'Confirmando o registro deste aparelho…'
                    : _pushProblem?.message ??
                          (_pushActive
                              ? 'Aparelho registrado para receber avisos sociais.'
                              : _pushWanted
                              ? 'Ativação aceita. Registro pendente.'
                              : 'Receber avisos sociais e alertas de preço neste aparelho com o aplicativo fechado.'),
              ),
              value: _pushWanted,
              onChanged:
                  _pushBusy ||
                      _busy ||
                      !_pushChecked ||
                      (!_pushConfigured && !_pushWanted)
                  ? null
                  : _togglePush,
            ),
            if (_pushWanted &&
                !_pushActive &&
                _pushConfigured &&
                !_pushBusy &&
                _pushProblem?.needsSettings != true)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _togglePush(true),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retomar ativação'),
                ),
              ),
            if (_pushProblem?.needsSettings == true)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _openPushSettings,
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('Configurações de notificações'),
                ),
              ),
          ],
          if (_weeklyEnabled != null)
            SwitchListTile(
              dense: true,
              title: const Text('Resumo semanal de atividades'),
              subtitle: const Text(
                'Só quando houver novidades de quem você segue. No máximo uma vez por semana.',
              ),
              value: _weeklyEnabled!,
              onChanged: _busy
                  ? null
                  : (value) => _change(() => _service.setWeekly(_user, value)),
            ),
          if (isAndroidNative)
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Categorias no Android'),
              onTap: _openPushSettings,
            ),
        ],
        if (!widget.settingsOnly) ...[
          if (!_promotionsTab &&
              !_communityTab &&
              widget.user == null &&
              (widget.coverReviews?.hasVisibleNotices ?? false))
            for (final cover in _coverNoticeItems()) cover.widget,
          if (priceAlertsEnabled && _tab == _InboxTab.releases)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () {
                  _selectOnOpen = false;
                  setState(() => _promotionsTab = !_promotionsTab);
                  if (_promotionsTab && !_pricesLoaded) _loadPrices();
                },
                icon: Icon(
                  _promotionsTab
                      ? Icons.arrow_back
                      : Icons.local_offer_outlined,
                ),
                label: Text(
                  _promotionsTab ? 'Voltar aos lançamentos' : 'Promoções',
                ),
              ),
            ),
          if (const bool.fromEnvironment('MIAU_AWARDS_ENABLED'))
            Offstage(
              offstage: !_communityTab || _promotionsTab,
              child: AwardInboxTile(
                key: ValueKey('award-inbox:${widget.user ?? 'local'}'),
                user: widget.user,
                showPreference: false,
                onOpenWork: widget.onOpen,
              ),
            ),
          if (_promotionsTab) ...[
            if (widget.user == null)
              const ListTile(
                title: Text(
                  'Entre na Conta Miau para receber alertas de preço.',
                ),
              )
            else ...[
              if (_pricesBusy && !_pricesLoaded)
                const LinearProgressIndicator(),
              if (_pricesError != null) Text(_pricesError!),
              if (_pricesLoaded && _priceNotices.isEmpty)
                const ListTile(title: Text('Nenhum alerta de preço recente.')),
              if (_priceNotices.any((row) => !row.seen))
                TextButton(
                  onPressed: _pricesBusy ? null : () => _readPrices(),
                  child: const Text('Marcar promoções como lidas'),
                ),
              for (final notice in _priceNotices)
                MiauNotificationRow(
                  key: ValueKey('price:${notice.id}'),
                  leading: const Icon(Icons.local_offer_outlined),
                  title: Text(
                    widget.library
                            .where(
                              (item) => steamPriceAppId(item) == notice.appId,
                            )
                            .firstOrNull
                            ?.title ??
                        'Jogo Steam',
                    style: TextStyle(
                      fontWeight: notice.seen
                          ? FontWeight.normal
                          : FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    '${formatGamePrice(notice.current)}${notice.discount > 0 ? ' · -${notice.discount}%' : ''} · ${_date(notice.at)}${notice.expiry != null && !notice.expiry!.isAfter(DateTime.now()) ? '\nOferta encerrada' : ''}',
                  ),
                  onTap: _pricesBusy ? null : () => _readPrices(notice: notice),
                  unread: !notice.seen,
                ),
            ],
          ],
          if (!_promotionsTab && !_communityTab) ...[
            if (widget.releaseInbox != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Text(
                  'Próximos lançamentos',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (_upcoming.isEmpty)
                const ListTile(
                  title: Text('Nenhuma estreia futura confirmada.'),
                ),
              for (final release in _upcoming)
                MiauNotificationRow(
                  key: ValueKey('upcoming-release:${release.key}'),
                  leading: const Icon(Icons.calendar_month_outlined),
                  title: Text(release.title),
                  subtitle: Text(
                    '${release.episode} · ${_releaseDate(release)}\n${releaseCountdown(release.at, DateTime.now())}',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: widget.onOpenRelease == null
                      ? null
                      : () {
                          if (!_routeStillCurrent) return;
                          _selectOnOpen = false;
                          widget.onOpenRelease!(release.entryId);
                        },
                ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Text(
                  'Avisos recentes',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (_local.isEmpty)
                const ListTile(
                  title: Text('Nenhum aviso de lançamento recente.'),
                ),
              for (final notice in _local)
                MiauNotificationRow(
                  key: ValueKey('release:${notice.id}'),
                  leading: Icon(
                    notice.release.wholeWork
                        ? Icons.event_available_outlined
                        : Icons.play_circle_outline_rounded,
                  ),
                  title: Text(
                    notice.release.title,
                    style: TextStyle(
                      fontWeight: notice.seen
                          ? FontWeight.normal
                          : FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    notice.release.advance
                        ? '${notice.release.episode} · Lembrete de véspera\nEstreia: ${_date(notice.release.releaseAt!)}'
                        : '${notice.release.episode} · Estreia prevista pelo catálogo\n${_date(notice.release.at)}',
                  ),
                  unread: !notice.seen,
                  onTap: () => _openLocal(notice),
                ),
            ],
          ],
          if (!_promotionsTab && _communityTab) ...[
            if (widget.user == null)
              const ListTile(
                title: Text(
                  'Entre na Conta Miau para ver as interações sociais.',
                ),
              ),
            if (_busy && _enabled == null) const LinearProgressIndicator(),
            if (_error != null) ...[
              Text(_error!),
              TextButton(
                onPressed: _busy ? null : () => _load(),
                child: const Text('Tentar novamente'),
              ),
            ],
            if (_enabled == false)
              const ListTile(
                title: Text('Notificações desativadas.'),
                subtitle: Text('Ative para receber novas interações.'),
              ),
            if (_enabled == true &&
                _rows.isEmpty &&
                _friendRequests.isEmpty &&
                _digest == null &&
                !(widget.coverReviews?.hasVisibleNotices ?? false) &&
                !_busy)
              const ListTile(title: Text('Nenhuma notificação recente.')),
            ..._groupedCommunityNotices(context),
            if (_more)
              TextButton(
                onPressed: _busy ? null : () => _load(append: true),
                child: const Text('Carregar mais'),
              ),
          ],
        ],
      ],
    ),
  );
}
