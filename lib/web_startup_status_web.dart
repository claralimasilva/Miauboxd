import 'dart:js_interop';

@JS('miauboxdDatabaseReady')
external set _ready(JSBoolean value);

void markReady() => _ready = true.toJS;
