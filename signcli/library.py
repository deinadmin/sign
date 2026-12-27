"""Looks into and copies from another library folder, used by the setup of the Mac app."""
import glob
import os
import shutil

from . import certs
from .paths import CERTS, DOWNLOADS, LIBRARY, SIGNED, TWEAKS


def _apps(root):
    return sorted(glob.glob(os.path.join(glob.escape(root), "signed", "*.ipa")))


def _imported(root):
    return sorted(p for p in glob.glob(os.path.join(glob.escape(root), "downloads", "*")) if p.lower().endswith((".ipa", ".tipa")))


def _tweaks(root):
    folder = os.path.join(root, "tweaks")
    return [os.path.join(folder, n) for n in sorted(os.listdir(folder)) if not n.startswith(".")] \
        if os.path.isdir(folder) else []


def inspect(root):
    keys = [p for p in certs._files(root) if p.lower().endswith((".p12", ".pfx"))]
    return {"certificates": len(keys), "tweaks": len(_tweaks(root)), "apps": len(_apps(root)) + len(_imported(root))}


def adopt(root):
    """Copy everything from another library. Existing files and the originals stay as they are."""
    if os.path.realpath(root) == os.path.realpath(LIBRARY):
        return
    for folder in sorted({os.path.dirname(p) for p in certs._files(root)}):
        rel = os.path.relpath(folder, root)
        rel = os.path.relpath(rel, "certs") if rel.split(os.sep)[0] == "certs" else rel
        dest = os.path.normpath(os.path.join(CERTS, rel))
        for name in sorted(os.listdir(folder)):  # .txt files may hold the password
            if name.lower().endswith((".p12", ".pfx", ".mobileprovision", ".txt")) and not name.startswith("._"):
                _copy(os.path.join(folder, name), dest, 0o600)
    for path in _tweaks(root):
        _copy(path, TWEAKS)
    for path in _apps(root):
        _copy(path, SIGNED)
    store = os.path.join(root, "downloads", ".store.json")  # which of them came from the store
    for path in _imported(root) + ([store] if os.path.isfile(store) else []):
        _copy(path, DOWNLOADS)
    for name in ("state.json", "sources.json"):  # sources.json belongs to the store of the Mac app
        source, target = os.path.join(root, name), os.path.join(LIBRARY, name)
        if os.path.isfile(source) and not os.path.exists(target):
            shutil.copy2(source, target)


def _copy(path, folder, mode=None):
    os.makedirs(folder, exist_ok=True)
    dest = os.path.join(folder, os.path.basename(path))
    if os.path.lexists(dest):
        return
    if os.path.isdir(path):
        shutil.copytree(path, dest, symlinks=True)
    else:
        partial = dest + ".partial"  # an interrupted copy must not look finished
        shutil.copy2(path, partial)
        if mode:
            os.chmod(partial, mode)
        os.rename(partial, dest)
