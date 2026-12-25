import 'dart:js_interop';
import 'dart:typed_data';

// Standalone fixtures also compile without Flutter package resolution.
// ignore: avoid_relative_lib_imports
import '../../../lib/epub_renderer_snapshot.dart';
// ignore: avoid_relative_lib_imports
import '../../../lib/epub_renderer_snapshot_web.dart';

@JS('consumeSnapshot')
external void consumeSnapshot(JSObject snapshot);

void main() {
  final raw = Uint8List(24)..[0] = 91;
  final parts = <EpubSanitizedPart>[
    (
      text: 'Capítulo 🙂',
      role: EpubSnapshotRole.heading,
      assetKey: 'local-a',
      weight: 700,
      style: null,
    ),
    (
      text: 'Texto conservado',
      role: EpubSnapshotRole.prose,
      assetKey: null,
      weight: 400,
      style: null,
    ),
  ];
  final assets = <String, EpubTemporaryAsset>{
    'local-a': (bytes: raw, permission: 4),
  };
  if (EpubRendererSnapshot.build(
        parts,
        assets,
        target: (block: 0, utf16: 10),
      ) !=
      null) {
    throw StateError('surrogate midpoint must not project');
  }
  final snapshot = EpubRendererSnapshot.build(
    parts,
    assets,
    target: (block: 0, utf16: 9),
  )!;
  raw[0] = 51;
  consumeSnapshot(epubSnapshotForWeb(snapshot));
  consumeSnapshot(epubSnapshotForWeb(snapshot));
  if (raw[0] != 51 || snapshot.faces.single.bytes[0] != 91) {
    throw StateError('the transfer must not alter Dart buffer owners');
  }
}
