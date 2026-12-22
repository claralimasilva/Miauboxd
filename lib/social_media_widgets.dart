// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

import 'cloud_backup.dart';
import 'social_attachment_picker.dart';
import 'social_media_client.dart';
import 'social_giphy.dart';

typedef PickOnlineGif = Future<SocialAttachmentDraft?> Function(BuildContext);

class SocialMediaClip extends StatelessWidget {
  const SocialMediaClip({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.pickOnlineGif,
  });

  final SocialAttachmentDraft? value;
  final ValueChanged<SocialAttachmentDraft?> onChanged;
  final bool enabled;

  // Inject only a provider explicitly licensed to import the selected bytes.
  final PickOnlineGif? pickOnlineGif;

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
    icon: const Icon(Icons.attach_file_rounded),
    tooltip: 'Anexar imagem ou GIF',
    enabled: enabled,
    onSelected: (choice) async {
      if (choice == 2) {
        onChanged(null);
        return;
      }
      final revision = MiauCloud.localAccountRevision.value;
      try {
        final draft = choice == 0
            ? await pickSocialAttachment()
            : await pickOnlineGif?.call(context);
        if (!context.mounted ||
            revision != MiauCloud.localAccountRevision.value ||
            draft == null) {
          return;
        }
        onChanged(draft);
      } on FormatException catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)
              ?.showSnackBar(SnackBar(content: Text(error.message)));
        }
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('Não foi possível abrir o anexo.')),
          );
        }
      }
    },
    itemBuilder: (context) => [
      const PopupMenuItem(value: 0, child: Text('Escolher arquivo')),
      if (pickOnlineGif != null)
        const PopupMenuItem(value: 1, child: Text('Buscar GIF')),
      if (value != null)
        const PopupMenuItem(value: 2, child: Text('Remover anexo')),
    ],
  );
}

class SocialMediaImage extends StatefulWidget {
  const SocialMediaImage({
    super.key,
    required this.draft,
    this.preview = false,
  });

  final SocialAttachmentDraft draft;
  final bool preview;

  @override
  State<SocialMediaImage> createState() => _SocialMediaImageState();
}

class _SocialMediaImageState extends State<SocialMediaImage> {
  ImageProvider? _provider;

  void _replaceProvider() {
    _provider?.evict();
    _provider = null;
    if (widget.draft.giphyId != null) return;
    _provider = ResizeImage.resizeIfNeeded(
      widget.preview ? 384 : 768,
      null,
      MemoryImage(widget.draft.bytes),
    );
  }

  @override
  void initState() {
    super.initState();
    _replaceProvider();
  }

  @override
  void didUpdateWidget(covariant SocialMediaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draft != widget.draft ||
        oldWidget.preview != widget.preview) {
      _replaceProvider();
    }
  }

  @override
  void dispose() {
    _provider?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.draft.giphyPreview case final url?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: widget.preview ? 128 : 240,
            child: SocialGiphyImage(url: url),
          ),
          if (widget.draft.giphyCredit case final credit?)
            Text(credit, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SocialGiphyAttribution(),
        ],
      );
    }
    return TickerMode(
      enabled: !MediaQuery.disableAnimationsOf(context),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image(
          image: _provider!,
          height: widget.preview ? 128 : 240,
          fit: BoxFit.contain,
          semanticLabel: widget.preview ? 'Prévia do anexo' : 'Anexo',
          errorBuilder: (context, error, stackTrace) =>
              const Text('Não foi possível mostrar o anexo.'),
        ),
      ),
    );
  }
}

/// Only placed inside the parent's visible content (e.g. after spoiler reveal).
/// Full-size bytes are never downloaded for unopened feed cards.
class SocialMediaInline extends StatefulWidget {
  const SocialMediaInline({
    super.key,
    required this.service,
    required this.user,
    required this.target,
    required this.reference,
    this.onRemoved,
  });

  final SocialMediaAccess service;
  final String user;
  final SocialMediaTarget target;
  final SocialMediaRef reference;
  final VoidCallback? onRemoved;

  @override
  State<SocialMediaInline> createState() => _SocialMediaInlineState();
}

class _SocialMediaInlineState extends State<SocialMediaInline> {
  Future<SocialAttachmentDraft?>? _reading;
  bool _removing = false;

  Future<SocialAttachmentDraft?> _loadGiphy(String id) async {
    final refs = await widget.service.presence(widget.user, [widget.target]);
    if (!mounted ||
        refs.singleOrNull != widget.reference ||
        _accountRevision != MiauCloud.localAccountRevision.value) {
      return null;
    }
    return loadSocialGiphy(id);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: MiauCloud.localAccountRevision,
    builder: (context, revision, child) {
      if (revision != _accountRevision) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_reading == null)
            TextButton.icon(
              onPressed: () {
                final id = widget.reference.giphyId;
                final request = id == null
                    ? widget.service.read(
                        widget.user,
                        widget.target,
                        widget.reference,
                      )
                    : _loadGiphy(id);
                setState(() {
                  _reading = request;
                });
              },
              icon: const Icon(Icons.image_outlined),
              label: Text(
                widget.reference.type == 'image/gif' ? 'Ver GIF' : 'Ver imagem',
              ),
            )
          else
            FutureBuilder<SocialAttachmentDraft?>(
              future: _reading,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                final draft = snapshot.data;
                if (draft == null) {
                  return TextButton(
                    onPressed: () => setState(() => _reading = null),
                    child: const Text('Anexo indisponível. Fechar'),
                  );
                }
                return SocialMediaImage(draft: draft);
              },
            ),
          if (widget.onRemoved != null)
            TextButton(
              onPressed: _removing ? null : _remove,
              child: const Text('Remover anexo'),
            ),
        ],
      );
    },
  );

  late final int _accountRevision = MiauCloud.localAccountRevision.value;

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remover o anexo?'),
        content: const Text('O texto da publicação ou resenha fica como está.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remover'),
          ),
        ],
      ),
    );
    if (!mounted ||
        ok != true ||
        _removing ||
        _accountRevision != MiauCloud.localAccountRevision.value) {
      return;
    }
    setState(() => _removing = true);
    try {
      await widget.service.remove(widget.user, widget.target, widget.reference);
      if (mounted) widget.onRemoved?.call();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Não foi possível remover o anexo.')),
        );
      }
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }
}
