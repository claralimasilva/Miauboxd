import 'web_startup_status_stub.dart'
    if (dart.library.js_interop) 'web_startup_status_web.dart'
    as platform;

void markWebStartupReady() => platform.markReady();
