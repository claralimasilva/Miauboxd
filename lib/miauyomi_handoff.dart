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
  MiauyomiHandoff request,
) async {
  if (!miauyomiAndroidAvailable || !_validHandoff(request)) return false;
  final label = request.kind == MiauyomiSearchKind.id
      ? 'o ID público'
      : 'o título';
  final value = request.value;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text(miauyomiButtonLabel),
      content: SingleChildScrollView(
        child: Text(
          'Enviar $label “$value” para pesquisar na biblioteca local do Miauyomi? '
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
          child: const Text('Procurar'),
        ),
      ],
    ),
  );
  return confirmed == true;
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

Future<MiauyomiDispatchResult> dispatchMiauyomi(
  MethodChannel channel,
  MiauyomiHandoff request, {
  required bool confirmed,
}) async {
  if (!confirmed || !miauyomiAndroidAvailable || !_validHandoff(request)) {
    return MiauyomiDispatchResult.invalidRequest;
  }
  try {
    final result = await channel.invokeMethod<Object?>(miauyomiHandoffMethod, {
      'action': 'search',
      'kind': request.kind.name,
      'value': request.value,
    });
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
