import 'dart:js_interop';
import 'dart:typed_data';

import 'epub_renderer_snapshot.dart';

@JS()
extension type _OwnedUint8Array(JSUint8Array _) implements JSUint8Array {
  external JSArrayBuffer get buffer;
}

@JS()
extension type _WebBlockStyle._(JSObject _) implements JSObject {
  external factory _WebBlockStyle({
    String? align,
    required double indent,
    required double topMargin,
    required double rightMargin,
    required double bottomMargin,
    required double leftMargin,
    double? lineHeight,
    int? ink,
    int? paper,
  });
}

@JS()
extension type _WebPart._(JSObject _) implements JSObject {
  external factory _WebPart({
    required String text,
    required String tag,
    String? alias,
    required int weight,
    _WebBlockStyle? style,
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
extension type _WebTheme._(JSObject _) implements JSObject {
  external factory _WebTheme({
    required double fontSize,
    required double lineHeight,
    required double sideMargin,
    required double topMargin,
    required int ink,
    required int paper,
    required bool dark,
  });
}

@JS()
extension type _WebSnapshot._(JSObject _) implements JSObject {
  external factory _WebSnapshot({
    required JSArray<_WebPart> parts,
    required JSArray<_WebFace> fonts,
    _WebTarget? target,
    _WebTheme? theme,
  });
}

/// Each invocation creates fresh owned ArrayBuffers for postMessage transfer.
/// Neither parser-owned bytes nor the detached snapshot can be detached by JS.
JSObject epubSnapshotForWeb(EpubRendererSnapshot snapshot) {
  final target = snapshot.target;
  final theme = snapshot.theme;
  return _WebSnapshot(
    parts: [
      for (final run in snapshot.runs)
        _WebPart(
          text: run.text,
          tag: run.tag,
          alias: run.alias,
          weight: run.weight,
          style: run.style == null
              ? null
              : _WebBlockStyle(
                  align: run.style!.align,
                  indent: run.style!.indent,
                  topMargin: run.style!.topMargin,
                  rightMargin: run.style!.rightMargin,
                  bottomMargin: run.style!.bottomMargin,
                  leftMargin: run.style!.leftMargin,
                  lineHeight: run.style!.lineHeight,
                  ink: run.style!.ink,
                  paper: run.style!.paper,
                ),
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
    theme: theme == null
        ? null
        : _WebTheme(
            fontSize: theme.fontSize,
            lineHeight: theme.lineHeight,
            sideMargin: theme.sideMargin,
            topMargin: theme.topMargin,
            ink: theme.ink,
            paper: theme.paper,
            dark: theme.dark,
          ),
  );
}
