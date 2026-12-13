import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'library.dart';
import 'catalog_screen.dart';
import 'library_backup.dart';

class BackupPanel extends StatefulWidget {
  const BackupPanel({super.key, required this.entries, required this.restore});
  final List<MediaEntry> entries;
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
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível concluir. Confira o arquivo e tente novamente.',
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Backup exportado.')));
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
      throw StateError('Falha ao salvar');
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

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      children: [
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
