import 'dart:js_interop';

import 'miau_oauth_browser.dart';

@JS('location')
external _BrowserLocation get _location;

extension type _BrowserLocation(JSObject _) implements JSObject {
  external void assign(JSString url);
  external JSString get href;
}

@JS('history')
external _BrowserHistory get _history;

extension type _BrowserHistory(JSObject _) implements JSObject {
  external void replaceState(JSAny? data, JSString unused, JSString url);
}

bool get available => true;

void open(Uri authorization) {
  if (authorization.scheme != 'https' || authorization.userInfo.isNotEmpty) {
    throw ArgumentError('Invalid authorization URL');
  }
  _location.assign(authorization.toString().toJS);
}

Uri? _pending;

bool capture(Uri redirect) {
  final current = Uri.parse(_location.href.toDart);
  if (!MiauOAuthBrowser.isCallback(current, redirect)) return false;
  // Only memory retains the one-time code; remove it before rendering.
  _history.replaceState(null, ''.toJS, redirect.toString().toJS);
  _pending = current;
  return true;
}

Uri? consume(Uri redirect) {
  if (_pending == null) capture(redirect);
  final current = _pending;
  _pending = null;
  return current != null && MiauOAuthBrowser.isCallback(current, redirect)
      ? current
      : null;
}
