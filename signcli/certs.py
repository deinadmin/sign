"""Finds .p12 keys and provisioning profiles and pairs them up."""
import base64
import glob
import hashlib
import os
import plistlib
import re
import shutil
import subprocess
import zipfile
from datetime import datetime

from .paths import CERTS, LIBRARY, TOOLS, SignError, tool, trash, unique

OPENSSL = "/usr/bin/openssl"  # LibreSSL: also reads old RC2 encrypted .p12 files
SKIP = {"signcli", "tweaks", "signed", "downloads", "tests", "bin", "ios", ".git"}
SERVICE = "sign-cli"


class Profile:
    def __init__(self, path, raw=None):
        self.path = path
        if raw is None:
            with open(path, "rb") as f:
                raw = f.read()
        start, end = raw.find(b"<?xml"), raw.find(b"</plist>")
        if start < 0 or end < 0:
            raise SignError("Not a provisioning profile: " + os.path.basename(path))
        d = plistlib.loads(raw[start:end + 8])
        self.digest = hashlib.sha256(raw).hexdigest()
        self.name = d.get("Name", "?")
        self.team = d.get("TeamName", "?")
        self.team_id = (d.get("TeamIdentifier") or [None])[0]
        self.expires = d["ExpirationDate"]
        self.entitlements = d.get("Entitlements", {})
        self.app_id = self.entitlements.get("application-identifier", "?")
        self.devices = d.get("ProvisionedDevices")
        self.all_devices = bool(d.get("ProvisionsAllDevices"))
        self.ppq = bool(d.get("PPQCheck"))  # Apple checks the bundle IDs of apps signed with it
        self.certs = [hashlib.sha1(bytes(c)).hexdigest() for c in d.get("DeveloperCertificates", [])]

    @property
    def kind(self):
        if self.all_devices:
            return "Enterprise"
        if self.devices is None:
            return "App Store"
        return "Development" if self.entitlements.get("get-task-allow") else "Ad Hoc"

    def allows(self, udid):
        return self.all_devices or udid in (self.devices or [])


class Key:
    """A .p12 file. `password` is None while it is locked."""

    def __init__(self, path):
        self.path = path
        with open(path, "rb") as f:
            self.digest = hashlib.sha256(f.read()).hexdigest()
        self.password = self.sha1 = self.expires = None
        self.name = os.path.basename(path)
        for candidate in self._candidates():
            if self.unlock(candidate):
                break

    def _candidates(self):
        stored = _keychain_get(self.digest)
        if stored is not None:
            yield stored
        folder = os.path.dirname(self.path)
        for name in sorted(os.listdir(folder)):
            full = os.path.join(folder, name)
            if name.lower().endswith(".txt") and os.path.getsize(full) < 65536:
                with open(full, encoding="utf-8", errors="replace") as f:
                    text = f.read()
                for m in re.finditer(r"(?im)\b(?:password|passwort|pass)\b[ \t]*[:=][ \t]*(\S+)", text):
                    yield m.group(1)
                if len(text.split()) == 1:
                    yield text.strip()
        yield ""

    def unlock(self, password):
        pem = _pkcs12(self.path, password, "-nokeys", "-clcerts")
        if not pem:
            return False
        info = subprocess.run([OPENSSL, "x509", "-noout", "-subject", "-enddate", "-fingerprint", "-sha1",
                               "-nameopt", "multiline,utf8,-esc_msb"], input=pem, capture_output=True)
        text = info.stdout.decode("utf-8", "replace")
        sha1 = re.search(r"Fingerprint=([0-9A-F:]+)", text)
        if not sha1:
            return False
        cn = re.search(r"commonName\s*=\s*(.+)", text)
        end = re.search(r"notAfter=(.+?) GMT", text)
        self.sha1 = sha1.group(1).replace(":", "").lower()
        self.name = cn.group(1).strip() if cn else self.name
        self.expires = datetime.strptime(end.group(1), "%b %d %H:%M:%S %Y") if end else None
        self.password = password
        return True

    def remember(self):
        _keychain_set(self.digest, self.password)

    def export_pem(self, folder):
        """Write key.pem/cert.pem for zsign. The caller deletes the folder."""
        out = []
        for name, args in (("key.pem", ("-nocerts", "-nodes")), ("cert.pem", ("-nokeys", "-clcerts"))):
            pem = _pkcs12(self.path, self.password, *args)
            if not pem:
                raise SignError("Could not open " + os.path.basename(self.path))
            path = os.path.join(folder, name)
            with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
                f.write(pem)
            out.append(path)
        return out


class Identity:
    """A key together with a profile that contains its certificate."""

    def __init__(self, key, profile):
        self.key, self.profile = key, profile
        self.expires = min(profile.expires, key.expires or profile.expires)

    @property
    def days(self):
        return (self.expires - datetime.utcnow()).days

    @property
    def problem(self):
        if self.expires < datetime.utcnow():
            return "expired"
        if self.profile.kind == "App Store":
            return "App Store profile, cannot be installed directly"
        return None


class Library:
    def __init__(self):
        keys, profiles = {}, {}
        for path in _files():
            ext = path.lower().rsplit(".", 1)[-1]
            try:
                if ext in ("p12", "pfx"):
                    item = Key(path)
                    keys.setdefault(item.digest, item)
                else:
                    item = Profile(path)
                    profiles.setdefault(item.digest, item)
            except (SignError, OSError, KeyError, ValueError):
                continue
        self.keys, self.profiles = list(keys.values()), list(profiles.values())
        self.pair()

    def pair(self):
        self.identities = [Identity(k, p) for k in self.keys for p in self.profiles
                           if k.sha1 and k.sha1 in p.certs]
        self.identities.sort(key=lambda i: (i.problem is not None, -i.expires.timestamp()))
        self.locked = [k for k in self.keys if k.password is None]
        self.lonely = [k for k in self.keys if k.sha1 and not any(k.sha1 in p.certs for p in self.profiles)]


def _files(root=LIBRARY):
    for folder, dirs, names in os.walk(root):
        if folder == root:
            dirs[:] = [d for d in dirs if d not in SKIP]
        for name in sorted(names):
            if name.lower().endswith((".p12", ".pfx", ".mobileprovision")) and not name.startswith("._"):
                yield os.path.join(folder, name)


def _pkcs12(path, password, *args):
    # The password goes through stdin, so it never shows up in `ps`.
    cmd = [OPENSSL, "pkcs12"]
    if not password.isascii():  # LibreSSL cannot handle umlauts & co, OpenSSL (a zsign dependency) can
        bundled = os.path.join(TOOLS, "openssl")
        brew = [p for p in glob.glob("/opt/homebrew/opt/openssl*/bin/openssl") +
                glob.glob("/usr/local/opt/openssl*/bin/openssl") if os.access(p, os.X_OK)]
        if os.path.exists(bundled):
            cmd = [bundled, "pkcs12", "-provider-path", os.path.join(os.path.dirname(TOOLS), "Frameworks"), "-legacy"]
        elif brew:
            cmd = [sorted(brew)[-1], "pkcs12", "-legacy"]
    r = subprocess.run(cmd + ["-in", path, "-passin", "stdin"] + list(args),
                       input=(password + "\n").encode(), capture_output=True)
    return r.stdout if r.returncode == 0 and b"-----BEGIN" in r.stdout else None


def _keychain_get(account):
    r = subprocess.run(["security", "find-generic-password", "-s", SERVICE, "-a", account, "-w"],
                       capture_output=True, text=True)
    if r.returncode:
        return None
    try:
        return base64.b64decode(r.stdout.strip()).decode()
    except ValueError:
        return None


def _keychain_set(account, password):
    value = base64.b64encode(password.encode()).decode()
    if value:
        subprocess.run(["security", "-i"], capture_output=True, text=True,
                       input='add-generic-password -U -s %s -a %s -w "%s"\n' % (SERVICE, account, value))


def forget(key):
    subprocess.run(["security", "delete-generic-password", "-s", SERVICE, "-a", key.digest], capture_output=True)


def remove(key, profile=None):
    """Move a certificate to the Trash. Keeps a key that other profiles use."""
    others = [i for i in Library().identities if i.key.digest == key.digest]
    if profile:
        trash(profile.path)
    if len(others) <= 1:
        trash(key.path)
        forget(key)


def put(p12, profile, password, name=None):
    """Add a certificate that came from another device. Files that are already here are not written again."""
    lib = Library()
    digests = [hashlib.sha256(data).hexdigest() for data in (p12, profile)]
    if any(i.key.digest == digests[0] and i.profile.digest == digests[1] for i in lib.identities):
        return
    known = {item.digest: item.path for item in lib.keys + lib.profiles}
    label = re.sub(r"[/:\x00-\x1f]", "-", name or "").strip(". ")[:80] or "iPhone"
    dest, files = None, []
    try:
        for data, digest, file in ((p12, digests[0], "certificate.p12"), (profile, digests[1], "profile.mobileprovision")):
            if digest in known:
                files.append(known[digest])
                continue
            if not dest:
                dest = unique(os.path.join(CERTS, label))
                os.makedirs(dest)
            files.append(os.path.join(dest, file))
            with os.fdopen(os.open(files[-1], os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as f:
                f.write(data)
        key, parsed = Key(files[0]), Profile(files[1])
        if key.password is None and not key.unlock(password):
            raise SignError("The password does not fit.")
        if key.sha1 not in parsed.certs:
            raise SignError("The profile belongs to another certificate.")
        key.remember()
    except (SignError, OSError, KeyError, ValueError):
        if dest:
            shutil.rmtree(dest, ignore_errors=True)  # only has what was written here
        raise


def revocation(profile):
    """Ask Apple (OCSP): "valid", "revoked", "expired" or None if unknown."""
    try:
        r = subprocess.run([tool("zsign"), "-C", profile.path], capture_output=True, text=True, timeout=25)
    except (subprocess.TimeoutExpired, SignError):
        return None
    if r.returncode == 1:
        return "revoked"
    if r.returncode == 2:
        return "expired"
    m = re.search(r"OCSP:\s*(\w+)", r.stdout)
    return "valid" if r.returncode == 0 and m and m.group(1).lower() == "valid" else None


def add(path):
    """Copy certificate files from a file, folder or zip into certs/."""
    wanted = (".p12", ".pfx", ".mobileprovision", ".txt")
    found = []
    if os.path.isdir(path):
        for folder, _, names in os.walk(path):
            found += [os.path.join(folder, n) for n in names if n.lower().endswith(wanted)]
    elif path.lower().endswith(".zip"):
        dest = unique(os.path.join(CERTS, os.path.splitext(os.path.basename(path))[0]))
        with zipfile.ZipFile(path) as z:
            names = [n for n in z.namelist() if n.lower().endswith(wanted) and "__MACOSX" not in n]
            if not any(not n.lower().endswith(".txt") for n in names):
                raise SignError("No .p12 or .mobileprovision in this archive")
            for n in names:
                target = os.path.join(dest, *[p for p in n.split("/") if p not in ("", ".", "..")])
                os.makedirs(os.path.dirname(target), exist_ok=True)
                with z.open(n) as src, open(target, "wb") as out:
                    shutil.copyfileobj(src, out)
                os.chmod(target, 0o600)
        return dest
    elif path.lower().endswith(wanted[:3]):
        found = [path]
    if not any(not f.lower().endswith(".txt") for f in found):
        raise SignError("No .p12 or .mobileprovision found there")
    root = path if os.path.isdir(path) else os.path.dirname(path)
    label = os.path.basename(path if os.path.isdir(path) else os.path.splitext(path)[0])
    dest = os.path.join(CERTS, label)
    dest = unique(dest) if os.path.isdir(path) else dest
    for f in found:
        target = os.path.join(dest, os.path.relpath(f, root))
        os.makedirs(os.path.dirname(target), exist_ok=True)
        shutil.copy2(f, unique(target))
    return dest
