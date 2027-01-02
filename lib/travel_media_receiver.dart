// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'library.dart';
import 'miau_travel_handoff.dart';
import 'miau_spacing.dart';

/// Clipboard text is a search hint, never a library ID or permission to save.
class TravelMediaHint {
  const TravelMediaHint(this.title, this.kind);
  final String title;
  final MediaKind kind;

  static TravelMediaHint decode(String raw) {
    final handoff = TravelHandoff.decode(raw, TravelHandoffAction.boxd);
    return TravelMediaHint(
      handoff.fields['title']!,
      switch (handoff.fields['mediaKind']) {
        'book' => MediaKind.book,
        'movie' => MediaKind.film,
        'series' => MediaKind.series,
        'anime' => MediaKind.anime,
        _ => throw const FormatException('Tipo de mídia inválido.'),
      },
    );
  }

  String get label => switch (kind) {
    MediaKind.book => 'Livro',
    MediaKind.film => 'Filme',
    MediaKind.series => 'Série',
    MediaKind.anime => 'Anime',
    _ => 'Obra',
  };

  List<MediaEntry> localMatches(Iterable<MediaEntry> entries) => [
    for (final item in entries)
      if (item.kind == kind &&
          item.title.trim().toLowerCase() == title.toLowerCase())
        item,
  ];
}

Future<TravelMediaHint?> showTravelMediaPreview(BuildContext context) =>
    showDialog<TravelMediaHint>(
      context: context,
      builder: (_) => const TravelMediaPreview(),
    );

class TravelMediaPreview extends StatefulWidget {
  const TravelMediaPreview({super.key});
  @override
  State<TravelMediaPreview> createState() => _TravelMediaPreviewState();
}

class _TravelMediaPreviewState extends State<TravelMediaPreview> {
  final _input = TextEditingController();
  TravelMediaHint? _hint;
  String? _error;
  bool _reading = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _preview(String raw) {
    try {
      final hint = TravelMediaHint.decode(raw);
      setState(() {
        _hint = hint;
        _error = null;
      });
    } catch (_) {
      setState(() {
        _hint = null;
        _error = 'Código inválido ou de outro aplicativo. Copie novamente no Miau Viagens.';
      });
    }
  }

  Future<void> _paste() async {
    if (_reading) return;
    setState(() {
      _reading = true;
      _hint = null;
      _error = null;
    });
    try {
      final raw = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (!mounted) return;
      if (raw == null || raw.length > TravelHandoff.maxBytes) {
        setState(
          () =>
              _error = 'Não há um código compatível na área de transferência.',
        );
        return;
      }
      _input.text = raw;
      _preview(raw);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Não foi possível colar. Você pode inserir o código manualmente.',
        );
      }
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = _hint;
    return AlertDialog(
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      title: const Text('Colar do Miau Viagens'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Cole a seleção de mídia copiada no Miau Viagens. Nenhuma obra será adicionada automaticamente.',
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _reading ? null : _paste,
            icon: const Icon(Icons.content_paste_rounded),
            label: const Text('Colar código'),
          ),
          TextField(
            controller: _input,
            enabled: !_reading,
            maxLength: TravelHandoff.maxBytes,
            maxLines: 3,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Código de integração',
            ),
            onChanged: (_) => setState(() {
              _hint = null;
              _error = null;
            }),
          ),
          TextButton(
            onPressed: _reading || _input.text.isEmpty
                ? null
                : () => _preview(_input.text),
            child: const Text('Conferir código'),
          ),
          if (_reading) const LinearProgressIndicator(),
          if (_error != null) Semantics(liveRegion: true, child: Text(_error!)),
          if (hint != null) ...[
            Text(hint.title, style: Theme.of(context).textTheme.titleMedium),
            Text(hint.label),
            const Text(
              'Escolha uma obra da sua biblioteca ou confirme uma pesquisa no catálogo.',
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: hint == null || _reading
              ? null
              : () => Navigator.pop(context, hint),
          child: const Text('Procurar obra'),
        ),
      ],
    );
  }
}

enum TravelMediaChoice { catalog, cancel }

/// Every existing candidate is an explicit selection; title alone cannot
/// identify the edition, provider or locally saved copy.
Future<Object?> showTravelMediaMatches(
  BuildContext context,
  List<MediaEntry> matches, {
  required bool allowCatalog,
}) => showDialog<Object>(
  context: context,
  builder: (dialogContext) => AlertDialog(
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    scrollable: true,
    title: const Text('Confira a obra na biblioteca'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Estas obras já estão na sua biblioteca. Selecione a obra certa para preservar seu histórico.',
        ),
        if (matches.length > 40)
          const Text(
            'Mostrando até 40 resultados. Confira a biblioteca para outras edições.',
          ),
        for (final entry in matches.take(40))
          ListTile(
            title: Text(entry.title),
            subtitle: Text(
              [
                if (entry.bookAuthor.isNotEmpty) entry.bookAuthor,
                entry.releaseYear.isEmpty
                    ? 'Ano não informado'
                    : entry.releaseYear,
                if (entry.source.isNotEmpty) entry.source,
              ].join(' · '),
            ),
            onTap: () => Navigator.pop(dialogContext, entry),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(dialogContext),
        child: const Text('Cancelar'),
      ),
      if (allowCatalog)
        FilledButton(
          onPressed: () =>
              Navigator.pop(dialogContext, TravelMediaChoice.catalog),
          child: const Text('Buscar no catálogo'),
        ),
    ],
  ),
);
