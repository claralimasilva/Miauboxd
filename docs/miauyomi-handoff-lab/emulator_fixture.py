"""One cold/warm/live-reader experiment in a fresh disposable emulator."""
import re
import subprocess
import sys
import time
from pathlib import Path
from xml.etree import ElementTree as ET

SENDER = "com.clara.handofflab.sender"
RECEIVER = "com.clara.handofflab.receiver"
SENDER_COMPONENT = SENDER + "/com.clara.miauboxd.HandoffLabSender"
MAIN_COMPONENT = RECEIVER + "/.LabMainActivity"
READER_COMPONENT = RECEIVER + "/.LabReaderActivity"
FIRST = "Primeira ação 🌙"
SECOND = "Segunda ação 🌙"
THIRD = "Terceira ação 🌙"
POSITION = "Reader synthetic position=7"


def adb(*args):
    return subprocess.check_output(["adb", *map(str, args)], text=True, timeout=30).strip()


def guard():
    devices = [line.split() for line in adb("devices").splitlines()[1:] if line.strip()]
    if len(devices) != 1 or devices[0][1] != "device" or not devices[0][0].startswith("emulator-"):
        raise RuntimeError("Exactly one fresh emulator is required; no physical device")
    if adb("shell", "getprop", "ro.kernel.qemu") != "1" and adb("shell", "getprop", "ro.boot.qemu") != "1":
        raise RuntimeError("Disposable emulator property not confirmed")
    for package in (SENDER, RECEIVER, "app.clarals.mangaswipe", "com.clara.miauboxd"):
        if adb("shell", "pm", "list", "packages", package):
            raise RuntimeError("Fixture or official package already exists: " + package)
    adb("shell", "cmd", "connectivity", "airplane-mode", "enable")
    adb("shell", "svc", "wifi", "disable")
    adb("shell", "svc", "data", "disable")
    if adb("shell", "settings", "get", "global", "airplane_mode_on") != "1":
        raise RuntimeError("Airplane mode not confirmed")
    if adb("shell", "settings", "get", "global", "wifi_on") != "0":
        raise RuntimeError("Wi-Fi not disabled")


def snapshot():
    adb("shell", "uiautomator", "dump", "/sdcard/handoff-lab-window.xml")
    return ET.fromstring(adb("shell", "cat", "/sdcard/handoff-lab-window.xml"))


def wait_text(text, seconds=15):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        for node in snapshot().iter("node"):
            if text in (node.get("text"), node.get("content-desc")):
                numbers = list(map(int, re.findall(r"\d+", node.get("bounds", ""))))
                if len(numbers) == 4 and numbers[2] > numbers[0] and numbers[3] > numbers[1]:
                    return numbers
        time.sleep(.5)
    return None


def tap(text):
    bounds = wait_text(text)
    if bounds is None:
        raise RuntimeError("Required fixture control missing: " + text)
    x1, y1, x2, y2 = bounds
    adb("shell", "input", "tap", (x1 + x2) // 2, (y1 + y2) // 2)


def activity_records(component):
    dump = adb("shell", "dumpsys", "activity", "activities")
    pattern = r"ActivityRecord\{([0-9a-f]+)\s+u\d+\s+" + re.escape(component) + r"\s+t(\d+)\b"
    return set(re.findall(pattern, dump))


def one_record(component):
    matches = activity_records(component)
    if len(matches) != 1:
        raise RuntimeError("Expected one activity record for " + component + ": " + str(len(matches)))
    return matches.pop()


def open_sender():
    adb("shell", "am", "start", "-W", "-a", "android.intent.action.MAIN",
        "-c", "android.intent.category.LAUNCHER", "-f", "0x30000000", "-n", SENDER_COMPONENT)
    if wait_text(FIRST) is None:
        raise RuntimeError("Android Intent property checks failed or sender UI unavailable")


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def main():
    apk_dir = Path(sys.argv[1])
    guard()
    for name in ("sender", "receiver"):
        require("Success" in adb("install", str(apk_dir / (name + ".apk"))), "Fixture install failed")
    open_sender()
    sender = one_record(SENDER_COMPONENT)
    require(not activity_records(MAIN_COMPONENT), "Receiver not cold")
    tap(FIRST)
    require(wait_text("ROOT=true; query=" + FIRST + "; deliveries=1") is not None,
            "COLD FAILED: exact first query not shown")
    root = one_record(MAIN_COMPONENT)
    require(root[1] != sender[1], "COLD FAILED: receiver shares sender task")
    print("COLD PASS: separate task; exact first query; real production Intent property checks", flush=True)

    open_sender()
    tap(SECOND)
    require(wait_text("ROOT=true; query=" + SECOND + "; deliveries=2") is not None,
            "WARM ROOT FAILED: exact second query not shown")
    require(one_record(MAIN_COMPONENT) == root, "WARM ROOT FAILED: receiver recreated")
    print("WARM ROOT PASS: same root receives second query", flush=True)

    tap("Abrir leitor sintético")
    require(wait_text(POSITION) is not None, "LIVE READER setup failed")
    reader = one_record(READER_COMPONENT)
    print("LIVE READER setup: same_task=" + str(reader[1] == root[1]), flush=True)
    open_sender()
    tap(THIRD)
    delivered = wait_text("ROOT=true; query=" + THIRD + "; deliveries=3") is not None
    reader_retained = activity_records(READER_COMPONENT) == {reader}
    root_retained = activity_records(MAIN_COMPONENT) == {root}
    # Never clear/reorder/force-stop a task to make this pass. If the third
    # query becomes visible, normal Back must return to the retained reader.
    if delivered:
        adb("shell", "input", "keyevent", "KEYCODE_BACK")
    position_visible = wait_text(POSITION, seconds=5) is not None
    if reader_retained:
        reader_retained = activity_records(READER_COMPONENT) == {reader}
    print(f"LIVE READER: query_delivered={delivered}; same_root={root_retained}; "
          f"same_reader={reader_retained}; position_visible={position_visible}", flush=True)
    require(delivered and root_retained and reader_retained and position_visible,
            "LIVE READER FAILED: same reader and exact new search not both proved")
    print("LIVE READER PASS: exact third query and same reader position retained", flush=True)


if __name__ == "__main__":
    main()
