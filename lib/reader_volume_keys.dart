import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backup.dart';
import 'miau_spacing.dart';

/// The Activity owns the physical key dispatch. Dart sends only a short-lived
/// opt-in lease for the currently visible reader, never catches the same key.
class _ReaderVolumeBridge {
  static const channel = MethodChannel('com.clara.miauboxd/reader_volume');
  static int _next = 0;
  static int? _active;
  static bool Function(int)? _turn;

  static int arm(bool Function(int) onTurn) {
    final lease = ++_next;
    _active = lease;
    _turn = onTurn;
    channel.setMethodCallHandler(_handle);
    unawaited(_armNative(lease));
    return lease;
  }

  static void disarm(int lease) {
    if (_active == lease) {
      _active = null;
      _turn = null;
    }
    unawaited(_send('disarm', lease));
  }

  static Future<void> _armNative(int lease) async {
    try {
      final armed = await channel.invokeMethod<bool>('arm', lease);
      if (armed != false || _active != lease) return;
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (_active == lease) await channel.invokeMethod<bool>('arm', lease);
    } catch (_) {
      // An absent native dispatcher leaves the system volume unchanged.
    }
  }

  static Future<void> _send(String method, int lease) async {
    try {
      await channel.invokeMethod<void>(method, lease);
    } catch (_) {
      // Without the matching native handler, Android retains volume control.
    }
  }

  static Future<bool> _handle(MethodCall call) async {
    final args = call.arguments;
    if (call.method != 'turn' ||
        args is! Map ||
        _active == null ||
        args['lease'] != _active) {
      return false;
    }
    final delta = args['delta'];
    return delta is int &&
        (delta == -1 || delta == 1) &&
        (_turn?.call(delta) ?? false);
  }
}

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

class _ReaderVolumeKeysState extends State<ReaderVolumeKeys>
    with WidgetsBindingObserver {
  final _focus = FocusNode(debugLabel: 'Reader volume buttons');
  ModalRoute<dynamic>? _route;
  bool _enabled = false;
  bool _editing = false;
  int? _lease;

  bool get _available =>
      ReaderVolumeKeys.supported && widget.preferenceKey != null;
  bool get _sameOwner =>
      widget.ownerRevision == MiauCloud.localAccountRevision.value;
  bool get _editingText =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;
  bool get _canTurn =>
      mounted &&
      _available &&
      _enabled &&
      _sameOwner &&
      !_editing &&
      !_editingText &&
      _route?.isCurrent == true &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_syncLease);
    MiauCloud.localAccountRevision.addListener(_syncLease);
    if (_available) unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Subscribes to changes in isCurrent, including bottom sheets/dialogs.
    _route = ModalRoute.of(context);
    _syncLease();
  }

  @override
  void didUpdateWidget(covariant ReaderVolumeKeys oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ownerRevision != oldWidget.ownerRevision ||
        widget.preferenceKey != oldWidget.preferenceKey) {
      _releaseLease();
      _enabled = false;
      if (_available) unawaited(_load());
    } else {
      _syncLease();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncLease();

  void _releaseLease() {
    final lease = _lease;
    _lease = null;
    if (lease != null) _ReaderVolumeBridge.disarm(lease);
  }

  void _syncLease() {
    if (!_canTurn) {
      _releaseLease();
    } else {
      _lease ??= _ReaderVolumeBridge.arm((delta) {
        // Guard again: a navigation/lifecycle event may have arrived since
        // Android consumed the original key.
        if (!_canTurn || _lease == null) return false;
        widget.onTurn(delta);
        return true;
      });
    }
  }

  Future<void> _load() async {
    final key = widget.preferenceKey;
    final owner = widget.ownerRevision;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted ||
          _editing ||
          !_sameOwner ||
          key != widget.preferenceKey ||
          owner != widget.ownerRevision) {
        return;
      }
      setState(() => _enabled = prefs.getBool(key!) ?? false);
      _syncLease();
    } catch (_) {
      // Android keeps the keys when the preference cannot be read.
    }
  }

  Future<void> _settings() async {
    if (!_sameOwner || _editing) return;
    _editing = true;
    _releaseLease();
    final choice = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Botões de volume'),
        content: const Text(
          'No leitor, volume − avança e volume + volta uma página. '
          'Fora do leitor, os botões continuam controlando o som.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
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
    if (!mounted) return;
    if (_sameOwner && choice != null) {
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
    if (!mounted) return;
    _editing = false;
    if (_sameOwner && _route?.isCurrent == true) _focus.requestFocus();
    _syncLease();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_syncLease);
    MiauCloud.localAccountRevision.removeListener(_syncLease);
    _releaseLease();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_available) return widget.builder(context, null);
    return Focus(
      focusNode: _focus,
      autofocus: true,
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
