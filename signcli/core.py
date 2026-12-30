"""What the terminal UI and the Mac app have in common."""
import filecmp
import glob
import hashlib
import os
import re
import shutil
import subprocess

from . import ipa
from .paths import BASE, DOWNLOADS, SIGNED, SUPPORT, SignError, load_state, unique, workdir


def build(app, opt, identity, tmp, step):
    work = os.path.join(tmp, "app")
    os.makedirs(work)
    step("Unpacking")
    ipa.unpack(app.path, work)
    folder = ipa.find_app(work)
    step("Applying changes" + (" and tweaks" if opt.tweaks else ""))
    warnings = ipa.modify(folder, app, opt, tmp)
    # Apps without a certificate get another name, so they never replace one that can be installed.
    note = {"adhoc": "ad hoc", "none": "unsigned"}.get(opt.signature, "")
    output = ipa.output_path(opt.name, opt.version, note)
    partial = os.path.join(tmp, "signed.ipa")
    if opt.signature == "none":
        step("Saving")
        ipa.pack(folder, partial)
    else:
        signer = identity if opt.signature == "certificate" else None
        step("Signing with " + signer.key.name if signer else "Signing without a certificate")
        ipa.sign(folder, signer, opt.bundle_id, partial, tmp, opt.entitlements, opt.no_profile)
    shutil.move(partial, output)
    return folder, output, warnings


def check_field(attr, value):
    if value not in ipa.CHOICES.get(attr, (value,)):
        return "Unknown value for %s: %s" % (attr, value)
    if attr == "name" and not value:
        return "The name cannot be empty."
    if attr == "bundle_id" and not re.fullmatch(r"[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+", value):
        return "Use letters, numbers, dots and hyphens, like com.example.app."
    if attr in ("version", "build") and not re.fullmatch(r"[0-9A-Za-z][0-9A-Za-z.\-+]*", value):
        return "Use a version like 1.2.3."
    if attr == "min_ios" and value and not re.fullmatch(r"\d+(\.\d+){0,2}", value):
        return "Use a version like 16.0."
    return None


def is_ipa(path):
    return path.lower().endswith((".ipa", ".tipa")) and os.path.isfile(path)


def recent_ipas():
    """Last used IPAs, plus those in the current and the Downloads folder."""
    paths = [p for p in load_state().get("recent", []) if os.path.isfile(p)]
    fresh = set(glob.glob("*.[iI][pP][aA]")) | set(glob.glob(os.path.expanduser("~/Downloads/*.[iI][pP][aA]")))
    fresh = sorted(map(os.path.abspath, fresh), key=lambda p: -os.path.getmtime(p))
    return (paths + [p for p in fresh if p not in paths])[:12]


def signed_files():
    return sorted(glob.glob(os.path.join(glob.escape(SIGNED), "*.ipa")), key=lambda p: -os.path.getmtime(p))


def imported_files():
    """The apps that wait to be signed in the Mac app, newest first."""
    if not os.path.isdir(DOWNLOADS):
        return []
    paths = [os.path.join(DOWNLOADS, n) for n in os.listdir(DOWNLOADS) if not n.startswith(".")]
    return sorted(filter(is_ipa, paths), key=lambda p: -os.path.getmtime(p))


def import_ipa(path):
    """Copy an app into the library and return the path there. The original stays, and nothing is ever replaced."""
    if not is_ipa(path):
        raise SignError("This is not an IPA file.")
    folder = os.path.realpath(os.path.dirname(path))
    if folder in (os.path.realpath(DOWNLOADS), os.path.realpath(SIGNED)):
        return path
    ipa.App(path)  # fails if there is no app inside
    for known in imported_files():
        if os.path.getsize(known) == os.path.getsize(path) and filecmp.cmp(known, path, shallow=False):
            os.utime(known)  # to the top of the list
            return known
    os.makedirs(DOWNLOADS, exist_ok=True)
    target = unique(os.path.join(DOWNLOADS, os.path.basename(path).lstrip(".")))
    partial = target + ".partial"  # an interrupted copy must not look finished
    try:
        # -c makes a clone that needs no space, if the file is on the same disk.
        r = subprocess.run(["/bin/cp", "-c", path, partial], capture_output=True, text=True)
        if r.returncode:
            raise SignError("The app could not be copied into the library: " + r.stderr.strip())
        os.utime(partial)
        os.rename(partial, target)
    finally:
        if os.path.exists(partial):
            os.remove(partial)
    return target


def companion_source():
    """Path of the iPhone app that comes with Sign, without a signature. None if this copy has none."""
    return next((p for p in (os.path.join(BASE, "Sign.ipa"), os.path.join(BASE, "ios", "build", "Sign.ipa")) if os.path.isfile(p)), None)


def companion(identity):
    """Path of the iPhone app that comes with Sign, signed with `identity`. Kept until one of them changes."""
    source = companion_source()
    if not source:
        raise SignError("This copy of Sign does not include the iPhone app. Build it with `make ios`.")
    with open(source, "rb") as f:
        # The number changes whenever `ipa.sign` does something new.
        name = hashlib.sha256(f.read() + (identity.key.digest + identity.profile.digest + "2").encode()).hexdigest()[:24] + ".ipa"
    folder = os.path.join(SUPPORT, "companion")
    output = os.path.join(folder, name)
    if not os.path.isfile(output):
        tmp = workdir()
        try:
            work = os.path.join(tmp, "app")
            os.makedirs(work)
            ipa.unpack(source, work)
            partial = os.path.join(tmp, "signed.ipa")
            ipa.sign(ipa.find_app(work), identity, ipa.App(source).bundle_id, partial, tmp)
            shutil.rmtree(folder, ignore_errors=True)  # older versions
            os.makedirs(folder)
            shutil.move(partial, output)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
    return output
