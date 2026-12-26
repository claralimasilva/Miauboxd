import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'discover_comics.dart';
import 'library.dart';
import 'social_profile_link.dart';

/// Contract for the Miauboxd -> Miauyomi handoff (inverse of #235).
///
/// Only public catalog identity or the title travels; never status, notes,
/// reviews or account data. The Android side must implement the
/// `openMiauyomi` method of the existing `com.clara.miauboxd/app` channel.
/// Until it does, the call raises [MissingPluginException] and nothing is
/// opened or simulated.
enum MiauyomiAction { open, search }

typedef MiauyomiHandoff = ({MiauyomiAction action, String value});

const miauyomiHandoffMethod = 'openMiauyomi';

/// Linked work: has a public manga catalog ID. Otherwise search by title.
/// Not a comic (or no usable title): no handoff.
MiauyomiHandoff? miauyomiHandoffFor(MediaEntry entry) {
  if (entry.kind != MediaKind.book || !isDiscoverComic(entry)) return null;
  final ids = catalogIdentifiers(entry).where(isMangaWorkLinkId).toList()
    ..sort();
  if (ids.isNotEmpty) return (action: MiauyomiAction.open, value: ids.first);
  final title = entry.title.trim();
  if (title.isEmpty) return null;
  return (action: MiauyomiAction.search, value: title);
}

String miauyomiButtonLabel(MiauyomiAction action) => switch (action) {
  MiauyomiAction.open => 'Abrir no Miauyomi',
  MiauyomiAction.search => 'Procurar no Miauyomi',
};

/// Returns whether Miauyomi was opened. `false` means the route is not
/// available in this build or app (never a simulated success).
Future<bool> launchMiauyomi(
  MethodChannel channel,
  MiauyomiHandoff handoff,
) async {
  try {
    final opened = await channel.invokeMethod<bool>(miauyomiHandoffMethod, {
      'action': handoff.action.name,
      'value': handoff.value,
    });
    return opened == true;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// The handoff is Android-only.
const miauyomiWebHidden = kIsWeb;
