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
  });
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
    if (widget.episode == 0) refresh();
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
    final links = data?.links ?? const <ExternalReviewLink>[];
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        key: const PageStorageKey('external-reviews-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        children: [
          Text('Crítica especializada', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text(
            'Notas de fontes externas, independentes das avaliações Miauboxd.',
          ),
          if (_busy && data == null) ...[
            const SizedBox(height: 12),
            for (var i = 0; i < 3; i++)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: SkeletonBlock(height: 64, radius: 12),
              ),
          ] else ...[
            if (critics.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Nenhuma nota de críticos disponível nas fontes autorizadas para esta obra.',
                ),
              ),
            for (final row in critics) _rating(row),
            const SizedBox(height: 16),
            Text('Resenhas profissionais', style: theme.textTheme.titleMedium),
            const Text(
              'Textos de críticos individuais ainda não estão disponíveis por uma integração autorizada.',
            ),
            const SizedBox(height: 16),
            Text('Comunidade externa', style: theme.textTheme.titleMedium),
            const Text('Avaliações de usuários de outras plataformas.'),
            for (final row in audience) _rating(row),
            if (audience.isEmpty && links.isEmpty)
              const Text('Sem avaliações externas disponíveis.'),
            if (links.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                'Os links podem conter spoilers. O conteúdo original abre fora do app.',
              ),
              for (final link in links)
                ListTile(
                  leading: const Icon(Icons.open_in_new_rounded),
                  title: Text(link.title),
                  subtitle: Text(
                    [link.source, ?link.language, ?link.rating].join(' · '),
                  ),
                  onTap: () => _open(link.url),
                ),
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
