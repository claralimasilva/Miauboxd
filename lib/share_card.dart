import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';

import 'library.dart';
import 'share_image_file.dart';
import 'emotions.dart';
import 'rating_stars.dart';

String shareActivityLabel(MediaEntry entry, ActivityRecord? record) {
  if (record != null) {
    if (entry.kind != MediaKind.game) {
      if (record.episode != null) return 'Assisti';
      if (entry.kind == MediaKind.film) return 'Assisti';
    }
    return record.label;
  }
  if (entry.kind == MediaKind.book) {
    return switch (entry.status) {
      MediaStatus.completed => 'Livro lido',
      MediaStatus.active => 'Lendo',
      MediaStatus.paused => 'Pausado',
      MediaStatus.dropped => 'Abandonei',
      _ => 'Quero ler',
    };
  }
  if (entry.isSoftware) return 'Não é um jogo';
  if (entry.status == MediaStatus.paused) return 'Pausado';
  if (entry.status == MediaStatus.dropped) return 'Abandonado';
  if (entry.status == MediaStatus.planned) {
    return entry.kind == MediaKind.game ? 'Quero jogar' : 'Quero assistir';
  }
  if (entry.kind == MediaKind.game) {
    return entry.status == MediaStatus.completed ? 'Jogo concluído' : 'Jogando';
  }
  if (entry.status == MediaStatus.completed) return 'Assisti';
  if (entry.episodic) return '${entry.progress} episódios assistidos';
  return 'Assistindo';
}

String? gameSessionDuration(MediaEntry entry, ActivityRecord? record) {
  final minutes = record?.minutes;
  if (entry.kind != MediaKind.game || minutes == null || minutes <= 0) {
    return null;
  }
  return minutes < 60
      ? '$minutes min'
      : minutes % 60 == 0
      ? '${minutes ~/ 60}h'
      : '${minutes ~/ 60}h ${minutes % 60}min';
}

/// Use a specific diary record first; otherwise resolve only relevant local
/// activity, not a release date, import date or the day of sharing.
DateTime? shareActivityDate(
  MediaEntry entry,
  ActivityRecord? record, {
  int? episodeNumber,
}) {
  if (record != null &&
      (episodeNumber == null || record.episode == episodeNumber)) {
    return DateUtils.dateOnly(record.at.toLocal());
  }
  final episode = episodeNumber ?? record?.episode;
  DateTime? latest;
  for (final activity in entry.history) {
    if (episode != null && activity.episode != episode) continue;
    if (latest == null || activity.at.isAfter(latest)) latest = activity.at;
  }
  return latest == null ? null : DateUtils.dateOnly(latest.toLocal());
}

String shareDateLabel(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

/// Use the catalog release year, not the date of the user's activity.
String shareWorkTitle(MediaEntry entry) {
  final year = entry.releaseYear.trim();
  if (!RegExp(r'^[1-9][0-9]{3}$').hasMatch(year)) return entry.title;
  if (entry.title.trimRight().endsWith('($year)')) return entry.title;
  return '${entry.title} ($year)';
}

String shareCategory(MediaKind kind) => switch (kind) {
  MediaKind.series => 'Série',
  MediaKind.film => 'Filme',
  MediaKind.anime => 'Anime',
  MediaKind.game => 'Jogo',
  MediaKind.book => 'Livro',
};

Future<void> openShareCard(
  BuildContext context,
  MediaEntry entry, {
  ActivityRecord? record,
  int? episodeNumber,
}) async {
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => ShareCardPage(
        entry: entry,
        record: record,
        episodeNumber: episodeNumber,
      ),
    ),
  );
}

class ShareCardPage extends StatefulWidget {
  const ShareCardPage({
    super.key,
    required this.entry,
    this.record,
    this.episodeNumber,
  });

  final MediaEntry entry;
  final ActivityRecord? record;
  final int? episodeNumber;

  @override
  State<ShareCardPage> createState() => _ShareCardPageState();
}

class _ShareCardPageState extends State<ShareCardPage> {
  final boundary = GlobalKey();
  bool story = false;
  bool useAppColors = false;
  bool rating = true;
  bool review = false;
  bool emotion = true;
  bool hours = true;
  bool sessionDuration = true;
  bool showActivityDate = true;
  DateTime? activityDate;

  DateTime? get recordedDate => shareActivityDate(
    widget.entry,
    widget.record,
    episodeNumber: widget.episodeNumber,
  );

  Future<void> chooseActivityDate() async {
    if (busy) return;
    final today = DateUtils.dateOnly(DateTime.now());
    final selected = activityDate ?? today;
    final first = DateTime(1900);
    final initial = selected.isBefore(first) ? first : selected;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: initial.isAfter(today) ? initial : today,
      helpText: widget.entry.kind == MediaKind.game
          ? 'Data em que jogou'
          : 'Data em que assistiu',
    );
    if (mounted && picked != null) {
      setState(() {
        activityDate = picked;
        showActivityDate = true;
      });
    }
  }

  bool achievements = true;
  bool psnHours = true;
  bool psnTrophies = true;
  bool busy = false;
  bool posterStarted = false;
  bool posterLoading = false;
  ImageProvider? poster;

  @override
  void initState() {
    super.initState();
    activityDate = recordedDate;
    showActivityDate = activityDate != null;
    final url = Uri.tryParse(widget.entry.poster);
    if (url != null && url.scheme == 'https' && url.host.isNotEmpty) {
      poster = NetworkImage(url.toString());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (posterStarted) return;
    posterStarted = true;
    if (poster != null) {
      posterLoading = true;
      precacheImage(
        poster!,
        context,
        onError: (_, _) {
          if (mounted) setState(() => poster = null);
        },
      ).whenComplete(() {
        if (mounted) setState(() => posterLoading = false);
      });
    }
  }

  Future<void> share() async {
    if (busy || posterLoading) return;
    setState(() => busy = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final render =
          boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (render == null || render.size.width <= 0) {
        throw StateError('Prévia indisponível');
      }
      final image = await render.toImage(pixelRatio: 1080 / render.size.width);
      final bytes = await (() async {
        try {
          return await image.toByteData(format: ui.ImageByteFormat.png);
        } finally {
          image.dispose();
        }
      })();
      if (bytes == null) throw StateError('Imagem indisponível');
      final file = await createShareImage(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        'miauboxd-${DateTime.now().microsecondsSinceEpoch}.png',
      );
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(files: [file]));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível compartilhar o card.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Compartilhar card')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Quadrado')),
            ButtonSegment(value: true, label: Text('Stories')),
          ],
          selected: {story},
          onSelectionChanged: busy
              ? null
              : (value) => setState(() => story = value.single),
        ),
        const SizedBox(height: 16),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: AnimatedSize(
              duration: Duration(
                milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 230,
              ),
              curve: Curves.easeOutCubic,
              child: RepaintBoundary(
                key: boundary,
                child: AspectRatio(
                  aspectRatio: story ? 9 / 16 : 1,
                  child: FittedBox(
                    fit: BoxFit.contain,
                    child: ShareCardArtwork(
                      entry: widget.entry,
                      record: widget.record,
                      episodeNumber: widget.episodeNumber,
                      story: story,
                      useAppColors: useAppColors,
                      showRating: rating,
                      showReview: review,
                      showEmotion: emotion,
                      showHours: hours,
                      showSessionDuration: sessionDuration,
                      showActivityDate: showActivityDate,
                      activityDate: activityDate,
                      showAchievements: achievements,
                      showPsnHours: psnHours,
                      showPsnTrophies: psnTrophies,
                      poster: poster,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        SwitchListTile(
          title: const Text('Usar cores do aplicativo'),
          subtitle: const Text(
            'Personaliza o card sem alterar o formato de exportação.',
          ),
          value: useAppColors,
          onChanged: busy
              ? null
              : (value) => setState(() => useAppColors = value),
        ),
        SwitchListTile(
          title: const Text('Incluir data da atividade'),
          subtitle: Text(
            activityDate == null
                ? 'Escolha quando assistiu ou jogou'
                : shareDateLabel(activityDate!),
          ),
          value: showActivityDate,
          onChanged: busy
              ? null
              : (value) {
                  if (value && activityDate == null) {
                    chooseActivityDate();
                  } else {
                    setState(() => showActivityDate = value);
                  }
                },
        ),
        if (showActivityDate || activityDate == null)
          ListTile(
            leading: const Icon(Icons.calendar_today_outlined),
            title: Text(
              activityDate == null ? 'Escolher data' : 'Alterar data do card',
            ),
            subtitle: const Text('Não altera o histórico do Diário.'),
            trailing: const Icon(Icons.chevron_right),
            enabled: !busy,
            onTap: busy ? null : chooseActivityDate,
          ),
        if (showActivityDate &&
            recordedDate != null &&
            activityDate != recordedDate)
          TextButton(
            onPressed: busy
                ? null
                : () => setState(() => activityDate = recordedDate),
            child: const Text('Usar data do histórico'),
          ),
        if (emotionLabels.containsKey(
          widget
              .entry
              .subEmotions['episode:${(widget.episodeNumber ?? widget.record?.episode)}'],
        ))
          SwitchListTile(
            title: const Text('Incluir emoção'),
            value: emotion,
            onChanged: busy ? null : (value) => setState(() => emotion = value),
          ),
        if (((widget.episodeNumber ?? widget.record?.episode) != null
                ? widget
                          .entry
                          .subRatings['episode:${(widget.episodeNumber ?? widget.record?.episode)}'] ??
                      0
                : widget.entry.rating) >
            0)
          SwitchListTile(
            title: const Text('Incluir avaliação'),
            value: rating,
            onChanged: busy ? null : (value) => setState(() => rating = value),
          ),
        if (((widget.episodeNumber ?? widget.record?.episode) != null
                ? widget
                          .entry
                          .subReviews['episode:${(widget.episodeNumber ?? widget.record?.episode)}'] ??
                      ''
                : widget.entry.review)
            .trim()
            .isNotEmpty)
          SwitchListTile(
            title: const Text('Incluir resenha'),
            subtitle: const Text('Pode conter spoilers'),
            value: review,
            onChanged: busy ? null : (value) => setState(() => review = value),
          ),
        if (gameSessionDuration(widget.entry, widget.record) != null)
          SwitchListTile(
            title: const Text('Incluir tempo jogado na sessão'),
            value: sessionDuration,
            onChanged: busy
                ? null
                : (value) => setState(() => sessionDuration = value),
          ),
        if (widget.entry.playStation.values.any((game) => game.minutes != null))
          SwitchListTile(
            title: const Text('Incluir horas PlayStation'),
            value: psnHours,
            onChanged: busy
                ? null
                : (value) => setState(() => psnHours = value),
          ),
        if (widget.entry.playStation.values.any(
          (game) => game.progress != null || game.platinum != null,
        ))
          SwitchListTile(
            title: const Text('Incluir troféus PlayStation'),
            value: psnTrophies,
            onChanged: busy
                ? null
                : (value) => setState(() => psnTrophies = value),
          ),
        if (widget.entry.steamMinutes != null)
          SwitchListTile(
            title: const Text('Incluir horas Steam'),
            value: hours,
            onChanged: busy ? null : (value) => setState(() => hours = value),
          ),
        if (widget.entry.steamAchievements != null)
          SwitchListTile(
            title: const Text('Incluir conquistas Steam'),
            value: achievements,
            onChanged: busy
                ? null
                : (value) => setState(() => achievements = value),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: busy || posterLoading ? null : share,
          icon: const Icon(Icons.share_outlined),
          label: Text(
            busy || posterLoading ? 'Preparando imagem…' : 'Compartilhar PNG',
          ),
        ),
      ],
    ),
  );
}

class ShareCardArtwork extends StatelessWidget {
  const ShareCardArtwork({
    super.key,
    required this.entry,
    this.record,
    this.episodeNumber,
    this.story = false,
    this.useAppColors = false,
    this.showRating = true,
    this.showReview = false,
    this.showEmotion = true,
    this.showHours = true,
    this.showSessionDuration = true,
    this.showActivityDate = true,
    this.activityDate,
    this.showAchievements = true,
    this.showPsnHours = true,
    this.showPsnTrophies = true,
    this.poster,
  });

  final MediaEntry entry;
  final ActivityRecord? record;
  final int? episodeNumber;
  final bool story;
  final bool useAppColors;
  final bool showRating;
  final bool showReview;
  final bool showEmotion;
  final bool showHours;
  final bool showSessionDuration;
  final bool showActivityDate;
  final DateTime? activityDate;
  final bool showAchievements;
  final bool showPsnHours;
  final bool showPsnTrophies;
  final ImageProvider? poster;

  @override
  Widget build(BuildContext context) {
    final session = gameSessionDuration(entry, record);
    final episode = episodeNumber ?? record?.episode;
    final episodeKey = 'episode:$episode';
    final cardRating = episode != null
        ? entry.subRatings[episodeKey] ?? 0
        : entry.rating;
    final cardReview = episode != null
        ? entry.subReviews[episodeKey] ?? ''
        : entry.review;
    final emotion = entry.subEmotions[episodeKey];
    final date =
        activityDate ??
        shareActivityDate(entry, record, episodeNumber: episodeNumber);
    final dateLabel = showActivityDate && date != null
        ? shareDateLabel(date)
        : '';
    final colors = Theme.of(context).colorScheme;
    final start = useAppColors
        ? colors.primaryContainer
        : const Color(0xFFFFC9E0);
    final end = useAppColors
        ? colors.surfaceContainerHigh
        : const Color(0xFFFFE5F0);
    final ink = useAppColors
        ? colors.onPrimaryContainer
        : const Color(0xFF68304E);
    return Container(
      width: 360,
      height: story ? 640 : 360,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [start, end],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: DefaultTextStyle(
        style: TextStyle(fontFamily: 'Nunito', color: ink, fontSize: 14),
        child: Column(
          children: [
            Text(
              shareCategory(entry.kind).toUpperCase(),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      width: story ? 136 : 112,
                      height: story ? 220 : 164,
                      child: poster == null
                          ? const ColoredBox(
                              color: Color(0xFFF5BFD7),
                              child: Icon(Icons.movie_outlined, size: 40),
                            )
                          : Image(
                              image: poster!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const ColoredBox(
                                color: Color(0xFFF5BFD7),
                                child: Icon(Icons.movie_outlined, size: 40),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          shareWorkTitle(entry),
                          maxLines: story ? 5 : 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Quicksand',
                            fontSize: 23,
                            fontWeight: FontWeight.w600,
                            height: 1.1,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          episode != null
                              ? 'Assisti'
                              : shareActivityLabel(entry, record),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        if (entry.episodic && episode != null)
                          Text(
                            'Episódio $episode',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (showEmotion &&
                            emotion != null &&
                            emotionLabels.containsKey(emotion))
                          Row(
                            children: [
                              EmotionCat(emotion: emotion, size: 34),
                              Flexible(child: Text(emotionLabels[emotion]!)),
                            ],
                          ),
                        if (showSessionDuration && session != null)
                          Text(
                            'Tempo jogado: $session',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (showHours && entry.steamMinutes != null)
                          Text(
                            'Steam: ${entry.steamMinutes! ~/ 60}h ${entry.steamMinutes! % 60}min',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (showAchievements && entry.steamAchievements != null)
                          Text(
                            '${entry.steamUnlocked ?? 0}/${entry.steamAchievements} conquistas',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (showPsnHours &&
                            entry.playStation.values.any(
                              (game) => game.minutes != null,
                            ))
                          Text(
                            'PS: ${entry.playStation.values.where((game) => game.minutes != null).fold<int>(0, (sum, game) => sum + game.minutes!) ~/ 60}h jogadas',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (showPsnTrophies &&
                            entry.playStation.values.any(
                              (game) => game.platinum != null,
                            ))
                          Text(
                            'PS: ${entry.playStation.values.fold<int>(0, (sum, game) => sum + (game.platinum ?? 0))} platina(s)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (showPsnTrophies &&
                            entry.playStation.values
                                    .where((game) => game.progress != null)
                                    .length ==
                                1)
                          Text(
                            '${entry.playStation.values.firstWhere((game) => game.progress != null).progress}% dos troféus',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (showRating && cardRating > 0) ...[
                          const SizedBox(height: 6),
                          RatingStars(rating: cardRating, size: 18),
                        ],
                        if (showReview && cardReview.trim().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Flexible(
                            child: Text(
                              cardReview,
                              maxLines: story ? 8 : 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: dateLabel.isEmpty
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.spaceBetween,
              children: [
                if (dateLabel.isNotEmpty)
                  Flexible(
                    child: Text(
                      dateLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                Image.asset(
                  'assets/logo.png',
                  cacheWidth: 1086,
                  width: 145,
                  height: 44,
                  fit: BoxFit.contain,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
