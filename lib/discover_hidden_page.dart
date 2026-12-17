// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'discover_hidden.dart';
import 'library.dart';

Future<bool> confirmDiscoverVisibility(
  BuildContext context,
  SharedPreferences prefs,
  MediaEntry entry, {
  VoidCallback? onChanged,
  void Function(String message, bool error)? onFeedback,
}) async {
  final hidden = isDiscoverHidden(entry, readHiddenDiscover(prefs));
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(
        hidden ? 'Mostrar no Descobrir?' : 'Não mostrar no Descobrir?',
      ),
      content: Text(
        hidden
            ? '“${entry.title}” poderá aparecer novamente nas sugestões.'
            : '“${entry.title}” não aparecerá nas sugestões. Sua biblioteca, histórico e a busca manual não mudam.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(hidden ? 'Mostrar' : 'Ocultar'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  try {
    if (hidden) {
      await unhideDiscoverWork(prefs, entry);
    } else {
      await hideDiscoverWork(prefs, entry);
    }
    onChanged?.call();
    if (context.mounted && onFeedback != null) {
      onFeedback(
        hidden ? 'Obra visível no Descobrir' : 'Obra oculta no Descobrir',
        false,
      );
    } else if (context.mounted) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            hidden ? 'Obra desbloqueada' : 'Obra oculta no Descobrir',
          ),
          duration: const Duration(seconds: 6),
          action: hidden
              ? null
              : SnackBarAction(
                  label: 'Desfazer',
                  onPressed: () async {
                    try {
                      await unhideDiscoverWork(prefs, entry);
                      onChanged?.call();
                    } catch (_) {
                      messenger.showSnackBar(
                        const SnackBar(
                          content: Text('Não foi possível desfazer.'),
                        ),
                      );
                    }
                  },
                ),
        ),
      );
    }
    return true;
  } catch (_) {
    if (context.mounted && onFeedback != null) {
      onFeedback('Não foi possível salvar a preferência.', true);
    } else if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar a preferência.')),
      );
    }
    return false;
  }
}

class HiddenDiscoverPage extends StatelessWidget {
  const HiddenDiscoverPage({super.key, required this.prefs, this.onChanged});
  final SharedPreferences prefs;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Obras ocultas no Descobrir')),
    body: ValueListenableBuilder<int>(
      valueListenable: discoverHiddenRevision,
      builder: (context, _, _) {
        final rows = readHiddenDiscover(prefs);
        if (rows.isEmpty) {
          return const Center(child: Text('Nenhuma obra oculta.'));
        }
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final row = rows[index];
            return ListTile(
              key: ValueKey(row.id),
              title: Text(row.title),
              subtitle: Text(switch (row.kind) {
                MediaKind.film => 'Filme',
                MediaKind.series => 'Série',
                MediaKind.anime => 'Anime',
                MediaKind.game => 'Jogo',
              }),
              trailing: IconButton(
                tooltip: 'Desbloquear ${row.title}',
                icon: const Icon(Icons.visibility_outlined),
                onPressed: () => confirmDiscoverVisibility(
                  context,
                  prefs,
                  row.identity,
                  onChanged: onChanged,
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
