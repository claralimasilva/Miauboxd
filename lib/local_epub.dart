import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

import 'ao3_import_metadata.dart';
import 'epub_embedded_font.dart';
import 'epub_renderer_snapshot.dart';
import 'local_book_css.dart';

part 'epub_kosync_anchor.dart';

class LocalBookFileMetadata {
  const LocalBookFileMetadata({
    this.title = '',
    this.author = '',
    this.publisher = '',
    this.synopsis = '',
    this.characters = const [],
    this.ao3WorkUrl,
  });

  final String title;
  final String author;
  final String publisher;
  final String synopsis;
  final List<String> characters;
  final Uri? ao3WorkUrl;
}

String _metadataText(String? value, int max) {
  final clean = _clean(value ?? '');
  return clean.length <= max ? clean : clean.substring(0, max);
}

/// A small, inert language tag for the browser's local hyphenation dictionary.
String? safeEpubLanguage(String? input) {
  final value = input?.trim() ?? '';
  if (!RegExp(r'^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8}){0,3}$').hasMatch(value)) {
    return null;
  }
  final parts = value.split('-');
  final primary = parts.first.toLowerCase();
  if (primary == 'und' || primary == 'zxx') return null;
  return [
    primary,
    for (final part in parts.skip(1))
      if (part.length == 2) part.toUpperCase() else part.toLowerCase(),
  ].join('-');
}

class LocalEpub {
  LocalEpub._(
    this.title,
    List<LocalEpubChapter> chapters,
    this.numberedPages,
    this.metadata, [
    Map<String, Uint8List> fonts = const {},
    this.spine = const [],
    Map<String, EpubTemporaryAsset> temporaryFonts = const {},
    Map<int, String> viewportLabels = const {},
    this.viewportLanguage,
  ]) : viewportLabels = Map.unmodifiable(viewportLabels),
       chapters = List.unmodifiable(chapters),
       embeddedFonts = Map.unmodifiable(fonts),
       temporaryFonts = Map.unmodifiable(temporaryFonts);

  final String title;
  final int? numberedPages;
  final LocalBookFileMetadata metadata;
  final List<LocalEpubChapter> chapters;
  final Map<int, String> viewportLabels;
  final String? viewportLanguage;
  // DocFragment counts spine occurrences, including pages without readable text.
  final List<(String, int)?> spine;
  // Only synthetic aliases are exposed to Flutter, never a CSS font name.
  final Map<String, Uint8List> embeddedFonts;
  final Map<String, EpubTemporaryAsset> temporaryFonts;

  static const maxHtmlBytes = 2 * 1024 * 1024;

  static bool isHtmlFilename(String filename) {
    final lower = filename.toLowerCase().trim();
    return lower.endsWith('.html') || lower.endsWith('.htm');
  }

  static LocalEpub parseAttachment((String, Uint8List) file) =>
      isHtmlFilename(file.$1) ? parseHtml(file.$2) : parse(file.$2);

  static LocalEpub parseAttachmentForRenderer((String, Uint8List, bool) file) =>
      file.$3 && !isHtmlFilename(file.$1)
      ? parse(file.$2, isolatedTemporaryFonts: true)
      : parseAttachment((file.$1, file.$2));

  // Android-only, explicit per-open pilot. FS8 retains the native alias and
  // shares the same bytes with the isolated render snapshot.
  static LocalEpub parseAttachmentForAndroidPreview((String, Uint8List) file) =>
      isHtmlFilename(file.$1)
      ? parseAttachment(file)
      : parse(
          file.$2,
          isolatedTemporaryFonts: true,
          preserveNativeFallbackFonts: true,
        );

  /// Only for the isolated viewport reader: the same text and limits, plus the
  /// book's relative sizes, margins and italics.
  static LocalEpub parseForViewport(Uint8List bytes) => parse(
    bytes,
    isolatedTemporaryFonts: true,
    preserveNativeFallbackFonts: true,
    bookLayout: true,
  );

  static LocalEpub parseHtml(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxHtmlBytes) {
      throw const FormatException('Escolha um HTML de até 2 MiB.');
    }
    late final String source;
    try {
      source = utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('Salve o arquivo HTML como UTF-8.');
    }
    // Don't accept arbitrary plain text or mislabelled binary attachments.
    if (!RegExp(
          r'<(?:!doctype\s+html|html|head|body|article|main|div|p|h[1-6]|section|blockquote|pre)(?=[\s/>])',
          caseSensitive: false,
        ).hasMatch(source) ||
        source.contains('\u0000')) {
      throw const FormatException('O arquivo não é um HTML válido.');
    }
    // The HTML5 parser creates an inert Dart tree, never a browser DOM.
    final doc = html.parse(source);
    final body = doc.body;
    if (body == null) {
      throw const FormatException('O HTML não tem texto legível.');
    }
    final title = _clean(doc.querySelector('title')?.text ?? '');
    final ao3 = Ao3ImportMetadata.tryParse(bytes);
    String? headMeta(String name) =>
        doc.head?.querySelector('meta[name="$name"]')?.attributes['content'];
    final metadata = LocalBookFileMetadata(
      title: _metadataText(ao3?.title ?? title, 300),
      author: _metadataText(
        ao3 != null && ao3.authors.isNotEmpty
            ? ao3.authors.join(', ')
            : headMeta('author'),
        240,
      ),
      publisher: _metadataText(headMeta('publisher'), 240),
      synopsis: _metadataText(
        ao3 != null && ao3.summary.isNotEmpty
            ? ao3.summary
            : headMeta('description'),
        4000,
      ),
      characters: ao3?.characters ?? const [],
      ao3WorkUrl: ao3?.workUrl,
    );
    final content = doc.getElementById('chapters') ?? body;
    final rules = _styleRules(doc.querySelectorAll('style').map((e) => e.text));
    Map<String, Object> elementStyle(
      dom.Element element,
      Map<String, Object> inherited,
    ) => LocalBookCss.resolve(
      rules,
      element.localName ?? '',
      element.attributes['class'],
      element.attributes['style'],
      inherited,
    );
    final rootStyle = doc.documentElement == null
        ? const <String, Object>{}
        : elementStyle(doc.documentElement!, const {});
    final inherited = identical(content, body)
        ? rootStyle
        : elementStyle(body, rootStyle);
    final chapter = _semanticChapter<dom.Node>(
      content,
      title,
      textOf: (node) => node is dom.Text ? node.data : null,
      nameOf: (node) => node is dom.Element ? node.localName : null,
      isHidden: (node) =>
          node is dom.Element &&
          (node.attributes.containsKey('hidden') ||
              node.attributes['aria-hidden'] == 'true'),
      childrenOf: (node) => node.nodes,
      inheritedCss: inherited,
      isRoleHeading: (node) =>
          node is dom.Element &&
          node.attributes['role']?.trim().toLowerCase() == 'heading',
      resolveCss: (node, inherited, _) =>
          node is dom.Element ? elementStyle(node, inherited) : inherited,
    );
    if (chapter == null) {
      throw const FormatException('O HTML não tem texto legível.');
    }
    return LocalEpub._(
      title.isNotEmpty
          ? title
          : (chapter.title.isEmpty ? 'Sem título' : chapter.title),
      [chapter],
      null,
      metadata,
    );
  }

  /// The raster cover declared in the package, never a remote or SVG resource.
  static Uint8List? readEmbeddedCover(Uint8List bytes) {
    try {
      final zip = _EpubZip(bytes);
      if (ascii.decode(zip.read('mimetype')) != 'application/epub+zip' ||
          zip.entries.containsKey('META-INF/encryption.xml') ||
          zip.entries.containsKey('META-INF/rights.xml')) {
        return null;
      }
      final container = _xml(zip.read('META-INF/container.xml'));
      final packagePath = _resolve(
        '',
        _elements(
              container,
              'rootfile',
            ).firstOrNull?.getAttribute('full-path') ??
            '',
      );
      final package = _xml(zip.read(packagePath)).rootElement;
      final manifest = _elements(package, 'manifest').firstOrNull;
      if (manifest == null) return null;
      final items = _elements(manifest, 'item').toList();
      final epub3 = items
          .where(
            (item) => (item.getAttribute('properties') ?? '')
                .split(RegExp(r'\s+'))
                .contains('cover-image'),
          )
          .toList();
      if (epub3.length > 1) return null;
      final metadata = _elements(package, 'metadata').firstOrNull;
      final legacy = metadata == null
          ? null
          : _elements(metadata, 'meta')
                .where((meta) => meta.getAttribute('name') == 'cover')
                .firstOrNull
                ?.getAttribute('content');
      final item =
          epub3.singleOrNull ??
          (legacy == null || legacy.isEmpty
              ? null
              : items
                    .where((item) => item.getAttribute('id') == legacy)
                    .toList()
                    .singleOrNull);
      if (item == null) return null;
      final type = item.getAttribute('media-type');
      if (type != 'image/jpeg' && type != 'image/png') return null;
      final parent = packagePath.contains('/')
          ? packagePath.substring(0, packagePath.lastIndexOf('/') + 1)
          : '';
      final path = _resolve(parent, item.getAttribute('href') ?? '');
      final entry = zip.entries[path];
      if (entry == null || entry.$3 > 1024 * 1024) return null;
      final cover = zip.read(path);
      const pngHeader = [137, 80, 78, 71, 13, 10, 26, 10];
      final png =
          pngHeader.length <= cover.length &&
          List.generate(
            pngHeader.length,
            (i) => cover[i] == pngHeader[i],
          ).every((it) => it);
      final jpeg =
          cover.length >= 3 &&
          cover[0] == 0xff &&
          cover[1] == 0xd8 &&
          cover[2] == 0xff;
      return (type == 'image/png' && png) || (type == 'image/jpeg' && jpeg)
          ? cover
          : null;
    } on FormatException {
      return null;
    } on _InvalidEpub {
      return null;
    }
  }

  static LocalEpub parse(
    Uint8List bytes, {
    bool isolatedTemporaryFonts = false,
    bool preserveNativeFallbackFonts = false,
    bool bookLayout = false,
  }) {
    try {
      final zip = _EpubZip(bytes);
      if (ascii.decode(zip.read('mimetype')) != 'application/epub+zip') {
        throw const FormatException('O arquivo não é um EPUB válido.');
      }
      if (zip.entries.containsKey('META-INF/rights.xml') ||
          zip.entries.containsKey('META-INF/encryption.xml')) {
        throw const FormatException(
          'Este EPUB usa proteção ou criptografia não suportada.',
        );
      }
      final container = _xml(zip.read('META-INF/container.xml'));
      final rootfiles = _elements(container, 'rootfile')
          .where(
            (node) =>
                node.getAttribute('media-type') ==
                'application/oebps-package+xml',
          )
          .toList();
      if (rootfiles.isEmpty) _invalid();
      final packagePath = _resolve(
        '',
        rootfiles.first.getAttribute('full-path') ?? '',
      );
      final book = _xml(zip.read(packagePath));
      final package = book.rootElement;
      if (package.name.local != 'package') _invalid();
      final metadata = _elements(package, 'metadata').firstOrNull;
      final title = _clean(
        metadata == null
            ? ''
            : _elements(metadata, 'title').firstOrNull?.innerText ?? '',
      );
      const dc = 'http://purl.org/dc/elements/1.1/';
      Iterable<XmlElement> fields(String name) =>
          metadata?.childElements.where(
            (element) =>
                element.name.local == name && element.name.namespaceUri == dc,
          ) ??
          const <XmlElement>[];
      final description = fields('description').firstOrNull?.innerText;
      var synopsis = '';
      if (description != null && description.length <= 32000) {
        final fragment = html.parseFragment(description);
        for (final excluded in fragment.querySelectorAll(
          'script, style, iframe, object, embed, template',
        )) {
          excluded.remove();
        }
        synopsis = _metadataText(fragment.text, 4000);
      }
      final ao3Ids = <int>{
        for (final item in [...fields('source'), ...fields('identifier')])
          ?Ao3ImportMetadata.workIdFromUrl(item.innerText),
      };
      final fileMetadata = LocalBookFileMetadata(
        title: _metadataText(fields('title').firstOrNull?.innerText, 300),
        author: _metadataText(
          fields('creator')
              .take(12)
              .map((item) => _metadataText(item.innerText, 240))
              .where((name) => name.isNotEmpty)
              .join(', '),
          240,
        ),
        publisher: _metadataText(
          fields('publisher').firstOrNull?.innerText,
          240,
        ),
        synopsis: synopsis,
        ao3WorkUrl: ao3Ids.length == 1
            ? Uri.https('archiveofourown.org', '/works/${ao3Ids.single}')
            : null,
      );
      final manifest = _elements(package, 'manifest').firstOrNull;
      final spine = _elements(package, 'spine').firstOrNull;
      if (manifest == null || spine == null) _invalid();
      final indexed = <String, XmlElement>{};
      for (final item in _elements(manifest, 'item')) {
        final id = item.getAttribute('id') ?? '';
        if (id.isEmpty || indexed.containsKey(id)) _invalid();
        indexed[id] = item;
      }
      final order = _elements(spine, 'itemref').toList();
      if (order.length > 400) {
        throw const FormatException(
          'O EPUB tem capítulos demais para este leitor.',
        );
      }
      final chapters = <LocalEpubChapter>[];
      final occurrences = <(String, int)?>[];
      final linearPaths = <String>{};
      final prior = <String, LocalEpubChapter?>{};
      final parent = packagePath.contains('/')
          ? packagePath.substring(0, packagePath.lastIndexOf('/') + 1)
          : '';
      final styleCache = <String, String>{};
      final manifestFonts = <String, bool>{};
      for (final item in indexed.values) {
        final type = item.getAttribute('media-type');
        final isOtf = const {
          'font/otf',
          'application/vnd.ms-opentype',
          'application/x-font-opentype',
        }.contains(type);
        final isTtf = const {
          'font/ttf',
          'application/x-font-ttf',
          'application/x-font-truetype',
        }.contains(type);
        final isSfnt = type == 'application/font-sfnt';
        if (!isOtf && !isTtf && !isSfnt) continue;
        try {
          final path = _resolve(parent, item.getAttribute('href') ?? '');
          final isOtfPath = path.toLowerCase().endsWith('.otf');
          final isTtfPath = path.toLowerCase().endsWith('.ttf');
          if ((isOtf || isSfnt) && isOtfPath) {
            manifestFonts[path] = true;
          } else if ((isTtf || isSfnt) && isTtfPath) {
            manifestFonts[path] = false;
          }
        } catch (_) {
          // An optional resource cannot make the EPUB unreadable.
        }
      }
      final fontByPath = <String, String?>{};
      final fonts = <String, Uint8List>{};
      final extraTitleFonts = <String, Uint8List>{};
      final temporaryFonts = <String, EpubTemporaryAsset>{};
      // Keep a bounded per-book budget, including bytes read but rejected.
      var remainingFonts = 4 * 1024 * 1024;
      var remainingTitleFonts = 1024 * 1024;
      var normalAttempts = 0;
      var titleAttempts = 0;
      String? loadFont(String fromPath, String href, bool bold) {
        try {
          final path = _resolve(_epubFolder(fromPath), href);
          final isOtf = manifestFonts[path];
          if (isOtf == null) return null;
          if (fontByPath.containsKey(path)) return fontByPath[path];
          // A heading's new bold face must never consume the old body-face
          // capacity or inflate an unbounded second catalog.
          if (bold
              ? titleAttempts >= 8 || extraTitleFonts.length >= 2
              : normalAttempts >= 16 || fonts.length >= 6) {
            return null;
          }
          final size = zip.entries[path]?.$3 ?? 0;
          final budget = bold ? remainingTitleFonts : remainingFonts;
          if (size < 12 || size > 1024 * 1024 || size > budget) return null;
          fontByPath[path] = null;
          if (bold) {
            titleAttempts++;
            remainingTitleFonts -= size;
          } else {
            normalAttempts++;
            remainingFonts -= size;
          }
          final font = zip.read(path, optionalStyle: true);
          final permission = epubFontEmbeddingPermission(font, openType: isOtf);
          if (isolatedTemporaryFonts &&
              preserveNativeFallbackFonts &&
              (permission == 0 || permission == 8)) {
            final alias = 'miau-file-${sha256.convert(font)}';
            final target = bold ? extraTitleFonts : fonts;
            final bytes = target.putIfAbsent(
              alias,
              () => Uint8List.fromList(font).asUnmodifiableView(),
            );
            // A full temporary catalog must not drop a safe native face.
            // The strict Android snapshot rejects that missing face instead.
            if (temporaryFonts.containsKey(alias) ||
                temporaryFonts.length < 6) {
              temporaryFonts.putIfAbsent(
                alias,
                () => (bytes: bytes, permission: permission == 0 ? 0 : 8),
              );
            }
            return fontByPath[path] = alias;
          }
          if (isolatedTemporaryFonts && (permission == 4 || permission == 8)) {
            final alias = 'miau-temp-${sha256.convert(font)}';
            if (!temporaryFonts.containsKey(alias) &&
                temporaryFonts.length >= 6) {
              return null;
            }
            temporaryFonts.putIfAbsent(
              alias,
              () => (
                bytes: Uint8List.fromList(font).asUnmodifiableView(),
                permission: permission == 4 ? 4 : 8,
              ),
            );
            return fontByPath[path] = alias;
          }
          if (permission != 0 && (isolatedTemporaryFonts || permission != 8)) {
            return null;
          }
          final alias = 'miau-file-${sha256.convert(font)}';
          final target = bold ? extraTitleFonts : fonts;
          target.putIfAbsent(
            alias,
            () => Uint8List.fromList(font).asUnmodifiableView(),
          );
          return fontByPath[path] = alias;
        } catch (_) {
          return null;
        }
      }

      var remainingCss = 192 * 1024;
      (String, String)? bundledStyle(String chapterPath, String href) {
        try {
          final path = _resolve(_epubFolder(chapterPath), href);
          if (!path.toLowerCase().endsWith('.css')) return null;
          if (styleCache.containsKey(path)) return (path, styleCache[path]!);
          final size = zip.entries[path]?.$3;
          if (size == null ||
              size == 0 ||
              size > LocalBookCss.maxSheetBytes ||
              size > remainingCss) {
            return null;
          }
          remainingCss -= size;
          final style = utf8.decode(zip.read(path, optionalStyle: true));
          styleCache[path] = style;
          return (path, style);
        } catch (_) {
          // Missing or unusable style never prevents reading the book.
          return null;
        }
      }

      for (final ref in order) {
        final entry = indexed[ref.getAttribute('idref')];
        if (entry == null) _invalid();
        if (entry.getAttribute('media-type') != 'application/xhtml+xml') {
          if (ref.getAttribute('linear') == 'no') {
            occurrences.add(null);
            continue;
          }
          throw const FormatException(
            'Este EPUB tem capítulos em formato não suportado.',
          );
        }
        final path = _resolve(parent, entry.getAttribute('href') ?? '');
        final chapter = prior.putIfAbsent(
          path,
          () => _chapter(
            zip.read(path),
            path,
            (href) => bundledStyle(path, href),
            loadFont,
            null,
            bookLayout,
          ),
        );
        occurrences.add(chapter == null ? null : (path, chapters.length));
        if (chapter != null) {
          chapters.add(chapter);
          if (ref.getAttribute('linear') != 'no') linearPaths.add(path);
        }
      }
      if (chapters.isEmpty) {
        throw const FormatException(
          'O EPUB não tem capítulos de texto legíveis.',
        );
      }
      final languages = bookLayout
          ? {
              for (final field in fields('language'))
                if (safeEpubLanguage(field.innerText) case final language?)
                  language,
            }
          : const <String>{};
      return LocalEpub._(
        title.isEmpty ? 'Sem título' : title,
        chapters,
        _numberedPages(zip, parent, indexed.values, linearPaths),
        fileMetadata,
        {...fonts, ...extraTitleFonts},
        List<(String, int)?>.unmodifiable(occurrences),
        temporaryFonts,
        bookLayout
            ? _viewportTocLabels(
                zip,
                parent,
                indexed,
                spine,
                occurrences,
                chapters,
              )
            : const <int, String>{},
        bookLayout && languages.length == 1 ? languages.single : null,
      );
    } on _InvalidEpub {
      throw const FormatException(
        'O EPUB está corrompido ou tem um formato não suportado.',
      );
    } on FormatException catch (e) {
      if (const {
        'O arquivo não é um EPUB válido.',
        'Este EPUB usa proteção ou criptografia não suportada.',
        'O EPUB tem capítulos demais para este leitor.',
        'Este EPUB tem capítulos em formato não suportado.',
        'O EPUB não tem capítulos de texto legíveis.',
      }.contains(e.message)) {
        rethrow;
      }
      throw const FormatException(
        'O EPUB contém texto ou metadados inválidos.',
      );
    } on Exception {
      throw const FormatException('Não foi possível abrir este EPUB.');
    }
  }
}

/// Optional EPUB3 navigation or EPUB2 NCX. Only a unique link for a unique
/// readable spine occurrence can name a section. Never guess chapter numbers
/// from front matter, fragments, repeated paths or malformed navigation.
Map<int, String> _viewportTocLabels(
  _EpubZip zip,
  String parent,
  Map<String, XmlElement> indexed,
  XmlElement spine,
  List<(String, int)?> occurrences,
  List<LocalEpubChapter> chapters,
) {
  try {
    final nav = indexed.values.where(
      (item) => (item.getAttribute('properties') ?? '')
          .split(RegExp(r'\s+'))
          .contains('nav'),
    );
    final navigation = nav.length == 1
        ? nav.single
        : nav.isEmpty
        ? indexed[spine.getAttribute('toc')]
        : null;
    if (navigation == null) return const {};
    final type = navigation.getAttribute('media-type');
    if (type != 'application/xhtml+xml' && type != 'application/x-dtbncx+xml') {
      return const {};
    }
    final path = _resolve(parent, navigation.getAttribute('href') ?? '');
    // Optional metadata has its own small cap; never consume the reading budget.
    if ((zip.entries[path]?.$3 ?? 0) > 256 * 1024) return const {};
    final doc = _xml(zip.read(path, optionalStyle: true));
    final folder = _epubFolder(path);
    final labels = <String, List<(String, String?)>>{};
    void add(String? href, String? text) {
      final label = String.fromCharCodes(_clean(text ?? '').runes.take(160));
      if (label.isEmpty || href == null) return;
      try {
        final parts = href.split('#');
        if (parts.length > 2) return;
        final fragment = parts.length == 2
            ? Uri.decodeComponent(parts.last)
            : null;
        if (fragment != null &&
            (fragment.isEmpty || fragment.length > 256 || !_safe(fragment))) {
          return;
        }
        final target = _resolve(folder, parts.first);
        labels.putIfAbsent(target, () => []).add((label, fragment));
      } on Exception {
        // Invalid/external links cannot name a local section.
      }
    }

    if (type == 'application/xhtml+xml') {
      final tocs = _elements(doc, 'nav').where(
        (node) =>
            (node.getAttribute(
                      'type',
                      namespaceUri: 'http://www.idpf.org/2007/ops',
                    ) ??
                    '')
                .split(RegExp(r'\s+'))
                .contains('toc'),
      );
      if (tocs.length != 1) return const {};
      final links = _elements(tocs.single, 'a').take(1001).toList();
      if (links.length > 1000) return const {};
      for (final link in links) {
        add(link.getAttribute('href'), link.innerText);
      }
    } else {
      final maps = _elements(doc, 'navMap').toList();
      if (maps.length != 1) return const {};
      final points = _elements(maps.single, 'navPoint').take(1001).toList();
      if (points.length > 1000) return const {};
      for (final point in points) {
        final label = point.childElements
            .where((node) => node.name.local == 'navLabel')
            .firstOrNull;
        final target = point.childElements
            .where((node) => node.name.local == 'content')
            .firstOrNull;
        add(target?.getAttribute('src'), label?.innerText);
      }
    }
    final counts = <String, int>{};
    for (final occurrence in occurrences.nonNulls) {
      counts.update(occurrence.$1, (n) => n + 1, ifAbsent: () => 1);
    }
    return {
      for (final (path, index) in occurrences.nonNulls)
        if (counts[path] == 1 && labels[path]?.length == 1)
          if (labels[path]!.single case (final label, final fragment)
              when fragment == null ||
                  chapters[index]._viewportStartIds.contains(fragment))
            index: label,
    };
  } on Exception {
    return const {};
  }
}

/// Count only an explicit, complete 1..N sequence of unique spine targets.
int? _numberedPages(
  _EpubZip zip,
  String parent,
  Iterable<XmlElement> entries,
  Set<String> linearPaths,
) {
  try {
    final navItems = entries.where(
      (item) => (item.getAttribute('properties') ?? '')
          .split(RegExp(r'\s+'))
          .contains('nav'),
    );
    if (navItems.length != 1) return null;
    final navItem = navItems.single;
    if (navItem.getAttribute('media-type') != 'application/xhtml+xml') {
      return null;
    }
    final navPath = _resolve(parent, navItem.getAttribute('href') ?? '');
    final navParent = navPath.substring(0, navPath.lastIndexOf('/') + 1);
    final lists = _elements(_xml(zip.read(navPath)), 'nav').where(
      (nav) =>
          (nav.getAttribute(
                    'type',
                    namespaceUri: 'http://www.idpf.org/2007/ops',
                  ) ??
                  '')
              .split(RegExp(r'\s+'))
              .contains('page-list'),
    );
    if (lists.length != 1) return null;
    final targets = <(String, String)>{};
    var page = 0;
    for (final link in _elements(lists.single, 'a')) {
      final label = link.innerText.trim();
      if (!RegExp(r'^[1-9][0-9]{0,4}$').hasMatch(label)) {
        // Roman numerals for introductory leaves do not change the total.
        if (page == 0 &&
            RegExp(
              r'^[ivxlcdm]{1,12}$',
              caseSensitive: false,
            ).hasMatch(label)) {
          continue;
        }
        return null;
      }
      if (page >= 20000 || int.parse(label) != ++page) return null;
      final href = link.getAttribute('href') ?? '';
      final parts = href.split('#');
      if (parts.length > 2) return null;
      final path = _resolve(navParent, parts.first);
      final fragment = parts.length == 2 ? Uri.decodeComponent(parts.last) : '';
      if (!linearPaths.contains(path) ||
          !_safe(fragment) ||
          fragment.length > 256 ||
          !targets.add((path, fragment))) {
        return null;
      }
    }
    return page == 0 ? null : page;
  } on Exception {
    // Optional navigation data must not make an otherwise readable EPUB fail.
    return null;
  }
}

enum LocalEpubBlock { prose, heading, quotation, listItem, verse }

class LocalEpubChapter {
  LocalEpubChapter._(
    this.title,
    List<String> paragraphs,
    List<LocalEpubBlock> blocks,
    List<Map<String, Object>> css, [
    Set<String> viewportStartIds = const {},
  ]) : _viewportStartIds = Set.unmodifiable(viewportStartIds),
       css = List.unmodifiable(css),
       paragraphs = List.unmodifiable(paragraphs),
       blocks = List.unmodifiable(blocks);

  final String title;
  final List<String> paragraphs;
  final List<LocalEpubBlock> blocks;
  final List<Map<String, Object>> css;
  // Transient validated IDs at the first readable text only; never serialized.
  final Set<String> _viewportStartIds;
}

Iterable<XmlElement> _elements(XmlNode node, String local) => node.descendants
    .whereType<XmlElement>()
    .where((e) => e.name.local == local);

XmlDocument _xml(Uint8List bytes) {
  var text = utf8.decode(bytes);
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  // XML parser is used only on local text. Prohibit entity declarations and
  // internal DTD subsets; tolerate a conventional doctype without loading it.
  if (RegExp(r'<!ENTITY\b', caseSensitive: false).hasMatch(text)) _invalid();
  final doctypes = RegExp(r'<!DOCTYPE[^>]*>', caseSensitive: false);
  if (doctypes.allMatches(text).any((m) => m[0]!.contains('['))) _invalid();
  text = text.replaceAll(doctypes, '');
  const named = {
    'nbsp': '&#160;',
    'mdash': '&#8212;',
    'ndash': '&#8211;',
    'hellip': '&#8230;',
    'ldquo': '&#8220;',
    'rdquo': '&#8221;',
    'lsquo': '&#8216;',
    'rsquo': '&#8217;',
    'copy': '&#169;',
  };
  return XmlDocument.parse(
    text.replaceAllMapped(
      RegExp(r'&([a-zA-Z]+);'),
      (m) => named[m[1]] ?? m[0]!,
    ),
  );
}

String _clean(String value) =>
    value.replaceAll(RegExp(r'[\s\u00a0]+'), ' ').trim();

List<(String, int, Map<String, Object>)> _styleRules(
  Iterable<String> sheets, {
  Map<String, String> fonts = const {},
  bool includeFontFallbacks = false,
  bool bookLayout = false,
}) {
  final rules = <(String, int, Map<String, Object>)>[];
  for (final sheet in sheets.take(8)) {
    rules.addAll(
      LocalBookCss.parse(
        sheet,
        fonts: fonts,
        includeFontFallbacks: includeFontFallbacks,
        bookLayout: bookLayout,
      ).take(160 - rules.length),
    );
    if (rules.length == 160) break;
  }
  return rules;
}

const _epubSkippedTags = {
  'script',
  'style',
  'iframe',
  'object',
  'svg',
  'math',
  'template',
  'audio',
  'video',
  'canvas',
  'noscript',
  'head',
  'form',
  'button',
  'select',
  'textarea',
};

LocalEpubChapter? _chapter(
  Uint8List bytes,
  String chapterPath,
  (String, String)? Function(String) loadStyle,
  String? Function(String, String, bool) loadFont, [
  _AnchorTrace? trace,
  bool bookLayout = false,
]) {
  final doc = _xml(bytes);
  final body = _elements(doc, 'body').firstOrNull;
  if (body == null) return null;
  trace?.resolve(body);
  final head = _elements(doc, 'head').firstOrNull;
  final sheets = <(String, String)>[];
  if (head != null) {
    for (final element in head.childElements.take(48)) {
      switch (element.name.local) {
        case 'style':
          sheets.add((chapterPath, element.innerText));
        case 'link':
          if (element.getAttribute('rel')?.toLowerCase() == 'stylesheet' &&
              const {
                null,
                '',
                'all',
                'screen',
              }.contains(element.getAttribute('media')?.trim().toLowerCase())) {
            final css = loadStyle(element.getAttribute('href') ?? '');
            if (css != null) sheets.add(css);
          }
      }
      if (sheets.length == 8) break;
    }
  }
  List<Set<String>> ancestors(XmlElement element) {
    final result = <Set<String>>[];
    var node = element.parent;
    while (node is XmlElement && result.length < 8) {
      result.add(
        LocalBookCss.selectorNames(
          node.name.local.toLowerCase(),
          node.getAttribute('class'),
        ),
      );
      node = node.parent;
    }
    return result;
  }

  final candidates = <(String, String, List<String>, int)>[];
  for (final (path, css) in sheets) {
    for (final (name, hrefs, weight) in LocalBookCss.embeddedFaces(
      css,
    ).take(8)) {
      candidates.add((path, name, hrefs, weight));
    }
  }
  final ranked = candidates.indexed.toList();
  if (candidates.length > 4) {
    // Shared stylesheets often declare fonts for unrelated front matter.
    // Sample only the first 96 elements and resolve the same bounded CSS
    // subset with symbolic font names, before reading any font bytes.
    final names = {
      for (final candidate in candidates) candidate.$2: candidate.$2,
    };
    final sampleRules = _styleRules(
      sheets.map((sheet) => sheet.$2),
      fonts: names,
      includeFontFallbacks: true,
    ).where((rule) => rule.$3.containsKey('font-family')).toList();
    final usage = <String, int>{};
    final sampled = <XmlElement, Map<String, Object>>{};
    final skipped = <XmlElement>{};
    Map<String, Object> probe(
      XmlElement element,
      Map<String, Object> inherited,
    ) => LocalBookCss.resolve(
      sampleRules,
      element.name.local.toLowerCase(),
      element.getAttribute('class'),
      element.getAttribute('style'),
      inherited,
      fonts: names,
      ancestors: ancestors(element),
      includeFontFallbacks: true,
    );
    // Match the semantic renderer's inherited style at the document root.
    final rootStyle = probe(doc.rootElement, const {});
    for (final element in [
      body,
      ...body.descendants.whereType<XmlElement>().take(95),
    ]) {
      if (_epubSkippedTags.contains(element.name.local.toLowerCase()) ||
          element.getAttribute('hidden') != null ||
          skipped.contains(element.parent)) {
        skipped.add(element);
        continue;
      }
      final style = probe(
        element,
        identical(element, body)
            ? rootStyle
            : sampled[element.parent] ?? const {},
      );
      final name = style['font-family'] as String?;
      final alternatives =
          style[LocalBookCss.fontFallbacksKey] as List<String>? ??
          const <String>[];
      sampled[element] = name == null
          ? const {}
          : {'font-family': name, LocalBookCss.fontFallbacksKey: alternatives};
      if (name == null || !names.containsKey(name)) continue;
      final parent = element.parent;
      // Heading text is short and should not lose its face to a long body.
      final heading =
          RegExp(r'^h[1-6]$').hasMatch(element.name.local) ||
          (parent is XmlElement &&
              RegExp(r'^h[1-6]$').hasMatch(parent.name.local));
      final priority = heading ? 192 : 2;
      usage.update(name, (count) => count + priority, ifAbsent: () => priority);
      for (final alternative in alternatives) {
        if (alternative == name || !names.containsKey(alternative)) continue;
        usage.update(alternative, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    // Do not spend the book-wide budget on declarations that were not
    // observed in this chapter. Later chapters may use those families.
    // Beyond the bounded sample, an unseen face can use the CSS fallback.
    ranked.removeWhere((candidate) => !usage.containsKey(candidate.$2.$2));
    // Stable tie-breaker for equally frequent families.
    ranked.sort((a, b) {
      final priority = (usage[b.$2.$2] ?? 0).compareTo(usage[a.$2.$2] ?? 0);
      return priority == 0 ? a.$1.compareTo(b.$1) : priority;
    });
  }
  final faces = <(String, int), String>{};
  final ambiguous = <(String, int)>{};
  for (final candidate in ranked) {
    final (path, name, hrefs, weight) = candidate.$2;
    String? font;
    for (final href in hrefs) {
      font = loadFont(path, href, weight == 700);
      if (font != null) break;
    }
    final alias = font;
    if (alias == null) continue;
    final key = (name, weight);
    final other = faces.putIfAbsent(key, () => alias);
    if (other != alias) ambiguous.add(key);
  }
  for (final key in ambiguous) {
    faces.remove(key);
  }
  final fonts = <String, String>{
    for (final MapEntry(key: (name, weight), value: alias) in faces.entries)
      if (weight == 700) name: alias,
    for (final MapEntry(key: (name, weight), value: alias) in faces.entries)
      if (weight == 400) name: alias,
  };
  final boldByRegular = <String, String>{
    for (final entry in fonts.entries)
      if (faces[(entry.key, 700)] case final String bold) entry.value: bold,
  };
  if (bookLayout) {
    // Keeps the book's request visible, so the reader can say it was not met.
    for (final (_, name, _, _) in candidates) {
      fonts.putIfAbsent(name, () => '${LocalBookCss.missingFontPrefix}$name');
    }
  }
  final rules = _styleRules(
    sheets.map((sheet) => sheet.$2),
    fonts: fonts,
    includeFontFallbacks: true,
    bookLayout: bookLayout,
  );

  Map<String, Object> elementStyle(
    XmlElement element,
    Map<String, Object> inherited,
  ) => LocalBookCss.resolve(
    rules,
    element.name.local.toLowerCase(),
    element.getAttribute('class'),
    element.getAttribute('style'),
    inherited,
    fonts: fonts,
    ancestors: ancestors(element),
    includeFontFallbacks: true,
    bookLayout: bookLayout,
  );
  final startIds = <String>{};
  Iterable<String> ids(XmlElement element) => {
    if (element.getAttribute('id') case final id?) id,
    if (element.getAttribute(
          'id',
          namespaceUri: 'http://www.w3.org/XML/1998/namespace',
        )
        case final id?)
      id,
  }.where((id) => id.isNotEmpty && id.length <= 256 && _safe(id));
  void startText(XmlNode node) {
    // Only the ancestors of the first semantic text may name this whole
    // section. An empty anchor, mid-section heading or duplicate ID cannot.
    XmlNode? current = node.parent;
    while (current is XmlElement) {
      startIds.addAll(ids(current));
      if (identical(current, body)) break;
      current = current.parent;
    }
    if (startIds.isEmpty) return;
    final counts = <String, int>{};
    for (final element in doc.descendants.whereType<XmlElement>()) {
      for (final id in ids(element)) {
        if (startIds.contains(id)) {
          counts.update(id, (n) => n + 1, ifAbsent: () => 1);
        }
      }
    }
    startIds.removeWhere((id) => counts[id] != 1);
  }

  return _semanticChapter<XmlNode>(
    body,
    _clean(_elements(doc, 'title').firstOrNull?.innerText ?? ''),
    textOf: (node) => switch (node) {
      XmlText() => node.value,
      XmlCDATA() => node.value,
      _ => null,
    },
    nameOf: (node) => node is XmlElement ? node.name.local.toLowerCase() : null,
    isHidden: (node) =>
        node is XmlElement && node.getAttribute('hidden') != null,
    childrenOf: (node) => node.children,
    inheritedCss: elementStyle(doc.rootElement, const {}),
    trace: trace,
    isRoleHeading: (node) =>
        node is XmlElement &&
        node.getAttribute('role')?.trim().toLowerCase() == 'heading',
    epubFonts: true,
    onFirstText: bookLayout ? startText : null,
    viewportStartIds: startIds,
    boldByRegular: boldByRegular,
    resolveCss: (node, inherited, heading) =>
        node is XmlElement ? elementStyle(node, inherited) : inherited,
  );
}

LocalEpubChapter? _semanticChapter<T>(
  T body,
  String documentTitle, {
  required String? Function(T) textOf,
  required String? Function(T) nameOf,
  required bool Function(T) isHidden,
  required List<T> Function(T) childrenOf,
  required Map<String, Object> inheritedCss,
  required bool Function(T) isRoleHeading,
  _AnchorTrace? trace,
  bool epubFonts = false,
  void Function(T)? onFirstText,
  Set<String> viewportStartIds = const {},
  Map<String, String> boldByRegular = const {},
  required Map<String, Object> Function(T, Map<String, Object>, bool)
  resolveCss,
}) {
  final paragraphs = <String>[];
  final styles = <LocalEpubBlock>[];
  final documentStyles = <Map<String, Object>>[];
  var blockCss = inheritedCss;
  var blockStyle = LocalEpubBlock.prose;
  var heading = '';
  var buffer = StringBuffer();
  Map<String, Object>? inlineFont;
  var mixedFonts = false;
  var foundFirstText = false;
  void flush() {
    final line = _clean(buffer.toString());
    if (line.isNotEmpty) {
      trace?.flush(paragraphs.length, line);
      paragraphs.add(line);
      styles.add(blockStyle);
      var css = blockCss;
      if (epubFonts || blockStyle == LocalEpubBlock.heading) {
        final fontCss = mixedFonts ? blockCss : inlineFont ?? blockCss;
        final weight = fontCss['font-weight'] as int?;
        final bold =
            (weight ?? (blockStyle == LocalEpubBlock.heading ? 700 : 400)) >=
            700;
        String chooseWeight(String family) =>
            bold ? boldByRegular[family] ?? family : family;
        final family = fontCss['font-family'] as String?;
        final alternatives =
            fontCss[LocalBookCss.fontFallbacksKey] as List<String>?;
        css = {...css}..remove(LocalBookCss.fontFallbacksKey);
        if (family != null) css['font-family'] = chooseWeight(family);
        if (weight != null) css['font-weight'] = weight;
        if (alternatives != null && alternatives.length > 1) {
          css[LocalBookCss.fontFallbacksKey] = List<String>.unmodifiable(
            alternatives.skip(1).map(chooseWeight),
          );
        }
      }
      documentStyles.add(css.isEmpty ? const {} : Map.unmodifiable(css));
    }
    trace?.reset();
    buffer = StringBuffer();
    inlineFont = null;
    mixedFonts = false;
  }

  const blocks = {
    'p',
    'div',
    'section',
    'article',
    'header',
    'footer',
    'blockquote',
    'pre',
    'ol',
    'ul',
    'li',
    'dl',
    'dt',
    'dd',
    'figure',
    'figcaption',
    'table',
    'tr',
    'td',
    'th',
    'br',
    'hr',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
  };
  final stack = <(T, bool, LocalEpubBlock, Map<String, Object>)>[
    (body, false, LocalEpubBlock.prose, inheritedCss),
  ];
  while (stack.isNotEmpty) {
    final (node, leaving, inherited, parentCss) = stack.removeLast();
    final text = textOf(node);
    final name = nameOf(node);
    if (text != null) {
      if (onFirstText != null && !foundFirstText && _clean(text).isNotEmpty) {
        foundFirstText = true;
        onFirstText(node);
      }
      if (trace != null &&
          node is XmlNode &&
          trace.observes(node, paragraphs.length)) {
        trace.observe(node, buffer.toString(), text, paragraphs.length);
      }
      buffer.write(text);
      if ((epubFonts || inherited == LocalEpubBlock.heading) &&
          text.trim().isNotEmpty) {
        final earlier = inlineFont;
        if (earlier != null &&
            (earlier['font-family'] != parentCss['font-family'] ||
                earlier['font-weight'] != parentCss['font-weight'])) {
          mixedFonts = true;
        }
        inlineFont ??= parentCss;
      }
    } else if (name != null) {
      if (_epubSkippedTags.contains(name) || isHidden(node)) {
        continue;
      }
      final isBlock = blocks.contains(name);
      final isTitle =
          isBlock &&
          (const {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'}.contains(name) ||
              isRoleHeading(node));
      if (leaving) {
        if (isBlock) {
          if (heading.isEmpty && isTitle) {
            heading = _clean(buffer.toString());
          }
          flush();
        }
        if (isBlock) {
          blockStyle = inherited;
          blockCss = parentCss;
        }
      } else {
        if (isBlock) flush();
        final inHeading = isTitle || inherited == LocalEpubBlock.heading;
        final css = isBlock || identical(body, node) || inHeading || epubFonts
            ? resolveCss(
                node,
                isTitle ? {...parentCss, 'font-weight': 700} : parentCss,
                inHeading,
              )
            : parentCss;
        if (isBlock || identical(body, node)) blockCss = css;
        final style = isTitle
            ? LocalEpubBlock.heading
            : switch (name) {
                'blockquote' => LocalEpubBlock.quotation,
                'li' => LocalEpubBlock.listItem,
                'pre' => LocalEpubBlock.verse,
                _ => inherited,
              };
        blockStyle = style;
        final children = childrenOf(node);
        if (children.isNotEmpty) {
          stack.add((node, true, inherited, parentCss));
          for (final child in children.reversed) {
            stack.add((child, false, style, css));
          }
        }
      }
    }
  }
  flush();
  if (paragraphs.isEmpty) return null;
  return LocalEpubChapter._(
    heading.isNotEmpty ? heading : documentTitle,
    paragraphs,
    styles,
    documentStyles,
    viewportStartIds,
  );
}

class _InvalidEpub implements Exception {
  const _InvalidEpub();
}

Never _invalid() => throw const _InvalidEpub();

String _epubFolder(String path) => path.substring(0, path.lastIndexOf('/') + 1);

String _resolve(String parent, String href) {
  if (href.isEmpty || href.contains('?') || href.contains('#')) _invalid();
  final decoded = Uri.decodeComponent(href);
  if (decoded.startsWith('/') || !_safe(decoded)) _invalid();
  final parts = parent.split('/').where((s) => s.isNotEmpty).toList();
  for (final part in decoded.split('/')) {
    if (part == '.') continue;
    if (part == '..') {
      if (parts.isEmpty) _invalid();
      parts.removeLast();
    } else {
      if (part.isEmpty) _invalid();
      parts.add(part);
    }
  }
  if (parts.isEmpty) _invalid();
  return parts.join('/');
}

bool _safe(String path) => !path.contains(RegExp(r'[:\\\x00-\x1f\x7f]'));

/// In-memory ZIP reader. Validates directory/header claims before inflating,
/// bounds actual output and checks CRC, never extracts to the filesystem.
class _EpubZip {
  _EpubZip(this.bytes) : data = ByteData.sublistView(bytes) {
    if (bytes.length < 22 || bytes.length > 32 * 1024 * 1024) _invalid();
    var eocd = -1;
    final min = (bytes.length - 65557).clamp(0, bytes.length).toInt();
    for (var cursor = bytes.length - 22; cursor >= min; cursor--) {
      if (_u32(cursor) == 0x06054b50 &&
          cursor + 22 + _u16(cursor + 20) == bytes.length) {
        eocd = cursor;
        break;
      }
    }
    if (eocd < 0 || _u16(eocd + 4) != 0 || _u16(eocd + 6) != 0) _invalid();
    final count = _u16(eocd + 10);
    if (count == 0 || count > 2500 || count != _u16(eocd + 8)) _invalid();
    final central = _u32(eocd + 16);
    if (central + _u32(eocd + 12) != eocd) _invalid();
    var cursor = central;
    var total = 0;
    final spans = <(int, int)>[];
    for (var i = 0; i < count; i++) {
      if (cursor + 46 > eocd || _u32(cursor) != 0x02014b50) _invalid();
      final flags = _u16(cursor + 8);
      final method = _u16(cursor + 10);
      if (flags & 0x2041 != 0) {
        throw const FormatException(
          'Este EPUB usa proteção ou criptografia não suportada.',
        );
      }
      if ((method != 0 && method != 8) || _u16(cursor + 34) != 0) _invalid();
      final crc = _u32(cursor + 16);
      final compressed = _u32(cursor + 20);
      final size = _u32(cursor + 24);
      total += size;
      if (total > 120 * 1024 * 1024 || (method == 0 && size != compressed)) {
        _invalid();
      }
      final nameLen = _u16(cursor + 28);
      final end = cursor + 46 + nameLen + _u16(cursor + 30) + _u16(cursor + 32);
      if (nameLen == 0 || nameLen > 1024 || end > eocd) _invalid();
      final offset = _u32(cursor + 42);
      final name = utf8.decode(
        bytes.sublist(cursor + 46, cursor + 46 + nameLen),
      );
      final clean = name.endsWith('/')
          ? name.substring(0, name.length - 1)
          : name;
      if (!_safe(clean) ||
          clean.split('/').any((p) => p.isEmpty || p == '.' || p == '..') ||
          entries.containsKey(clean)) {
        _invalid();
      }
      final mode = _u32(cursor + 38) >> 16;
      if (mode & 0xf000 == 0xa000) _invalid();
      if (offset + 30 > central || _u32(offset) != 0x04034b50) _invalid();
      if (_u16(offset + 6) != flags ||
          _u16(offset + 8) != method ||
          _u16(offset + 26) != nameLen) {
        _invalid();
      }
      final start = offset + 30 + nameLen + _u16(offset + 28);
      if (start + compressed > central ||
          utf8.decode(bytes.sublist(offset + 30, offset + 30 + nameLen)) !=
              name) {
        _invalid();
      }
      spans.add((offset, start + compressed));
      entries[clean] = (
        start,
        compressed,
        size,
        method,
        crc,
        name.endsWith('/'),
      );
      cursor = end;
    }
    if (cursor != eocd) _invalid();
    spans.sort((a, b) => a.$1.compareTo(b.$1));
    for (var i = 1; i < spans.length; i++) {
      if (spans[i].$1 < spans[i - 1].$2) _invalid();
    }
  }

  final Uint8List bytes;
  final ByteData data;
  final entries = <String, (int, int, int, int, int, bool)>{};
  var _readSize = 0;
  int _u16(int p) => data.getUint16(p, Endian.little);
  int _u32(int p) => data.getUint32(p, Endian.little);

  Uint8List read(String name, {bool optionalStyle = false}) {
    final item = entries[name];
    if (item == null) _invalid();
    final (start, compressed, size, method, crc, directory) = item;
    if (!optionalStyle) _readSize += size;
    if (directory ||
        size == 0 ||
        size > 2 * 1024 * 1024 ||
        _readSize > 18 * 1024 * 1024) {
      _invalid();
    }
    final content = Uint8List.sublistView(bytes, start, start + compressed);
    final output = method == 0
        ? content
        : const ZLibDecoder().decodeBytes(
            content,
            raw: true,
            verify: true,
            maxOutputSize: size,
          );
    if (output.length != size || getCrc32(output) != crc) _invalid();
    return output;
  }
}
