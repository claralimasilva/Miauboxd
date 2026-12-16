// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'app_failure.dart';
import 'cloud_backup.dart';
import 'emotions.dart';
import 'library.dart';
import 'rating_stars.dart';
import 'social_avatar.dart';
import 'social_review_projection.dart';
import 'social_reviews.dart';
import 'social_review_thread.dart';
import 'social_profile_view.dart';
import 'social_mention_text.dart';
import 'social_report_button.dart';

/// Load only on explicit tap. Avoid network work in offline/local details.
class CommunityReviewButton extends StatelessWidget {
  const CommunityReviewButton({
    super.key,
    required this.entry,
    this.episode = 0,
  });
  final MediaEntry entry;
  final int episode;

  @override
  Widget build(BuildContext context) {
    final catalog = socialCatalogId(entry);
    if (catalog.isEmpty) return const SizedBox.shrink();
    return OutlinedButton.icon(
      icon: const Icon(Icons.people_outline_rounded),
      label: const Text('Avaliações da comunidade'),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => _CommunityReviewsDialog(
          kind: entry.kind,
          catalog: catalog,
          episode: episode,
        ),
      ),
    );
  }
}

class _CommunityReviewsDialog extends StatefulWidget {
  const _CommunityReviewsDialog({
    required this.kind,
    required this.catalog,
    required this.episode,
  });
  final MediaKind kind;
  final String catalog;
  final int episode;
  @override
  State<_CommunityReviewsDialog> createState() =>
      _CommunityReviewsDialogState();
}

class _CommunityReviewsDialogState extends State<_CommunityReviewsDialog> {
  final _client = http.Client();
  late final _cloud = MiauCloud(_client);
  late final _service = SocialReviews(_cloud);
  final _rows = <SocialReview>[];
  bool _busy = false, _more = false, _revealed = false;
  String? _error, _user, _nextCursor;
  double? _average;
  int _count = 0;

  @override
  void initState() {
    super.initState();
    if (widget.episode == 0) _load();
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      if (!append) {
        _rows.clear();
        _average = null;
        _count = 0;
        _more = false;
        _nextCursor = null;
      }
    });
    try {
      await _cloud.readSession();
      final user = _cloud.userId;
      if (user == null) {
        throw const CloudFailure(
          'Entre na Conta Miau para ver avaliações da comunidade.',
        );
      }
      if (_user != null && _user != user) {
        throw const CloudFailure('A conta mudou. Reabra as avaliações.');
      }
      _user = user;
      final data = await _service.read(
        widget.kind,
        widget.catalog,
        widget.episode,
        expectedUser: user,
        after: append ? _nextCursor : null,
      );
      if (!mounted) return;
      setState(() {
        _rows.addAll(data.reviews);
        _average = data.average;
        _count = data.count;
        _more = data.more;
        _nextCursor = data.nextCursor;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _rows.clear();
          _average = null;
          _count = 0;
          _more = false;
          _error = error is CloudFailure
              ? error.message
              : AppFailure.describe(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.episode == 0
          ? 'Comunidade Miauboxd'
          : 'Comunidade · episódio ${widget.episode}',
    ),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.episode != 0 && !_revealed) ...[
              const Text(
                'Notas, emoções e comentários deste episódio podem conter spoilers.',
              ),
              FilledButton(
                onPressed: () {
                  setState(() => _revealed = true);
                  _load();
                },
                child: const Text('Revelar avaliações'),
              ),
            ] else ...[
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) ...[
                Text(_error!),
                TextButton(
                  onPressed: _busy ? null : () => _load(),
                  child: const Text('Tentar novamente'),
                ),
              ],
              if (_error == null && !_busy) ...[
                if (_average == null)
                  const Text('Ainda sem avaliações')
                else ...[
                  Text(
                    '${_average!.toStringAsFixed(1).replaceAll('.', ',')} / 5 · $_count avaliações',
                  ),
                  RatingStars(rating: (_average! * 2).round() / 2, size: 22),
                ],
              ],
              for (final review in _rows)
                _ReviewTile(
                  key: ValueKey(review.id),
                  review: review,
                  user: _user!,
                ),
              if (_more)
                TextButton(
                  onPressed: _busy ? null : () => _load(append: true),
                  child: const Text('Carregar mais'),
                ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Fechar'),
      ),
    ],
  );
}

class _ReviewTile extends StatefulWidget {
  const _ReviewTile({super.key, required this.review, required this.user});
  final SocialReview review;
  final String user;
  @override
  State<_ReviewTile> createState() => _ReviewTileState();
}

class _ReviewTileState extends State<_ReviewTile> {
  bool _show = false;
  @override
  Widget build(BuildContext context) {
    final review = widget.review;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SocialAvatar(index: review.avatar),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(review.name),
                      InkWell(
                        onTap: () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => VisitorSocialProfilePage(
                              profileId: review.author,
                              expectedUser: widget.user,
                            ),
                          ),
                        ),
                        child: Text(
                          '@${review.username}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (review.author != widget.user)
              Align(
                alignment: Alignment.centerRight,
                child: SocialReportButton(
                  user: widget.user,
                  target: review.id,
                  scope: 0,
                ),
              ),
            if (review.rating != null)
              RatingStars(rating: review.rating!, size: 18)
            else
              const Text('Não avaliou'),
            if (review.review.isNotEmpty || review.emotion != null)
              TextButton(
                onPressed: () => setState(() => _show = !_show),
                child: Text(
                  _show ? 'Ocultar comentário' : 'Revelar comentário / emoção',
                ),
              ),
            if (_show) ...[
              if (review.emotion != null &&
                  review.emotion! >= 0 &&
                  review.emotion! < socialEmotionKeys.length)
                EmotionCat(
                  emotion: socialEmotionKeys[review.emotion!],
                  size: 36,
                ),
              if (review.review.isNotEmpty)
                SocialMentionText(
                  body: review.review,
                  user: widget.user,
                  source: review.id,
                  scope: 0,
                ),
            ],
            if (_show || (review.review.isEmpty && review.emotion == null))
              OutlinedButton.icon(
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                label: const Text('Curtidas e respostas'),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => SocialReviewThreadDialog(
                    review: review,
                    user: widget.user,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
