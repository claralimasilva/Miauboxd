import 'web_share_navigation_stub.dart'
    if (dart.library.js_interop) 'web_share_navigation_web.dart'
    as platform;

Uri? captureWebShareLink() => platform.capture();
void clearWebShareLink() => platform.clear();
