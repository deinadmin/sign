"""Live device list and direct installation through Xcode's devicectl, and installation on this Mac."""
import functools
import glob
import json
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
import threading

from .paths import SignError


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


def apps(udid):
    """The apps on a device, without those from Apple. Fails if it cannot be reached.

    By default devicectl leaves out apps with a distribution certificate. They must not look deleted, so this asks for
    all, and `developer` tells which ones devicectl knows are not from the App Store.
    """
    with tempfile.TemporaryDirectory(prefix="signcli-") as tmp:
        out = os.path.join(tmp, "apps.json")
        try:
            r = subprocess.run(["xcrun", "devicectl", "device", "info", "apps", "--device", udid, "--include-all-apps", "--quiet",
                                "--timeout", "30", "--json-output", out], capture_output=True, text=True, errors="replace", timeout=45)
        except subprocess.TimeoutExpired:
            raise SignError("The device did not answer.")
        if r.returncode:
            raise SignError(explain(r.stderr + r.stdout))
        try:
            with open(out) as f:
                rows = json.load(f)["result"]["apps"]
        except (OSError, ValueError, LookupError, TypeError):
            raise SignError("The list of apps cannot be read.")
    return [{"id": a["bundleIdentifier"], "name": a.get("name") or a["bundleIdentifier"],
             "version": str(a.get("version") or a.get("bundleVersion") or ""),
             "build": str(a.get("bundleVersion") or ""), "developer": bool(a.get("builtByDeveloper"))}
            for a in rows if a.get("bundleIdentifier") and not a.get("appClip")
            and not a.get("internalApp") and not a["bundleIdentifier"].startswith("com.apple.")]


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


@functools.lru_cache(maxsize=1)
def this_mac():
    """This Mac as a device for iOS apps. None if it cannot run them (Intel)."""
    def ask(*cmd):
        return subprocess.run(cmd, capture_output=True, text=True, timeout=20).stdout.strip()
    try:
        if ask("/usr/sbin/sysctl", "-n", "hw.optional.arm64") != "1":
            return None
        hw = json.loads(ask("/usr/sbin/system_profiler", "SPHardwareDataType", "-json"))["SPHardwareDataType"][0]
        return {"udid": hw["provisioning_UDID"], "model": hw.get("machine_name", "Mac"), "type": hw.get("machine_model", ""),
                "os": ask("/usr/bin/sw_vers", "-productVersion")}
    except (OSError, ValueError, LookupError, subprocess.TimeoutExpired):
        return None


class MacInstall:
    """Installs an IPA on this Mac, with the installer of macOS that also opens IPA files from the Finder."""
    INSTALLER = "/System/Library/CoreServices/Applications/iOS App Installer.app"
    APPS = "/Applications"

    def __init__(self, path, bundle_id, tmp):
        self.state, self.detail = "running", ""
        self._path, self._bundle_id, self._tmp = path, bundle_id, tmp
        threading.Thread(target=self._run, daemon=True).start()

    def installed(self):
        """What changes when the app is installed, or installed again."""
        found = set()
        for info in glob.glob(os.path.join(glob.escape(self.APPS), "*.app", "Wrapper", "*.app", "Info.plist")):
            try:
                with open(info, "rb") as f:
                    if plistlib.load(f).get("CFBundleIdentifier") == self._bundle_id:
                        s = os.stat(info)
                        found.add((info, s.st_ino, s.st_ctime_ns))
            except (OSError, ValueError, plistlib.InvalidFileException):
                continue
        return found

    def _run(self):
        try:
            # The installer offers to move the file to the Trash afterwards. That must not be the one in the library.
            copy = os.path.join(self._tmp, os.path.basename(self._path))
            if subprocess.run(["/bin/cp", "-c", self._path, copy], capture_output=True).returncode:
                shutil.copy(self._path, copy)  # the library is on another volume
            before = self.installed()
            opened = subprocess.Popen(["/usr/bin/open", "-W", "-n", "-a", self.INSTALLER, copy], stdin=subprocess.DEVNULL,
                                      stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
            while True:
                try:
                    opened.wait(1)
                    ended = True
                except subprocess.TimeoutExpired:
                    ended = False
                if self.installed() - before:
                    self.state = "done"  # the installer may still ask about the file
                    opened.wait()
                    return
                if ended:
                    self.detail, self.state = "macOS did not install the app", "failed"
                    return
        except OSError as e:
            self.detail, self.state = str(e), "failed"
        finally:
            shutil.rmtree(self._tmp, ignore_errors=True)

    def cancel(self):
        """The installer has its own window with a button for that."""
