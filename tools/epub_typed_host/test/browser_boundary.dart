import 'dart:js_interop';

// Standalone fixtures also compile without Flutter package resolution.
// ignore: avoid_relative_lib_imports
import '../../../lib/epub_renderer_snapshot.dart';
// ignore: avoid_relative_lib_imports
import '../../../lib/epub_renderer_snapshot_web.dart';

@JS('consumeSnapshot')
external void consumeSnapshot(JSObject snapshot);

@JS('syntheticFace')
external JSUint8Array syntheticFace();

void main() {
  final snapshot = EpubRendererSnapshot.build(
    List.generate(
      16,
      (_) => (
        text: 'AAAA',
        role: EpubSnapshotRole.prose,
        assetKey: 'synthetic',
        weight: 400,
        style: null,
      ),
    ),
    {'synthetic': (bytes: syntheticFace().toDart, permission: 4)},
    target: (block: 12, utf16: 1),
  )!;
  consumeSnapshot(epubSnapshotForWeb(snapshot));
}
