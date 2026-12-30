"""Inspect, modify and sign IPA files."""
import os
import plistlib
import re
import shutil
import stat
import subprocess
import zipfile
from xml.parsers.expat import ExpatError

from . import tweaks
from .macho import LOAD, REMOVED, UPWARD, MachO, _lc_string
from .paths import SIGNED, SignError, tool

CHOICES = {"appearance": ("", "Light", "Dark"), "liquid_glass": ("", "on", "off"),
           "signature": ("certificate", "adhoc", "none"),
           "inject_path": ("@rpath", "@executable_path"), "inject_folder": ("Frameworks", "")}
# What Sign knows about an app it signed, to find updates later. AppMark in sync/Sources/SignSync/Installed.swift is the same.
MARK = "SignMark"
MARK_KEYS = {"id": str, "name": str, "version": str, "source": str, "team": str, "slot": int}
MARK_SCHEME = "signapp-%02d"  # the iPhone app asks iOS whether an app with this URL scheme is installed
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
        self.root = root = infos[0][:-len("Info.plist")]
        self.info = info = plistlib.loads(z.read(infos[0]))
        self.executable = info.get("CFBundleExecutable", "")
        self.name = info.get("CFBundleDisplayName") or info.get("CFBundleName") or self.executable
        self.bundle_id = info.get("CFBundleIdentifier", "")
        self.version = str(info.get("CFBundleShortVersionString") or info.get("CFBundleVersion") or "1.0")
        self.build = str(info.get("CFBundleVersion") or self.version)
        self.min_ios = str(info.get("MinimumOSVersion", ""))
        mark = info.get(MARK)
        self.mark = {k: v for k, v in mark.items() if type(v) is MARK_KEYS.get(k)} if isinstance(mark, dict) else None
        self.size = os.path.getsize(self.path)
        self.extensions = sorted({m.group(1) for n in names for m in
                                  [re.match(re.escape(root) + r"(?:PlugIns|Extensions)/([^/]+)\.appex/", n)] if m})
        self.has_watch = any(n.startswith((root + "Watch/", root + "com.apple.WatchPlaceholder/")) for n in names)
        with z.open(root + self.executable) as f:
            slices = MachO(data=f.read(1 << 20)).slices if self.executable else []
        self.encrypted = any(s.encrypted for s in slices)
        self.dylibs = next((s for s in slices if s.is_arm64), slices[0]).dylibs if slices else []
        self.sealed = root + "_CodeSignature/CodeResources" in names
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


    def contents(self):
        """What can be removed from the app, and the other icons it comes with."""
        with zipfile.ZipFile(self.path) as z:
            names = {n[len(self.root):]: n for n in z.namelist() if n.startswith(self.root)}
            inside = {f: sorted({"/".join(n.split("/")[:2]) for n in names if n.startswith(f + "/") and n != f + "/"},
                                key=str.lower) for f in ("Frameworks", "PlugIns", "Extensions")}
            icons = []
            for name, icon in sorted(self.info.get("CFBundleIcons", {}).get("CFBundleAlternateIcons", {}).items()):
                bases = "|".join(re.escape(re.sub(r"\.png$", "", f)) for f in icon.get("CFBundleIconFiles", []))
                files = [n for n in names if re.fullmatch(r"(%s)(@\dx)?(~\w+)?\.png" % bases, n)] if bases else []
                if files:
                    best = max(files, key=lambda n: z.getinfo(names[n]).file_size)
                    icons.append({"name": name, "file": best, "data": z.read(names[best])})
        own = [d for d in self.dylibs if d.startswith("@") and not d.endswith(REMOVED)]
        return {"dylibs": own, "systemDylibs": sum(not d.startswith("@") for d in self.dylibs),
                "frameworks": inside["Frameworks"], "plugins": inside["PlugIns"] + inside["Extensions"], "icons": icons}

    @property
    def installable(self):
        """False if it was saved without a signature, or signed without a certificate."""
        if self.profile or not self.sealed:
            return bool(self.profile)
        with zipfile.ZipFile(self.path) as z:
            data = z.read(self.root + self.executable)
        return any(s.certified(data) for s in MachO(data=data).slices)


class Options:
    def __init__(self, app):
        self.name, self.bundle_id = app.name, app.bundle_id
        self.version, self.build, self.min_ios = app.version, app.build, app.min_ios
        self.icon = None
        self.tweaks = []
        self.no_extensions = self.no_watch = False
        self.any_device = True
        self.file_sharing = self.promotion = False
        self.icon_file = None         # one of the icons in the app, instead of `icon`
        self.appearance = ""          # "Light" or "Dark"
        self.document_browser = self.game_mode = self.fullscreen = self.no_url_schemes = False
        self.liquid_glass = ""        # "on" or "off"
        self.remove_dylibs = []       # load commands of the main executable
        self.remove_files = []        # paths inside the app
        self.ellekit = False
        self.inject_path, self.inject_folder, self.inject_extensions = "@rpath", "Frameworks", False
        self.signature = "certificate"  # "adhoc", or "none" to only save the changes
        self.no_profile = False
        self.entitlements = None
        self.remove_original = False  # only the Mac app does this
        self.mark = None              # what the Mac app knows about it, see MARK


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


def _inside(app, path):
    full = os.path.normpath(os.path.join(app, path))
    if not full.startswith(app + os.sep):
        raise SignError("Not a file in the app: " + path)
    return full


def _delete(path):
    if os.path.isdir(path) and not os.path.islink(path):
        shutil.rmtree(path)
    elif os.path.lexists(path):
        os.remove(path)


def _edit_executable(app, source, opt):
    """Returns warnings about removed files that the app still needs."""
    main = MachO(os.path.join(app, source.executable))
    for s in main.slices:
        s.unlink(opt.remove_dylibs)
        if opt.liquid_glass == "on":
            s.raise_sdk(26)
    main.save()
    gone = {os.path.basename(f) for f in opt.remove_files}
    refs = [_lc_string(d, 8) for s in main.slices for cmd, d in s.cmds if cmd in (LOAD, UPWARD)]
    needed = {n for ref in refs if ref.startswith("@") for n in ref.split("/") if n in gone}
    return ["The app still loads %s, which you removed" % n for n in sorted(needed)]


def _strip(app):
    """Remove signatures and profiles."""
    for folder, dirs, names in os.walk(app):
        if "_CodeSignature" in dirs:
            dirs.remove("_CodeSignature")
            _delete(os.path.join(folder, "_CodeSignature"))
        if "embedded.mobileprovision" in names:
            os.remove(os.path.join(folder, "embedded.mobileprovision"))


def _mark(info, mark):
    """Write what Sign knows about an app into its Info.plist, with the URL scheme that shows whether it is installed."""
    info[MARK] = {k: v for k, v in mark.items() if type(v) is MARK_KEYS.get(k)}
    types = [t for t in info.get("CFBundleURLTypes", []) if t.get("CFBundleURLName") != MARK]
    if "slot" in info[MARK]:
        types.append({"CFBundleURLName": MARK, "CFBundleTypeRole": "None", "CFBundleURLSchemes": [MARK_SCHEME % info[MARK]["slot"]]})
    info["CFBundleURLTypes"] = types


def modify(app, source, opt, tmp):
    """Apply all options to an unpacked app. Returns warnings."""
    icon = opt.icon
    if opt.icon_file and not icon:  # copied, because the files of the app may change
        icon = os.path.join(tmp, "icon.png")
        shutil.copyfile(_inside(app, opt.icon_file), icon)
    for name in opt.remove_files:
        _delete(_inside(app, name))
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
        if opt.document_browser:
            d["UISupportsDocumentBrowser"] = True
        if opt.game_mode:
            d["GCSupportsGameMode"] = True
        if opt.fullscreen:
            d["UIRequiresFullScreen"] = True
        if opt.no_url_schemes:
            d.pop("CFBundleURLTypes", None)
        if opt.appearance:
            d["UIUserInterfaceStyle"] = opt.appearance
        if opt.liquid_glass == "on":
            d.pop("UIDesignRequiresCompatibility", None)
        elif opt.liquid_glass == "off":
            d["UIDesignRequiresCompatibility"] = True
        if opt.mark:
            _mark(d, opt.mark)
    _edit_plist(os.path.join(app, "Info.plist"), edit)
    if icon:
        _set_icon(app, icon)
    warnings = []
    if opt.remove_dylibs or opt.remove_files or opt.liquid_glass == "on":
        warnings = _edit_executable(app, source, opt)
    if opt.tweaks or opt.ellekit:
        warnings += tweaks.inject(app, source.executable, opt.tweaks, tmp, opt.inject_path, opt.inject_folder,
                                  opt.inject_extensions, opt.ellekit)
    if opt.signature != "certificate" or opt.no_profile:
        _strip(app)
    return warnings


def _entitlements(profile, bundle_id, custom=None):
    """Wildcard profiles need the real app ID filled in; others work as is."""
    app_id = profile and re.sub(r"\*$", lambda _: bundle_id, profile.app_id)
    if custom:
        try:
            with open(custom, "rb") as f:
                ent = plistlib.load(f)
        except (OSError, ValueError, plistlib.InvalidFileException, ExpatError):
            ent = None
        if not isinstance(ent, dict):
            raise SignError("%s is not a file with entitlements" % os.path.basename(custom))
        if profile:  # without them, iOS refuses the app
            ent.setdefault("application-identifier", app_id)
            if "com.apple.developer.team-identifier" in profile.entitlements:
                ent.setdefault("com.apple.developer.team-identifier",
                               profile.entitlements["com.apple.developer.team-identifier"])
        return ent
    if not profile or app_id == profile.app_id:
        return None
    return dict(profile.entitlements, **{"application-identifier": app_id})


def _embed(app, profile):
    """Put the profile into the extensions as well, like Xcode does. zsign only adds it to the app itself. Without it,
    iOS may not start extensions that need special permissions, such as a VPN."""
    for folder in ("PlugIns", "Extensions"):
        path = os.path.join(app, folder)
        for name in sorted(os.listdir(path)) if os.path.isdir(path) else []:
            if name.endswith(".appex") and os.path.isfile(os.path.join(path, name, "Info.plist")):
                shutil.copyfile(profile, os.path.join(path, name, "embedded.mobileprovision"))


def pack(app, output):
    """Make an IPA without signing it."""
    payload = os.path.dirname(app)
    r = subprocess.run(["/usr/bin/zip", "-qryX1", output, os.path.basename(payload)], cwd=os.path.dirname(payload),
                       capture_output=True, text=True, errors="replace")
    if r.returncode:
        raise SignError("Cannot write the IPA: " + (r.stderr or r.stdout).strip()[-300:])


def sign(app, identity, bundle_id, output, tmp, entitlements=None, no_profile=False):
    """Without an identity, the app is signed ad hoc."""
    keys = os.path.join(tmp, "keys")
    os.makedirs(keys, mode=0o700)
    try:
        cmd = [tool("zsign"), "-f", "-z", "1", "-o", output]
        if identity:
            key, cert = identity.key.export_pem(keys)
            cmd += ["-k", key, "-c", cert, "-m", identity.profile.path] + (["-R"] if no_profile else [])
            if not no_profile:
                _embed(app, identity.profile.path)
        else:
            cmd.append("-a")
        ent = _entitlements(identity and identity.profile, bundle_id, entitlements)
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


def output_path(name, version, note=""):
    os.makedirs(SIGNED, exist_ok=True)
    safe = re.sub(r"[^\w.\- ]+", "_", ("%s %s %s" % (name, version, note)).strip()).strip(". ") or "app"
    return os.path.join(SIGNED, safe + ".ipa")
