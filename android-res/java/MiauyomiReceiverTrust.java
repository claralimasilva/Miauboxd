package com.clara.miauboxd;

/** Signature and version policy for the installed Miauyomi search receiver. */
final class MiauyomiReceiverTrust {
    static final long MIN_VERSION_CODE = 89L;
    // SHA-256 of the single signer cert from the verified official 2.0.5 APK.
    // See docs/miauyomi-android-search.md for provenance.
    private static final String OFFICIAL_SIGNER =
            "486e4018e34555118721e899bf2fae8010b2375e891c52444f22cfc4d93562ac";

    static boolean accepts(long installedVersion, String[] currentSigners) {
        return installedVersion >= MIN_VERSION_CODE
                && currentSigners != null && currentSigners.length == 1
                && OFFICIAL_SIGNER.equals(currentSigners[0]);
    }

    static String status(long installedVersion, String[] currentSigners) {
        // Signature is checked even for old versions before offering update.
        if (!accepts(MIN_VERSION_CODE, currentSigners)) return "untrusted";
        return installedVersion < MIN_VERSION_CODE ? "update_required" : "trusted";
    }

    private MiauyomiReceiverTrust() {}
}
