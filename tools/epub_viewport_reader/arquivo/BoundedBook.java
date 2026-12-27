package com.clara.miauboxd.viewportqa;

import java.io.IOException;
import java.io.InputStream;
import java.util.Arrays;

/** Reads a picked file into memory only, and never past the limit. */
final class BoundedBook {
    static final int LIMIT = 32 * 1024 * 1024;

    static final class TooLarge extends IOException {}

    // The size a provider declares is only a claim, so what counts is what the
    // stream really delivers.
    static byte[] read(InputStream in, int limit) throws IOException {
        byte[] data = new byte[Math.min(limit, 1024 * 1024)];
        int size = 0;
        while (true) {
            if (size == data.length) {
                if (size == limit) {
                    if (in.read() != -1) throw new TooLarge();
                    return data;
                }
                data = Arrays.copyOf(data, (int) Math.min(limit, data.length * 2L));
            }
            int count = in.read(data, size, data.length - size);
            if (count < 0) return Arrays.copyOf(data, size);
            // InputStream with a nonzero requested length must make progress.
            // A broken provider must not spin indefinitely without any bytes.
            if (count == 0 || count > data.length - size) throw new IOException();
            size += count;
        }
    }

    private BoundedBook() {}
}
