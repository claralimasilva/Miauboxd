// ignore_for_file: deprecated_member_use
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:http/http.dart' as http;

import 'gutenberg_catalog.dart';
import 'miau_spacing.dart';

class GutenbergCatalogControl extends StatefulWidget {
  const GutenbergCatalogControl({
    super.key,
    required this.onChanged,
    this.pick,
    this.hideWhenInstalled = false,
  });
  final VoidCallback onChanged;

  /// Discover offers first-time setup; its settings manage installed catalogs.
  final bool hideWhenInstalled;
  final Future<Uint8List?> Function()? pick;

  @override
  State<GutenbergCatalogControl> createState() =>
      _GutenbergCatalogControlState();
}

class _GutenbergCatalogControlState extends State<GutenbergCatalogControl> {
  bool busy = false, _manualOptions = false;
  String? error;

  @override
  void initState() {
    super.initState();
    GutenbergLocalCatalog.restore().then((_) {
      if (mounted) setState(() {});
    });
  }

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

  Future<void> _load(Future<Uint8List?> Function() getBytes) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final bytes = await getBytes();
      if (bytes == null || !mounted) return;
      final catalog = await compute(GutenbergLocalCatalog.parse, bytes);
      if (!mounted) return;
      await GutenbergLocalCatalog.install(bytes, catalog);
      if (mounted) {
        setState(() => _manualOptions = false);
        widget.onChanged();
      }
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          _manualOptions = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = 'Não foi possível abrir o catálogo.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<Uint8List> _fetchOfficialCatalog() async {
    final client = http.Client();
    try {
      return await GutenbergCatalogDownload(client).fetch();
    } catch (_) {
      throw const FormatException(
        'Não foi possível baixar direto. Abra o CSV no navegador e use Carregar CSV.',
      );
    } finally {
      client.close();
    }
  }

  Future<void> _clear() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await GutenbergLocalCatalog.clear();
      if (mounted) widget.onChanged();
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível limpar o catálogo.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _downloadCatalog() async {
    try {
      if (await launchUrl(
        gutenbergCatalogDownload,
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // Stay on the current search without changing an attachment.
    }
    if (mounted) {
      setState(() => error = 'Não foi possível abrir o CSV oficial.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = GutenbergLocalCatalog.installed?.length;
    if (widget.hideWhenInstalled && count != null) {
      return const SizedBox.shrink();
    }
    return ExpansionTile(
      // Keep the expanded bool separate from the enclosing list's scroll offset.
      key: const PageStorageKey<String>('discover-gutenberg-catalog'),
      title: const Text('Catálogo Project Gutenberg'),
      subtitle: Text(
        count == null
            ? 'Carregue o CSV oficial para incluir edições na busca de livros.'
            : '$count edições disponíveis neste aparelho.',
      ),
      children: [
        const Text(
          'O índice público fica só neste aparelho. Nenhum ebook é baixado pelo Miauboxd.',
        ),
        Wrap(
          spacing: MiauSpacing.buttonGap,
          runSpacing: MiauSpacing.buttonGap,
          children: [
            TextButton(
              onPressed: busy ? null : () => _load(_fetchOfficialCatalog),
              child: Text(
                count == null
                    ? 'Baixar catálogo oficial'
                    : 'Atualizar catálogo',
              ),
            ),
            TextButton.icon(
              onPressed: busy
                  ? null
                  : () => setState(() => _manualOptions = !_manualOptions),
              icon: Icon(
                _manualOptions ? Icons.expand_less : Icons.expand_more,
              ),
              label: const Text('Opções de CSV'),
            ),
            if (_manualOptions) ...[
              TextButton(
                onPressed: busy ? null : _downloadCatalog,
                child: const Text('Abrir CSV no navegador'),
              ),
              TextButton(
                onPressed: busy ? null : () => _load(widget.pick ?? _pick),
                child: Text(
                  count == null
                      ? 'Carregar CSV do catálogo'
                      : 'Trocar CSV do catálogo',
                ),
              ),
            ],
            if (count != null)
              TextButton(
                onPressed: busy ? null : _clear,
                child: const Text('Limpar catálogo local'),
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
          if (await launchUrl(page, mode: LaunchMode.externalApplication)) {
            return;
          }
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
