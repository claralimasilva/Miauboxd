import com.android.apksig.ApkVerifier;
import com.android.apksig.SigningCertificateLineage;
import java.io.File;
import java.security.MessageDigest;
import java.security.cert.X509Certificate;
import java.util.HexFormat;
import java.util.List;

/**
 * QA verification only. Read the exact X509 certificate objects returned by
 * the installed Android SDK's apksig verifier, not apksigner display text.
 * Java 21 source-file mode; no third-party library or production key.
 */
class VerifyQaApk {
    private static String fingerprint(X509Certificate certificate) throws Exception {
        return HexFormat.of().formatHex(
                MessageDigest.getInstance("SHA-256").digest(certificate.getEncoded()));
    }

    private static void require(boolean valid, String reason) {
        if (!valid) throw new IllegalArgumentException(reason);
    }

    private static void exact(List<X509Certificate> certificates, String expected)
            throws Exception {
        require(certificates.size() == 1, "Expected exactly one verified QA signer");
        String observed = fingerprint(certificates.get(0));
        require(observed.equals(expected),
                "QA certificate fingerprint differs: expected=" + expected + ", observed=" + observed);
    }

    public static void main(String[] args) {
        try {
            require(args.length == 2 && args[1].matches("[0-9a-f]{64}"), "Invalid QA input");
            String expected = args[1];
            ApkVerifier.Result result = new ApkVerifier.Builder(new File(args[0])).build().verify();
            require(result.isVerified() && !result.containsErrors(), "APK cryptographic verification failed");
            require(!result.isVerifiedUsingV31Scheme(), "Unexpected v3.1 rotation");
            require(result.getSourceStampInfo() == null, "Unexpected source stamp");
            exact(result.getSignerCertificates(), expected);
            // Any verified scheme must identify the same single leaf.
            if (result.isVerifiedUsingV1Scheme()) {
                require(result.getV1SchemeSigners().size() == 1, "Unexpected v1 signer count");
                exact(List.of(result.getV1SchemeSigners().get(0).getCertificate()), expected);
            }
            if (result.isVerifiedUsingV2Scheme()) {
                require(result.getV2SchemeSigners().size() == 1, "Unexpected v2 signer count");
                exact(List.of(result.getV2SchemeSigners().get(0).getCertificate()), expected);
            }
            if (result.isVerifiedUsingV3Scheme()) {
                require(result.getV3SchemeSigners().size() == 1, "Unexpected v3 signer count");
                exact(List.of(result.getV3SchemeSigners().get(0).getCertificate()), expected);
            }
            SigningCertificateLineage lineage = result.getSigningCertificateLineage();
            if (lineage != null) {
                // A single matching certificate is not a rotation; any other
                // lineage is rejected, independent of tool display formatting.
                exact(lineage.getCertificatesInLineage(), expected);
            }
            System.out.println("QA_SIGNER_SHA256=" + expected);
        } catch (IllegalArgumentException e) {
            // Only policy reason/public fingerprints, no key or raw tool dump.
            System.err.println(e.getMessage());
            System.exit(1);
        } catch (Exception e) {
            System.err.println("QA APK certificate verification failed");
            System.exit(1);
        }
    }
}
