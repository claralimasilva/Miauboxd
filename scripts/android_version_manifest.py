"""Create metadata for the exact signed APK uploaded with a stable release."""
import argparse
import hashlib
import json
import re
from pathlib import Path

REPO = "https://github.com/claralimasilva/Miauboxd/releases/download/"
APK = "miauboxd.apk"


def create(tag, notes, apk, checksum):
    if not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
        raise ValueError("Invalid stable tag")
    if not apk.is_file() or apk.stat().st_size == 0:
        raise ValueError("Missing APK")
    expected = checksum.read_text(encoding="utf-8").split()
    with apk.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    if not expected or expected[0].lower() != digest:
        raise ValueError("APK checksum mismatch")
    url = f"{REPO}{tag}/{APK}"
    return {"schema": 1, "app": "miauboxd", "tag": tag,
            "apkUrl": url, "checksumUrl": url + ".sha256",
            "sha256": digest, "notes": notes.strip()[:16000]}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--tag", required=True)
    for name in ("notes", "apk", "checksum", "output"):
        parser.add_argument("--" + name, required=True, type=Path)
    args = parser.parse_args()
    data = create(args.tag, args.notes.read_text(encoding="utf-8"), args.apk, args.checksum)
    args.output.write_text(json.dumps(data, ensure_ascii=False) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
