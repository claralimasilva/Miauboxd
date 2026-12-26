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
SEARCH_COMPONENT = RECEIVER + "/.LabSearchActivity"
ENTRY_COMPONENT = RECEIVER + "/.LabEntryActivity"
MAIN_ROOT = "MAIN ROOT=true"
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


def classify_component(text):
    if SENDER_COMPONENT in text:
        return "fixture-sender"
    if MAIN_COMPONENT in text or RECEIVER + "/com.clara.handofflab.receiver.LabMainActivity" in text:
        return "fixture-main"
    if READER_COMPONENT in text or RECEIVER + "/com.clara.handofflab.receiver.LabReaderActivity" in text:
        return "fixture-reader"
    if SEARCH_COMPONENT in text or RECEIVER + "/com.clara.handofflab.receiver.LabSearchActivity" in text:
        return "fixture-search"
    if ENTRY_COMPONENT in text or RECEIVER + "/com.clara.handofflab.receiver.LabEntryActivity" in text:
        return "fixture-entry"
    return "other" if text.strip() else "unavailable"


def fixture_foreground():
    dump = adb("shell", "dumpsys", "activity", "activities")
    for marker in ("topResumedActivity", "mResumedActivity"):
        lines = [line for line in dump.splitlines() if marker in line]
        if lines:
            return sorted({classify_component(line) for line in lines})
    return ["unavailable"]


def diagnostics():
    # Only runs after the emulator/empty-package guard, never on a real device.
    # Bound all output to known fixture markers, exception classes and frames.
    try:
        print("DIAGNOSTIC foreground:", fixture_foreground(), flush=True)
        for package, name in ((SENDER, "sender"), (RECEIVER, "receiver")):
            proc = subprocess.run(["adb", "shell", "pidof", package],
                                  capture_output=True, text=True, timeout=10)
            print("DIAGNOSTIC fixture process", name,
                  bool(re.fullmatch(r"[0-9 ]+", proc.stdout.strip())), flush=True)
        root = snapshot()
        expected = {FIRST, SECOND, THIRD, POSITION, MAIN_ROOT}
        expected.update("SEARCH ROOT=" + root + "; query=" + title + "; deliveries=1"
                        for root in ("true", "false") for title in (FIRST, SECOND, THIRD))
        nodes = list(root.iter("node"))
        for package, name in ((SENDER, "sender"), (RECEIVER, "receiver")):
            own = [node for node in nodes if node.get("package") == package]
            hits = sorted({node.get(attr) for node in own for attr in ("text", "content-desc")
                           if node.get(attr) in expected})
            transformed = sorted({label for label in expected
                                  for node in own for attr in ("text", "content-desc")
                                  if (node.get(attr) or "").casefold() == label.casefold()
                                  and node.get(attr) != label})
            print("DIAGNOSTIC UI", name, "nodes=", len(own), "known-labels=", hits,
                  "case-transformed-labels=", transformed, flush=True)
    except Exception as error:
        print("DIAGNOSTIC UI unavailable:", type(error).__name__, flush=True)
    try:
        log = adb("logcat", "-d", "-t", "300", "-s",
                  "AndroidRuntime:E", "HandoffLabFixture:I")
        markers = {"sender-intent-checks-start", "sender-title-checks-pass",
                   "sender-id-checks-pass", "sender-invalid-checks-pass",
                   "sender-intent-checks-pass", "sender-ui-set"}
        for line in log.splitlines():
            match = re.search(r"HandoffLabFixture\s*:\s*(sender-[a-z-]+)\s*$", line)
            if match and match.group(1) in markers:
                print("DIAGNOSTIC marker:", match.group(1), flush=True)
        blocks = log.split("FATAL EXCEPTION:")
        for block in blocks[1:][-4:]:
            if not any(re.search(r"Process:\s*" + re.escape(package) + r",", block)
                       for package in (SENDER, RECEIVER)):
                continue
            for line in block.splitlines()[:35]:
                error = re.search(r"(?:AndroidRuntime\s*:\s*|Caused by:\s*)((?:java|kotlin|android)\.[A-Za-z0-9_.$]*(?:Exception|Error))\b", line)
                if error:
                    print("DIAGNOSTIC exception-class:", error.group(1), flush=True)
                frame = re.search(r"\bat (com\.clara\.(?:miauboxd\.HandoffLabSender|miauboxd\.MiauyomiSearchHandoff|handofflab\.receiver\.Lab(?:Main|Reader|Entry|Search)Activity)[A-Za-z0-9_.$]*\.[A-Za-z0-9_<>$]+\([A-Za-z0-9_.]+:[0-9]+\))", line)
                if frame:
                    print("DIAGNOSTIC fixture-frame:", frame.group(1), flush=True)
    except Exception as error:
        print("DIAGNOSTIC log unavailable:", type(error).__name__, flush=True)


def open_sender():
    receipt = adb("shell", "am", "start", "-W", "-a", "android.intent.action.MAIN",
        "-c", "android.intent.category.LAUNCHER", "-f", "0x30000000", "-n", SENDER_COMPONENT)
    status = re.search(r"(?m)^Status:\s*(ok|timeout|error)\s*$", receipt)
    activity = re.search(r"(?m)^Activity:\s*([^\n]+)", receipt)
    print("AM START receipt: status=", status.group(1) if status else "unavailable",
          "activity=", classify_component(activity.group(1)) if activity else "unavailable",
          "foreground=", fixture_foreground(), flush=True)
    if not status or status.group(1) != "ok":
        raise RuntimeError("Android Activity start status was not ok")
    if wait_text(FIRST) is None:
        raise RuntimeError("Android Intent property checks failed or sender UI unavailable")


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def run_experiment(apk_dir):
    for name in ("sender", "receiver"):
        require("Success" in adb("install", str(apk_dir / (name + ".apk"))), "Fixture install failed")
    open_sender()
    sender = one_record(SENDER_COMPONENT)
    require(not activity_records(MAIN_COMPONENT) and not activity_records(SEARCH_COMPONENT), "Receiver not cold")
    tap(FIRST)
    require(wait_text("SEARCH ROOT=true; query=" + FIRST + "; deliveries=1") is not None,
            "COLD FAILED: exact first query not shown")
    cold = one_record(SEARCH_COMPONENT)
    require(cold[1] != sender[1], "COLD FAILED: search shares sender task")
    require(not activity_records(MAIN_COMPONENT), "COLD FAILED: duplicate main created")
    print("COLD PASS: dedicated search root; exact first query; real production Intent helper", flush=True)

    # Keep cold search task alive while normal launcher creates its own root.
    receipt = adb("shell", "am", "start", "-W", "-a", "android.intent.action.MAIN",
                  "-c", "android.intent.category.LAUNCHER", "-f", "0x30000000",
                  "-n", MAIN_COMPONENT)
    require(re.search(r"(?m)^Status:\s*ok\s*$", receipt), "NORMAL LAUNCHER FAILED: start status")
    require(wait_text(MAIN_ROOT) is not None, "NORMAL LAUNCHER FAILED: Main is not root")
    root = one_record(MAIN_COMPONENT)
    require(root[1] not in (cold[1], sender[1]), "NORMAL LAUNCHER FAILED: shared cold task")
    require(cold in activity_records(SEARCH_COMPONENT), "NORMAL LAUNCHER FAILED: cold search discarded")
    print("NORMAL LAUNCHER PASS: own root while cold search task is retained", flush=True)

    open_sender()
    tap(SECOND)
    require(wait_text("SEARCH ROOT=false; query=" + SECOND + "; deliveries=1") is not None,
            "WARM ROOT FAILED: exact second query not shown")
    require(one_record(MAIN_COMPONENT) == root, "WARM ROOT FAILED: Main recreated")
    warm_searches = {record for record in activity_records(SEARCH_COMPONENT) if record[1] == root[1]}
    require(len(warm_searches) == 1, "WARM ROOT FAILED: search not above Main")
    adb("shell", "input", "keyevent", "KEYCODE_BACK")
    require(wait_text(MAIN_ROOT) is not None and one_record(MAIN_COMPONENT) == root,
            "WARM ROOT FAILED: Back did not restore same Main")
    require(not (activity_records(SEARCH_COMPONENT) & warm_searches),
            "WARM ROOT FAILED: private search remained after Back")
    print("WARM ROOT PASS: exact second query above same Main, Back restores Main", flush=True)

    tap("Abrir leitor sintético")
    require(wait_text(POSITION) is not None, "LIVE READER setup failed")
    reader = one_record(READER_COMPONENT)
    require(reader[1] == root[1], "LIVE READER setup: reader not in Main task")
    open_sender()
    tap(THIRD)
    delivered = wait_text("SEARCH ROOT=false; query=" + THIRD + "; deliveries=1") is not None
    reader_retained = activity_records(READER_COMPONENT) == {reader}
    root_retained = activity_records(MAIN_COMPONENT) == {root}
    live_searches = {record for record in activity_records(SEARCH_COMPONENT) if record[1] == reader[1]}
    above_reader = len(live_searches) == 1
    if delivered:
        adb("shell", "input", "keyevent", "KEYCODE_BACK")
    position_visible = wait_text(POSITION, seconds=5) is not None
    reader_retained = reader_retained and activity_records(READER_COMPONENT) == {reader}
    search_popped = not (activity_records(SEARCH_COMPONENT) & live_searches)
    print(f"LIVE READER: query_delivered={delivered}; same_root={root_retained}; "
          f"same_reader={reader_retained}; search_above_reader={above_reader}; "
          f"position_visible={position_visible}; search_popped={search_popped}", flush=True)
    require(delivered and root_retained and reader_retained and above_reader and position_visible and search_popped,
            "LIVE READER FAILED: same reader and exact new search not both proved")
    print("LIVE READER PASS: exact third query, Back to same reader position", flush=True)


def main():
    apk_dir = Path(sys.argv[1])
    guard()
    try:
        run_experiment(apk_dir)
    except Exception:
        diagnostics()
        raise


if __name__ == "__main__":
    main()
