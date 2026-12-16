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

Uri? consume(Uri redirect) {
  final current = Uri.base;
  if (!MiauOAuthBrowser.isCallback(current, redirect)) return null;
  // Keep the code out of browser history and consume only once per navigation.
  _replaceState(null, ''.toJS, redirect.toString().toJS);
  return current;
}
