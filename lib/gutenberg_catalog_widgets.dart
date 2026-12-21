// ignore_for_file: deprecated_member_use
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'gutenberg_catalog.dart';

class GutenbergCatalogControl extends StatefulWidget {
  const GutenbergCatalogControl({
    super.key,
    required this.onChanged,
    this.pick,
  });
  final VoidCallback onChanged;
  final Future<Uint8List?> Function()? pick;

  @override
  State<GutenbergCatalogControl> createState() =>
      _GutenbergCatalogControlState();
}

class _GutenbergCatalogControlState extends State<GutenbergCatalogControl> {
  bool busy = false;
  String? error;

  Future<Uint8List?> _pick() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['csv'],
      withData: false,
      withReadStream: true,
    );
    final file = result?.files.single;
    if (file == null) return null;
    if (file.size <= 0 || file.size > GutenbergLocalCatalog.maxBytes) {
      throw const FormatException('Selecione um catálogo de até 32 MB.');
    }
    final stream = file.readStream;
    if (stream == null) {
      throw const FormatException('Não foi possível ler o CSV selecionado.');
    }
    final output = BytesBuilder(copy: false);
    await for (final part in stream) {
      if (output.length + part.length > GutenbergLocalCatalog.maxBytes) {
        throw const FormatException('O catálogo passa de 32 MB.');
      }
      output.add(part);
    }
    return output.takeBytes();
  }

  Future<void> _load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final bytes = await (widget.pick ?? _pick)();
      if (bytes == null || !mounted) return;
      final catalog = await compute(GutenbergLocalCatalog.parse, bytes);
      if (!mounted) return;
      GutenbergLocalCatalog.installed = catalog;
      widget.onChanged();
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Não foi possível abrir o catálogo.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _downloadCatalog() async {
    try {
      if (await launchUrl(
        gutenbergCatalogDownload,
        mode: LaunchMode.externalApplication,
      ))
        return;
    } catch (_) {
      // Stay on the current search without changing an attachment.
    }
    if (mounted)
      setState(() => error = 'Não foi possível abrir o CSV oficial.');
  }

  @override
  Widget build(BuildContext context) {
    final count = GutenbergLocalCatalog.installed?.length;
    return ExpansionTile(
      title: const Text('Catálogo Project Gutenberg'),
      subtitle: Text(
        count == null
            ? 'Carregue o CSV oficial para incluir edições na busca de livros.'
            : '$count edições disponíveis na busca nesta sessão.',
      ),
      children: [
        const Text(
          'O catálogo de títulos fica no aparelho durante esta sessão. Nenhum ebook é baixado pelo Miauboxd.',
        ),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: busy ? null : _downloadCatalog,
              child: const Text('Baixar CSV oficial'),
            ),
            TextButton(
              onPressed: busy ? null : _load,
              child: Text(
                count == null
                    ? 'Carregar CSV do catálogo'
                    : 'Trocar CSV do catálogo',
              ),
            ),
          ],
        ),
        if (busy) const LinearProgressIndicator(),
        if (error != null) Text(error!),
      ],
    );
  }
}

class GutenbergEditionLink extends StatelessWidget {
  const GutenbergEditionLink({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    final page = gutenbergEditionPage(id);
    if (page == null) return const SizedBox.shrink();
    return ListTile(
      leading: const Icon(Icons.open_in_new_rounded),
      title: const Text('Ver edição no Project Gutenberg'),
      subtitle: const Text(
        'Abra a página oficial, baixe o EPUB no navegador e use Anexar ebook no Miauboxd. '
        '$gutenbergRightsNotice',
      ),
      onTap: () async {
        try {
          if (await launchUrl(page, mode: LaunchMode.externalApplication))
            return;
        } catch (_) {
          // An unavailable browser must not alter the library or attachment.
        }
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Não foi possível abrir a página oficial.'),
            ),
          );
        }
      },
    );
  }
}
