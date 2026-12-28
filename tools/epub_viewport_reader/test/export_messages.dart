// Runs the real parser and message builder on a fixture, so the browser test
// uses exactly what the app side would send.
import 'dart:convert';
import 'dart:io';

import 'package:miauboxd/epub_viewport_book.dart';
import 'package:miauboxd/local_epub.dart';

void main(List<String> args) {
  final book = EpubViewportBook(
    LocalEpub.parseForViewport(File(args[0]).readAsBytesSync()),
  );
  const look = EpubViewportLook();
  File(args[1]).writeAsStringSync(
    jsonEncode({
      'missingFonts': book.missingFonts,
      'fonts': [...book.fontMessages],
      'open': book.openMessage(look, (chapter: 0, paragraph: 0, offset: 0)),
      'chapters': [
        for (var i = 0; i < book.book.chapters.length; i++)
          book.chapterMessage(i),
      ],
      'dark': book.lookMessage(
        look.copyWith(ink: 0xffdedede, paper: 0xff121212, dark: true),
      ),
      'hyphenated': book.lookMessage(
        look.copyWith(hyphenate: true, language: 'pt-BR', top: 8, bottom: 44),
      ),
      'justifiedInstant': book.lookMessage(
        look.copyWith(justifyProse: true, animateTurns: false),
      ),
      'looks': {
        for (final font in [14.0, 18.0, 24.0, 34.0, 60.0])
          for (final side in [4.0, 18.0, 52.0])
            for (final mode in EpubViewportMode.values)
              '${font.toInt()}/${side.toInt()}/${mode.name}': book.lookMessage(
                look.copyWith(font: font, side: side, mode: mode),
              ),
      },
    }),
  );
}
