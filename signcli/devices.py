"""Live device list and direct installation through Xcode's devicectl."""
import json
import os
import re
import subprocess
import tempfile
import threading


class Device:
    def __init__(self, raw):
        p = raw["properties"]
        hw, conn = p["hardware"], p.get("connection", {})
        self.udid = hw["udid"]
        self.name = p.get("state", {}).get("name") or hw.get("marketingName", "?")
        self.model = hw.get("marketingName", hw.get("productType", ""))
        self.type = hw.get("productType", "")
        self.os = p.get("software", {}).get("osVersionNumber", {}).get("stringValue", "")
        self.online = conn.get("state") in ("connected", "disconnected", "connecting")
        self.paired = conn.get("pairingState") == "paired"
        self.link = {"wired": "USB", "localNetwork": "Wi-Fi"}.get(conn.get("transportType"), "")


def _legacy(raw):
    """Map the older (Xcode 15/16) JSON layout onto the current one."""
    if "properties" in raw:
        return raw
    hw, dev = raw.get("hardwareProperties", {}), raw.get("deviceProperties", {})
    conn = dict(raw.get("connectionProperties", {}))
    conn["state"] = conn.get("tunnelState")
    return {"properties": {"hardware": hw, "connection": conn, "state": {"name": dev.get("name")},
                           "software": {"osVersionNumber": {"stringValue": dev.get("osVersionNumber", "")}}}}


def fetch():
    # Without any developer tools, xcrun opens an install dialog on every call.
    if subprocess.run(["xcode-select", "-p"], capture_output=True).returncode:
        raise RuntimeError("Xcode is required for direct installs")
    with tempfile.TemporaryDirectory(prefix="signcli-") as tmp:
        out = os.path.join(tmp, "devices.json")
        r = subprocess.run(["xcrun", "devicectl", "list", "devices", "--quiet", "--timeout", "10",
                            "--json-output", out], capture_output=True, text=True, timeout=20)
        if r.returncode:
            raise RuntimeError(r.stderr.strip().splitlines()[0] if r.stderr.strip() else "devicectl failed")
        with open(out) as f:
            rows = json.load(f)["result"]["devices"]
    found = []
    for raw in map(_legacy, rows):
        hw = raw["properties"]["hardware"]
        if hw.get("reality", "physical") == "physical" and hw.get("platform") in ("iOS", "iPadOS") and hw.get("udid"):
            found.append(Device(raw))
    return sorted(found, key=lambda d: (not d.online, d.name.lower()))


class Watcher:
    """Polls in the background. Read .devices and .error at any time."""

    def __init__(self, interval=2.0):
        self.devices, self.error, self.loaded = [], None, False
        self._stop = threading.Event()
        self._interval = interval
        threading.Thread(target=self._run, daemon=True).start()

    def _run(self):
        while not self._stop.is_set():
            try:
                self.devices, self.error = fetch(), None
            except (RuntimeError, OSError, KeyError, ValueError, subprocess.TimeoutExpired) as e:
                self.error = str(e)
            self.loaded = True
            self._stop.wait(self._interval)

    def stop(self):
        self._stop.set()


REASONS = (
    (r"0xe8008015|valid provisioning profile", "device is not in the profile"),
    (r"0xe8008018|identity used to sign", "certificate is not valid anymore"),
    (r"0xe8008016|entitlements", "entitlements do not match the profile"),
    (r"MismatchedApplicationIdentifier", "installed with another certificate, delete the app first"),
    (r"MinimumOSVersion|requires a newer version|OSVersionTooLow", "iOS on the device is too old for this app"),
    (r"device (?:is|was) locked|passcode protected", "unlock the device and try again"),
    (r"not enough|insufficient.*storage", "not enough storage on the device"),
    (r"unavailable|not connected|device was not found|unable to locate a device|timed out|connection.*(?:lost|invalid)", "device is not reachable"),
)


def explain(text):
    for pattern, reason in REASONS:
        if re.search(pattern, text, re.I):
            return reason
    lines = [l.strip() for l in text.splitlines() if l.strip()]
    detail = [l.split("=", 1)[1].strip() for l in lines if "NSLocalized" in l and "=" in l]
    return (detail or [re.sub(r"^ERROR:\s*", "", l) for l in lines if l.startswith("ERROR")] or lines or ["failed"])[-1]


class Install:
    """Installs an unpacked app. `done` is called at the end, however it went."""

    def __init__(self, udid, app, done=lambda: None):
        self.state, self.detail, self._done = "running", "", done
        self._cmd = ["xcrun", "devicectl", "device", "install", "app", "--device", udid, app]
        self._proc = None
        threading.Thread(target=self._run, daemon=True).start()

    def _run(self):
        try:
            self._proc = subprocess.Popen(self._cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                          stderr=subprocess.STDOUT, text=True, errors="replace")
            text = self._proc.communicate()[0]
            if self._proc.returncode == 0:
                self.state = "done"
            else:
                self.detail, self.state = explain(text), "failed"
        except OSError as e:
            self.detail, self.state = str(e), "failed"
        finally:
            self._done()

    def cancel(self):
        if self._proc and self._proc.poll() is None:
            self._proc.terminate()
