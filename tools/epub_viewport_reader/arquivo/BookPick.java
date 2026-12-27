package com.clara.miauboxd.viewportqa;

import java.io.InputStream;

/** One transient picker request. The UI owns its result, the worker its stream. */
final class BookPick<T> {
    final int code;
    private T result;
    private enum Phase { PICKER, READING, DONE }
    private Phase phase = Phase.PICKER;
    private InputStream stream;

    BookPick(int code, T result) {
        this.code = code;
        this.result = result;
    }

    synchronized boolean claim(int code) {
        if (this.code != code || phase != Phase.PICKER) return false;
        phase = Phase.READING;
        return true;
    }

    synchronized boolean attach(InputStream opened) {
        if (phase != Phase.READING || stream != null) return false;
        stream = opened;
        return true;
    }

    synchronized boolean reading() { return phase == Phase.READING; }

    // Whichever side takes the stream owns its one close: worker or cancel.
    synchronized InputStream takeStream() {
        InputStream old = stream;
        stream = null;
        return old;
    }

    synchronized T complete() {
        if (phase == Phase.DONE) return null;
        phase = Phase.DONE;
        T old = result;
        result = null;
        return old;
    }

    synchronized InputStream cancel() {
        complete();
        return takeStream();
    }
}
