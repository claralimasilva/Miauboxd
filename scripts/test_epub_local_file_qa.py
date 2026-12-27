"""The bounded file reader of the isolated EPUB QA app. Synthetic data only."""
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TEST = '''package com.clara.miauboxd.viewportqa;
import java.io.*;
final class Test {
    static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }
    /** Gives at most `step` bytes at a time and counts what was asked of it. */
    static final class Slow extends InputStream {
        final long size; final int step; long given; final long failAt;
        Slow(long size, int step, long failAt) { this.size = size; this.step = step; this.failAt = failAt; }
        public int read() throws IOException {
            byte[] one = new byte[1];
            return read(one, 0, 1) < 0 ? -1 : one[0] & 255;
        }
        public int read(byte[] to, int at, int length) throws IOException {
            if (failAt >= 0 && given >= failAt) throw new IOException("gone");
            if (given == size) return -1;
            int count = (int) Math.min(Math.min(length, step), size - given);
            for (int i = 0; i < count; i++) to[at + i] = (byte) (given + i);
            given += count;
            return count;
        }
    }
    static void whole(long size, int step, int limit) throws IOException {
        byte[] data = BoundedBook.read(new Slow(size, step, -1), limit);
        check(data.length == size, "size " + size);
        for (int i = 0; i < data.length; i++) check(data[i] == (byte) i, "byte " + i);
    }
    static void refused(long size, int step, int limit) throws IOException {
        Slow in = new Slow(size, step, -1);
        try { BoundedBook.read(in, limit); } catch (BoundedBook.TooLarge e) {
            check(in.given == limit + 1L, "read past the limit");
            return;
        }
        check(false, "accepted " + size);
    }
    public static void main(String[] a) throws IOException {
        check(BoundedBook.LIMIT == 33554432, "limit");
        BookPick<String> first = new BookPick<>(4107, "first");
        check(!first.claim(4106), "wrong code");
        check(first.claim(4107), "first result");
        check(!first.claim(4107), "duplicate result");
        InputStream active = new ByteArrayInputStream(new byte[1]);
        check(first.attach(active), "attach");
        check(!first.attach(active), "duplicate stream");
        check(first.cancel() == active, "cancel owns close");
        check(first.cancel() == null && first.takeStream() == null, "one close");
        check(first.complete() == null && !first.reading(), "no late result");
        check(!first.attach(active), "late open after cancellation");
        BookPick<String> second = new BookPick<>(4108, "second");
        check(!second.claim(4107), "old picker result");
        check(second.claim(4108), "second result");
        check(second.attach(active), "second stream");
        check(second.takeStream() == active && second.cancel() == null, "worker owns close");
        check(second.complete() == null, "cancel supersedes queued response");
        BookPick<String> third = new BookPick<>(4109, "third");
        check(third.claim(4109), "third result");
        check("third".equals(third.complete()) && third.complete() == null, "one completion");
        try {
            BoundedBook.read(new InputStream() {
                public int read() { return 0; }
                public int read(byte[] b, int offset, int length) { return 0; }
            }, 10);
            check(false, "zero progress accepted");
        } catch (IOException expected) { }
        for (int size : new int[] {0, 1, 9, 10}) whole(size, 3, 10);
        refused(11, 3, 10);
        int mib = 1024 * 1024;
        for (int size : new int[] {mib - 1, mib, mib + 1, 3 * mib}) whole(size, 65536, BoundedBook.LIMIT);
        whole(BoundedBook.LIMIT, 65536, BoundedBook.LIMIT);
        refused(BoundedBook.LIMIT + 1L, 65536, BoundedBook.LIMIT);
        refused(1L << 40, 65536, BoundedBook.LIMIT);  // an endless provider
        try {
            BoundedBook.read(new Slow(100, 10, 50), 1000);
            check(false, "partial file accepted");
        } catch (BoundedBook.TooLarge e) {
            check(false, "wrong reason");
        } catch (IOException expected) { }
    }
}
'''


class EpubLocalFileQaTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which('javac'), 'needs a JDK')
    def test_reads_whole_files_up_to_the_limit_only(self):
        with tempfile.TemporaryDirectory() as folder:
            test = Path(folder) / 'Test.java'
            test.write_text(TEST)
            source = ROOT / 'tools/epub_viewport_reader/arquivo/BoundedBook.java'
            session = source.with_name('BookPick.java')
            subprocess.run(['javac', '-d', folder, str(source), str(session), str(test)], check=True)
            subprocess.run(['java', '-Xmx128m', '-cp', folder,
                            'com.clara.miauboxd.viewportqa.Test'], check=True)


if __name__ == '__main__':
    unittest.main()
