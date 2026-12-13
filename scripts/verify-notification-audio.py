import hashlib
import sys
import wave
from pathlib import Path
from zipfile import ZipFile

source = Path("android-res/raw/miau_alerta.wav")
raw = source.read_bytes()
assert hashlib.sha1(f"blob {len(raw)}\0".encode() + raw).hexdigest() == "d90e3443270b4006afb3e63965c592f70bb28603", "Original WAV changed"
with wave.open(str(source), "rb") as audio:
    assert audio.getnframes() > 0 and audio.getframerate() > 0
with ZipFile(sys.argv[1]) as apk:
    matches = [name for name in apk.namelist() if name.endswith(".wav") and apk.read(name) == raw]
    assert matches, "Original notification WAV missing from APK"
print("Original notification audio verified:", matches)
