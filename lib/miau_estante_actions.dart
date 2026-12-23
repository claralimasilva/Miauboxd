import 'package:flutter/foundation.dart' show ValueListenable;
// TODO: migrate with the rest of Miauboxd when Material UI is a dependency.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'miau_estante_delivery.dart';
import 'miau_spacing.dart';

class MiauEstanteActions extends StatefulWidget {
  const MiauEstanteActions({
    super.key,
    required this.delivery,
    required this.workId,
    required this.readEpub,
    required this.scopeRevision,
    required this.attachmentRevision,
    required this.canSend,
    this.disabled = false,
  });

  final MiauEstanteDelivery delivery;
  final String workId;
  final Future<EstanteEpub?> Function() readEpub;
  final ValueListenable<int> scopeRevision;
  final ValueListenable<int> attachmentRevision;
  final bool canSend;
  final bool disabled;

  @override
  State<MiauEstanteActions> createState() => _MiauEstanteActionsState();
}

class _MiauEstanteActionsState extends State<MiauEstanteActions> {
  String? _linked;
  String? _verifiedUpload;
  bool _checking = true;
  bool _busy = false;
  String? _notice;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    widget.scopeRevision.addListener(_reload);
    widget.attachmentRevision.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(MiauEstanteActions old) {
    super.didUpdateWidget(old);
    if (old.workId != widget.workId || old.delivery != widget.delivery) {
      _reload();
    }
  }

  @override
  void dispose() {
    widget.scopeRevision.removeListener(_reload);
    widget.attachmentRevision.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    setState(() {
      _linked = null;
      _verifiedUpload = null;
      _checking = true;
      _notice = null;
    });
    try {
      final id = await widget.delivery.linkedId(widget.workId);
      if (!mounted || generation != _generation) return;
      setState(() => _linked = id);
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() => _notice = 'Não foi possível consultar o Miau Estante.');
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _checking = false);
      }
    }
  }

  Future<void> _send() async {
    if (_busy || !_isAvailable) return;
    final generation = _generation;
    bool current() => mounted && generation == _generation;
    setState(() {
      _busy = true;
      _notice = 'Enviando EPUB…';
    });
    try {
      final ebook = await widget.readEpub();
      if (ebook == null || !current() || ebook.workId != widget.workId) return;
      final linked = await widget.delivery.send(ebook, current);
      if (!current()) return;
      setState(() {
        _linked = linked;
        _verifiedUpload = linked;
        _notice = 'Disponível no Miau Estante.';
      });
    } catch (_) {
      if (current()) {
        setState(() => _notice = 'Não foi possível enviar o EPUB.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _isAvailable =>
      widget.canSend &&
      !widget.disabled &&
      !_checking &&
      _linked == null &&
      _notice != 'Não foi possível consultar o Miau Estante.';

  Future<void> _remove() async {
    final id = _linked;
    final generation = _generation;
    bool current() => mounted && generation == _generation;
    if (id == null || _busy) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Remover do Miau Estante?'),
        content: const Text('A cópia local deste aparelho fica intacta.'),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Remover da nuvem'),
          ),
        ],
      ),
    );
    if (accepted != true || !current()) return;
    setState(() => _busy = true);
    try {
      await widget.delivery.unlink(id, current);
      if (!current()) return;
      setState(() {
        _linked = null;
        _verifiedUpload = null;
        _notice = 'Cópia do Miau Estante removida.';
      });
    } catch (_) {
      if (current()) {
        setState(() => _notice = 'Não foi possível remover a cópia.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final linked = _linked != null;
    if (!widget.canSend && !linked) return const SizedBox.shrink();
    final checked = linked && _verifiedUpload == _linked;
    final label = checked
        ? 'Disponível no Miau Estante'
        : linked
        ? 'Cópia vinculada no Miau Estante (versão não confirmada)'
        : 'Enviar ao Miau Estante';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: MiauSpacing.buttonGap,
          children: [
            if (_checking || _busy)
              const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  semanticsLabel: 'Miau Estante',
                ),
              )
            else
              IconButton(
                tooltip: label,
                onPressed: _isAvailable ? _send : null,
                icon: Icon(
                  checked
                      ? Icons.cloud_done_outlined
                      : linked
                      ? Icons.cloud_outlined
                      : Icons.cloud_upload_outlined,
                ),
              ),
            if (linked)
              IconButton(
                tooltip: 'Remover do Miau Estante',
                onPressed: _busy || widget.disabled ? null : _remove,
                icon: const Icon(Icons.cloud_off_outlined),
              ),
            if (_notice == 'Não foi possível consultar o Miau Estante.')
              IconButton(
                tooltip: 'Tentar consultar novamente',
                onPressed: _reload,
                icon: const Icon(Icons.refresh),
              ),
          ],
        ),
        if (_notice != null) Semantics(liveRegion: true, child: Text(_notice!)),
      ],
    );
  }
}

Future<String?> showMiauEstantePairing({
  required BuildContext context,
  required MiauEstanteDelivery delivery,
  required bool Function() current,
}) async {
  final code = await showDialog<String>(
    context: context,
    builder: (dialog) => const _MiauEstantePairDialog(),
  );
  if (code == null || !context.mounted || !current()) return null;
  return delivery.confirmPairing(code, () => context.mounted && current());
}

class _MiauEstantePairDialog extends StatefulWidget {
  const _MiauEstantePairDialog();
  @override
  State<_MiauEstantePairDialog> createState() => _MiauEstantePairDialogState();
}

class _MiauEstantePairDialogState extends State<_MiauEstantePairDialog> {
  String _code = '';
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Vincular leitor'),
    content: TextField(
      autofocus: true,
      maxLength: 12,
      autocorrect: false,
      enableSuggestions: false,
      textCapitalization: TextCapitalization.characters,
      decoration: const InputDecoration(labelText: 'Código mostrado no leitor'),
      onChanged: (text) => setState(() => _code = text.trim()),
    ),
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: RegExp(r'^[A-Za-z0-9]{6,12}$').hasMatch(_code)
            ? () => Navigator.pop(context, _code)
            : null,
        child: const Text('Vincular'),
      ),
    ],
  );
}
