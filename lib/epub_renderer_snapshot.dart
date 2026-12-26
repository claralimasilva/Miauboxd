import 'dart:typed_data';

enum EpubSnapshotRole { prose, heading, quote }

typedef EpubSnapshotBlockStyle = ({
  String? align,
  double indent,
  double topMargin,
  double rightMargin,
  double bottomMargin,
  double leftMargin,
  double? lineHeight,
  int? ink,
  int? paper,
});

typedef EpubSnapshotTheme = ({
  double fontSize,
  double lineHeight,
  double sideMargin,
  double topMargin,
  int ink,
  int paper,
  bool dark,
});

// TextScaler can be nonlinear; the native reader uses distinct body and heading sizes.
typedef EpubSnapshotTextSizes = ({double body, double heading});

typedef EpubSanitizedPart = ({
  String text,
  EpubSnapshotRole role,
  String? assetKey,
  int weight,
  EpubSnapshotBlockStyle? style,
});
typedef EpubTemporaryAsset = ({Uint8List bytes, int permission});
typedef EpubSectionTarget = ({int block, int utf16});

/// Local data only. This contract never contains paths, document title, URLs,
/// EPUB markup or credentials. A renderer may decline to display it.
final class EpubRendererSnapshot {
  EpubRendererSnapshot._(
    this.runs,
    this.faces,
    this.target,
    this.theme,
    this.textSizes,
  );

  final List<
    ({
      String text,
      String tag,
      String? alias,
      String? genericFamily,
      double? effectiveSize,
      int weight,
      EpubSnapshotBlockStyle? style,
    })
  >
  runs;
  final List<({String alias, Uint8List bytes, int permission, int weight})>
  faces;
  final EpubSectionTarget? target;
  final EpubSnapshotTheme? theme;
  final EpubSnapshotTextSizes? textSizes;

  static const genericFamilies = {'serif', 'sans-serif', 'monospace'};

  static bool _validScalar(double value, double min, double max) =>
      value.isFinite && value >= min && value <= max;

  static bool _validArgb(int value) => value >= 0 && value <= 0xffffffff;

  static bool _validBlockStyle(EpubSnapshotBlockStyle style) {
    const alignments = {'left', 'right', 'center', 'justify', 'start', 'end'};
    final align = style.align;
    final lineHeight = style.lineHeight;
    final ink = style.ink;
    final paper = style.paper;
    return (align == null || alignments.contains(align)) &&
        _validScalar(style.indent, 0, 240) &&
        _validScalar(style.topMargin, 0, 96) &&
        _validScalar(style.rightMargin, 0, 48) &&
        _validScalar(style.bottomMargin, 0, 96) &&
        _validScalar(style.leftMargin, 0, 48) &&
        (lineHeight == null || _validScalar(lineHeight, 1.0, 2.2)) &&
        (ink == null || _validArgb(ink)) &&
        (paper == null || _validArgb(paper));
  }

  static bool _validTheme(EpubSnapshotTheme theme) =>
      _validScalar(theme.fontSize, 14, 34) &&
      _validScalar(theme.lineHeight, 1.2, 2.2) &&
      _validScalar(theme.sideMargin, 0, 240) &&
      _validScalar(theme.topMargin, 0, 72) &&
      _validArgb(theme.ink) &&
      _validArgb(theme.paper);

  // Bounds cover Android accessibility scaling at supported reader sizes.
  static bool validTextSizes(EpubSnapshotTextSizes sizes) =>
      _validScalar(sizes.body, 8, 96) && _validScalar(sizes.heading, 8, 120);

  static EpubRendererSnapshot? build(
    List<EpubSanitizedPart> parts,
    Map<String, EpubTemporaryAsset> localAssets, {
    EpubSectionTarget? target,
    EpubSnapshotTheme? theme,
    EpubSnapshotTextSizes? textSizes,
    Map<int, String> fallbackFamilies = const {},
    Map<int, double> blockSizes = const {},
  }) {
    if (parts.isEmpty || parts.length > 500) return null;
    if (theme != null && !_validTheme(theme)) return null;
    if (textSizes != null && (theme == null || !validTextSizes(textSizes))) {
      return null;
    }
    if (blockSizes.isNotEmpty &&
        (theme == null ||
            textSizes == null ||
            blockSizes.entries.any(
              (entry) =>
                  entry.key < 0 ||
                  entry.key >= parts.length ||
                  !_validScalar(entry.value, 8, 160),
            ))) {
      return null;
    }
    var textBudget = 24000;
    for (final part in parts) {
      if (part.text.isEmpty ||
          part.text.length > 20000 ||
          part.text.length > textBudget ||
          (part.weight != 400 && part.weight != 700) ||
          (part.style != null && !_validBlockStyle(part.style!))) {
        return null;
      }
      textBudget -= part.text.length;
    }
    final faces =
        <({String alias, Uint8List bytes, int permission, int weight})>[];
    final runs =
        <
          ({
            String text,
            String tag,
            String? alias,
            String? genericFamily,
            double? effectiveSize,
            int weight,
            EpubSnapshotBlockStyle? style,
          })
        >[];
    final aliases = <(String, int), String>{};
    var byteBudget = 3 * 1024 * 1024;
    for (final (index, part) in parts.indexed) {
      final key = part.assetKey;
      final asset = key == null ? null : localAssets[key];
      String? alias;
      if (asset != null && key != null) {
        final id = (key, part.weight);
        alias = aliases[id];
        if (alias == null) {
          final bytes = asset.bytes;
          if ((asset.permission != 0 &&
                  asset.permission != 4 &&
                  asset.permission != 8) ||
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
        genericFamily: genericFamilies.contains(fallbackFamilies[index])
            ? fallbackFamilies[index]
            : null,
        weight: part.weight,
        effectiveSize: blockSizes[index],
        style: part.style,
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
      theme,
      textSizes,
    );
  }
}
