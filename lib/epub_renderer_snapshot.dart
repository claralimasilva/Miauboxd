import 'dart:typed_data';

enum EpubSnapshotRole { prose, heading, quote }

typedef EpubSanitizedPart = ({
  String text,
  EpubSnapshotRole role,
  String? assetKey,
  int weight,
});
typedef EpubTemporaryAsset = ({Uint8List bytes, int permission});
typedef EpubSectionTarget = ({int block, int utf16});

/// Local data only. This contract never contains paths, document title, URLs,
/// EPUB markup or credentials. A renderer may decline to display it.
final class EpubRendererSnapshot {
  EpubRendererSnapshot._(this.runs, this.faces, this.target);

  final List<({String text, String tag, String? alias, int weight})> runs;
  final List<({String alias, Uint8List bytes, int permission, int weight})>
  faces;
  final EpubSectionTarget? target;

  static EpubRendererSnapshot? build(
    List<EpubSanitizedPart> parts,
    Map<String, EpubTemporaryAsset> localAssets, {
    EpubSectionTarget? target,
  }) {
    if (parts.isEmpty || parts.length > 500) return null;
    var textBudget = 24000;
    for (final part in parts) {
      if (part.text.isEmpty ||
          part.text.length > 20000 ||
          part.text.length > textBudget ||
          (part.weight != 400 && part.weight != 700)) {
        return null;
      }
      textBudget -= part.text.length;
    }
    final faces =
        <({String alias, Uint8List bytes, int permission, int weight})>[];
    final runs = <({String text, String tag, String? alias, int weight})>[];
    final aliases = <(String, int), String>{};
    var byteBudget = 3 * 1024 * 1024;
    for (final part in parts) {
      final key = part.assetKey;
      final asset = key == null ? null : localAssets[key];
      String? alias;
      if (asset != null && key != null) {
        final id = (key, part.weight);
        alias = aliases[id];
        if (alias == null) {
          final bytes = asset.bytes;
          if ((asset.permission != 4 && asset.permission != 8) ||
              bytes.length < 12 ||
              bytes.length > 1024 * 1024 ||
              bytes.length > byteBudget ||
              faces.length >= 6) {
            // Don't let a partial renderer differ silently from native.
            return null;
          }
          byteBudget -= bytes.length;
          alias = 'MiauFace${faces.length + 1}';
          aliases[id] = alias;
          faces.add((
            alias: alias,
            bytes: Uint8List.fromList(bytes).asUnmodifiableView(),
            permission: asset.permission,
            weight: part.weight,
          ));
        }
      }
      runs.add((
        text: part.text,
        tag: switch (part.role) {
          EpubSnapshotRole.prose => 'p',
          EpubSnapshotRole.heading => 'h2',
          EpubSnapshotRole.quote => 'blockquote',
        },
        alias: alias,
        weight: part.weight,
      ));
    }
    if (faces.isEmpty) return null;
    if (target != null) {
      if (target.block < 0 || target.block >= runs.length) return null;
      final text = runs[target.block].text;
      final offset = target.utf16;
      if (offset < 0 || offset >= text.length) return null;
      if (offset > 0) {
        final a = text.codeUnitAt(offset - 1);
        final b = text.codeUnitAt(offset);
        if (a >= 0xd800 && a <= 0xdbff && b >= 0xdc00 && b <= 0xdfff) {
          return null;
        }
      }
    }
    return EpubRendererSnapshot._(
      List.unmodifiable(runs),
      List.unmodifiable(faces),
      target,
    );
  }
}
