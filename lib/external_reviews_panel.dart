// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'external_reviews.dart';
import 'library.dart';
import 'loading_skeleton.dart';

class ExternalReviewsPanel extends StatefulWidget {
  const ExternalReviewsPanel({
    super.key,
    required this.work,
    required this.episode,
    required this.service,
    this.initialData,
  });
  final ExternalReviewData? initialData;
  final MediaEntry work;
  final int episode;
  final ExternalReviews service;
  @override
  State<ExternalReviewsPanel> createState() => ExternalReviewsPanelState();
}

class ExternalReviewsPanelState extends State<ExternalReviewsPanel> {
  ExternalReviewData? _data;
  bool _busy = false;
  DateTime? _lastAttempt;

  @override
  void initState() {
    super.initState();
    _data = widget.initialData;
    if (widget.episode == 0 && _data == null) refresh();
  }

  Future<void> refresh() async {
    if (_busy || widget.episode != 0) return;
    final now = DateTime.now();
    final last = _lastAttempt;
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastAttempt = now;
    setState(() => _busy = true);
    try {
      final data = await widget.service.read(
        widget.work,
        episode: widget.episode,
      );
      if (mounted) setState(() => _data = data);
    } catch (_) {
      if (mounted) {
        setState(() => _data = const ExternalReviewData([], [], true));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String url) async {
    try {
      if (await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível abrir a fonte.')),
      );
    }
  }

  Widget _rating(ExternalRating row) => Card(
    child: ListTile(
      title: Text(row.source),
      subtitle: Text(
        [
          if (row.platform != null) row.platform!,
          if (row.count != null && row.count! > 0) '${row.count} avaliações',
          if (row.percentage) 'Proporção de críticas positivas, não média',
        ].join(' · '),
      ),
      trailing: Text(row.label, style: Theme.of(context).textTheme.titleMedium),
      onTap: row.url == null ? null : () => _open(row.url!),
    ),
  );

  Widget _reviewLink(ExternalReviewLink link) => ListTile(
    leading: const Icon(Icons.open_in_new_rounded),
    title: Text(link.title),
    subtitle: Text([link.source, ?link.language, ?link.rating].join(' · ')),
    onTap: () => _open(link.url),
  );

  @override
  Widget build(BuildContext context) {
    if (widget.episode != 0) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'As fontes externas disponíveis avaliam a obra completa, não este episódio. Abra as avaliações da obra para consultar.',
          ),
        ),
      );
    }
    final data = _data;
    final critics =
        data?.ratings.where((row) => row.critics) ?? const <ExternalRating>[];
    final audience =
        data?.ratings.where((row) => !row.critics) ?? const <ExternalRating>[];
    final professional =
        data?.links.where((row) => row.critics) ?? const <ExternalReviewLink>[];
    final links =
        data?.links.where((row) => !row.critics).toList() ??
        const <ExternalReviewLink>[];
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        key: const PageStorageKey('external-reviews-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        children: [
          if (_busy && data == null) ...[
            for (var i = 0; i < 3; i++)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: SkeletonBlock(height: 64, radius: 12),
              ),
          ] else ...[
            if (critics.isNotEmpty || professional.isNotEmpty) ...[
              Text('Crítica especializada', style: theme.textTheme.titleMedium),
              const Text(
                'Notas externas, independentes das avaliações Miauboxd.',
              ),
              for (final row in critics) _rating(row),
              if (professional.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Resenhas profissionais',
                  style: theme.textTheme.titleMedium,
                ),
                const Text('A leitura na fonte original pode conter spoilers.'),
                for (final link in professional) _reviewLink(link),
              ],
              const SizedBox(height: 16),
            ],
            if (audience.isNotEmpty || links.any((row) => row.individual)) ...[
              Text('Comunidade externa', style: theme.textTheme.titleMedium),
              for (final row in audience) _rating(row),
              const Text('A leitura na fonte original pode conter spoilers.'),
              for (final link in links) _reviewLink(link),
            ],
            if (data?.failed == true)
              const Text(
                'Algumas fontes estão temporariamente indisponíveis. Tente novamente mais tarde.',
              ),
          ],
          if (_busy && data != null) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          Text(
            'Fontes: TMDB, OMDb, RAWG, IGDB e AniList, quando disponíveis. Notas nas escalas originais.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
