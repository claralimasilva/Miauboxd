import 'dart:js_interop';

import 'social_profile_link.dart';

@JS('sessionStorage')
external _SessionStorage get _storage;

extension type _SessionStorage(JSObject _) implements JSObject {
  external JSString? getItem(JSString key);
  external void setItem(JSString key, JSString value);
  external void removeItem(JSString key);
}

@JS('history')
external _BrowserHistory get _history;

extension type _BrowserHistory(JSObject _) implements JSObject {
  external void replaceState(JSAny? data, JSString unused, JSString url);
}

const _key = 'miauboxd_pending_public_share_v1';

Uri? capture() {
  final current = Uri.base;
  if (isValidWebShareLink(current)) {
    // Persist only a public destination in this tab, across OAuth redirects.
    try {
      _storage.setItem(_key.toJS, current.toString().toJS);
    } catch (_) {
      // Storage may be blocked; the current navigation still works.
    }
    _history.replaceState(null, ''.toJS, miauboxdWebOrigin.toJS);
    return current;
  }
  try {
    final raw = _storage.getItem(_key.toJS)?.toDart;
    final saved = raw == null ? null : Uri.tryParse(raw);
    if (saved != null && isValidWebShareLink(saved)) return saved;
  } catch (_) {
    // No saved destination.
  }
  clear();
  return null;
}

void clear() {
  try {
    _storage.removeItem(_key.toJS);
  } catch (_) {
    // Storage is optional for opening links.
  }
}
