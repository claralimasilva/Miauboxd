import 'dart:js_interop';

import 'miau_oauth_browser.dart';

@JS('location.assign')
external void _navigate(JSString url);

@JS('history.replaceState')
external void _replaceState(JSAny? data, JSString unused, JSString url);

bool get available => true;

void open(Uri authorization) {
  if (authorization.scheme != 'https' || authorization.userInfo.isNotEmpty) {
    throw ArgumentError('Invalid authorization URL');
  }
  _navigate(authorization.toString().toJS);
}

Uri? _pending;

bool capture(Uri redirect) {
  final current = Uri.base;
  if (!MiauOAuthBrowser.isCallback(current, redirect)) return false;
  // Only memory retains the one-time code; remove it before rendering.
  _replaceState(null, ''.toJS, redirect.toString().toJS);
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
