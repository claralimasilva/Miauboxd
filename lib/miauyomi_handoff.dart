import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  final ids = catalogIdentifiers(entry).where(isMangaWorkLinkId).toSet();
  if (ids.length == 1) {
    return (kind: MiauyomiSearchKind.id, value: ids.single);
  }
  // Do not choose among multiple catalog identities or editions.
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

/// True means dispatch accepted, not that a work was found.
Future<bool> launchMiauyomi(
  MethodChannel channel,
  MiauyomiHandoff request, {
  required bool confirmed,
}) async {
  if (!confirmed || !miauyomiAndroidAvailable || !_validHandoff(request)) {
    return false;
  }
  try {
    final dispatched = await channel.invokeMethod<bool>(miauyomiHandoffMethod, {
      'action': 'search',
      'kind': request.kind.name,
      'value': request.value,
    });
    return dispatched == true;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}
