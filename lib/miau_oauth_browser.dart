import 'miau_oauth_browser_stub.dart'
    if (dart.library.js_interop) 'miau_oauth_browser_web.dart'
    as platform;

/// Browser callbacks are deliberately isolated from the native Android channel.
/// The caller still must validate state and PKCE through MiauCloud.
class MiauOAuthBrowser {
  static bool get available => platform.available;

  static void open(Uri authorization) => platform.open(authorization);

  static Uri? consume(Uri redirect) => platform.consume(redirect);

  /// Capture before Flutter routing can change the URL on a full reload.
  static bool capture(Uri redirect) => platform.capture(redirect);

  /// Matches only the configured callback, never a normal app page.
  static bool isCallback(Uri current, Uri redirect) =>
      current.scheme == 'https' &&
      current.origin == redirect.origin &&
      current.path == redirect.path &&
      current.userInfo.isEmpty &&
      !current.hasFragment &&
      current.queryParametersAll['state']?.length == 1 &&
      ((current.queryParametersAll['code']?.length == 1 &&
              !current.queryParametersAll.containsKey('error')) ||
          (current.queryParametersAll['error']?.length == 1 &&
              !current.queryParametersAll.containsKey('code')));
}
