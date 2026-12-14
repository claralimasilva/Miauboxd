part of 'main.dart';

class MiauStatusSelector extends StatelessWidget {
  const MiauStatusSelector({
    super.key,
    required this.kind,
    required this.value,
    required this.onChanged,
  });

  final MediaKind kind;
  final MediaStatus value;
  final ValueChanged<MediaStatus> onChanged;

  IconData statusIcon(MediaStatus status) => switch (status) {
    MediaStatus.planned => Icons.favorite_border_rounded,
    MediaStatus.active => Icons.play_circle_outline_rounded,
    MediaStatus.completed => Icons.check_circle_outline_rounded,
    MediaStatus.paused => Icons.pause_circle_outline_rounded,
    MediaStatus.dropped => Icons.remove_circle_outline_rounded,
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
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              Icon(statusIcon(value), color: colors.onPrimaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Status da obra',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    Text(
                      statusLabel(kind, value),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.expand_more_rounded, color: colors.onPrimaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}

class EntryDialog extends StatefulWidget {
  const EntryDialog({super.key, required this.kind, this.entry});

  final MediaKind kind;
  final MediaEntry? entry;

  @override
  State<EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<EntryDialog> {
  late final title = TextEditingController(text: widget.entry?.title);
  late final synopsis = TextEditingController(text: widget.entry?.synopsis);
  late final total = TextEditingController(text: '${widget.entry?.total ?? 0}');
  late final progress = TextEditingController(
    text: '${widget.entry?.progress ?? 0}',
  );
  late final review = TextEditingController(text: widget.entry?.review);
  late MediaStatus status = widget.entry?.status ?? MediaStatus.planned;
  late double rating = widget.entry?.rating ?? 0;
  late bool favorite = widget.entry?.favorite ?? false;
  final form = GlobalKey<FormState>();
  bool get imported => widget.entry?.source.isNotEmpty ?? false;

  @override
  void dispose() {
    title.dispose();
    synopsis.dispose();
    total.dispose();
    progress.dispose();
    review.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    constraints: const BoxConstraints(maxWidth: 560),
    title: Text(widget.entry == null ? 'Nova obra' : 'Detalhes da obra'),
    clipBehavior: Clip.antiAlias,
    contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
    actionsPadding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
    content: SizedBox(
      width: 560,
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
                if (widget.entry != null) ...[
                  Center(
                    child: MediaPoster(url: widget.entry!.poster, height: 180),
                  ),
                  Text(widget.entry!.externalRating),
                  if (widget.entry!.runtimeMinutes != null &&
                      widget.entry!.runtimeMinutes! > 0)
                    Text(
                      'Duração: ${formatRuntime(widget.entry!.runtimeMinutes!)}',
                    ),
                  if (widget.kind == MediaKind.game)
                    GameEstimatePanel(entry: widget.entry!),
                  Text(widget.entry!.source),
                  SelectableText(widget.entry!.sourceUrl),
                  if (widget.entry!.status != MediaStatus.planned)
                    OutlinedButton.icon(
                      onPressed: () => openShareCard(context, widget.entry!),
                      icon: const Icon(Icons.share_outlined),
                      label: const Text('Compartilhar card'),
                    ),
                ],
                if (imported) ...[
                  const SizedBox(height: 12),
                  Text(
                    widget.entry!.title,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Sinopse',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    widget.entry!.synopsis.isEmpty
                        ? 'Sinopse indisponível.'
                        : widget.entry!.synopsis,
                  ),
                ] else ...[
                  TextFormField(
                    controller: title,
                    decoration: const InputDecoration(labelText: 'Título'),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Informe um título'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: synopsis,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Sinopse'),
                  ),
                ],
                if (widget.entry != null && imported)
                  WorkAvailabilityPanel(entry: widget.entry!),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Favorito'),
                  secondary: Icon(
                    favorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                  ),
                  value: favorite,
                  onChanged: (value) => setState(() => favorite = value),
                ),
                MiauStatusSelector(
                  kind: widget.kind,
                  value: status,
                  onChanged: (value) => setState(() {
                    status = value;
                    final count = int.tryParse(total.text) ?? 0;
                    if (status == MediaStatus.completed && count > 0) {
                      progress.text = '$count';
                    }
                  }),
                ),
                if (widget.kind == MediaKind.series ||
                    widget.kind == MediaKind.anime) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: total,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Total de episódios',
                      helperText: '0 = desconhecido',
                    ),
                    validator: (value) => (int.tryParse(value ?? '') ?? -1) < 0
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
                const SizedBox(height: 12),
                Text(
                  'Minha avaliação: ${rating == 0 ? 'Sem nota' : rating}',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Center(
                  child: RatingStars(
                    rating: rating,
                    onChanged: (value) => setState(() => rating = value),
                  ),
                ),
                SliderTheme(
                  data: SliderTheme.of(
                    context,
                  ).copyWith(showValueIndicator: ShowValueIndicator.never),
                  child: Slider(
                    value: rating,
                    max: 5,
                    divisions: 10,
                    onChanged: (value) => setState(() => rating = value),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: review,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Resenha (opcional)',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          if (!form.currentState!.validate()) return;
          final count = int.tryParse(total.text) ?? 0;
          var watched = int.tryParse(progress.text) ?? 0;
          if (status == MediaStatus.completed && count > 0) {
            watched = count;
          }
          Navigator.pop(
            context,
            MediaEntry(
              id:
                  widget.entry?.id ??
                  DateTime.now().microsecondsSinceEpoch.toString(),
              title: title.text.trim(),
              kind: widget.kind,
              synopsis: synopsis.text,
              status: status,
              total: count,
              progress: watched,
              rating: rating,
              review: review.text,
              poster: widget.entry?.poster ?? '',
              externalRating: widget.entry?.externalRating ?? '',
              source: widget.entry?.source ?? '',
              sourceUrl: widget.entry?.sourceUrl ?? '',
              externalIds: widget.entry?.externalIds ?? const [],
              history: widget.entry?.history,
              favorite: favorite,
              gameHundredPercent: widget.entry?.gameHundredPercent ?? false,
              gamePlatinum: widget.entry?.gamePlatinum ?? false,
              favoriteEpisodes: widget.entry?.favoriteEpisodes,
              playtimeSnapshots: widget.entry?.playtimeSnapshots,
              steamAppId: widget.entry?.steamAppId,
              steamMinutes: widget.entry?.steamMinutes,
              steamUnlocked: widget.entry?.steamUnlocked,
              steamAchievements: widget.entry?.steamAchievements,
              steamLastPlayed: widget.entry?.steamLastPlayed,
              playStation: widget.entry?.playStation,
              subRatings: widget.entry?.subRatings,
              subReviews: widget.entry?.subReviews,
              subEmotions: widget.entry?.subEmotions,
              releaseYear: widget.entry?.releaseYear ?? '',
              runtimeMinutes: widget.entry?.runtimeMinutes,
              genres: widget.entry?.genres ?? const [],
              platforms: widget.entry?.platforms ?? const [],
              watchedEpisodes:
                  widget.entry != null &&
                      watched == widget.entry!.progress &&
                      (count == 0 ||
                          widget.entry!.watchedEpisodes.every(
                            (n) => n <= count,
                          )) &&
                      !(status == MediaStatus.completed && count > 0)
                  ? widget.entry!.watchedEpisodes
                  : null,
            ),
          );
        },
        child: const Text('Salvar'),
      ),
    ],
  );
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
