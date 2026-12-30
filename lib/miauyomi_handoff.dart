import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'discover_comics.dart';
import 'library.dart';
import 'miau_spacing.dart';
import 'social_profile_link.dart';

/// Miauyomi #28 accepts a search only. A catalog ID is never a local link.
enum MiauyomiSearchKind { title, id }

typedef MiauyomiHandoff = ({MiauyomiSearchKind kind, String value});

const miauyomiHandoffMethod = 'openMiauyomi';
const miauyomiButtonLabel = 'Procurar no Miauyomi';
const miauyomiOpenButtonLabel = 'Abrir no Miauyomi';
const miauyomiPresenceMethod = 'checkMiauyomiPresence';
const miauyomiLinkedOpenMethod = 'prepareMiauyomiLinkedOpen';
final _linkedOpenUuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

enum MiauyomiLinkedOpenState { ready, absent, unavailable }

typedef MiauyomiLinkedOpen = ({MiauyomiLinkedOpenState state, String? token});

Future<MiauyomiLinkedOpen> prepareMiauyomiLinkedOpen(
  MethodChannel channel,
  String link,
) async {
  const unavailable = (state: MiauyomiLinkedOpenState.unavailable, token: null);
  if (!miauyomiAndroidAvailable || !_linkedOpenUuid.hasMatch(link)) {
    return unavailable;
  }
  try {
    final payload = await channel
        .invokeMethod<Object?>(miauyomiLinkedOpenMethod, {'link': link})
        .timeout(const Duration(seconds: 3));
    if (payload is! Map) return unavailable;
    if (payload.length == 1 && payload['result'] == 'absent_or_ambiguous') {
      return (state: MiauyomiLinkedOpenState.absent, token: null);
    }
    final token = payload['token'];
    if (payload.length == 2 &&
        payload['result'] == 'ready' &&
        token is String &&
        _linkedOpenUuid.hasMatch(token)) {
      return (state: MiauyomiLinkedOpenState.ready, token: token);
    }
    return unavailable;
  } on MissingPluginException {
    return unavailable;
  } on PlatformException {
    return unavailable;
  } on TimeoutException {
    return unavailable;
  }
}

bool get miauyomiAndroidAvailable =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

bool _validTitle(String title) =>
    title.isNotEmpty &&
    title.trim() == title &&
    title.length <= 200 &&
    !title.contains(RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029\ufffd]')) &&
    !title.runes.any((rune) => rune >= 0xd800 && rune <= 0xdfff);

bool _validHandoff(MiauyomiHandoff request) => switch (request.kind) {
  MiauyomiSearchKind.id => isMangaWorkLinkId(request.value),
  MiauyomiSearchKind.title => _validTitle(request.value),
};

MiauyomiHandoff? miauyomiHandoffFor(MediaEntry entry) {
  if (entry.kind != MediaKind.book || !isDiscoverComic(entry)) return null;
  // This action searches by the displayed work name, even when a public
  // catalog ID exists. A catalog ID remains an identity hint for explicit
  // monitoring, not the user's editable search query.
  final title = entry.title.trim();
  if (!_validTitle(title)) return null;
  return (kind: MiauyomiSearchKind.title, value: title);
}

Future<bool> confirmMiauyomiSearch(
  BuildContext context,
  MiauyomiHandoff request, {
  bool knownPresent = false,
}) async {
  if (!miauyomiAndroidAvailable || !_validHandoff(request)) return false;
  final label = request.kind == MiauyomiSearchKind.id
      ? 'o ID público'
      : 'o título';
  final value = request.value;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(knownPresent ? miauyomiOpenButtonLabel : miauyomiButtonLabel),
      content: SingleChildScrollView(
        child: Text(
          knownPresent
              ? 'Abrir $label “$value” no Miauyomi? A biblioteca será conferida novamente. '
                    'Nenhum vínculo ou progresso será alterado.'
              : 'Enviar $label “$value” para pesquisar na biblioteca local do Miauyomi? '
                    'Nenhum vínculo ou progresso será alterado.',
        ),
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(knownPresent ? 'Abrir' : 'Procurar'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

enum MiauyomiPresence { unique, absentOrAmbiguous, unavailable }

Future<MiauyomiPresence> queryMiauyomiPresence(
  MethodChannel channel,
  MiauyomiHandoff request,
) async {
  if (!miauyomiAndroidAvailable || !_validHandoff(request)) {
    return MiauyomiPresence.unavailable;
  }
  try {
    final result = await channel
        .invokeMethod<Object?>(miauyomiPresenceMethod, {
          'kind': request.kind.name,
          'value': request.value,
        })
        .timeout(const Duration(seconds: 3));
    return switch (result) {
      'unique' => MiauyomiPresence.unique,
      'absent_or_ambiguous' => MiauyomiPresence.absentOrAmbiguous,
      _ => MiauyomiPresence.unavailable,
    };
  } on MissingPluginException {
    return MiauyomiPresence.unavailable;
  } on PlatformException {
    return MiauyomiPresence.unavailable;
  } on TimeoutException {
    return MiauyomiPresence.unavailable;
  }
}

/// One selected details route; the proof never follows a different entry or
/// account. Recheck on entry change/resume, not on rebuild or by polling.
class MiauyomiHandoffButton extends StatefulWidget {
  const MiauyomiHandoffButton({
    super.key,
    required this.request,
    required this.channel,
    required this.workIdentity,
    required this.accountRevision,
    this.lookupLinked,
    this.linkedScopeCurrent,
  });

  final MiauyomiHandoff request;
  final MethodChannel channel;
  final Object workIdentity;
  final ValueListenable<int> accountRevision;
  // Exact authenticated projection for this saved entry; null means no link.
  // Exceptions mean unavailable, never a title fallback.
  final Future<String?> Function(bool Function() current)? lookupLinked;
  final bool Function()? linkedScopeCurrent;

  @override
  State<MiauyomiHandoffButton> createState() => _MiauyomiHandoffButtonState();
}

class _MiauyomiHandoffButtonState extends State<MiauyomiHandoffButton>
    with WidgetsBindingObserver {
  late final int _owner;
  MiauyomiPresence _presence = MiauyomiPresence.unavailable;
  bool _scheduled = false;
  bool _opening = false;
  int _generation = 0;
  int _openEpoch = 0;
  bool _foreground = true;
  bool _ownerInvalidated = false;

  bool get _ownerCurrent =>
      !_ownerInvalidated && widget.accountRevision.value == _owner;
  bool get _routeCurrent => ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    _owner = widget.accountRevision.value;
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    widget.accountRevision.addListener(_ownerChanged);
    _schedule();
  }

  @override
  void didUpdateWidget(covariant MiauyomiHandoffButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountRevision != widget.accountRevision) {
      oldWidget.accountRevision.removeListener(_ownerChanged);
      widget.accountRevision.addListener(_ownerChanged);
      _ownerInvalidated = true;
      _invalidate();
      return;
    }
    if (oldWidget.workIdentity != widget.workIdentity ||
        oldWidget.request != widget.request ||
        oldWidget.channel != widget.channel) {
      _invalidate();
      _schedule();
    }
  }

  void _invalidate() {
    _generation++;
    _openEpoch++;
    _opening = false;
    _presence = MiauyomiPresence.unavailable;
  }

  void _ownerChanged() {
    if (mounted) {
      setState(() {
        _ownerInvalidated = true;
        _invalidate();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    setState(() {
      _foreground = foreground;
      _invalidate();
    });
    if (foreground) _schedule();
  }

  void _schedule() {
    if (_scheduled || !_foreground || !_ownerCurrent) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && _foreground && _ownerCurrent && _routeCurrent) {
        unawaited(_refresh());
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    final request = widget.request;
    final result = await queryMiauyomiPresence(widget.channel, request);
    if (!mounted ||
        generation != _generation ||
        !_foreground ||
        !_ownerCurrent ||
        !_routeCurrent ||
        request != widget.request) {
      return;
    }
    setState(() => _presence = result);
  }

  @override
  void dispose() {
    _generation++;
    _openEpoch++;
    widget.accountRevision.removeListener(_ownerChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final present =
        _presence == MiauyomiPresence.unique && _foreground && _ownerCurrent;
    return OutlinedButton.icon(
      key: const ValueKey('miauyomi-handoff'),
      onPressed: !_ownerCurrent || _opening
          ? null
          : () async {
              final request = widget.request;
              final identity = widget.workIdentity;
              final channel = widget.channel;
              final lookup = widget.lookupLinked;
              final linkedScopeCurrent = widget.linkedScopeCurrent;
              final openEpoch = ++_openEpoch;
              bool current() =>
                  mounted &&
                  openEpoch == _openEpoch &&
                  _foreground &&
                  _routeCurrent &&
                  _ownerCurrent &&
                  widget.workIdentity == identity &&
                  widget.channel == channel &&
                  widget.request == request &&
                  (lookup == null || linkedScopeCurrent?.call() == true);
              if (lookup != null) {
                if (!current()) return;
                setState(() => _opening = true);
                String? link;
                try {
                  link = await lookup(current);
                  if (!current()) return;
                  if (link != null) {
                    final prepared = await prepareMiauyomiLinkedOpen(
                      channel,
                      link,
                    );
                    if (!current()) return;
                    if (prepared.state == MiauyomiLinkedOpenState.ready) {
                      final result = await dispatchMiauyomiLinkedOpen(
                        channel,
                        prepared.token!,
                      );
                      if (context.mounted &&
                          current() &&
                          result != MiauyomiDispatchResult.dispatched) {
                        await showMiauyomiDispatchFailure(context, result);
                      }
                      return;
                    }
                    if (prepared.state == MiauyomiLinkedOpenState.unavailable) {
                      if (!context.mounted || !current()) return;
                      await showMiauyomiDispatchFailure(
                        context,
                        MiauyomiDispatchResult.routeUnavailable,
                      );
                      return;
                    }
                    // A verified absence may offer a separate explicit search.
                  }
                } catch (_) {
                  if (context.mounted && current()) {
                    await showMiauyomiDispatchFailure(
                      context,
                      MiauyomiDispatchResult.launchFailed,
                    );
                  }
                  return;
                } finally {
                  if (mounted && openEpoch == _openEpoch) {
                    setState(() => _opening = false);
                  }
                }
                if (!current()) return;
                // A linked absence offers only the explicitly displayed title.
                // Production entry handoffs always carry that validated title.
                if (request.kind != MiauyomiSearchKind.title) return;
              }
              if (!context.mounted || !current()) return;
              final confirmed = await confirmMiauyomiSearch(
                context,
                request,
                knownPresent: present && lookup == null,
              );
              if (!confirmed || !current()) return;
              final result = await dispatchMiauyomi(
                channel,
                request,
                confirmed: true,
              );
              if (context.mounted &&
                  current() &&
                  result != MiauyomiDispatchResult.dispatched) {
                await showMiauyomiDispatchFailure(context, result);
              }
            },
      icon: const Icon(Icons.menu_book_rounded),
      label: Text(present ? miauyomiOpenButtonLabel : miauyomiButtonLabel),
    );
  }
}

/// Native dispatch acceptance is not a remote result or a linked work.
enum MiauyomiDispatchResult {
  dispatched,
  notFound,
  updateRequired,
  untrusted,
  routeUnavailable,
  invalidRequest,
  launchFailed,
}

const miauyomiOfficialDownload = 'https://miauyomi.vercel.app/';

bool miauyomiCanOfferDownload(MiauyomiDispatchResult result) =>
    result == MiauyomiDispatchResult.notFound ||
    result == MiauyomiDispatchResult.updateRequired;

String miauyomiDispatchMessage(
  MiauyomiDispatchResult result,
) => switch (result) {
  MiauyomiDispatchResult.notFound =>
    'O Android não encontrou o Miauyomi oficial instalado.',
  MiauyomiDispatchResult.updateRequired =>
    'Sua versão do Miauyomi precisa ser atualizada para 2.0.6 ou superior.',
  MiauyomiDispatchResult.untrusted =>
    'Não foi possível verificar a assinatura oficial do Miauyomi instalado.',
  MiauyomiDispatchResult.routeUnavailable => 'O Miauyomi foi encontrado, mas a tela de busca não está disponível. Abra o app e tente novamente.',
  MiauyomiDispatchResult.invalidRequest =>
    'O nome da obra não pode ser enviado para a busca.',
  MiauyomiDispatchResult.launchFailed => 'O Android não conseguiu abrir a busca no Miauyomi. Abra o app e tente novamente.',
  MiauyomiDispatchResult.dispatched => '',
};

Future<MiauyomiDispatchResult> dispatchMiauyomiLinkedOpen(
  MethodChannel channel,
  String token,
) async {
  if (!miauyomiAndroidAvailable || !_linkedOpenUuid.hasMatch(token)) {
    return MiauyomiDispatchResult.invalidRequest;
  }
  return _dispatchMiauyomi(channel, {
    'action': 'open_link',
    'kind': 'open',
    'value': token,
  });
}

Future<MiauyomiDispatchResult> dispatchMiauyomi(
  MethodChannel channel,
  MiauyomiHandoff request, {
  required bool confirmed,
}) async {
  if (!confirmed || !miauyomiAndroidAvailable || !_validHandoff(request)) {
    return MiauyomiDispatchResult.invalidRequest;
  }
  return _dispatchMiauyomi(channel, {
    'action': 'search',
    'kind': request.kind.name,
    'value': request.value,
  });
}

Future<MiauyomiDispatchResult> _dispatchMiauyomi(
  MethodChannel channel,
  Map<String, String> arguments,
) async {
  try {
    final result = await channel.invokeMethod<Object?>(
      miauyomiHandoffMethod,
      arguments,
    );
    return switch (result) {
      'dispatched' || true => MiauyomiDispatchResult.dispatched,
      'not_found' => MiauyomiDispatchResult.notFound,
      'update_required' => MiauyomiDispatchResult.updateRequired,
      'untrusted' => MiauyomiDispatchResult.untrusted,
      'route_unavailable' => MiauyomiDispatchResult.routeUnavailable,
      'invalid_request' => MiauyomiDispatchResult.invalidRequest,
      _ => MiauyomiDispatchResult.launchFailed,
    };
  } on MissingPluginException {
    return MiauyomiDispatchResult.launchFailed;
  } on PlatformException {
    return MiauyomiDispatchResult.launchFailed;
  }
}

/// Compatibility helper for callers/tests that only need dispatch acceptance.
Future<bool> launchMiauyomi(
  MethodChannel channel,
  MiauyomiHandoff request, {
  required bool confirmed,
}) async =>
    await dispatchMiauyomi(channel, request, confirmed: confirmed) ==
    MiauyomiDispatchResult.dispatched;

/// Display over the work details, not in the Scaffold behind its modal.
/// Only a missing/old verified installation offers the explicit download link.
Future<void> showMiauyomiDispatchFailure(
  BuildContext context,
  MiauyomiDispatchResult result, {
  Future<bool> Function(Uri)? openDownload,
}) async {
  if (!context.mounted || result == MiauyomiDispatchResult.dispatched) return;
  final download = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Não foi possível abrir o Miauyomi'),
      content: Text(miauyomiDispatchMessage(result)),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, false),
          child: const Text('OK'),
        ),
        if (miauyomiCanOfferDownload(result))
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(
              result == MiauyomiDispatchResult.notFound
                  ? 'Baixar Miauyomi'
                  : 'Atualizar Miauyomi',
            ),
          ),
      ],
    ),
  );
  if (!context.mounted ||
      download != true ||
      !miauyomiCanOfferDownload(result)) {
    return;
  }
  // The user explicitly chose the official fixed download page. No work name,
  // ID, credentials, auto download or browser search fallback.
  bool opened = false;
  try {
    final uri = Uri.parse(miauyomiOfficialDownload);
    opened =
        await (openDownload?.call(uri) ??
            launchUrl(uri, mode: LaunchMode.externalApplication));
  } catch (_) {
    // Keep the error visible in the same modal.
  }
  if (!opened && context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Página de download indisponível'),
        content: const Text(
          'Não foi possível abrir a página oficial. Tente novamente mais tarde.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
