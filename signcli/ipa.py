"""Inspect, modify and sign IPA files."""
import os
import plistlib
import re
import shutil
import stat
import subprocess
import zipfile

from . import tweaks
from .macho import MachO
from .paths import SIGNED, SignError, tool

ICON_SIZES = (("60x60@2x", 120), ("60x60@3x", 180), ("76x76@2x~ipad", 152), ("83.5x83.5@2x~ipad", 167))


class App:
    """Facts about an IPA, read without unpacking it."""

    def __init__(self, path):
        self.path = path
        try:
            with zipfile.ZipFile(path) as z:
                self._read(z)
        except (zipfile.BadZipFile, OSError, KeyError, plistlib.InvalidFileException) as e:
            raise SignError("Cannot read %s: %s" % (os.path.basename(path), e))

    def _read(self, z):
        names = z.namelist()
        infos = [n for n in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n)]
        if not infos:
            raise SignError("%s contains no app" % os.path.basename(self.path))
        root = infos[0][:-len("Info.plist")]
        self.info = info = plistlib.loads(z.read(infos[0]))
        self.executable = info.get("CFBundleExecutable", "")
        self.name = info.get("CFBundleDisplayName") or info.get("CFBundleName") or self.executable
        self.bundle_id = info.get("CFBundleIdentifier", "")
        self.version = str(info.get("CFBundleShortVersionString") or info.get("CFBundleVersion") or "1.0")
        self.build = str(info.get("CFBundleVersion") or self.version)
        self.min_ios = str(info.get("MinimumOSVersion", ""))
        self.size = os.path.getsize(self.path)
        self.extensions = sorted({m.group(1) for n in names for m in
                                  [re.match(re.escape(root) + r"(?:PlugIns|Extensions)/([^/]+)\.appex/", n)] if m})
        self.has_watch = any(n.startswith((root + "Watch/", root + "com.apple.WatchPlaceholder/")) for n in names)
        with z.open(root + self.executable) as f:
            slices = MachO(data=f.read(1 << 20)).slices if self.executable else []
        self.encrypted = any(s.encrypted for s in slices)
        self.profile = None
        if root + "embedded.mobileprovision" in names:
            self.profile = z.read(root + "embedded.mobileprovision")
        self.icon = self._icon(z, names, root)

    def _icon(self, z, names, root):
        bases = []
        for key in ("CFBundleIcons", "CFBundleIcons~ipad"):
            bases += self.info.get(key, {}).get("CFBundlePrimaryIcon", {}).get("CFBundleIconFiles", [])
        found = [n for n in names if n.lower().endswith(".png") and "/" not in n[len(root):]
                 and any(n[len(root):].startswith(b.replace(".png", "")) for b in bases)]
        return z.read(max(found, key=lambda n: z.getinfo(n).file_size)) if found else None


class Options:
    def __init__(self, app):
        self.name, self.bundle_id = app.name, app.bundle_id
        self.version, self.build, self.min_ios = app.version, app.build, app.min_ios
        self.icon = None
        self.tweaks = []
        self.no_extensions = self.no_watch = False
        self.any_device = True
        self.file_sharing = self.promotion = False


def unpack(path, dest):
    """Extract an untrusted zip. Entries cannot leave dest."""
    root = os.path.realpath(dest)
    links = []
    with zipfile.ZipFile(path) as z:
        for item in z.infolist():
            if not item.filename.startswith("Payload/"):
                continue  # iTunesMetadata.plist & co: purchase data, not needed
            target = os.path.normpath(os.path.join(root, item.filename))
            if not target.startswith(root + os.sep):
                raise SignError("Unsafe path in IPA: " + item.filename)
            mode = item.external_attr >> 16
            if item.is_dir():
                os.makedirs(target, exist_ok=True)
                continue
            os.makedirs(os.path.dirname(target), exist_ok=True)
            if stat.S_ISLNK(mode):
                links.append((target, z.read(item).decode()))
                continue
            with z.open(item) as src, open(target, "wb") as out:
                shutil.copyfileobj(src, out, 1 << 20)
            os.chmod(target, 0o755 if mode & 0o111 else 0o644)
    for target, to in links:  # last, so no file is ever written through a link
        if not os.path.normpath(os.path.join(os.path.dirname(target), to)).startswith(root + os.sep):
            raise SignError("Unsafe link in IPA: " + target)
        os.symlink(to, target)


def find_app(work):
    payload = os.path.join(work, "Payload")
    return os.path.join(payload, next(n for n in sorted(os.listdir(payload)) if n.endswith(".app")))


def _edit_plist(path, fn):
    with open(path, "rb") as f:
        data = plistlib.load(f)
    fn(data)
    with open(path, "wb") as f:
        plistlib.dump(data, f, fmt=plistlib.FMT_BINARY)


def _rename(app, name):
    def edit(d):
        d["CFBundleDisplayName"] = d["CFBundleName"] = name
    _edit_plist(os.path.join(app, "Info.plist"), edit)
    for entry in os.listdir(app):  # translated names would win over Info.plist
        path = os.path.join(app, entry, "InfoPlist.strings")
        if not entry.endswith(".lproj") or not os.path.isfile(path):
            continue
        r = subprocess.run(["plutil", "-convert", "xml1", "-o", "-", path], capture_output=True)
        if r.returncode:
            continue
        d = plistlib.loads(r.stdout)
        if "CFBundleDisplayName" in d or "CFBundleName" in d:
            d.pop("CFBundleDisplayName", None)
            d.pop("CFBundleName", None)
            with open(path, "wb") as f:
                plistlib.dump(d, f, fmt=plistlib.FMT_BINARY)


def _change_id(app, old, new):
    def swap(value):
        if isinstance(value, str) and (value == old or value.startswith(old + ".")):
            return new + value[len(old):]
        return value

    def edit(d):
        for key in ("CFBundleIdentifier", "WKCompanionAppBundleIdentifier"):
            if key in d:
                d[key] = swap(d[key])
        attrs = d.get("NSExtension", {}).get("NSExtensionAttributes", {})
        if "WKAppBundleIdentifier" in attrs:
            attrs["WKAppBundleIdentifier"] = swap(attrs["WKAppBundleIdentifier"])

    for folder, _, names in os.walk(app):
        if folder.endswith((".app", ".appex")) and "Info.plist" in names:
            _edit_plist(os.path.join(folder, "Info.plist"), edit)


def _set_icon(app, image):
    for name, px in ICON_SIZES:
        r = subprocess.run(["sips", "-s", "format", "png", "-z", str(px), str(px), image,
                            "--out", os.path.join(app, "SignIcon%s.png" % name)], capture_output=True)
        if r.returncode:
            raise SignError("Cannot use this image as an icon")

    def edit(d):
        for key, files in (("CFBundleIcons", ["SignIcon60x60"]),
                           ("CFBundleIcons~ipad", ["SignIcon60x60", "SignIcon76x76", "SignIcon83.5x83.5"])):
            d.setdefault(key, {})["CFBundlePrimaryIcon"] = {"CFBundleIconFiles": files}
        d.pop("CFBundleIconName", None)
    _edit_plist(os.path.join(app, "Info.plist"), edit)


def modify(app, source, opt, tmp):
    """Apply all options to an unpacked app. Returns warnings."""
    for name in (["PlugIns", "Extensions"] if opt.no_extensions else []) + \
                (["Watch", "com.apple.WatchPlaceholder"] if opt.no_watch else []) + ["SC_Info"]:
        shutil.rmtree(os.path.join(app, name), ignore_errors=True)
    if opt.name != source.name:
        _rename(app, opt.name)
    if opt.bundle_id != source.bundle_id:
        _change_id(app, source.bundle_id, opt.bundle_id)

    def edit(d):
        if opt.version != source.version:
            d["CFBundleShortVersionString"] = opt.version
        if opt.build != source.build:
            d["CFBundleVersion"] = opt.build
        if opt.min_ios != source.min_ios:
            d["MinimumOSVersion"] = opt.min_ios
        if opt.any_device:
            d.pop("UISupportedDevices", None)
        if opt.file_sharing:
            d["UIFileSharingEnabled"] = d["LSSupportsOpeningDocumentsInPlace"] = True
        if opt.promotion:
            d["CADisableMinimumFrameDurationOnPhone"] = True
    _edit_plist(os.path.join(app, "Info.plist"), edit)
    if opt.icon:
        _set_icon(app, opt.icon)
    return tweaks.inject(app, source.executable, opt.tweaks, tmp) if opt.tweaks else []


def _entitlements(profile, bundle_id):
    """Wildcard profiles need the real app ID filled in; others work as is."""
    if not profile.app_id.endswith(".*"):
        return None
    ent = dict(profile.entitlements)
    ent["application-identifier"] = profile.app_id[:-1] + bundle_id
    return ent


def sign(app, identity, bundle_id, output, tmp):
    keys = os.path.join(tmp, "keys")
    os.makedirs(keys, mode=0o700)
    try:
        key, cert = identity.key.export_pem(keys)
        cmd = [tool("zsign"), "-f", "-z", "1", "-k", key, "-c", cert, "-m", identity.profile.path, "-o", output]
        ent = _entitlements(identity.profile, bundle_id)
        if ent:
            path = os.path.join(tmp, "entitlements.plist")
            with open(path, "wb") as f:
                plistlib.dump(ent, f)
            cmd += ["-e", path]
        r = subprocess.run(cmd + [app], capture_output=True, text=True, errors="replace", cwd=tmp)
    finally:
        shutil.rmtree(keys, ignore_errors=True)
    if r.returncode or not os.path.isfile(output):
        lines = [re.sub(r"\x1b\[[0-9;]*m", "", l) for l in (r.stdout + r.stderr).splitlines() if l.strip()]
        errors = [l for l in lines if re.search(r"can't|fail|invalid|error|not ", l, re.I)] or lines[-3:]
        raise SignError("zsign failed: " + " ".join(errors)[:400])


def output_path(name, version):
    os.makedirs(SIGNED, exist_ok=True)
    safe = re.sub(r"[^\w.\- ]+", "_", "%s %s" % (name, version)).strip(". ") or "app"
    return os.path.join(SIGNED, safe + ".ipa")
