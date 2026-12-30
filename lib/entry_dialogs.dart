part of 'main.dart';

class MiauStatusSelector extends StatelessWidget {
  const MiauStatusSelector({
    super.key,
    required this.kind,
    required this.value,
    required this.onChanged,
  });

  final MediaKind kind;
  final MediaStatus? value;
  final ValueChanged<MediaStatus> onChanged;

  IconData statusIcon(MediaStatus status) => switch (status) {
    MediaStatus.planned => Icons.favorite_border_rounded,
    MediaStatus.active => Icons.play_circle_outline_rounded,
    MediaStatus.completed => Icons.check_circle_outline_rounded,
    MediaStatus.paused => Icons.pause_circle_outline_rounded,
    MediaStatus.dropped => Icons.remove_circle_outline_rounded,
    MediaStatus.notGame => Icons.apps_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () async {
          final selected = await showDialog<MediaStatus>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Status da obra'),
              content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final status in MediaStatus.values)
                        if (status != MediaStatus.notGame ||
                            kind == MediaKind.game)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Material(
                              color: status == value
                                  ? colors.primaryContainer
                                  : colors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(20),
                              child: ListTile(
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                leading: Icon(
                                  statusIcon(status),
                                  color: colors.primary,
                                ),
                                title: Text(
                                  statusLabel(kind, status),
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                trailing: status == value
                                    ? Icon(
                                        Icons.check_rounded,
                                        color: colors.primary,
                                      )
                                    : null,
                                onTap: () => Navigator.pop(context, status),
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancelar'),
                ),
              ],
            ),
          );
          if (selected != null && context.mounted) onChanged(selected);
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Icon(
                value == null
                    ? Icons.add_circle_outline_rounded
                    : statusIcon(value!),
                size: 20,
                color: colors.onPrimaryContainer,
              ),
              const SizedBox(width: 8),
              Text(
                'Status:',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  value == null ? 'Selecionar' : statusLabel(kind, value!),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
              Icon(
                Icons.expand_more_rounded,
                size: 20,
                color: colors.onPrimaryContainer,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum EntryHandoffCloseResult { closed, keepEditing, deferred }

/// Only the mounted, current EntryDialog may close itself for a new link.
/// The library never pops an arbitrary navigator route.
class EntryHandoffCloseController {
  EntryHandoffCloseController({this.onAvailable})
    : reader = ComicReaderHandoffController(onAvailable: onAvailable);
  final VoidCallback? onAvailable;
  final ComicReaderHandoffController reader;
  Object? _token;
  Future<EntryHandoffCloseResult> Function(bool Function(), VoidCallback?)?
  _close;

  void _bind(
    Object token,
    Future<EntryHandoffCloseResult> Function(bool Function(), VoidCallback?)
    close,
  ) {
    _token = token;
    _close = close;
  }

  void _unbind(Object token) {
    if (!identical(token, _token)) return;
    _token = null;
    _close = null;
  }

  Future<EntryHandoffCloseResult> closeForHandoff(
    bool Function() current, {
    VoidCallback? beforeClose,
  }) async {
    final close = _close;
    if (!current() || close == null) return EntryHandoffCloseResult.deferred;
    if (!await reader.closeForHandoff(current) ||
        !current() ||
        !identical(close, _close)) {
      return EntryHandoffCloseResult.deferred;
    }
    return close(current, beforeClose);
  }
}

class EntryDialog extends StatefulWidget {
  const EntryDialog({
    super.key,
    required this.kind,
    this.entry,
    this.prefs,
    this.heroTag,
    this.isSaved,
    this.onDelete,
    this.onHiddenChanged,
    this.onOpenArtistWork,
    this.onAddArtistCollection,
    this.onReadCollectionWork,
    this.onMissingCommunityWork,
    this.onOpenFriendsWork,
    this.onQuickAdd,
    this.onSavePosterAction,
    this.onSavePosterMedia,
    this.localMediaScope,
    this.onManualStatusSaved,
    this.onNewFanficAttachment,
    this.isCatalogDuplicate,
    this.nominationEdition,
    this.buildLocalComicActions,
    this.miauyomiChapters,
    this.onNominate,
    this.handoffCloseController,
  });
  final AwardEdition? nominationEdition;
  final Future<void> Function(BuildContext, MediaEntry)? onNominate;

  final MediaKind kind;
  final MediaEntry? entry;
  final Widget? Function(MediaEntry)? buildLocalComicActions;
  final Widget? miauyomiChapters;
  final EntryHandoffCloseController? handoffCloseController;
  final SharedPreferences? prefs;
  final String? heroTag;
  final bool? isSaved;
  final VoidCallback? onDelete;
  final VoidCallback? onHiddenChanged;
  final Future<void> Function(MediaEntry)? onOpenArtistWork;
  final ArtistCollectionSave? onAddArtistCollection;
  final MediaEntry? Function(MediaEntry)? onReadCollectionWork;
  final Future<bool> Function(String user)? onMissingCommunityWork;
  final Future<void> Function(BuildContext, FriendsWorkReference)?
  onOpenFriendsWork;
  final Future<bool> Function(MediaEntry)? onQuickAdd;
  final ValueChanged<LocalReadingAttachment>? onNewFanficAttachment;
  final Future<bool> Function(MediaEntry previous, MediaEntry next)?
  onSavePosterAction;
  final Future<bool> Function(
    MediaEntry previous,
    MediaEntry next,
    LocalReviewMediaChange media,
  )?
  onSavePosterMedia;
  final LocalReviewMediaScope? localMediaScope;
  final Future<void> Function(MediaEntry previous, MediaEntry next)?
  onManualStatusSaved;
  final bool Function(MediaEntry)? isCatalogDuplicate;

  @override
  State<EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<EntryDialog> {
  late MediaEntry? currentEntry = widget.entry;
  late final title = TextEditingController(text: currentEntry?.title);
  late final synopsis = TextEditingController(
    text: currentEntry?.kind == MediaKind.book && currentEntry?.isFanfic != true
        ? cleanCatalogSynopsis(currentEntry?.synopsis)
        : currentEntry?.synopsis,
  );
  late final total = TextEditingController(text: '${currentEntry?.total ?? 0}');
  late final progress = TextEditingController(
    text: '${currentEntry?.progress ?? 0}',
  );
  late final bookAuthor = TextEditingController(text: currentEntry?.bookAuthor);
  late final bookCharacters = TextEditingController(
    text: currentEntry?.bookCharacters.join('\n'),
  );
  late final bookPublisher = TextEditingController(
    text: currentEntry?.bookPublisher,
  );
  late final bookPercent = TextEditingController(
    text: currentEntry?.bookExplicitPercent?.toString() ?? '',
  );
  late bool _bookProgressByPercent =
      currentEntry?.bookExplicitPercent != null ||
      (currentEntry?.progress ?? 0) == 0 ||
      (currentEntry?.total ?? 0) <= 0;

  late final review = TextEditingController(text: currentEntry?.review);
  late final storyPercent = TextEditingController(
    text: currentEntry?.gameStoryPercent?.toString() ?? '',
  );
  bool _addedHere = false;
  bool _adding = false;
  Timer? _feedbackTimer;
  String? _feedback;
  bool _feedbackError = false;
  bool get isSaved => _addedHere || (widget.isSaved ?? widget.entry != null);
  late MediaStatus? status = isSaved ? currentEntry?.status : null;
  late double rating = currentEntry?.rating ?? 0;
  late bool privateReview = currentEntry?.privateReview ?? false;
  late bool bookFanfic = currentEntry?.isFanfic ?? false;
  late WorkReminder? reminder = currentEntry?.reminder;
  late bool favorite = currentEntry?.favorite ?? false;
  final form = GlobalKey<FormState>();
  bool get imported => currentEntry?.source.isNotEmpty ?? false;

  bool get book => widget.kind == MediaKind.book;

  bool get episodic =>
      widget.kind == MediaKind.series || widget.kind == MediaKind.anime;

  void _showFeedback(String message, {bool error = false}) {
    if (!mounted) return;
    _feedbackTimer?.cancel();
    setState(() {
      _feedback = message;
      _feedbackError = error;
    });
    _feedbackTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _feedback = null);
    });
  }

  LocalReadingAttachment? _newFanficAttachment;
  bool _choosingFanficFile = false;
  bool _posterActionsExpanded = false;
  bool _editingCover = false;
  bool _repairingMiauyomiCover = false;
  final _coverAccountRevision = MiauCloud.localAccountRevision.value;
  final _epubActionsKey = GlobalKey<EpubDetailsActionsState>();
  final _miauyomiMonitorActions = MiauyomiMonitorActionsController();

  final _handoffToken = Object();
  Object? _initialHandoffEdit;
  bool _handoffAvailable = false;

  Object _handoffEditFingerprint() => (
    title.text,
    synopsis.text,
    total.text,
    progress.text,
    bookAuthor.text,
    bookCharacters.text,
    bookPublisher.text,
    bookPercent.text,
    review.text,
    storyPercent.text,
    _bookProgressByPercent,
    status,
    rating,
    privateReview,
    bookFanfic,
    favorite,
    jsonEncode(reminder?.toJson()),
    currentEntry == null ? null : encodeLibrary([currentEntry!]),
    _newFanficAttachment,
    _addedHere,
  );

  @override
  void initState() {
    super.initState();
    final controller = widget.handoffCloseController;
    if (controller != null) {
      _initialHandoffEdit = _handoffEditFingerprint();
      controller._bind(_handoffToken, _closeForHandoff);
    }
  }

  Future<EntryHandoffCloseResult> _closeForHandoff(
    bool Function() current,
    VoidCallback? beforeClose,
  ) async {
    bool available() =>
        mounted &&
        current() &&
        (WidgetsBinding.instance.lifecycleState == null ||
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) &&
        ModalRoute.of(context)?.isCurrent == true &&
        !_adding &&
        !_editingCover &&
        !_choosingFanficFile &&
        _coverAccountRevision == MiauCloud.localAccountRevision.value;
    if (!available()) return EntryHandoffCloseResult.deferred;
    if (_handoffEditFingerprint() != _initialHandoffEdit) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Abrir outra obra?'),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          content: const Text(
            'Há alterações nesta ficha. Para abrir outra obra agora, '
            'as alterações não salvas serão descartadas.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Continuar editando'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Abrir sem salvar'),
            ),
          ],
        ),
      );
      if (!mounted || !current()) return EntryHandoffCloseResult.deferred;
      if (discard != true) return EntryHandoffCloseResult.keepEditing;
    }
    if (!mounted || !available()) return EntryHandoffCloseResult.deferred;
    beforeClose?.call();
    Navigator.of(context).pop();
    return EntryHandoffCloseResult.closed;
  }

  String? _validateTitle(String? value) =>
      value == null || value.trim().isEmpty ? 'Informe um título' : null;

  String? _validateTotal(String? value) =>
      (int.tryParse(value?.trim() ?? '') ?? -1) < 0 ? 'Total inválido' : null;

  void _updateTotalMode() {
    if ((int.tryParse(total.text) ?? 0) == 0) {
      _bookProgressByPercent = true;
    }
  }

  Future<void> _editDetailField({
    required String label,
    required TextEditingController controller,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
    String? helperText,
    VoidCallback? onChanged,
  }) async {
    if (_adding) return;
    final fieldForm = GlobalKey<FormState>();
    var draft = controller.text;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Editar ${label.toLowerCase()}'),
        content: Form(
          key: fieldForm,
          child: TextFormField(
            initialValue: draft,
            autofocus: true,
            keyboardType: keyboardType,
            decoration: InputDecoration(
              labelText: label,
              helperText: helperText,
            ),
            validator: validator,
            onChanged: (value) => draft = value,
          ),
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (fieldForm.currentState?.validate() == true) {
                Navigator.pop(dialogContext, draft.trim());
              }
            },
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      controller.text = result;
      onChanged?.call();
    });
  }

  Widget _detailField({
    required String label,
    required TextEditingController controller,
    String? placeholder,
    String? Function(String?)? validator,
    TextInputType? keyboardType,
    String? helperText,
    VoidCallback? onChanged,
  }) {
    // A genuinely new record has no values to display yet. Existing works
    // are read-only until the individual pencil is selected.
    if (currentEntry == null) {
      return TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        decoration: InputDecoration(labelText: label, helperText: helperText),
        validator: validator,
        onChanged: onChanged == null ? null : (_) => setState(onChanged),
      );
    }
    final value = controller.text.trim();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(
        value.isEmpty || (keyboardType == TextInputType.number && value == '0')
            ? placeholder ?? 'Não informado'
            : value,
      ),
      trailing: IconButton(
        tooltip: 'Editar ${label.toLowerCase()}',
        icon: const Icon(Icons.edit_outlined),
        onPressed: _adding
            ? null
            : () => _editDetailField(
                label: label,
                controller: controller,
                validator: validator,
                keyboardType: keyboardType,
                helperText: helperText,
                onChanged: onChanged,
              ),
      ),
    );
  }

  MediaEntry _withEditedBookDetails(MediaEntry entry) {
    return MediaEntry.fromJson({
      ...entry.toJson(),
      'title': title.text.trim(),
      if (book) ...{
        'bookAuthor': bookAuthor.text.trim(),
        'bookPublisher': bookPublisher.text.trim(),
        'total': int.tryParse(total.text) ?? entry.total,
      },
    });
  }

  void _useFanficMetadata(LocalBookFileMetadata metadata) {
    if (!mounted || !bookFanfic || imported) return;
    void fill(TextEditingController field, String value) {
      if (field.text.trim().isEmpty && value.isNotEmpty) field.text = value;
    }

    setState(() {
      fill(title, metadata.title);
      fill(bookAuthor, metadata.author);
      fill(bookPublisher, metadata.publisher);
      fill(synopsis, metadata.synopsis);
      fill(
        bookCharacters,
        normalizeBookCharacters(metadata.characters).join('\n'),
      );
    });
  }

  Future<void> _pickNewFanficFile() async {
    if (_choosingFanficFile) return;
    setState(() => _choosingFanficFile = true);
    try {
      final picked = await LocalReadingAttachment.pick(
        () => mounted && bookFanfic,
      );
      if (picked == null || !mounted || !bookFanfic) return;
      setState(() {
        _newFanficAttachment = picked;
        status ??= MediaStatus.planned;
      });
      _useFanficMetadata(picked.metadata);
      final metadata = picked.metadata;
      final found =
          metadata.title.isNotEmpty ||
          metadata.author.isNotEmpty ||
          metadata.publisher.isNotEmpty ||
          metadata.synopsis.isNotEmpty ||
          metadata.characters.isNotEmpty;
      _showFeedback(
        found
            ? 'Confira os dados encontrados antes de salvar.'
            : 'Arquivo selecionado. Preencha a ficha e salve.',
      );
    } on FormatException catch (error) {
      _showFeedback(error.message.toString(), error: true);
    } catch (_) {
      _showFeedback('Não foi possível ler o arquivo.', error: true);
    } finally {
      if (mounted) setState(() => _choosingFanficFile = false);
    }
  }

  Future<void> _matchMetadata({
    bool replaceBrokenPoster = false,
    bool editBookMetadata = false,
    bool coverOnly = false,
  }) async {
    if (title.text.trim().length < 2) {
      _showFeedback(
        'Informe o título da obra antes de pesquisar.',
        error: true,
      );
      return;
    }
    if (_adding || status == MediaStatus.notGame || bookFanfic) {
      return;
    }
    final original = currentEntry;
    final coverOrSynopsisOnly =
        original != null && (editBookMetadata || coverOnly);
    final matchReference = original == null
        ? null
        : MediaEntry.fromJson({
            ...original.toJson(),
            if (book) ...{
              'bookAuthor': bookAuthor.text.trim(),
              'bookPublisher': bookPublisher.text.trim(),
            },
          });
    final candidate = await showDialog<MediaEntry>(
      context: context,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 620,
          height: MediaQuery.sizeOf(dialogContext).height * .82,
          child: CatalogScreen(
            embedded: true,
            kind: widget.kind,
            query: title.text.trim(),
            matchMode: true,
            existingWork: matchReference,
            replaceBrokenPoster: replaceBrokenPoster,
            mismatchReason: matchReference == null
                ? null
                : (work) => catalogMatchMismatchReason(
                    matchReference,
                    work,
                    coverOrSynopsisOnly: coverOrSynopsisOnly,
                  ),
            alreadySaved: coverOrSynopsisOnly
                ? (_) => false
                : (work) {
                    final proposed = original == null
                        ? work
                        : fillMissingWorkMetadata(original, work);
                    return widget.isCatalogDuplicate?.call(proposed) ?? false;
                  },
          ),
        ),
      ),
    );
    if (!mounted || candidate == null) return;
    final mismatch = matchReference == null
        ? null
        : catalogMatchMismatchReason(
            matchReference,
            candidate,
            coverOrSynopsisOnly: coverOrSynopsisOnly,
          );
    if (mismatch != null) {
      _showFeedback('$mismatch.', error: true);
      return;
    }
    if (coverOnly && original != null) {
      if (_coverAccountRevision != MiauCloud.localAccountRevision.value ||
          currentEntry?.id != original.id) {
        return;
      }
      final uri = Uri.tryParse(candidate.poster);
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          candidate.poster == original.poster) {
        _showFeedback('A fonte não forneceu uma capa diferente.', error: true);
        return;
      }
      // A cover-picker choice is only a poster edit, never a metadata merge.
      // Keep the existing details draft and existing confirmation flow.
      final next = MediaEntry.fromJson({
        ...original.toJson(),
        'poster': candidate.poster,
      });
      setState(() => currentEntry = next);
      _showFeedback('Capa selecionada. Salve para confirmar.');
      return;
    }
    final base = MediaEntry.fromJson({
      ...(original?.toJson() ??
          MediaEntry(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            title: title.text.trim(),
            kind: widget.kind,
          ).toJson()),
      'title': title.text.trim(),
      'synopsis': synopsis.text,
      if (book) ...{
        'bookAuthor': bookAuthor.text.trim(),
        'bookPublisher': bookPublisher.text.trim(),
        'total': int.tryParse(total.text) ?? original?.total ?? 0,
      },
    });
    var next = fillMissingWorkMetadata(
      base,
      candidate,
      replaceBrokenPoster: replaceBrokenPoster,
    );
    if (editBookMetadata && original != null) {
      final coverUri = Uri.tryParse(candidate.poster);
      final cover =
          coverUri?.scheme == 'https' &&
          coverUri != null &&
          coverUri.host.isNotEmpty &&
          coverUri.userInfo.isEmpty &&
          candidate.poster != base.poster;
      final cleanSummary = cleanCatalogSynopsis(candidate.synopsis);
      final summary =
          cleanSummary.isNotEmpty &&
          cleanSummary != cleanCatalogSynopsis(base.synopsis);
      if (!cover && !summary) {
        _showFeedback('A fonte não trouxe uma capa ou sinopse diferente.');
        return;
      }
      final selection = await showDialog<({bool cover, bool summary})>(
        context: context,
        builder: (_) => BookMetadataUpdateDialog(
          candidate: candidate,
          coverAvailable: cover,
          summaryAvailable: summary,
          initialCover: cover && base.poster.trim().isEmpty,
          initialSummary: summary && base.synopsis.trim().isEmpty,
        ),
      );
      if (!mounted || selection == null) return;
      final useCover = selection.cover && cover;
      final useSummary = selection.summary && summary;
      next = MediaEntry.fromJson({
        ...base.toJson(),
        'source': withRestrictedSelectionAttribution(
          base.source,
          candidate.source,
          changed: useCover || useSummary,
        ),
        if (useCover) 'poster': candidate.poster,
        if (useSummary) 'synopsis': cleanSummary,
      });
    }
    if (replaceBrokenPoster && next.poster == base.poster) {
      _showFeedback(
        'A fonte não forneceu uma capa diferente. Tente outra correspondência.',
        error: true,
      );
      return;
    }
    if (!coverOrSynopsisOnly && widget.isCatalogDuplicate?.call(next) == true) {
      _showFeedback('Esta obra já está na biblioteca.', error: true);
      return;
    }
    setState(() {
      currentEntry = next;
      synopsis.text = next.synopsis;
      if (book && (!editBookMetadata || original == null)) {
        if (bookAuthor.text.trim().isEmpty) bookAuthor.text = next.bookAuthor;
        if (bookPublisher.text.trim().isEmpty) {
          bookPublisher.text = next.bookPublisher;
        }
        if (next.total > 0) {
          total.text = '${next.total}';
          progress.text = '${next.progress}';
        }
      }
      if (original == null &&
          episodic &&
          (int.tryParse(total.text) ?? 0) == 0 &&
          candidate.total > 0) {
        total.text = '${candidate.total}';
      }
    });
    _showFeedback('Correspondência selecionada. Salve para confirmar.');
  }

  bool get _canRepairMiauyomiCover {
    final entry = currentEntry;
    final panel = widget.miauyomiChapters;
    return entry != null &&
        isSaved &&
        !bookFanfic &&
        widget.prefs != null &&
        widget.onSavePosterAction != null &&
        panel is MiauyomiChapterHistoryPanel &&
        panel.entry.id == entry.id &&
        panel.entry.incarnationId == entry.incarnationId &&
        MiauyomiChapterHistory.editionIdentity(panel.entry) ==
            MiauyomiChapterHistory.editionIdentity(entry) &&
        _monitorActionsCurrent() &&
        missingMiauyomiCoverIdentity(entry) != null;
  }

  Future<void> _repairCoverFromMiauyomi() async {
    final entry = currentEntry;
    final panel = widget.miauyomiChapters;
    final prefs = widget.prefs;
    final save = widget.onSavePosterAction;
    if (!_canRepairMiauyomiCover ||
        _adding ||
        _editingCover ||
        entry == null ||
        panel is! MiauyomiChapterHistoryPanel ||
        prefs == null ||
        save == null) {
      return;
    }
    final original = MediaEntry.fromJson(entry.toJson());
    final snapshot = encodeLibrary([original]);
    bool current() =>
        mounted &&
        _monitorActionsCurrent() &&
        identical(widget.miauyomiChapters, panel) &&
        panel.current() &&
        currentEntry != null &&
        encodeLibrary([currentEntry!]) == snapshot;

    setState(() {
      _editingCover = true;
      _repairingMiauyomiCover = true;
    });
    try {
      final result = await repairMissingMiauyomiCover(
        entry: original,
        current: current,
        activeLink: () async {
          if (!current()) return null;
          final loader =
              panel.loadLogicalChapters ?? fetchMiauyomiLogicalChapters;
          final page = await loader(
            entry: original,
            ownerId: panel.ownerId,
            current: current,
            limit: 1,
          );
          if (!current() ||
              page == null ||
              !page.isLogical ||
              page.offset != 0 ||
              !page.linkActive ||
              page.recordId != original.id ||
              page.incarnationId != original.incarnationId) {
            return null;
          }
          return page.linkId;
        },
        galleryPresence: () => GalleryBookCovers.verifiedPresence(original.id),
        lookup: () async {
          final client = ApiCacheClient(http.Client(), prefs);
          try {
            return await lookupMissingMiauyomiCover(
              original,
              details: MangaCatalog(client).details,
              current: current,
            );
          } finally {
            client.close();
          }
        },
        confirm: (poster) async {
          if (!current()) return false;
          final image = ResizeImage(
            NetworkImage(poster.url),
            height: (160 * MediaQuery.devicePixelRatioOf(context)).round(),
          );
          var unavailable = false;
          await precacheImage(
            image,
            context,
            onError: (_, _) {
              unavailable = true;
            },
          ).timeout(
            const Duration(seconds: 12),
            onTimeout: () {
              unavailable = true;
            },
          );
          if (!current()) return false;
          if (unavailable) {
            _showFeedback(
              'Não foi possível carregar a prévia da capa.',
              error: true,
            );
            return false;
          }
          if (!mounted || !current()) return false;
          return await showDialog<bool>(
                context: context,
                builder: (dialog) => AlertDialog(
                  title: const Text('Usar esta capa?'),
                  scrollable: true,
                  actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image(
                        image: image,
                        height: 160,
                        fit: BoxFit.contain,
                        semanticLabel: 'Capa de ${original.title}',
                      ),
                      const SizedBox(height: 8),
                      Text(original.title, textAlign: TextAlign.center),
                      const Text('Somente a capa será atualizada.'),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: const Text('Usar capa'),
                    ),
                  ],
                ),
              ) ??
              false;
        },
        save: save,
        onSavedCurrent: (next) {
          setState(() => currentEntry = MediaEntry.fromJson(next.toJson()));
        },
      );
      if (!mounted ||
          _coverAccountRevision != MiauCloud.localAccountRevision.value) {
        return;
      }
      switch (result) {
        case MiauyomiCoverRepairResult.saved:
          _showFeedback('Capa salva.');
        case MiauyomiCoverRepairResult.cancelled:
          break;
        case MiauyomiCoverRepairResult.unavailable:
          _showFeedback(
            'Não há uma capa confirmada disponível. Você pode escolher outra tocando na capa.',
            error: true,
          );
        case MiauyomiCoverRepairResult.stale:
          _showFeedback(
            'A obra ou o vínculo mudou. Abra a ficha novamente.',
            error: true,
          );
        case MiauyomiCoverRepairResult.failed:
          _showFeedback(
            'Não foi possível salvar a capa. Nenhum outro dado foi alterado.',
            error: true,
          );
      }
    } finally {
      if (mounted) {
        setState(() {
          _editingCover = false;
          _repairingMiauyomiCover = false;
        });
      }
    }
  }

  Future<void> _openCoverOptions() async {
    final entry = currentEntry;
    if (entry == null ||
        _adding ||
        _editingCover ||
        status == MediaStatus.notGame ||
        _coverAccountRevision != MiauCloud.localAccountRevision.value ||
        (bookFanfic && !isSaved)) {
      return;
    }
    bool active() =>
        mounted &&
        currentEntry?.id == entry.id &&
        _coverAccountRevision == MiauCloud.localAccountRevision.value;
    setState(() => _editingCover = true);
    try {
      if (bookFanfic) {
        // Fanfic covers already have a separate account-local store.
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: const Text('Editar capa'),
            content: FanficLocalCoverActions(bookId: entry.id),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Fechar'),
              ),
            ],
          ),
        );
        return;
      }
      final canGallery = book && isSaved;
      // The catalog/gallery choices do not depend on SQLite. Open them
      // immediately; only the optional remove action needs local presence.
      final presence = canGallery
          ? GalleryBookCovers.hasStored(entry.id)
          : null;
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => FutureBuilder<bool>(
          future: presence,
          initialData: canGallery && GalleryBookCovers.hasKnown(entry.id),
          builder: (context, snapshot) {
            final hasGallery = canGallery && snapshot.data == true && active();
            return SimpleDialog(
              title: const Text('Editar capa'),
              children: [
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, 'catalog'),
                  child: ListTile(
                    leading: const Icon(Icons.image_search_outlined),
                    title: const Text('Buscar outra capa'),
                    subtitle: hasGallery
                        ? const Text(
                            'A capa da galeria continua neste dispositivo até ser removida.',
                          )
                        : null,
                  ),
                ),
                if (canGallery)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, 'gallery'),
                    child: const ListTile(
                      leading: Icon(Icons.photo_library_outlined),
                      title: Text('Adicionar imagem'),
                      subtitle: Text('Galeria ou colar imagem'),
                    ),
                  ),
                if (hasGallery)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, 'remove'),
                    child: const ListTile(
                      leading: Icon(Icons.delete_outline_rounded),
                      title: Text('Remover capa da galeria'),
                    ),
                  ),
              ],
            );
          },
        ),
      );
      if (!mounted || !active() || choice == null) return;
      if (choice == 'catalog') {
        await _matchMetadata(replaceBrokenPoster: true, coverOnly: true);
      } else if (canGallery && (choice == 'gallery' || choice == 'remove')) {
        await GalleryBookCovers.edit(
          context,
          entry.id,
          stillCurrent: () => active() && isSaved && !bookFanfic,
          remove: choice == 'remove',
        );
      }
    } finally {
      if (mounted) setState(() => _editingCover = false);
    }
  }

  Future<bool> _savePosterChange(
    MediaEntry next, {
    LocalReviewMediaChange? media,
  }) async {
    final previous = currentEntry;
    final save = widget.onSavePosterAction;
    if (previous == null || save == null || _adding) return false;
    setState(() => _adding = true);
    try {
      final saved = media == null
          ? await save(previous, next)
          : await (widget.onSavePosterMedia?.call(previous, next, media) ??
                Future.value(false));
      if (!mounted) return false;
      if (!saved) {
        _showFeedback('Não foi possível salvar a alteração.', error: true);
        return false;
      }
      setState(() => currentEntry = MediaEntry.fromJson(next.toJson()));
      return true;
    } catch (_) {
      _showFeedback('Não foi possível salvar a alteração.', error: true);
      return false;
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _openOwnRating() async {
    final entry = currentEntry;
    if (isSaved &&
        !bookFanfic &&
        entry != null &&
        socialCatalogId(entry).isNotEmpty &&
        widget.onSavePosterAction != null) {
      // Saved catalog entries can commit ratings/reviews and attach to the
      // confirmed public projection from one evaluation dialog.
      final snapshot = MediaEntry.fromJson(entry.toJson())
        ..review = review.text
        ..rating = rating
        ..privateReview = privateReview;
      await openCommunityReviewComposer(
        context,
        snapshot,
        initialRating: rating,
        onSyncReview: widget.onMissingCommunityWork,
        onSaveReview: _saveOwnReview,
        localMediaScope: widget.localMediaScope,
        onSaveLocalMedia: widget.onSavePosterMedia == null
            ? null
            : (dialogContext, text, isPrivate, nextRating, media) async {
                if (!mounted) return false;
                final previousRating = rating;
                if (nextRating != null) setState(() => rating = nextRating);
                final saved = await _saveOwnReview(
                  dialogContext,
                  text,
                  isPrivate,
                  media: media,
                );
                if (!saved && mounted) setState(() => rating = previousRating);
                return saved;
              },
        onSaveEvaluation: (dialogContext, text, isPrivate, nextRating) async {
          if (!mounted) return false;
          final previousRating = rating;
          setState(() => rating = nextRating);
          final saved = await _saveOwnReview(dialogContext, text, isPrivate);
          if (!saved && mounted) setState(() => rating = previousRating);
          return saved;
        },
      );
      return;
    }
    final selection =
        await showDialog<({double rating, String review, bool privateReview})>(
          context: context,
          builder: (_) => _WorkRatingDialog(
            rating: rating,
            review: review.text,
            privateReview: privateReview,
            forcePrivate: bookFanfic,
          ),
        );
    if (!mounted || selection == null) return;
    setState(() {
      rating = selection.rating;
      review.text = selection.review;
      privateReview = selection.privateReview;
    });
  }

  Future<void> _openShareOptions() async {
    final entry = currentEntry;
    if (entry == null) return;
    final url = workShareUrl(entry);
    final cardAvailable = isSaved && entry.status != MediaStatus.planned;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Compartilhar obra'),
        children: [
          if (url != null)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, 'link'),
              child: const ListTile(
                leading: Icon(Icons.link_rounded),
                title: Text('Compartilhar link'),
              ),
            ),
          if (cardAvailable)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, 'card'),
              child: const ListTile(
                leading: Icon(Icons.image_outlined),
                title: Text('Compartilhar card'),
              ),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'link' && url != null) {
      await SharePlus.instance.share(
        ShareParams(text: '${entry.title} no Miauboxd: $url'),
      );
    } else if (choice == 'card' && cardAvailable) {
      await openShareCard(context, entry);
    }
  }

  Future<bool> _saveOwnReview(
    BuildContext dialogContext,
    String text,
    bool isPrivate, {
    LocalReviewMediaChange? media,
  }) async {
    // Deleting the text publishes nothing, so do not ask for a status.
    final deleting =
        text.isEmpty &&
        (currentEntry?.review.isNotEmpty ?? false) &&
        currentEntry?.rating == rating;
    if ((!deleting && !await _confirmPublicationStatus(dialogContext)) ||
        !mounted ||
        _adding ||
        currentEntry == null) {
      return false;
    }
    final next = MediaEntry.fromJson(currentEntry!.toJson())
      ..review = text
      ..rating = rating
      ..privateReview = isPrivate;
    if (!await _savePosterChange(next, media: media) || !mounted) return false;
    setState(() {
      review.text = text;
      privateReview = isPrivate;
    });
    return true;
  }

  Future<bool> _confirmPublicationStatus(BuildContext dialogContext) async {
    if (!mounted || _adding || currentEntry == null) return false;
    // Only persisted status counts when the user publishes before saving.
    final original = currentEntry!;
    final previousStatus = isSaved ? original.status : null;
    if (!needsReviewStatus(widget.kind, previousStatus)) return true;
    final choice = await askReviewStatus(
      dialogContext,
      widget.kind,
      noStatus: previousStatus == null,
      posting: true,
    );
    if (!mounted || choice == null) return false;
    final target = reviewStatusAfter(previousStatus, choice);
    if (isSaved && target == previousStatus) return true;
    final next = MediaEntry.fromJson(original.toJson());
    if (target == MediaStatus.completed && !next.episodic) {
      next.recordActivity(DateTime.now());
    }
    next.status = target;
    if (target == MediaStatus.completed && next.episodic && next.total > 0) {
      next.markEpisodes(List.generate(next.total, (index) => index + 1));
    }
    if (isSaved) {
      if (!await _savePosterChange(next) || !mounted) return false;
      await widget.onManualStatusSaved?.call(original, next);
    } else {
      final save = widget.onQuickAdd;
      if (save == null) return false;
      setState(() => _adding = true);
      try {
        if (!await save(next) || !mounted) return false;
        setState(() {
          _addedHere = true;
          currentEntry = MediaEntry.fromJson(next.toJson());
        });
      } finally {
        if (mounted) setState(() => _adding = false);
      }
    }
    if (!mounted) return false;
    setState(() {
      status = next.status;
      progress.text = '${next.progress}';
    });
    return true;
  }

  Future<void> _toggleFavorite() async {
    if (_adding) return;
    final wanted = !favorite;
    final immediate = isSaved && widget.onSavePosterAction != null;
    if (immediate) {
      final next = MediaEntry.fromJson(currentEntry!.toJson())
        ..favorite = wanted;
      if (!await _savePosterChange(next) || !mounted) return;
    }
    setState(() => favorite = wanted);
    _showFeedback(
      immediate
          ? (wanted ? 'Adicionado aos favoritos' : 'Removido dos favoritos')
          : (wanted
                ? 'Favorito selecionado. Salve para confirmar.'
                : 'Favorito removido da seleção. Salve para confirmar.'),
    );
  }

  Future<void> _changeReminder(WorkReminder? value) async {
    if (_adding) return;
    final immediate = isSaved && widget.onSavePosterAction != null;
    if (immediate) {
      final next = MediaEntry.fromJson({
        ...currentEntry!.toJson(),
        'reminder': value?.toJson(),
      });
      if (!await _savePosterChange(next) || !mounted) return;
    }
    setState(() => reminder = value);
    _showFeedback(
      immediate
          ? (value == null ? 'Lembrete removido' : 'Lembrete salvo')
          : (value == null
                ? 'Lembrete removido. Salve para confirmar.'
                : 'Lembrete configurado. Salve para confirmar.'),
    );
  }

  Future<void> _addToCollection() async {
    final entry = currentEntry;
    final save = widget.onAddArtistCollection;
    if (entry == null || save == null || _adding) return;
    final wasSaved = isSaved;
    setState(() => _adding = true);
    try {
      final ok = await chooseArtistCollection(context, [entry], save);
      if (!mounted) return;
      // The existing collection transaction may have saved a new library
      // entry even if the subsequent collection write failed.
      if (!wasSaved) {
        final saved = widget.onReadCollectionWork?.call(entry);
        if (saved != null) {
          setState(() {
            _addedHere = true;
            currentEntry = MediaEntry.fromJson(saved.toJson());
            status ??= saved.status;
          });
        }
      }
      if (ok) _showFeedback('Obra adicionada à coleção.');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Widget _posterActions(
    ColorScheme colors, {
    List<Widget> bookActions = const [],
  }) {
    final entry = currentEntry!;
    const buttonSize = 40.0;
    final actionStyle = IconButton.styleFrom(
      backgroundColor: colors.primary,
      foregroundColor: colors.onPrimary,
      disabledBackgroundColor: colors.onSurface.withValues(alpha: .12),
      disabledForegroundColor: colors.onSurface.withValues(alpha: .38),
      minimumSize: Size.square(buttonSize),
      maximumSize: Size.square(buttonSize),
      fixedSize: Size.square(buttonSize),
      visualDensity: VisualDensity.standard,
      iconSize: 22,
      tapTargetSize: MaterialTapTargetSize.padded,
      shape: const CircleBorder(),
    );
    final completed = isSaved && status == MediaStatus.completed;
    final checkColor = completed
        ? (Theme.of(context).brightness == Brightness.dark
              ? Colors.greenAccent.shade200
              : Colors.green.shade800)
        : colors.onSurfaceVariant;
    final savedActionStyle = actionStyle.copyWith(
      backgroundColor: WidgetStatePropertyAll(colors.surfaceContainerHighest),
      foregroundColor: WidgetStatePropertyAll(checkColor),
      side: WidgetStatePropertyAll(
        BorderSide(color: completed ? checkColor : colors.outline),
      ),
    );
    final shareEnabled =
        workShareUrl(entry) != null ||
        (isSaved && entry.status != MediaStatus.planned);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TooltipTheme(
          data: TooltipTheme.of(context).copyWith(
            triggerMode: TooltipTriggerMode.longPress,
            showDuration: const Duration(seconds: 2),
          ),
          child: Row(
            key: const ValueKey('entry-actions-row'),
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: MiauSpacing.buttonGap,
            children: [
              IconButton.filled(
                style: isSaved ? savedActionStyle : actionStyle,
                tooltip: isSaved
                    ? 'Remover obra da biblioteca'
                    : status != null
                    ? 'Salve para adicionar à biblioteca'
                    : 'Adicionar a ${statusLabel(widget.kind, MediaStatus.planned)}',
                icon: Icon(isSaved ? Icons.check_rounded : Icons.add_rounded),
                onPressed: _adding
                    ? null
                    : isSaved
                    ? (widget.onDelete == null ? null : confirmDelete)
                    : status != null
                    ? null
                    : _quickAdd,
              ),
              IconButton.filled(
                key: const ValueKey('entry-more-actions'),
                style: actionStyle,
                tooltip: _posterActionsExpanded
                    ? 'Recolher opções'
                    : 'Mais opções',
                icon: const Icon(Icons.more_horiz_rounded),
                onPressed: _adding
                    ? null
                    : () => setState(
                        () => _posterActionsExpanded = !_posterActionsExpanded,
                      ),
              ),
            ],
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: Visibility(
            visible: _posterActionsExpanded,
            maintainState: true,
            child: Card(
              margin: const EdgeInsets.only(top: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: Icon(
                      favorite
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                    ),
                    title: Text(
                      favorite
                          ? 'Remover dos favoritos'
                          : 'Adicionar aos favoritos',
                    ),
                    enabled: !_adding,
                    onTap: _adding ? null : _toggleFavorite,
                  ),
                  if (!bookFanfic)
                    CommunityReviewButton(
                      entry: entry,
                      menuTile: true,
                      beforePublish: _confirmPublicationStatus,
                      readEntry: () => currentEntry,
                      onMissingWork: widget.onMissingCommunityWork,
                    ),
                  if (!entry.isSoftware)
                    ListTile(
                      leading: const Icon(Icons.rate_review_outlined),
                      title: const Text('Avaliações da crítica'),
                      enabled: !_adding,
                      onTap: _adding
                          ? null
                          : () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => ExternalCritiquesPage(
                                  work: MediaEntry.fromJson(entry.toJson()),
                                ),
                              ),
                            ),
                    ),
                  if (widget.prefs != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: WorkReminderTile(
                        reminder: reminder,
                        globallyEnabled:
                            widget.prefs!.getBool('notifications_enabled') ??
                            true,
                        onChanged: _changeReminder,
                        enabled: !_adding && status != MediaStatus.notGame,
                      ),
                    ),
                  if (widget.prefs != null && isOnlineCatalogEntry(entry))
                    ValueListenableBuilder<int>(
                      valueListenable: discoverHiddenRevision,
                      builder: (context, _, _) {
                        final hidden = isDiscoverHidden(
                          entry,
                          readHiddenDiscover(widget.prefs!),
                        );
                        return ListTile(
                          leading: Icon(
                            hidden
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          title: Text(hidden ? 'Mostrar obra' : 'Ocultar obra'),
                          subtitle: const Text('No Descobrir'),
                          enabled: !_adding,
                          onTap: _adding
                              ? null
                              : () => confirmDiscoverVisibility(
                                  context,
                                  widget.prefs!,
                                  entry,
                                  onChanged: widget.onHiddenChanged,
                                  onFeedback: (message, error) =>
                                      _showFeedback(message, error: error),
                                ),
                        );
                      },
                    ),
                  if (widget.onAddArtistCollection != null)
                    ListTile(
                      leading: const Icon(Icons.collections_bookmark_outlined),
                      title: const Text('Adicionar à coleção'),
                      enabled: !_adding,
                      onTap: _adding ? null : _addToCollection,
                    ),
                  ...bookActions,
                  ListTile(
                    leading: const Icon(Icons.share_outlined),
                    title: const Text('Compartilhar obra'),
                    enabled: shareEnabled,
                    onTap: shareEnabled ? _openShareOptions : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _quickAdd() async {
    final entry = currentEntry;
    if (entry == null || _adding || isSaved || status != null) return;
    final planned =
        MediaEntry.fromJson({
            ..._withEditedBookDetails(entry).toJson(),
            'reminder': reminder?.toJson(),
          })
          ..status = MediaStatus.planned
          ..favorite = favorite;
    final save = widget.onQuickAdd;
    if (save == null) {
      Navigator.pop(context, planned);
      return;
    }
    setState(() => _adding = true);
    try {
      final saved = await save(planned);
      if (!mounted) return;
      if (!saved) {
        _showFeedback('Não foi possível adicionar a obra.', error: true);
        return;
      }
      setState(() {
        _addedHere = true;
        currentEntry = MediaEntry.fromJson(planned.toJson());
        status = MediaStatus.planned;
      });
      _showFeedback('Obra adicionada à biblioteca');
    } catch (_) {
      _showFeedback('Não foi possível adicionar a obra.', error: true);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<bool> _saveBookForEpub() async {
    final entry = currentEntry;
    final save = widget.onQuickAdd;
    if (isSaved) return true;
    if (!book || entry == null || save == null || _adding) return false;
    final next = _withEditedBookDetails(entry)
      ..status = status ?? MediaStatus.planned
      ..favorite = favorite;
    setState(() => _adding = true);
    try {
      if (!await save(next) || !mounted) return false;
      setState(() {
        _addedHere = true;
        currentEntry = next;
        status = next.status;
      });
      return true;
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _onEpubRead(int percent) async {
    final entry = currentEntry;
    if (entry == null || !isSaved || widget.onSavePosterAction == null) return;
    if ((entry.bookProgressPercent ?? 0) == percent) return;
    final next = MediaEntry.fromJson(entry.toJson())
      ..setBookProgressPercent(percent);
    if ((next.bookProgressPercent ?? 0) == (entry.bookProgressPercent ?? 0)) {
      return;
    }
    next.history.add(
      ActivityRecord(
        DateTime.now(),
        null,
        next.status == MediaStatus.completed &&
                entry.status != MediaStatus.completed
            ? 'Livro lido'
            : 'Progresso de leitura atualizado',
      ),
    );
    if (!await _savePosterChange(next) || !mounted) return;
    setState(() {
      status = next.status;
      progress.text = '${next.progress}';
      bookPercent.text = next.bookExplicitPercent?.toString() ?? '';
    });
  }

  Future<void> openEpisodes() async {
    final entry = currentEntry;
    final prefs = widget.prefs;
    if (entry == null || prefs == null) return;
    final draft = MediaEntry.fromJson(entry.toJson())
      ..status = status ?? entry.status;
    final result = await Navigator.of(context).push<MediaEntry>(
      MaterialPageRoute(
        builder: (_) => EpisodeListPage(
          entry: draft,
          prefs: prefs,
          onMissingCommunityWork: widget.onMissingCommunityWork,
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      currentEntry = result;
      if (status != null ||
          result.status != entry.status ||
          result.progress != entry.progress) {
        status = result.status;
      }
      total.text = '${result.total}';
      progress.text = '${result.progress}';
    });
  }

  Future<void> confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir obra?'),
        content: const Text(
          'A obra será removida da biblioteca, incluindo seu histórico, progresso e avaliações.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    widget.onDelete?.call();
    Navigator.pop(context);
  }

  @override
  void dispose() {
    widget.handoffCloseController?._unbind(_handoffToken);
    _feedbackTimer?.cancel();
    _miauyomiMonitorActions.dispose();
    title.dispose();
    synopsis.dispose();
    total.dispose();
    progress.dispose();
    review.dispose();
    bookAuthor.dispose();
    bookCharacters.dispose();
    bookPublisher.dispose();
    bookPercent.dispose();
    storyPercent.dispose();
    super.dispose();
  }

  Widget _miauyomiButton(MiauyomiHandoff handoff) {
    final entry = currentEntry;
    final panel = widget.miauyomiChapters;
    final owner = MiauCloud.localAccountRevision.value;
    final identity = entry == null
        ? null
        : MiauyomiChapterHistory.editionIdentity(entry);
    bool exactEntry() {
      final current = currentEntry;
      return mounted &&
          MiauCloud.localAccountRevision.value == owner &&
          current != null &&
          current.id == entry?.id &&
          current.incarnationId == entry?.incarnationId &&
          MiauyomiChapterHistory.editionIdentity(current) == identity;
    }

    final exactPanel =
        entry != null &&
        panel is MiauyomiChapterHistoryPanel &&
        MiauyomiChapterHistory.editionIdentity(panel.entry) == identity &&
        panel.entry.id == entry.id &&
        panel.entry.incarnationId == entry.incarnationId;
    bool scopeCurrent() =>
        exactPanel &&
        exactEntry() &&
        _monitorActionsCurrent() &&
        identical(widget.miauyomiChapters, panel) &&
        panel.current();

    return MiauyomiHandoffButton(
      request: handoff,
      channel: androidServices,
      workIdentity: (entry?.id, entry?.incarnationId, identity),
      accountRevision: MiauCloud.localAccountRevision,
      linkedScopeCurrent: exactPanel ? scopeCurrent : null,
      lookupLinked: exactPanel
          ? (live) async {
              bool current() => live() && scopeCurrent();
              if (!current()) throw MiauyomiMonitorIssue.accountUnavailable;
              MiauyomiChaptersPage? page;
              var useVariants =
                  panel.loadLogicalChapters == null &&
                  panel.loadChapters != null;
              if (!useVariants) {
                final loader =
                    panel.loadLogicalChapters ?? fetchMiauyomiLogicalChapters;
                try {
                  page = await loader(
                    entry: entry,
                    ownerId: panel.ownerId,
                    current: current,
                    limit: 1,
                  );
                  if (page != null && (!page.isLogical || page.offset != 0)) {
                    throw const FormatException('Projeção lógica inválida.');
                  }
                } on MiauyomiLogicalChaptersRouteUnavailable {
                  if (!current()) throw MiauyomiMonitorIssue.accountUnavailable;
                  useVariants = true;
                }
              }
              if (useVariants) {
                final loader = panel.loadChapters ?? fetchMiauyomiChapters;
                page = await loader(
                  entry: entry,
                  ownerId: panel.ownerId,
                  current: current,
                  limit: 1,
                );
                if (page != null && (page.isLogical || page.offset != 0)) {
                  throw const FormatException(
                    'Projeção de variantes inválida.',
                  );
                }
              }
              if (!current()) throw MiauyomiMonitorIssue.accountUnavailable;
              if (page != null &&
                  (page.recordId != entry.id ||
                      page.incarnationId != entry.incarnationId)) {
                throw const FormatException('Identidade da obra inválida.');
              }
              return page?.linkActive == true ? page!.linkId : null;
            }
          : null,
    );
  }

  bool _monitorMatchesSaved() =>
      mounted &&
      currentEntry != null &&
      widget.entry != null &&
      currentEntry!.id == widget.entry!.id &&
      currentEntry!.incarnationId == widget.entry!.incarnationId &&
      MiauyomiChapterHistory.editionIdentity(currentEntry!) ==
          MiauyomiChapterHistory.editionIdentity(widget.entry!);

  bool _monitorActionsCurrent() =>
      _monitorMatchesSaved() &&
      _coverAccountRevision == MiauCloud.localAccountRevision.value;

  @override
  Widget build(BuildContext context) {
    final controller = widget.handoffCloseController;
    if (controller != null) {
      final available =
          ModalRoute.of(context)?.isCurrent == true &&
          !_adding &&
          !_editingCover &&
          !_choosingFanficFile;
      if (available && !_handoffAvailable) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && identical(controller, widget.handoffCloseController)) {
            controller.onAvailable?.call();
          }
        });
      }
      _handoffAvailable = available;
    }
    return LayoutBuilder(builder: _buildDialog);
  }

  Widget _buildDialog(BuildContext context, BoxConstraints constraints) {
    final width = MediaQuery.sizeOf(context).width;
    final desktop = useDesktopWorkDetails(width);
    final wide = desktop && width >= 1000;
    // AlertDialog reduces its content padding as text scales from 1× to 2×.
    // Match its Flutter 3.50+ geometry (14 logical-pixel reference font).
    final dialogTextScale =
        (MediaQuery.textScalerOf(context).scale(14.0) / 14.0)
            .clamp(1.0, 2.0)
            .toDouble();
    final contentHorizontalPadding =
        32.0 * (1.0 - (dialogTextScale - 1.0) * 2.0 / 3.0);
    final colors = Theme.of(context).colorScheme;
    final friendsWork =
        currentEntry == null || bookFanfic || status == MediaStatus.notGame
        ? null
        : FriendsWorkReference.fromEntry(currentEntry!);
    final miauyomiHandoff = miauyomiAndroidAvailable && currentEntry != null
        ? miauyomiHandoffFor(currentEntry!)
        : null;
    final monitorMatchesSaved = _monitorMatchesSaved();
    final monitor = widget.miauyomiChapters == null
        ? null
        : monitorMatchesSaved
        ? widget.miauyomiChapters
        : const MiauyomiMonitorSummary(
            issue: MiauyomiMonitorIssue.identityUnavailable,
          );
    final localComicActions = isSaved && currentEntry != null && !bookFanfic
        ? widget.buildLocalComicActions?.call(currentEntry!)
        : null;
    final cover = <Widget>[
      if (currentEntry != null) ...[
        if (widget.nominationEdition?.acceptsSuggestions(DateTime.now()) ==
                true &&
            widget.onNominate != null &&
            status != MediaStatus.notGame &&
            !bookFanfic &&
            (currentEntry!.kind != MediaKind.book ||
                widget.nominationEdition?.booksEnabled == true) &&
            awardCatalogId(currentEntry!) != null &&
            (int.tryParse(currentEntry!.releaseYear) ?? 0) <=
                widget.nominationEdition!.year)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('nominate-work-above-cover'),
                style: FilledButton.styleFrom(
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                ),
                onPressed: _adding
                    ? null
                    : () => widget.onNominate!(context, currentEntry!),
                icon: const Icon(Icons.emoji_events_outlined),
                label: const Text('Indicar esta obra'),
              ),
            ),
          ),
        Center(
          key: const ValueKey('entry-details-poster'),
          child: EpubLocalCover(
            bookId: book ? currentEntry!.id : null,
            child: const SizedBox.shrink(),
            imageBuilder: (provider) {
              final poster = ExpandableWorkPoster(
                url: gutenbergSavedDisplayCover(
                  currentEntry!,
                  saved: widget.isSaved == true,
                ),
                height: wide ? 220 : 200,
                kind: widget.kind,
                title: currentEntry!.title,
                imageProvider: provider,
                scopeRevision: MiauCloud.localAccountRevision,
                onEdit:
                    _adding ||
                        _editingCover ||
                        status == MediaStatus.notGame ||
                        (bookFanfic && !isSaved) ||
                        _coverAccountRevision !=
                            MiauCloud.localAccountRevision.value
                    ? null
                    : _openCoverOptions,
              );
              return widget.heroTag == null
                  ? poster
                  : Hero(tag: widget.heroTag!, child: poster);
            },
          ),
        ),
        if (_canRepairMiauyomiCover)
          Center(
            child: TextButton.icon(
              key: const ValueKey('entry-repair-miauyomi-cover'),
              onPressed: _adding || _editingCover
                  ? null
                  : _repairCoverFromMiauyomi,
              icon: _repairingMiauyomiCover
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.image_search_outlined),
              label: Text(
                _repairingMiauyomiCover
                    ? 'Buscando capa…'
                    : 'Buscar capa pelo monitorador',
              ),
            ),
          ),
        const SizedBox(height: 8),
        if (book)
          EpubDetailsActions(
            key: _epubActionsKey,
            bookId: currentEntry!.id,
            title: title.text.trim(),
            saved: isSaved,
            archiveSource: currentEntry!.sourceUrl,
            archiveAuthor: bookAuthor.text.trim(),
            showArchiveAction: false,
            archiveActionEnabled: !_adding,
            centered: true,
            ensureSaved: widget.onQuickAdd == null ? null : _saveBookForEpub,
            onRead: _onEpubRead,
            onMetadata: bookFanfic ? _useFanficMetadata : null,
            fanfic: bookFanfic,
            actionLayout: (primary, options, hasFile) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _posterActions(
                  colors,
                  bookActions: [
                    ...options,
                    if (monitor != null)
                      ListTile(
                        key: const ValueKey('entry-miauyomi-monitor-option'),
                        leading: const Icon(Icons.menu_book_outlined),
                        title: const Text('Monitoramento Miauyomi [BETA]'),
                        enabled: !_adding,
                        onTap: _adding
                            ? null
                            : () {
                                if (monitor is MiauyomiChapterHistoryPanel) {
                                  _miauyomiMonitorActions.open(
                                    context,
                                    expected: monitor,
                                  );
                                } else {
                                  Navigator.of(context).push<void>(
                                    MaterialPageRoute(
                                      builder: (context) => Scaffold(
                                        appBar: AppBar(
                                          title: const Text('Miauyomi [BETA]'),
                                        ),
                                        body: SafeArea(
                                          child: SingleChildScrollView(
                                            padding: const EdgeInsets.all(16),
                                            child: monitor,
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }
                              },
                      ),
                    if (!bookFanfic) ...[
                      if (hasFile)
                        GutenbergEditionLink(
                          id: currentEntry!.id,
                          externalIds: currentEntry!.externalIds,
                          sourceUrl: currentEntry!.sourceUrl,
                        ),
                      PersonalBookCatalogActions(
                        prefs: widget.prefs,
                        title: title.text.trim(),
                      ),
                    ],
                    if (friendsWork != null && widget.onOpenFriendsWork != null)
                      ListTile(
                        leading: const Icon(Icons.group_outlined),
                        title: const Text('Ler com amigos'),
                        enabled: !_adding,
                        onTap: _adding
                            ? null
                            : () => widget.onOpenFriendsWork!(
                                context,
                                friendsWork,
                              ),
                      ),
                    if (status != MediaStatus.notGame)
                      ListTile(
                        leading: const Icon(Icons.star_outline_rounded),
                        title: const Text('Minha avaliação'),
                        enabled: !_adding,
                        onTap: _adding ? null : _openOwnRating,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (!bookFanfic && !hasFile) ...[
                  GutenbergEditionLink(
                    id: currentEntry!.id,
                    externalIds: currentEntry!.externalIds,
                    sourceUrl: currentEntry!.sourceUrl,
                  ),
                  const SizedBox(height: 8),
                ],
                if (miauyomiHandoff == null)
                  primary
                else
                  Wrap(
                    key: const ValueKey('entry-comic-reading-actions'),
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: MiauSpacing.buttonGap,
                    runSpacing: MiauSpacing.buttonGap,
                    children: [primary, _miauyomiButton(miauyomiHandoff)],
                  ),
                if (monitor is MiauyomiChapterHistoryPanel)
                  MiauyomiMonitorActionsScope(
                    controller: _miauyomiMonitorActions,
                    current: _monitorActionsCurrent,
                    child: monitor,
                  ),
                if (localComicActions != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Center(child: localComicActions),
                  ),
              ],
            ),
          )
        else
          _posterActions(colors),
        const SizedBox(height: 8),
      ],
    ];
    final secondaryMetadata = <Widget>[
      if (currentEntry != null) ...[
        if (currentEntry!.externalRating.isNotEmpty ||
            (currentEntry!.runtimeMinutes ?? 0) > 0)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  currentEntry!.externalRating,
                  key: const ValueKey('entry-details-rating'),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  (currentEntry!.runtimeMinutes ?? 0) > 0
                      ? formatRuntime(currentEntry!.runtimeMinutes!)
                      : '',
                  key: const ValueKey('entry-details-runtime'),
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
        if (widget.kind == MediaKind.game && status != MediaStatus.notGame)
          GameEstimatePanel(entry: currentEntry!),
        if (currentEntry!.source.isNotEmpty &&
            !(book &&
                (isArchiveBookSource(
                      currentEntry!.source,
                      currentEntry!.sourceUrl,
                    ) ||
                    (!bookFanfic &&
                        (currentEntry!.source.trim() == gutenbergSource ||
                            gutenbergEditionPageFromUrl(
                                  currentEntry!.sourceUrl,
                                ) !=
                                null)))))
          _WorkSourceLink(
            name: currentEntry!.source,
            url: currentEntry!.sourceUrl,
            onFailure: () =>
                _showFeedback('Não foi possível abrir a fonte.', error: true),
          ),
      ],
    ];
    final ratingAction = OutlinedButton.icon(
      onPressed: _adding ? null : _openOwnRating,
      icon: const Icon(Icons.star_outline_rounded),
      label: const Text('Minha avaliação'),
    );
    final metadata = <Widget>[
      if (desktop) ...secondaryMetadata,
      if (!book && friendsWork != null && widget.onOpenFriendsWork != null) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _adding
              ? null
              : () => widget.onOpenFriendsWork!(context, friendsWork),
          icon: const Icon(Icons.group_outlined),
          label: Text(switch (friendsWork.kind) {
            MediaKind.book => 'Ler com amigos',
            MediaKind.game => 'Jogar com amigos',
            _ => 'Assistir com amigos',
          }),
        ),
      ],
      if (!book &&
          status != MediaStatus.notGame &&
          (status != null || currentEntry != null)) ...[
        const SizedBox(height: 8),
        ratingAction,
      ],
    ];
    final csvDetails =
        currentEntry?.bookImportDetails ?? const <String, String>{};
    String importValue(String key) {
      final value = csvDetails[key] ?? '';
      if (!key.startsWith('date')) return value;
      final date = DateTime.tryParse(value);
      return date == null
          ? ''
          : MaterialLocalizations.of(context).formatCompactDate(date);
    }

    final coverSource = switch (Uri.tryParse(currentEntry?.poster ?? '')?.host
        .toLowerCase()) {
      'public.kafka.com.br' => 'BAU',
      'uploads.mangadex.org' => 'MangaDex',
      'cdn.mangaupdates.com' => 'MangaUpdates',
      's4.anilist.co' => 'AniList',
      'cdn.myanimelist.net' => 'MyAnimeList',
      'media.kitsu.app' || 'media.kitsu.io' => 'Kitsu',
      _ => null,
    };
    final secondaryDetails = <Widget>[
      if (!desktop) ...secondaryMetadata,
      if (book && coverSource != null)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            'Capa: $coverSource',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.onSurfaceVariant),
          ),
        ),
      if (book || !imported) ...[
        const SizedBox(height: 8),
        _detailField(
          label: 'Título',
          controller: title,
          validator: _validateTitle,
        ),
      ],
      if (book) ...[
        const SizedBox(height: 8),
        _detailField(label: 'Autor(a)', controller: bookAuthor),
        const SizedBox(height: 8),
        _detailField(label: 'Editora', controller: bookPublisher),
        const SizedBox(height: 8),
        _detailField(
          label: 'Total de páginas da edição',
          controller: total,
          keyboardType: TextInputType.number,
          helperText: '0 = não sei o total',
          placeholder: 'Não informado',
          validator: _validateTotal,
          onChanged: _updateTotalMode,
        ),
      ],
      if (book) ...[
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Fanfic'),
          subtitle: const Text(
            'Estante privada. Não aparece no perfil público nem no feed.',
          ),
          value: bookFanfic,
          onChanged: _adding
              ? null
              : (value) => setState(() {
                  bookFanfic = value;
                  if (!value) _newFanficAttachment = null;
                }),
        ),
        if (bookFanfic &&
            currentEntry == null &&
            widget.onNewFanficAttachment != null)
          OutlinedButton.icon(
            icon: const Icon(Icons.attach_file_rounded),
            label: Text(
              _newFanficAttachment == null
                  ? 'Anexar ebook'
                  : 'Trocar ebook da fanfic',
            ),
            onPressed: _choosingFanficFile ? null : _pickNewFanficFile,
          ),
        if (bookFanfic && _newFanficAttachment != null)
          Text(_newFanficAttachment!.filename),
      ],

      if (book && csvDetails.isNotEmpty)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Dados importados do Papel Amassado'),
          children: [
            for (final (key, label) in const [
              ('dateAdded', 'Adicionado à estante'),
              ('dateStarted', 'Início da leitura'),
              ('dateRead', 'Término registrado no arquivo'),
              ('binding', 'Formato da edição'),
              ('originalYear', 'Ano da primeira publicação'),
              ('shelves', 'Estantes de origem'),
              ('averageRating', 'Média de notas na origem'),
              ('readCount', 'Leituras na origem'),
              ('ownedCopies', 'Exemplares na origem'),
              ('privateNotes', 'Notas privadas importadas'),
            ])
              if (importValue(key).isNotEmpty)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(label),
                  subtitle: Text(importValue(key)),
                ),
            if (csvDetails['spoiler'] == 'true')
              const ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Resenha marcada com spoiler no arquivo'),
              ),
          ],
        ),
      if (book &&
          imported &&
          (currentEntry!.releaseYear.isNotEmpty ||
              currentEntry!.bookIsbn.isNotEmpty ||
              currentEntry!.platforms.isNotEmpty)) ...[
        Text(
          [
            if (currentEntry!.releaseYear.isNotEmpty) currentEntry!.releaseYear,
            ...currentEntry!.platforms.take(3),
            if (currentEntry!.bookIsbn.isNotEmpty)
              'ISBN ${currentEntry!.bookIsbn}',
          ].join(' · '),
        ),
      ],
      if (book)
        BookCreditsPanel(
          key: ValueKey('book-credits:${currentEntry?.id}'),
          entry: currentEntry,
          characters: bookCharacters,
          showAuthor:
              currentEntry != null && bookCreditsWorkKey(currentEntry!) != null,
        ),
    ];
    final description = <Widget>[
      const SizedBox(height: 16),
      Text('Sinopse', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 6),
      AdaptiveSynopsisText(
        synopsis.text.trim().isEmpty ? 'Sinopse indisponível.' : synopsis.text,
        // Match the dialog's horizontal insets, content padding, and wide row.
        // The LayoutBuilder is outside the intrinsically sized AlertDialog.
        availableWidth:
            min(
              wide ? 900.0 : 560.0,
              constraints.maxWidth -
                  MediaQuery.viewInsetsOf(context).horizontal -
                  32,
            ) -
            contentHorizontalPadding -
            (wide && currentEntry != null ? 274 : 0),
      ),
      if (!bookFanfic &&
          status != MediaStatus.notGame &&
          (currentEntry == null ||
              book ||
              missingWorkMetadata(currentEntry!) ||
              currentEntry!.source.isEmpty)) ...[
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: _adding
                ? null
                : () => _matchMetadata(editBookMetadata: book),
            icon: const Icon(Icons.manage_search_rounded),
            label: Text(
              currentEntry == null
                  ? 'Buscar correspondência no catálogo'
                  : book
                  ? 'Buscar ou trocar capa e sinopse'
                  : 'Completar capa e sinopse',
            ),
          ),
        ),
      ],
    ];
    final statusSelector = MiauStatusSelector(
      kind: widget.kind,
      value: status,
      onChanged: (value) => setState(() {
        status = value;
        final count = int.tryParse(total.text) ?? 0;
        if (status == MediaStatus.completed && count > 0) {
          progress.text = '$count';
        }
      }),
    );
    final year = currentEntry?.releaseYear.trim() ?? '';
    final workTitle = currentEntry == null
        ? 'Nova obra'
        : '${title.text.trim()}${year.isEmpty ? '' : ' ($year)'}';
    final dialog = AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: BoxConstraints(maxWidth: wide ? 900 : 560),
      title: Text(workTitle),
      clipBehavior: Clip.antiAlias,
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      actionsPadding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      buttonPadding: EdgeInsets.zero,
      content: SizedBox(
        width: wide ? 900 : 560,
        child: ClipRect(
          child: SingleChildScrollView(
            clipBehavior: Clip.hardEdge,
            padding: const EdgeInsets.only(bottom: 16),
            child: Form(
              key: form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (wide && currentEntry != null)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 250,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: cover,
                          ),
                        ),
                        const SizedBox(width: 24),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              statusSelector,
                              const SizedBox(height: 8),
                              ...metadata,
                              ...description,
                            ],
                          ),
                        ),
                      ],
                    )
                  else ...[
                    ...cover,
                    if (currentEntry != null) ...[
                      const SizedBox(height: 8),
                      statusSelector,
                      const SizedBox(height: 8),
                      ...metadata,
                    ],
                    ...description,
                  ],
                  if (desktop && !book)
                    ...secondaryDetails
                  else if (secondaryDetails.isNotEmpty)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('Mais detalhes'),
                      initiallyExpanded: currentEntry == null,
                      maintainState: true,
                      children: secondaryDetails,
                    ),
                  if (currentEntry != null &&
                      status != MediaStatus.notGame &&
                      sharedCatalogEnabled &&
                      steamPriceAppId(currentEntry!) != null)
                    GamePricesPanel(
                      key: ValueKey(steamPriceAppId(currentEntry!)),
                      appId: steamPriceAppId(currentEntry!)!,
                    )
                  else if (currentEntry != null &&
                      !book &&
                      (imported || isOnlineCatalogEntry(currentEntry!)))
                    WorkAvailabilityPanel(
                      key: ValueKey((
                        currentEntry!.id,
                        currentEntry!.sourceUrl,
                        (currentEntry!.externalIds.toList()..sort()).join('|'),
                      )),
                      entry: currentEntry!,
                      showGamePrices: status != MediaStatus.notGame,
                    ),
                  const SizedBox(height: 12),
                  if (currentEntry == null)
                    Align(
                      alignment: Alignment.centerRight,
                      child: IconButton(
                        tooltip: favorite
                            ? 'Remover dos favoritos'
                            : 'Adicionar aos favoritos',
                        isSelected: favorite,
                        icon: Icon(
                          Icons.favorite_border_rounded,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                        selectedIcon: Icon(
                          Icons.favorite_rounded,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        onPressed: _adding ? null : _toggleFavorite,
                      ),
                    ),
                  if (currentEntry == null) statusSelector,
                  if (currentEntry == null &&
                      status != null &&
                      status != MediaStatus.notGame) ...[
                    const SizedBox(height: 8),
                    ratingAction,
                  ],
                  if (currentEntry == null &&
                      widget.prefs != null &&
                      status != null &&
                      status != MediaStatus.notGame) ...[
                    const SizedBox(height: 8),
                    WorkReminderTile(
                      reminder: reminder,
                      globallyEnabled:
                          widget.prefs!.getBool('notifications_enabled') ??
                          true,
                      onChanged: _changeReminder,
                    ),
                  ],
                  if (episodic &&
                      currentEntry != null &&
                      widget.prefs != null) ...[
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.center,
                      child: OutlinedButton.icon(
                        onPressed: openEpisodes,
                        icon: const Icon(Icons.video_library_outlined),
                        label: const Text('Temporadas e episódios'),
                      ),
                    ),
                  ],
                  if (book) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Progresso de leitura',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Porcentagem'),
                          selected: _bookProgressByPercent,
                          onSelected: (_) {
                            setState(() {
                              if (!_bookProgressByPercent &&
                                  bookPercent.text.trim().isEmpty) {
                                final count = int.tryParse(total.text) ?? 0;
                                final read = int.tryParse(progress.text) ?? 0;
                                if (count > 0) {
                                  bookPercent.text =
                                      '${((read * 100) ~/ count).clamp(0, 100)}';
                                }
                              }
                              _bookProgressByPercent = true;
                            });
                          },
                        ),
                        ChoiceChip(
                          label: const Text('Páginas'),
                          selected: !_bookProgressByPercent,
                          onSelected: (int.tryParse(total.text) ?? 0) <= 0
                              ? null
                              : (_) {
                                  setState(() {
                                    if (_bookProgressByPercent &&
                                        (int.tryParse(bookPercent.text) ?? 0) >
                                            0 &&
                                        (int.tryParse(progress.text) ?? 0) ==
                                            0) {
                                      progress.clear();
                                    }
                                    _bookProgressByPercent = false;
                                  });
                                },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_bookProgressByPercent)
                      TextFormField(
                        controller: bookPercent,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Progresso de leitura (%)',
                          suffixText: '%',
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return null;
                          }
                          final percent = int.tryParse(value);
                          return percent == null || percent < 0 || percent > 100
                              ? 'Informe um valor de 0 a 100'
                              : null;
                        },
                      )
                    else
                      TextFormField(
                        controller: progress,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Páginas lidas',
                        ),
                        validator: (value) {
                          final count = int.tryParse(value ?? '') ?? -1;
                          final limit = int.tryParse(total.text) ?? 0;
                          return count < 0 || count > limit
                              ? 'Progresso inválido'
                              : null;
                        },
                      ),
                  ],
                  if (episodic && !imported) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: total,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Total de episódios',
                        helperText: '0 = desconhecido',
                      ),
                      validator: (value) =>
                          (int.tryParse(value ?? '') ?? -1) < 0
                          ? 'Total inválido'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: progress,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Episódios vistos',
                      ),
                      validator: (value) {
                        final count = int.tryParse(value ?? '') ?? -1;
                        final limit = int.tryParse(total.text) ?? 0;
                        return count < 0 || (limit > 0 && count > limit)
                            ? 'Progresso inválido'
                            : null;
                      },
                    ),
                  ],
                  if (widget.kind == MediaKind.game &&
                      status == MediaStatus.active) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: storyPercent,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Progresso da história (%)',
                        helperText: 'Opcional · informe de 0 a 100',
                        suffixText: '%',
                      ),
                      validator: (value) {
                        final text = value?.trim() ?? '';
                        if (text.isEmpty) return null;
                        final number = int.tryParse(text);
                        return number == null || number < 0 || number > 100
                            ? 'Informe um número de 0 a 100'
                            : null;
                      },
                    ),
                  ],
                  if (!book &&
                      currentEntry != null &&
                      imported &&
                      widget.kind != MediaKind.game)
                    WorkCreditsPanel(
                      key: ValueKey('credits:${currentEntry!.id}'),
                      entry: currentEntry!,
                      onFavoriteChanged: widget.onHiddenChanged,
                      onOpenWork: widget.onOpenArtistWork,
                      onAddToCollection: widget.onAddArtistCollection,
                    ),
                  if (currentEntry != null &&
                      widget.prefs != null &&
                      supportsEpisodeRatingHeatmap(currentEntry!))
                    EpisodeRatingHeatmapPanel(
                      key: ValueKey('episode-ratings:${currentEntry!.id}'),
                      entry: currentEntry!,
                      prefs: widget.prefs!,
                    ),
                  if (currentEntry != null &&
                      supportsSimilarWorks(currentEntry!))
                    WorkSimilarPanel(
                      key: ValueKey('similar:${currentEntry!.id}'),
                      entry: currentEntry!,
                      onOpenWork: widget.onOpenArtistWork,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: _groupEntryDialogActions([
        if (isSaved && widget.onDelete != null)
          IconButton(
            tooltip: 'Excluir obra',
            style: IconButton.styleFrom(
              foregroundColor: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFFFF6B6B)
                  : const Color(0xFFC62828),
              minimumSize: const Size(48, 48),
              visualDensity: VisualDensity.standard,
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            onPressed: confirmDelete,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 16),
          ),
          onPressed:
              (status == null && rating <= 0) || _adding || _choosingFanficFile
              ? null
              : () async {
                  if (_validateTitle(title.text) != null ||
                      (book && _validateTotal(total.text) != null) ||
                      !form.currentState!.validate()) {
                    _showFeedback(
                      'Confira os campos em Mais detalhes e Progresso.',
                      error: true,
                    );
                    return;
                  }
                  final changedRating =
                      rating > 0 && rating != (currentEntry?.rating ?? 0);
                  final changedReview =
                      review.text.trim().isNotEmpty &&
                      review.text != (currentEntry?.review ?? '');
                  var markCompletion = false;
                  if ((changedRating || changedReview) &&
                      needsReviewStatus(widget.kind, status)) {
                    final choice = await askReviewStatus(
                      context,
                      widget.kind,
                      noStatus: status == null,
                    );
                    if (!mounted || choice == null) return;
                    markCompletion = choice == ReviewStatusChoice.completed;
                    status = reviewStatusAfter(status, choice);
                  }
                  if (!mounted || !context.mounted || status == null) return;
                  final count = int.tryParse(total.text) ?? 0;
                  var watched = int.tryParse(progress.text) ?? 0;
                  if (status == MediaStatus.completed && count > 0) {
                    watched = count;
                  }
                  final enteredPercent = _bookProgressByPercent
                      ? int.tryParse(bookPercent.text.trim())
                      : null;
                  final percent = !book
                      ? null
                      : status == MediaStatus.completed
                      ? (count == 0 || enteredPercent != null ? 100 : null)
                      : enteredPercent;
                  final nextReading =
                      percent ??
                      (count > 0
                          ? ((watched * 100) ~/ count).clamp(0, 100)
                          : null);
                  final changedReading =
                      book &&
                      (currentEntry != null || (nextReading ?? 0) > 0) &&
                      (nextReading != currentEntry?.bookProgressPercent ||
                          (percent == null &&
                              count > 0 &&
                              watched != (currentEntry?.progress ?? 0)));
                  final finishedBook =
                      book &&
                      status == MediaStatus.completed &&
                      currentEntry?.status != MediaStatus.completed;
                  final finishedFilm =
                      widget.kind == MediaKind.film &&
                      status == MediaStatus.completed &&
                      (!isSaved ||
                          currentEntry?.status != MediaStatus.completed);
                  final fanficFile = _newFanficAttachment;
                  if (bookFanfic && fanficFile != null) {
                    widget.onNewFanficAttachment?.call(fanficFile);
                  }
                  Navigator.pop(
                    context,
                    MediaEntry(
                      id:
                          currentEntry?.id ??
                          DateTime.now().microsecondsSinceEpoch.toString(),
                      incarnationId: currentEntry?.incarnationId,
                      title: title.text.trim(),
                      kind: widget.kind,
                      synopsis: synopsis.text,
                      status: status!,
                      total: count,
                      progress: book && count == 0 ? 0 : watched,
                      bookAuthor: book ? bookAuthor.text.trim() : '',
                      bookPublisher: book ? bookPublisher.text.trim() : '',
                      bookCharacters: book
                          ? normalizeBookCharacters(
                              bookCharacters.text.split('\n'),
                            )
                          : const [],
                      bookFanfic: book && bookFanfic,
                      bookIsbn: currentEntry?.bookIsbn ?? '',
                      bookLanguage: currentEntry?.bookLanguage ?? '',
                      bookImportDetails:
                          currentEntry?.bookImportDetails ?? const {},
                      bookPercent: percent,
                      rating: rating,
                      review: review.text,
                      privateReview: bookFanfic || privateReview,
                      privateEpisodeReviews:
                          currentEntry?.privateEpisodeReviews,
                      poster: currentEntry?.poster ?? '',
                      externalRating: currentEntry?.externalRating ?? '',
                      source: currentEntry?.source ?? '',
                      sourceUrl: currentEntry?.sourceUrl ?? '',
                      externalIds: currentEntry?.externalIds ?? const [],
                      comicCatalogTitles:
                          currentEntry?.comicCatalogTitles ?? const [],
                      history: [
                        ...?currentEntry?.history,
                        if (finishedBook || changedReading)
                          ActivityRecord(
                            DateTime.now(),
                            null,
                            finishedBook
                                ? 'Livro lido'
                                : 'Progresso de leitura atualizado',
                          ),
                        if (finishedFilm ||
                            (markCompletion && widget.kind == MediaKind.game))
                          ActivityRecord(
                            DateTime.now(),
                            null,
                            widget.kind == MediaKind.game
                                ? 'Jogo concluído'
                                : 'Filme assistido',
                            minutes: widget.kind == MediaKind.film
                                ? currentEntry?.runtimeMinutes
                                : null,
                          ),
                      ],
                      favorite: favorite,
                      gameStoryPercent:
                          widget.kind == MediaKind.game &&
                              status == MediaStatus.active
                          ? int.tryParse(storyPercent.text.trim())
                          : currentEntry?.gameStoryPercent,
                      gameHundredPercent:
                          currentEntry?.gameHundredPercent ?? false,
                      gamePlatinum: currentEntry?.gamePlatinum ?? false,
                      favoriteEpisodes: currentEntry?.favoriteEpisodes,
                      playtimeSnapshots: currentEntry?.playtimeSnapshots,
                      steamAppId: currentEntry?.steamAppId,
                      steamMinutes: currentEntry?.steamMinutes,
                      steamUnlocked: currentEntry?.steamUnlocked,
                      steamAchievements: currentEntry?.steamAchievements,
                      steamLastPlayed: currentEntry?.steamLastPlayed,
                      playStation: currentEntry?.playStation,
                      subRatings: currentEntry?.subRatings,
                      subReviews: currentEntry?.subReviews,
                      subEmotions: currentEntry?.subEmotions,
                      releaseYear: currentEntry?.releaseYear ?? '',
                      runtimeMinutes: currentEntry?.runtimeMinutes,
                      reminder: reminder,
                      genres: currentEntry?.genres ?? const [],
                      platforms: currentEntry?.platforms ?? const [],
                      watchedEpisodes:
                          currentEntry != null &&
                              watched == currentEntry!.progress &&
                              (count == 0 ||
                                  currentEntry!.watchedEpisodes.every(
                                    (n) => n <= count,
                                  )) &&
                              !(status == MediaStatus.completed && count > 0)
                          ? currentEntry!.watchedEpisodes
                          : null,
                    ),
                  );
                },
          child: const Text('Salvar'),
        ),
      ]),
    );
    return Stack(
      alignment: Alignment.center,
      children: [
        dialog,
        if (_feedback != null)
          Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 40),
                  child: Semantics(
                    liveRegion: true,
                    child: Material(
                      key: const ValueKey('entry-action-feedback'),
                      color: _feedbackError
                          ? colors.errorContainer
                          : colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(18),
                      elevation: 8,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _feedbackError
                                  ? Icons.error_outline_rounded
                                  : Icons.check_circle_outline_rounded,
                              color: _feedbackError
                                  ? colors.onErrorContainer
                                  : colors.onSurface,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                _feedback!,
                                style: TextStyle(
                                  color: _feedbackError
                                      ? colors.onErrorContainer
                                      : colors.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Justify the work synopsis only when Flutter's actual glyph gaps stay close
/// to their naturally aligned widths. Never change the text or its breaks.
class AdaptiveSynopsisText extends StatelessWidget {
  const AdaptiveSynopsisText(
    this.text, {
    super.key,
    required this.availableWidth,
  });

  final String text;
  final double availableWidth;

  @override
  Widget build(BuildContext context) {
    final defaults = DefaultTextStyle.of(context);
    final media = MediaQuery.of(context);
    final direction = Directionality.of(context);
    final locale = Localizations.maybeLocaleOf(context);
    final style = defaults.style;
    final fontSize = style.fontSize ?? 14.0;
    final scaledSize = media.textScaler.scale(fontSize);
    final naturalAlignment = defaults.textAlign ?? TextAlign.start;
    final mayJustify =
        naturalAlignment == TextAlign.start &&
        direction == TextDirection.ltr &&
        defaults.softWrap &&
        defaults.maxLines == null &&
        defaults.textWidthBasis == TextWidthBasis.parent &&
        !media.boldText &&
        media.letterSpacingOverride == null &&
        media.wordSpacingOverride == null &&
        media.lineHeightScaleFactorOverride == null &&
        availableWidth.isFinite &&
        availableWidth >= scaledSize * 12 &&
        scaledSize <= fontSize * 1.5 &&
        text.length <= 6000 &&
        !RegExp(
          r'[\u0590-\u08ff\u200e\u200f\u202a-\u202e\u2066-\u2069\ufb1d-\ufefc]',
        ).hasMatch(text);
    final align =
        mayJustify &&
            _modestJustification(
              style,
              direction,
              locale,
              media.textScaler,
              defaults.textHeightBehavior,
              scaledSize,
            )
        ? TextAlign.justify
        : naturalAlignment;
    return Text(text, textAlign: align);
  }

  bool _modestJustification(
    TextStyle style,
    TextDirection direction,
    Locale? locale,
    TextScaler scaler,
    TextHeightBehavior? heightBehavior,
    double scaledSize,
  ) {
    TextPainter measure(TextAlign align) => TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textAlign: align,
      locale: locale,
      textScaler: scaler,
      textHeightBehavior: heightBehavior,
      textWidthBasis: TextWidthBasis.parent,
    )..layout(minWidth: availableWidth, maxWidth: availableWidth);

    final natural = measure(TextAlign.start);
    final justified = measure(TextAlign.justify);
    try {
      final lines = natural.computeLineMetrics();
      final justifiedLines = justified.computeLineMetrics();
      if (lines.length != justifiedLines.length || lines.length > 60) {
        return false;
      }
      var measured = false;
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final other = justifiedLines[i];
        if (line.hardBreak != other.hardBreak) return false;
        if (line.hardBreak) continue;
        measured = true;
        final range = natural.getLineBoundary(
          natural.getPositionForOffset(
            Offset(line.left + 0.1, line.baseline - line.ascent / 2),
          ),
        );
        final otherRange = justified.getLineBoundary(
          justified.getPositionForOffset(
            Offset(other.left + 0.1, other.baseline - other.ascent / 2),
          ),
        );
        if (range != otherRange ||
            !range.isValid ||
            range.isCollapsed ||
            range.end > text.length) {
          return false;
        }
        final lineText = text.substring(range.start, range.end).trimRight();
        // Reject tabs, multiple spaces, wrapped word fragments, or short lines.
        if (lineText.startsWith(' ') ||
            RegExp(r'[^\S ]| {2,}').hasMatch(lineText) ||
            (range.start > 0 &&
                !RegExp(r'\s').hasMatch(text[range.start - 1])) ||
            (range.start + lineText.length < text.length &&
                !RegExp(r'\s').hasMatch(text[range.start + lineText.length]))) {
          return false;
        }
        final words = RegExp(r'[^ ]+').allMatches(lineText).toList();
        if (words.length < 4) return false;
        final gaps = <double>[];
        final expandedGaps = <double>[];
        for (var w = 1; w < words.length; w++) {
          final previous = TextSelection(
            baseOffset: range.start + words[w - 1].start,
            extentOffset: range.start + words[w - 1].end,
          );
          final next = TextSelection(
            baseOffset: range.start + words[w].start,
            extentOffset: range.start + words[w].end,
          );
          final a = natural.getBoxesForSelection(previous);
          final b = natural.getBoxesForSelection(next);
          final c = justified.getBoxesForSelection(previous);
          final d = justified.getBoxesForSelection(next);
          if (a.length != 1 ||
              b.length != 1 ||
              c.length != 1 ||
              d.length != 1 ||
              a.single.direction != direction ||
              b.single.direction != direction ||
              c.single.direction != direction ||
              d.single.direction != direction) {
            return false;
          }
          gaps.add(b.single.left - a.single.right);
          expandedGaps.add(d.single.left - c.single.right);
        }
        for (var g = 0; g < gaps.length; g++) {
          final gap = gaps[g];
          final expanded = expandedGaps[g];
          // Cap both additional whitespace and total visible whitespace.
          if (gap <= 0 ||
              !gap.isFinite ||
              !expanded.isFinite ||
              expanded < gap - 0.5 ||
              expanded > scaledSize * 0.55 ||
              expanded - gap > min(2.0, gap * 0.6)) {
            return false;
          }
        }
      }
      return measured;
    } finally {
      natural.dispose();
      justified.dispose();
    }
  }
}

class _WorkRatingDialog extends StatefulWidget {
  const _WorkRatingDialog({
    required this.rating,
    required this.review,
    required this.privateReview,
    required this.forcePrivate,
  });

  final double rating;
  final String review;
  final bool privateReview;
  final bool forcePrivate;

  @override
  State<_WorkRatingDialog> createState() => _WorkRatingDialogState();
}

class _WorkRatingDialogState extends State<_WorkRatingDialog> {
  late double _rating = widget.rating;
  late bool _private = widget.forcePrivate || widget.privateReview;
  late final _review = TextEditingController(text: widget.review);

  @override
  void dispose() {
    _review.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Minha avaliação'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _rating == 0
                ? 'Sem nota'
                : '${_rating.toStringAsFixed(_rating % 1 == 0 ? 0 : 1).replaceAll(".", ",")} de 5',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Center(
            child: RatingStars(
              rating: _rating,
              onChanged: (value) => setState(() => _rating = value),
            ),
          ),
          if (_rating > 0)
            TextButton(
              onPressed: () => setState(() => _rating = 0),
              child: const Text('Remover nota'),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _review,
            minLines: 3,
            maxLines: 6,
            maxLength: 2000,
            decoration: const InputDecoration(labelText: 'Resenha (opcional)'),
          ),
          if (widget.forcePrivate)
            const Text('Avaliação privada da fanfic.')
          else
            Row(
              children: [
                const Expanded(child: Text('Visibilidade da avaliação')),
                ReviewVisibilityButton(
                  isPrivate: _private,
                  onChanged: (value) async {
                    if (await confirmLegacyReviewVisibility(
                          context,
                          wasPrivate: _private,
                          nextPrivate: value,
                          legacyText: widget.review,
                        ) &&
                        mounted) {
                      setState(() => _private = value);
                    }
                  },
                ),
              ],
            ),
          const SizedBox(height: 8),
          const Text('As alterações são confirmadas ao salvar a ficha.'),
        ],
      ),
    ),
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (
          rating: _rating,
          review: _review.text,
          privateReview: widget.forcePrivate || _private,
        )),
        child: const Text('Aplicar avaliação'),
      ),
    ],
  );
}

class _WorkSourceLink extends StatelessWidget {
  const _WorkSourceLink({
    required this.name,
    required this.url,
    required this.onFailure,
  });

  final String name;
  final String url;
  final VoidCallback onFailure;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        !const ['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      return Text(name);
    }
    final theme = Theme.of(context);
    final linkColor = theme.brightness == Brightness.dark
        ? const Color(0xFF90CAF9)
        : const Color(0xFF1565C0);
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: linkColor,
          padding: const EdgeInsets.symmetric(vertical: 2),
          minimumSize: const Size(0, 40),
          tapTargetSize: MaterialTapTargetSize.padded,
          alignment: Alignment.centerLeft,
        ),
        onPressed: () async {
          try {
            final opened = await launchUrl(
              uri,
              mode: LaunchMode.externalApplication,
            );
            if (!opened && context.mounted) onFailure();
          } catch (_) {
            if (context.mounted) onFailure();
          }
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                name,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: linkColor,
                  decoration: TextDecoration.underline,
                  decorationColor: linkColor,
                ),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.open_in_new_rounded, size: 16),
          ],
        ),
      ),
    );
  }
}

List<Widget> _groupEntryDialogActions(List<Widget> actions) {
  // Cancel and Save always come last; a saved work can add a leading delete.
  assert(actions.length == 2 || actions.length == 3);
  final hasDelete = actions.length == 3;
  return [
    Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (hasDelete) ...[
          actions.first,
          const SizedBox(width: discoverCardSpacing),
        ],
        Expanded(
          child: OverflowBar(
            alignment: MainAxisAlignment.end,
            spacing: discoverCardSpacing,
            overflowAlignment: OverflowBarAlignment.end,
            overflowSpacing: discoverCardSpacing,
            children: actions.sublist(hasDelete ? 1 : 0),
          ),
        ),
      ],
    ),
  ];
}

Future<int?> showDurationDialog(BuildContext context, int? initial) async {
  return showDialog<int>(
    context: context,
    builder: (_) => ActivityDurationDialog(initial: initial),
  );
}

class ActivityDurationDialog extends StatefulWidget {
  const ActivityDurationDialog({super.key, this.initial});
  final int? initial;

  @override
  State<ActivityDurationDialog> createState() => _ActivityDurationDialogState();
}

class _ActivityDurationDialogState extends State<ActivityDurationDialog> {
  late final controller = TextEditingController(
    text: widget.initial?.toString() ?? '',
  );
  final form = GlobalKey<FormState>();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Tempo da atividade'),
    content: Form(
      key: form,
      child: TextFormField(
        controller: controller,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Minutos (opcional)'),
        validator: (value) {
          if (value == null || value.trim().isEmpty) return null;
          final number = int.tryParse(value.trim());
          return number == null || number < 1 || number > 100000
              ? 'Informe uma duração válida.'
              : null;
        },
      ),
    ),
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, 0),
        child: const Text('Sem duração'),
      ),
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate()) {
            Navigator.pop(context, int.tryParse(controller.text.trim()) ?? 0);
          }
        },
        child: const Text('Salvar'),
      ),
    ],
  );
}

class BookMetadataUpdateDialog extends StatefulWidget {
  const BookMetadataUpdateDialog({
    super.key,
    required this.candidate,
    required this.coverAvailable,
    required this.summaryAvailable,
    required this.initialCover,
    required this.initialSummary,
  });

  final MediaEntry candidate;
  final bool coverAvailable;
  final bool summaryAvailable;
  final bool initialCover;
  final bool initialSummary;

  @override
  State<BookMetadataUpdateDialog> createState() =>
      _BookMetadataUpdateDialogState();
}

class _BookMetadataUpdateDialogState extends State<BookMetadataUpdateDialog> {
  late bool useCover = widget.coverAvailable && widget.initialCover;
  late bool useSummary = widget.summaryAvailable && widget.initialSummary;
  bool expanded = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _buildDialog);

  Widget _buildDialog(BuildContext context, BoxConstraints constraints) {
    final theme = Theme.of(context);
    final text = cleanCatalogSynopsis(widget.candidate.synopsis);
    final summaryStyle = theme.textTheme.bodyMedium;
    // AlertDialog measures its content intrinsically. Measure the synopsis
    // against the route's available width before entering that subtree;
    // a LayoutBuilder inside it cannot answer intrinsic size requests.
    final availableWidth =
        constraints.maxWidth -
        MediaQuery.viewInsetsOf(context).horizontal -
        32 -
        40;
    final contentWidth = availableWidth.clamp(1.0, 520.0).toDouble();
    final painter = TextPainter(
      text: TextSpan(text: text, style: summaryStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 5,
      ellipsis: '…',
    )..layout(maxWidth: contentWidth);
    final long = painter.didExceedMaxLines;
    painter.dispose();
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 560),
      scrollable: true,
      title: const Text('Escolher o que atualizar'),
      contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
      content: SizedBox(
        key: const ValueKey('book-metadata-update-content'),
        width: contentWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.candidate.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
            if (widget.coverAvailable) ...[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Usar esta capa'),
                value: useCover,
                onChanged: (value) => setState(() => useCover = value ?? false),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Image.network(
                  widget.candidate.poster,
                  width: 76,
                  height: 112,
                  cacheHeight: (112 * MediaQuery.devicePixelRatioOf(context))
                      .round(),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      const Text('Prévia da capa indisponível'),
                ),
              ),
            ],
            if (widget.summaryAvailable) ...[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Usar esta sinopse'),
                value: useSummary,
                onChanged: (value) =>
                    setState(() => useSummary = value ?? false),
              ),
              Text(
                text,
                style: summaryStyle,
                maxLines: expanded ? null : 5,
                overflow: expanded ? null : TextOverflow.ellipsis,
              ),
              if (long)
                TextButton(
                  onPressed: () => setState(() => expanded = !expanded),
                  child: Text(expanded ? 'Recolher' : 'Ler mais'),
                ),
            ],
          ],
        ),
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: useCover || useSummary
              ? () => Navigator.pop(context, (
                  cover: useCover,
                  summary: useSummary,
                ))
              : null,
          child: const Text('Aplicar seleção'),
        ),
      ],
    );
  }
}
