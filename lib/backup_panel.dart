import 'app_failure.dart';

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'library.dart';
import 'catalog_screen.dart';
import 'library_backup.dart';
import 'miau_spacing.dart';
import 'portable_library.dart';
import 'letterboxd_zip.dart';

import 'package:flutter/foundation.dart' as foundation;

import 'cloud_backup_panel.dart';

class BackupPanel extends StatefulWidget {
  const BackupPanel({
    super.key,
    required this.entries,
    required this.restore,
    this.showCloud = true,
    this.resetLocal,
    this.onSignedOut,
    this.onConnected,
  });
  final List<MediaEntry> entries;
  final bool showCloud;
  final Future<bool> Function()? resetLocal;
  final VoidCallback? onSignedOut;
  final VoidCallback? onConnected;
  final Future<bool> Function(List<MediaEntry>) restore;

  @override
  State<BackupPanel> createState() => _BackupPanelState();
}

class _BackupPanelState extends State<BackupPanel> {
  bool busy = false;
  bool includeCredentials = false;

  Future<void> run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await operation();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is FormatException
                  ? AppFailure.message(FailureKind.invalidFile)
                  : AppFailure.describe(error),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> export() async {
    Map<String, String>? credentials;
    if (includeCredentials) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Exportar credenciais?'),
          content: const Text(
            'O JSON ficará sem criptografia e poderá conter chaves e tokens que dão acesso às suas contas. Guarde o arquivo em local privado e não compartilhe.',
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Exportar mesmo assim'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      credentials = {};
      for (final key in LibraryBackup.credentialKeys) {
        final value = await storage.read(key: key);
        if (value != null && value.isNotEmpty) credentials[key] = value;
      }
    }
    final file = await FilePicker.platform.saveFile(
      dialogTitle: 'Salvar backup do Miauboxd',
      fileName: 'miauboxd-backup.json',
      type: FileType.custom,
      allowedExtensions: ['json'],
      bytes: Uint8List.fromList(
        utf8.encode(
          LibraryBackup.encode(widget.entries, credentials: credentials),
        ),
      ),
    );
    if (file != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Backup exportado.')));
    }
  }

  Future<void> import() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    if (picked == null || !mounted) return;
    final file = picked.files.single;
    if (file.size > 10 * 1024 * 1024 || file.bytes == null) {
      throw const FormatException('Arquivo inválido.');
    }
    final raw = utf8.decode(file.bytes!);
    final entries = LibraryBackup.decode(raw);
    final credentials = LibraryBackup.decodeCredentials(raw);
    final summary = LibraryBackup.summary(entries);
    final mode = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restaurar biblioteca'),
        content: Text(
          '${summary.works} obras · ${summary.activities} atividades\n${summary.ratings} avaliações · ${summary.reviews} comentários\n${summary.reactions} reações\n\nMesclar mantém os registros atuais em caso de conflito. Substituir apaga a biblioteca atual e restaura o backup.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'replace'),
            child: const Text('Substituir'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'merge'),
            child: const Text('Mesclar'),
          ),
        ],
      ),
    );
    if (mode == null || !mounted) return;
    if (mode == 'replace') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Substituir toda a biblioteca?'),
          content: const Text(
            'As obras atuais serão substituídas. Exporte um backup antes, caso queira recuperá-las.',
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirmar'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    final next = mode == 'merge'
        ? LibraryBackup.merge(widget.entries, entries)
        : entries;
    if (!await widget.restore(next)) {
      throw const AppFailure(FailureKind.storage);
    }
    if (!mounted) return;
    if (credentials.isNotEmpty) {
      final restoreCredentials = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Restaurar credenciais?'),
          content: const Text(
            'O backup contém chaves e autorizações. Restaurá-las substituirá somente os campos presentes no arquivo. Tokens expirados poderão precisar de nova autorização.',
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Só biblioteca'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Restaurar credenciais'),
            ),
          ],
        ),
      );
      if (restoreCredentials == true) {
        if (credentials.containsKey('igdb_client_id') ||
            credentials.containsKey('igdb_client_secret')) {
          await storage.delete(key: 'igdb_access_token');
          await storage.delete(key: 'igdb_token_expiry');
        }
        for (final pair in credentials.entries) {
          await storage.write(key: pair.key, value: pair.value);
        }
      }
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Biblioteca restaurada.')));
    }
  }

  Future<void> exportCsv() async {
    final saved = await FilePicker.platform.saveFile(
      dialogTitle: 'Exportar biblioteca CSV',
      fileName: 'miauboxd-biblioteca.csv',
      type: FileType.custom,
      allowedExtensions: ['csv'],
      bytes: Uint8List.fromList(utf8.encode(exportLibraryCsv(widget.entries))),
    );
    if (saved != null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('CSV exportado.')));
    }
  }

  Future<void> exportPapelAmassado() async {
    final date = DateTime.now().toLocal().toIso8601String().substring(0, 10);
    final saved = await FilePicker.platform.saveFile(
      dialogTitle: 'Exportar livros para o Papel Amassado',
      fileName: 'miauboxd-livros-$date.csv',
      type: FileType.custom,
      allowedExtensions: ['csv'],
      bytes: Uint8List.fromList(
        utf8.encode(exportPapelAmassadoCsv(widget.entries)),
      ),
    );
    if (saved != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'CSV salvo. No Papel Amassado, escolha + → Importar biblioteca → CSV compatível.',
          ),
        ),
      );
    }
  }

  Future<void> importPortable() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Importar de outro serviço'),
        children: [
          for (final option in const {
            'miauboxdCsv': 'Miauboxd CSV',
            'papelAmassado': 'Papel Amassado — estante de livros CSV',
            'letterboxd':
                'Letterboxd — filmes vistos, avaliações ou diário CSV',
            'watchlist': 'Letterboxd — lista para assistir CSV',
            'letterboxdZip': 'Letterboxd — exportação completa ZIP',
            'trakt': 'Trakt — JSON de histórico, notas ou lista',
            'myAnimeList': 'MyAnimeList — XML descompactado',
          }.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, option.key),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(option.value),
              ),
            ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final zipped = choice == 'letterboxdZip';
    final format = choice == 'watchlist' || zipped
        ? ImportFormat.letterboxd
        : ImportFormat.values.byName(choice);
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        if (zipped)
          'zip'
        else
          switch (format) {
            ImportFormat.trakt => 'json',
            ImportFormat.myAnimeList => 'xml',
            _ => 'csv',
          },
      ],
      withData: true,
    );
    if (picked == null || !mounted) return;
    final file = picked.files.single;
    if (file.size > 10 * 1024 * 1024 || file.bytes == null) {
      throw const FormatException('Arquivo inválido.');
    }
    final preview = zipped
        ? await foundation.compute(decodeLetterboxdZip, file.bytes!)
        : format == ImportFormat.papelAmassado
        ? await foundation.compute(
            decodePapelAmassado,
            utf8.decode(file.bytes!),
          )
        : decodePortableLibrary(
            utf8.decode(file.bytes!),
            format,
            letterboxdList: choice == 'watchlist' ? 'watchlist' : 'watched',
          );
    if (!mounted) return;
    await showPortableImportPreview(
      context,
      preview: preview,
      format: format,
      zipped: zipped,
      readEntries: () => widget.entries,
      restore: widget.restore,
    );
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      children: [
        if (widget.showCloud)
          CloudBackupPanel(
            entries: widget.entries,
            restore: widget.restore,
            resetLocal: widget.resetLocal,
            onSignedOut: widget.onSignedOut,
            onConnected: widget.onConnected,
          ),
        ListTile(
          leading: const Icon(Icons.file_upload_rounded),
          title: const Text('Exportar backup'),
          subtitle: const Text('Obras, notas, resenhas e progresso'),
          onTap: busy ? null : () => run(export),
        ),
        ListTile(
          leading: const Icon(Icons.file_download_rounded),
          title: const Text('Importar backup'),
          subtitle: const Text('Mesclar ou substituir biblioteca'),
          onTap: busy ? null : () => run(import),
        ),
        ListTile(
          leading: const Icon(Icons.table_chart_outlined),
          title: const Text('Exportar CSV'),
          subtitle: const Text('Biblioteca sem credenciais'),
          onTap: busy ? null : () => run(exportCsv),
        ),
        ListTile(
          leading: const Icon(Icons.menu_book_outlined),
          title: const Text('Exportar livros para o Papel Amassado'),
          subtitle: const Text(
            'CSV com títulos, autores, ISBN, status e avaliações',
          ),
          onTap:
              busy ||
                  !widget.entries.any((entry) => entry.kind == MediaKind.book)
              ? null
              : () => run(exportPapelAmassado),
        ),
        ListTile(
          leading: const Icon(Icons.import_export_rounded),
          title: const Text('Importar de outros serviços'),
          subtitle: const Text(
            'Papel Amassado, Letterboxd CSV/ZIP, Trakt, MyAnimeList ou Miauboxd CSV',
          ),
          onTap: busy ? null : () => run(importPortable),
        ),
        SwitchListTile(
          title: const Text('Incluir chaves e credenciais'),
          subtitle: const Text(
            'Opcional. O arquivo JSON não será criptografado.',
          ),
          value: includeCredentials,
          onChanged: busy
              ? null
              : (value) => setState(() => includeCredentials = value),
        ),
      ],
    ),
  );
}

Future<void> importSharedPapelAmassadoCsv(
  BuildContext context, {
  required Uint8List bytes,
  required List<MediaEntry> Function() readEntries,
  required Future<bool> Function(List<MediaEntry>) restore,
}) async {
  if (bytes.isEmpty || bytes.length > 10 * 1024 * 1024) {
    throw const FormatException('Arquivo inválido.');
  }
  final preview = await foundation.compute(
    (Uint8List data) => decodePapelAmassado(utf8.decode(data)),
    bytes,
  );
  if (!context.mounted) return;
  await showPortableImportPreview(
    context,
    preview: preview,
    format: ImportFormat.papelAmassado,
    readEntries: readEntries,
    restore: restore,
  );
}

Future<void> showPortableImportPreview(
  BuildContext context, {
  required ImportPreview preview,
  required ImportFormat format,
  bool zipped = false,
  required List<MediaEntry> Function() readEntries,
  required Future<bool> Function(List<MediaEntry>) restore,
}) async {
  if (!context.mounted) return;
  final estimate = mergePortableLibrary(
    readEntries(),
    preview.entries,
    ConflictPolicy.keepLocal,
  );
  if (!context.mounted) return;
  var policy = ConflictPolicy.keepLocal;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('Prévia da importação'),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${estimate.added} novas obras · ${estimate.duplicates} duplicatas/conflitos · ${preview.skipped} ignorados',
                ),
                if (zipped)
                  const Text(
                    'Filmes vistos, lista, diário, notas e resenhas são combinados. Apenas a resenha mais recente de cada filme é mantida; dados excluídos e listas personalizadas não são importados.',
                  ),
                if (format == ImportFormat.papelAmassado)
                  const Text(
                    'As resenhas importadas ficam privadas. Notas privadas e arquivos dos livros não são importados.',
                  ),
                if (format == ImportFormat.trakt)
                  const Text(
                    'Episódios individuais do Trakt não são convertidos sem mapeamento de temporada.',
                  ),
                const SizedBox(height: 12),
                for (final entry in preview.entries.take(10))
                  Text('• ${entry.title}'),
                if (preview.entries.length > 10)
                  Text('E mais ${preview.entries.length - 10} registros'),
                const SizedBox(height: 12),
                DropdownButton<ConflictPolicy>(
                  isExpanded: true,
                  value: policy,
                  items: const [
                    DropdownMenuItem(
                      value: ConflictPolicy.keepLocal,
                      child: Text('Preservar dados atuais'),
                    ),
                    DropdownMenuItem(
                      value: ConflictPolicy.preferImported,
                      child: Text('Preferir dados importados'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) update(() => policy = value);
                  },
                ),
                const Text(
                  'Credenciais e integrações existentes não serão substituídas.',
                ),
              ],
            ),
          ),
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: preview.entries.isEmpty
                ? null
                : () => Navigator.pop(context, true),
            child: const Text('Importar'),
          ),
        ],
      ),
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final result = mergePortableLibrary(readEntries(), preview.entries, policy);
  if (!await restore(result.entries)) {
    throw StateError('Falha ao salvar');
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Importação concluída: ${result.added} novas obras.'),
      ),
    );
  }
}
