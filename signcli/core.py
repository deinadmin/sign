"""What the terminal UI and the Mac app have in common."""
import glob
import os
import re
import shutil

from . import ipa
from .paths import SIGNED, load_state


def build(app, opt, identity, tmp, step):
    work = os.path.join(tmp, "app")
    os.makedirs(work)
    step("Unpacking")
    ipa.unpack(app.path, work)
    folder = ipa.find_app(work)
    step("Applying changes" + (" and tweaks" if opt.tweaks else ""))
    warnings = ipa.modify(folder, app, opt, tmp)
    step("Signing with " + identity.key.name)
    output = ipa.output_path(opt.name, opt.version)
    partial = os.path.join(tmp, "signed.ipa")
    ipa.sign(folder, identity, opt.bundle_id, partial, tmp)
    shutil.move(partial, output)
    return folder, output, warnings


def check_field(attr, value):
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


def recent_ipas(scan=True):
    """Last used IPAs, plus those in the current and the Downloads folder."""
    paths = [p for p in load_state().get("recent", []) if os.path.isfile(p)]
    if not scan:  # the Mac app would trigger a privacy prompt for Downloads
        return paths
    fresh = set(glob.glob("*.[iI][pP][aA]")) | set(glob.glob(os.path.expanduser("~/Downloads/*.[iI][pP][aA]")))
    fresh = sorted(map(os.path.abspath, fresh), key=lambda p: -os.path.getmtime(p))
    return (paths + [p for p in fresh if p not in paths])[:12]


def signed_files():
    return sorted(glob.glob(os.path.join(glob.escape(SIGNED), "*.ipa")), key=lambda p: -os.path.getmtime(p))
