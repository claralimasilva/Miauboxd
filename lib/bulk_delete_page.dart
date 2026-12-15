// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'catalog_screen.dart';
import 'library.dart';

/// Selection is local to this route. Nothing is deleted until the caller
/// commits the confirmed IDs to the library repository.
class BulkDeletePage extends StatefulWidget {
  const BulkDeletePage({super.key, required this.entries});

  final List<MediaEntry> entries;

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
