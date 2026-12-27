#!/usr/bin/env python3
"""Synthetic EPUB for the viewport prototype. No real book text is used.

The body and title fonts are generated here, with metrics very unlike the
system serif, so a test can tell whether they are really in use.
Usage: make_epub.py output.epub [--huge]
"""
import io
import random
import sys
import zipfile

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen


def face(name, advance):
    chars = [c for c in range(33, 0x250)] + list(range(0x2010, 0x2027))
    order = ['.notdef', 'space'] + [f'g{c:04x}' for c in chars]
    build = FontBuilder(1000, isTTF=True)
    build.setupGlyphOrder(order)
    build.setupCharacterMap({32: 'space', 160: 'space', **{c: f'g{c:04x}' for c in chars}})
    glyphs, metrics = {}, {}
    for i, glyph in enumerate(order):
        pen = TTGlyphPen(None)
        wide = advance + (i % 5) * 30
        if glyph != 'space':
            # A hollow box with an ascender, a descender and a per-glyph bar.
            tall, bar = 480 + (i % 3) * 120, 60 + (i % 7) * 50
            for x0, y0, x1, y1 in ((40, -150, 110, tall), (wide - 110, 0, wide - 40, tall),
                                   (110, bar, wide - 110, bar + 60)):
                pen.moveTo((x0, y0)); pen.lineTo((x0, y1)); pen.lineTo((x1, y1))
                pen.lineTo((x1, y0)); pen.closePath()
        glyphs[glyph] = pen.glyph()
        metrics[glyph] = (wide if glyph != 'space' else 300, 0)
    build.setupGlyf(glyphs)
    build.setupHorizontalMetrics(metrics)
    build.setupHorizontalHeader(ascent=900, descent=-250)
    build.setupNameTable({'familyName': name, 'styleName': 'Regular', 'psName': name,
                          'uniqueFontIdentifier': name, 'fullName': name})
    build.setupOS2(sTypoAscender=900, sTypoDescender=-250, usWinAscent=900,
                   usWinDescent=250, fsType=0)
    build.setupPost()
    out = io.BytesIO()
    build.save(out)
    return out.getvalue()


WORDS = ('gato janela chuva sofá novelo telhado manhã silêncio bigode almofada '
         'pão coração estante lâmpada quintal ronronar açúcar vento jardim caderno').split()


def prose(rng, words):
    out = []
    for i in range(words):
        # A running number makes any lost or repeated passage easy to see.
        out.append(rng.choice(WORDS) + (f' {rng.randrange(1000)}' if i % 9 == 0 else ''))
    return ' '.join(out).capitalize() + '.'


def main():
    rng = random.Random(7)
    chapters = []
    for n in range(8):
        blocks = [f'<h1 class="t">Capítulo {n + 1} dos gatos sintéticos</h1>']
        if n == 2:
            blocks = ['<h1 class="t">Página de título</h1>']  # one page only
        elif n == 3:
            blocks.append('<p>Fim curto.</p>')
        else:
            for i in range(28 if n else 40):
                blocks.append(f'<p class="{"i" if i % 2 else "j"}">{prose(rng, rng.randrange(20, 150))}</p>')
                if i % 9 == 4:
                    blocks.append(f'<blockquote>{prose(rng, 30)}</blockquote>')
                if i % 11 == 6:
                    blocks.append('<ul><li>Primeiro novelo</li><li>Segundo novelo</li></ul>')
        if n == 1:
            blocks += [
                '<p>' + 'Miau' * 400 + '</p>',                      # no break opportunity
                '<p>' + '🐈🐾é' * 300 + '</p>',                     # surrogate pairs
                '<p>' + 'قطة على السطح تنظر إلى المطر. ' * 6 + '</p>',  # right to left
                '<p>' + prose(rng, 2500) + '</p>',                  # one block, many pages
                # Hostile content: must be dropped or shown as plain text.
                '<script>parent.miauHit=1;fetch("https://example.invalid/x")</script>',
                '<p onclick="top.miauHit=1">Clique <img src="https://example.invalid/i.png" '
                'onerror="top.miauHit=1" alt=""/> inofensivo.</p>',
                '<p>&lt;img src=x onerror=top.miauHit=1&gt; é só texto.</p>',
                '<iframe src="https://example.invalid/f"></iframe>',
            ]
        if n == 6:
            # All sanitized CSS weights from a later chapter participate in
            # the opening style table, even before this chapter is requested.
            blocks += [f'<p style="font-weight:{w}">Peso sintético {w}.</p>'
                       for w in range(100, 1000, 100)]
        if n == 5 and '--huge' in sys.argv:
            blocks += [f'<p>{prose(rng, 120)}</p>' for _ in range(700)]
        chapters.append('\n'.join(blocks))
    css = '''@font-face{font-family:Corpo;src:url(corpo.ttf)}
@font-face{font-family:Titulo;src:url(titulo.ttf)}
@import url("https://example.invalid/x.css");
body{font-family:Corpo,serif} .t{font-family:Titulo,serif;text-align:center;margin-bottom:1.5em;font-size:160%}
.j{text-align:justify;text-indent:1.2em} .i{text-indent:1.2em;font-style:italic} li{color:#7a1f3d} blockquote{margin:1em 8%;font-size:.9em}'''
    with zipfile.ZipFile(sys.argv[1], 'w', zipfile.ZIP_DEFLATED) as book:
        book.writestr('mimetype', 'application/epub+zip', zipfile.ZIP_STORED)
        book.writestr('META-INF/container.xml', '<?xml version="1.0"?><container version="1.0" '
            'xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile '
            'full-path="b.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        items = ''.join(f'<item id="c{i}" href="c{i}.xhtml" media-type="application/xhtml+xml"/>'
                        for i in range(len(chapters)))
        refs = ''.join(f'<itemref idref="c{i}"/>' for i in range(len(chapters)))
        book.writestr('b.opf', '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" '
            'version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Gatos '
            f'sintéticos</dc:title></metadata><manifest>{items}<item id="s" href="s.css" '
            'media-type="text/css"/><item id="f1" href="corpo.ttf" media-type="font/ttf"/>'
            '<item id="f2" href="titulo.ttf" media-type="font/ttf"/></manifest>'
            f'<spine>{refs}</spine></package>')
        book.writestr('s.css', css)
        book.writestr('corpo.ttf', face('Corpo', 520))
        book.writestr('titulo.ttf', face('Titulo', 760))
        for i, body in enumerate(chapters):
            book.writestr(f'c{i}.xhtml', '<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/'
                f'xhtml"><head><title>{i}</title><link rel="stylesheet" href="s.css"/></head>'
                f'<body>{body}</body></html>')


if __name__ == '__main__':
    main()
