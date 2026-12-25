import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/epub_renderer_snapshot.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';

import 'local_epub_test.dart' show epub;

void main() {
  test('effective accessible sizes are paired, bounded and theme scoped', () {
    final parts = <EpubSanitizedPart>[
      (
        text: 'AAAA',
        role: EpubSnapshotRole.prose,
        assetKey: 'fixture',
        weight: 400,
        style: null,
      ),
    ];
    final assets = {'fixture': (bytes: Uint8List(24), permission: 4)};
    const theme = (
      fontSize: 24.0,
      lineHeight: 1.8,
      sideMargin: 18.0,
      topMargin: 8.0,
      ink: 0xff000000,
      paper: 0xffffffff,
      dark: false,
    );
    const nonlinear = (body: 48.0, heading: 55.5);
    expect(
      EpubRendererSnapshot.build(
        parts,
        assets,
        theme: theme,
        textSizes: nonlinear,
      )?.textSizes,
      nonlinear,
    );
    expect(
      EpubRendererSnapshot.build(parts, assets, textSizes: nonlinear),
      isNull,
    );
    expect(
      EpubRendererSnapshot.build(
        parts,
        assets,
        theme: theme,
        textSizes: nonlinear,
        blockSizes: {0: 85.5},
      )?.runs.single.effectiveSize,
      85.5,
    );
    for (final sizes in [
      {-1: 45.0},
      {1: 45.0},
      {0: 161.0},
      {0: double.nan},
    ]) {
      expect(
        EpubRendererSnapshot.build(
          parts,
          assets,
          theme: theme,
          textSizes: nonlinear,
          blockSizes: sizes,
        ),
        isNull,
      );
    }
    expect(
      EpubRendererSnapshot.build(
        parts,
        assets,
        theme: theme,
        blockSizes: {0: 45.0},
      ),
      isNull,
    );
    for (final sizes in [
      (body: 97.0, heading: 80.0),
      (body: 30.0, heading: 121.0),
      (body: double.nan, heading: 30.0),
      (body: 30.0, heading: double.infinity),
      (body: 0.0, heading: 30.0),
    ]) {
      expect(
        EpubRendererSnapshot.build(
          parts,
          assets,
          theme: theme,
          textSizes: sizes,
        ),
        isNull,
      );
    }
  });

  test('host snapshot comes from minimized sanitized reader blocks', () {
    final book = LocalEpub.parse(
      epub(
        firstChapter: '''
      <html><body><h1 style="font-family: serif">Título</h1>
      <script>never delivered</script><p>Texto selecionável</p></body></html>
      ''',
      ),
    );
    final bytes = Uint8List(24)..[0] = 91;
    final section = EpubReadingPage.snapshotForIsolatedRenderer(
      book,
      0,
      temporaryAssets: {'serif': (bytes: bytes, permission: 4)},
      target: (block: 1, utf16: 0),
    )!;
    expect(section.runs.map((p) => p.text), ['Título', 'Texto selecionável']);
    expect(section.runs.first.tag, 'h2');
    expect(section.faces.single.alias, 'MiauFace1');
    expect(section.target, (block: 1, utf16: 0));
    bytes[0] = 0;
    expect(section.faces.single.bytes[0], 91);
    expect(EpubReadingPage.snapshotForIsolatedRenderer(book, 0), isNull);
  });
}
