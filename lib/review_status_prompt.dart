// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'library.dart';
import 'miau_spacing.dart';

/// A review is not evidence that an entire series or game was completed.
bool needsReviewStatus(MediaKind kind, MediaStatus? status) =>
    status != MediaStatus.notGame &&
    (kind == MediaKind.film
        ? status != MediaStatus.completed
        : status == null || status == MediaStatus.planned);

enum ReviewStatusChoice { keep, started, completed }

Future<ReviewStatusChoice?> askReviewStatus(
  BuildContext context,
  MediaKind kind, {
  bool noStatus = false,
  bool posting = false,
}) {
  final game = kind == MediaKind.game;
  final film = kind == MediaKind.film;
  final book = kind == MediaKind.book;
  return showDialog<ReviewStatusChoice>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Atualizar status da obra?'),
      content: Text(
        '${game
            ? 'Você ainda não marcou esta obra como jogada.'
            : book
            ? 'Você ainda não marcou este livro como lido.'
            : 'Você ainda não marcou esta obra como assistida.'} '
        'Deseja atualizar o status antes de ${posting ? 'publicar' : 'salvar a avaliação'}?'
        '${noStatus ? ' Se mantiver sem marcar, a obra ficará na lista de desejos.' : ''}',
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, ReviewStatusChoice.keep),
          child: const Text('Manter sem marcar'),
        ),
        if (!film)
          TextButton(
            onPressed: () => Navigator.pop(context, ReviewStatusChoice.started),
            child: Text(
              game
                  ? 'Já comecei a jogar'
                  : book
                  ? 'Já comecei a ler'
                  : 'Já comecei a assistir',
            ),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context, ReviewStatusChoice.completed),
          child: Text(
            game
                ? 'Marcar como zerado'
                : book
                ? 'Marcar como lido'
                : 'Marcar como assistido',
          ),
        ),
      ],
    ),
  );
}

MediaStatus reviewStatusAfter(MediaStatus? status, ReviewStatusChoice choice) =>
    switch (choice) {
      ReviewStatusChoice.keep => status ?? MediaStatus.planned,
      ReviewStatusChoice.started => MediaStatus.active,
      ReviewStatusChoice.completed => MediaStatus.completed,
    };
