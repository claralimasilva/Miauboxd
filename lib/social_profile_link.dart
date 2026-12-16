/// Public invitation URLs contain only a validated social handle, never account
/// IDs, session tokens or credentials.
final _handlePattern = RegExp(r'^[a-z0-9_]{3,24}$');

String? normalizeProfileHandle(String value) {
  final handle = value.trim().toLowerCase().replaceFirst(RegExp(r'^@'), '');
  return _handlePattern.hasMatch(handle) ? handle : null;
}

Uri profileShareUrl(String username) {
  final handle = normalizeProfileHandle(username);
  if (handle == null) throw ArgumentError('Username inválido');
  return Uri.https('claralimasilva.github.io', '/Miauboxd/perfil/', {
    'u': handle,
  });
}

String profileInvitation(String username) {
  final handle = normalizeProfileHandle(username);
  if (handle == null) throw ArgumentError('Username inválido');
  return 'Me adicione no Miauboxd @$handle: ${profileShareUrl(handle)}';
}
