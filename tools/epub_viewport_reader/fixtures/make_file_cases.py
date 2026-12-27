#!/usr/bin/env python3
"""Files a person could pick, made from the synthetic book.

Usage: make_file_cases.py f.epub DESTINATION
"""
import struct
import sys
import zipfile
from pathlib import Path

LIMIT = 32 * 1024 * 1024


def exactly(book, target, size):
    """The same valid book, padded with an unused entry up to `size` bytes."""
    padding = 0
    for _ in range(2):
        target.write_bytes(book)
        with zipfile.ZipFile(target, 'a') as out:
            out.writestr('sobra.bin', bytes(padding), zipfile.ZIP_STORED)
        padding += size - target.stat().st_size
    if target.stat().st_size != size:
        raise SystemExit('Unexpected padding')


def main():
    book, out = Path(sys.argv[1]).read_bytes(), Path(sys.argv[2])
    out.mkdir(parents=True, exist_ok=True)
    (out / 'valido.epub').write_bytes(book)
    (out / 'truncado.epub').write_bytes(book[:len(book) // 2])
    exactly(book, out / 'limite.epub', LIMIT)
    exactly(book, out / 'excesso.epub', LIMIT + 1)
    # A small file whose directory claims 200 MiB of content.
    bomb = bytearray(book)
    struct.pack_into('<I', bomb, book.index(b'PK\x01\x02') + 24, 200 * 1024 * 1024)
    (out / 'bomba.epub').write_bytes(bomb)


if __name__ == '__main__':
    main()
