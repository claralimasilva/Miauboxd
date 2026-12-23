// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'catalog_screen.dart';
import 'library.dart';
import 'miau_spacing.dart';

enum BulkWorkAction {
  favorite,
  unfavorite,
  pin,
  unpin,
  planned,
  active,
  paused,
  dropped,
}

extension BulkWorkActionLabel on BulkWorkAction {
  String get label => switch (this) {
    BulkWorkAction.favorite => 'Favoritar',
    BulkWorkAction.unfavorite => 'Remover dos favoritos',
    BulkWorkAction.pin => 'Fixar no Início',
    BulkWorkAction.unpin => 'Desafixar do Início',
    BulkWorkAction.planned => 'Mover para Quero assistir / jogar',
    BulkWorkAction.active => 'Mover para Assistindo / Jogando',
    BulkWorkAction.paused => 'Pausar',
    BulkWorkAction.dropped => 'Marcar como abandonadas',
  };
  MediaStatus? get status => switch (this) {
    BulkWorkAction.planned => MediaStatus.planned,
    BulkWorkAction.active => MediaStatus.active,
    BulkWorkAction.paused => MediaStatus.paused,
    BulkWorkAction.dropped => MediaStatus.dropped,
    _ => null,
  };
}

class BulkWorkSelection {
  const BulkWorkSelection(this.action, this.ids);
  final BulkWorkAction action;
  final Set<String> ids;
}

Future<bool> confirmBulkWorkAction(
  BuildContext context,
  BulkWorkAction action,
  int count,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(action.label),
        content: Text(
          'Aplicar a ação a $count obra(s) selecionada(s)? '
          'O histórico, as notas e as resenhas serão preservados.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Aplicar'),
          ),
        ],
      ),
    ) ==
    true;

/// Selection is local to this route. Nothing is deleted until the caller
/// commits the confirmed IDs to the library repository.
class BulkDeletePage extends StatefulWidget {
  const BulkDeletePage({
    super.key,
    required this.entries,
    this.allowActions = false,
  });

  final List<MediaEntry> entries;
  final bool allowActions;

  @override
  State<BulkDeletePage> createState() => _BulkDeletePageState();
}

class _BulkDeletePageState extends State<BulkDeletePage> {
  final selected = <String>{};
  String query = '';

  List<MediaEntry> get visible => widget.entries
      .where(
        (entry) =>
            entry.title.toLowerCase().contains(query.trim().toLowerCase()),
      )
      .toList();

  Future<void> confirm() async {
    if (selected.isEmpty) return;
    final count = selected.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(count == 1 ? 'Excluir 1 obra?' : 'Excluir $count obras?'),
        content: const Text(
          'As obras serão removidas da biblioteca inteira, incluindo seus registros no Diário, progresso, notas e resenhas. Isso não exclui os jogos ou contas nas plataformas externas.',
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
    if (confirmed == true && mounted) {
      Navigator.pop(context, Set<String>.of(selected));
    }
  }

  Future<void> chooseAction(BulkWorkAction action) async {
    if (selected.isEmpty) return;
    final confirmed = await confirmBulkWorkAction(
      context,
      action,
      selected.length,
    );
    if (confirmed == true && mounted) {
      Navigator.pop(
        context,
        BulkWorkSelection(action, Set<String>.of(selected)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = visible;
    final allVisible =
        rows.isNotEmpty && rows.every((entry) => selected.contains(entry.id));
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Selecionar obras')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: TextField(
                onChanged: (value) => setState(() => query = value),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  labelText: 'Buscar por título',
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: CheckboxListTile(
                value: allVisible,
                onChanged: rows.isEmpty
                    ? null
                    : (value) => setState(() {
                        if (value == true) {
                          selected.addAll(rows.map((entry) => entry.id));
                        } else {
                          selected.removeAll(rows.map((entry) => entry.id));
                        }
                      }),
                title: const Text('Selecionar todas as exibidas'),
                subtitle: Text(
                  '${selected.length} selecionadas · ${rows.length} exibidas',
                ),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ),
            if (selected.isNotEmpty)
              TextButton(
                onPressed: () => setState(selected.clear),
                child: const Text('Limpar seleção'),
              ),
            const Divider(height: 1),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('Nenhuma obra encontrada.'))
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final entry = rows[index];
                        return CheckboxListTile(
                          key: ValueKey('bulk-${entry.id}'),
                          value: selected.contains(entry.id),
                          controlAffinity: ListTileControlAffinity.leading,
                          secondary: MediaPoster(
                            url: entry.poster,
                            height: 48,
                            kind: entry.kind,
                          ),
                          title: Text(
                            entry.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(switch (entry.kind) {
                            MediaKind.series => 'Série',
                            MediaKind.film => 'Filme',
                            MediaKind.anime => 'Anime',
                            MediaKind.game => 'Jogo',
                            MediaKind.book => 'Livro',
                          }),
                          onChanged: (value) => setState(() {
                            if (value == true) {
                              selected.add(entry.id);
                            } else {
                              selected.remove(entry.id);
                            }
                          }),
                        );
                      },
                    ),
            ),
            if (widget.allowActions)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: SizedBox(
                  width: double.infinity,
                  child: PopupMenuButton<BulkWorkAction>(
                    enabled: selected.isNotEmpty,
                    onSelected: chooseAction,
                    tooltip: 'Outras ações em lote',
                    itemBuilder: (_) => [
                      for (final action in BulkWorkAction.values)
                        if (action.status == null ||
                            !widget.entries.any(
                              (entry) =>
                                  selected.contains(entry.id) &&
                                  entry.isSoftware,
                            ))
                          PopupMenuItem(
                            value: action,
                            child: Text(action.label),
                          ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.more_horiz_rounded),
                          const SizedBox(width: 8),
                          Text('Outras ações (${selected.length})'),
                          const Icon(Icons.expand_more_rounded),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.error,
                    foregroundColor: colors.onError,
                  ),
                  onPressed: selected.isEmpty ? null : confirm,
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: Text('Excluir (${selected.length})'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
