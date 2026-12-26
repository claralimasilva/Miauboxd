#!/usr/bin/env python3
"""Cheap real-SDK DER proof before the expensive isolated Flutter build."""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from verify import verify_der_signature, verify_signature

def main(aapt2, apksigner, android_jar, keystore):
    # Actual installed SDK jar, not mock. Source-file mode in the verifier
    # also fails closed if a required public ApkVerifier API is unavailable.
    jar = Path(apksigner).parent / "lib/apksigner.jar"
    if not jar.is_file():
        raise ValueError("Installed SDK apksig jar missing")
    with tempfile.TemporaryDirectory(prefix="readerqa-signature-probe-") as directory:
        root = Path(directory)
        manifest = root / "AndroidManifest.xml"
        manifest.write_text(
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android" '
            'package="com.clara.readerqa.signatureprobe"><uses-sdk '
            'android:minSdkVersion="24" android:targetSdkVersion="35"/>'
            '<application android:label="Synthetic QA signature probe" />'
            '</manifest>'
        )
        unsigned, signed = root / "unsigned.apk", root / "signed.apk"
        subprocess.run([
            aapt2, "link", "-I", android_jar, "--manifest", str(manifest),
            "-o", str(unsigned),
        ], check=True)
        # Only the disposable QA test password; never echo command/key data.
        env = dict(os.environ, READER_QA_PROBE_PASS="android")
        command = [
            apksigner, "sign", "--ks", keystore, "--ks-type", "PKCS12",
            "--ks-key-alias", "androiddebugkey",
            "--ks-pass", "env:READER_QA_PROBE_PASS",
            "--key-pass", "env:READER_QA_PROBE_PASS",
            "--out", str(signed), str(unsigned),
        ]
        result = subprocess.run(command, env=env, capture_output=True)
        if result.returncode != 0:
            raise ValueError("Could not sign synthetic QA signature probe")
        fingerprint = verify_signature(apksigner, signed, keystore)
        try:
            verify_der_signature(apksigner, signed, "0" * 64)
        except ValueError:
            pass
        else:
            raise ValueError("Synthetic APK accepted wrong certificate fingerprint")
        print("Real SDK signature probe: exact DER matches and wrong fingerprint rejected")
        print("Probe public QA certificate SHA-256:", fingerprint)

if __name__ == "__main__":
    main(*sys.argv[1:])
