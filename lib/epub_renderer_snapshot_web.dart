import 'dart:js_interop';
import 'dart:typed_data';

import 'epub_renderer_snapshot.dart';

@JS()
extension type _OwnedUint8Array(JSUint8Array _) implements JSUint8Array {
  external JSArrayBuffer get buffer;
}

@JS()
extension type _WebPart._(JSObject _) implements JSObject {
  external factory _WebPart({
    required String text,
    required String tag,
    String? alias,
    String? genericFamily,
    required int weight,
  });
}

@JS()
extension type _WebFace._(JSObject _) implements JSObject {
  external factory _WebFace({
    required String alias,
    required JSArrayBuffer bytes,
    required int permission,
    required int weight,
  });
}

@JS()
extension type _WebTarget._(JSObject _) implements JSObject {
  external factory _WebTarget({required int block, required int utf16});
}

@JS()
extension type _WebSnapshot._(JSObject _) implements JSObject {
  external factory _WebSnapshot({
    required JSArray<_WebPart> parts,
    required JSArray<_WebFace> fonts,
    _WebTarget? target,
  });
}

/// Each invocation creates fresh owned ArrayBuffers for postMessage transfer.
/// Neither parser-owned bytes nor the detached snapshot can be detached by JS.
JSObject epubSnapshotForWeb(EpubRendererSnapshot snapshot) {
  final target = snapshot.target;
  return _WebSnapshot(
    parts: [
      for (final run in snapshot.runs)
        _WebPart(
          text: run.text,
          tag: run.tag,
          alias: run.alias,
          genericFamily: run.genericFamily,
          weight: run.weight,
        ),
    ].toJS,
    fonts: [
      for (final face in snapshot.faces)
        _WebFace(
          alias: face.alias,
          bytes: _OwnedUint8Array(Uint8List.fromList(face.bytes).toJS).buffer,
          permission: face.permission,
          weight: face.weight,
        ),
    ].toJS,
    target: target == null
        ? null
        : _WebTarget(block: target.block, utf16: target.utf16),
  );
}
