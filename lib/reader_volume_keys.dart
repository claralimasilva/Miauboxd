import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backup.dart';

/// Scoped to the reading route; inactive keys fall through to Android volume.
class ReaderVolumeKeys extends StatefulWidget {
  const ReaderVolumeKeys({
    super.key,
    required this.preferenceKey,
    required this.ownerRevision,
    required this.onTurn,
    required this.builder,
  });

  final String? preferenceKey;
  final int? ownerRevision;
  final ValueChanged<int> onTurn;
  final Widget Function(BuildContext context, Widget? settings) builder;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  State<ReaderVolumeKeys> createState() => _ReaderVolumeKeysState();
}

class _ReaderVolumeKeysState extends State<ReaderVolumeKeys> {
  final _focus = FocusNode(debugLabel: 'Reader volume buttons');
  bool _enabled = false;
  bool _editing = false;

  bool get _sameOwner =>
      widget.ownerRevision == MiauCloud.localAccountRevision.value;

  @override
  void initState() {
    super.initState();
    if (ReaderVolumeKeys.supported && widget.preferenceKey != null) {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || _editing || !_sameOwner) return;
      final enabled = prefs.getBool(widget.preferenceKey!) ?? false;
      if (!mounted) return;
      setState(() => _enabled = enabled);
    } catch (_) {
      // Volume stays unchanged when the local preference cannot be loaded.
    }
  }

  Future<void> _settings() async {
    if (!_sameOwner) return;
    _editing = true;
    final choice = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Botões de volume'),
        content: const Text(
          'No leitor, volume − avança e volume + volta uma página. '
          'Fora do leitor, os botões continuam controlando o som.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, !_enabled),
            child: Text(_enabled ? 'Desativar' : 'Ativar'),
          ),
        ],
      ),
    );
    if (mounted && _sameOwner && choice != null) {
      setState(() => _enabled = choice);
      try {
        final prefs = await SharedPreferences.getInstance();
        if (mounted && _sameOwner) {
          await prefs.setBool(widget.preferenceKey!, choice);
        }
      } catch (_) {
        // The explicit choice still applies to this reader session.
      }
    }
    if (mounted) {
      _editing = false;
      if (_sameOwner && ModalRoute.of(context)?.isCurrent == true) {
        _focus.requestFocus();
      }
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!_enabled ||
        !_sameOwner ||
        _editing ||
        !node.hasPrimaryFocus ||
        ModalRoute.of(context)?.isCurrent != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return KeyEventResult.ignored;
    }
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.audioVolumeDown => 1,
      LogicalKeyboardKey.audioVolumeUp => -1,
      _ => 0,
    };
    if (delta == 0 || event.synthesized) return KeyEventResult.ignored;
    if (event is KeyDownEvent) widget.onTurn(delta);
    // Suppress Android volume but never turn another page on repeat or up.
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!ReaderVolumeKeys.supported || widget.preferenceKey == null) {
      return widget.builder(context, null);
    }
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _key,
      child: widget.builder(
        context,
        IconButton(
          tooltip: 'Botões de volume',
          onPressed: _settings,
          icon: Icon(_enabled ? Icons.volume_up : Icons.volume_up_outlined),
        ),
      ),
    );
  }
}
