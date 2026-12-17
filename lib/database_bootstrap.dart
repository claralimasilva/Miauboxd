import 'database_bootstrap_native.dart'
    if (dart.library.js_interop) 'database_bootstrap_web.dart'
    as backend;

/// Keep native SQLite and use the same schema through IndexedDB on web.
void initializeDatabaseBackend() => backend.initializeDatabaseBackend();
