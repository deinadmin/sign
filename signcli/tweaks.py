"""Tweak library and injection (.dylib, .deb, .framework, .bundle)."""
import glob
import os
import plistlib
import shutil
import subprocess

from .macho import ID, MachO, is_macho
from .paths import FRAMEWORKS, TWEAKS, SignError

KINDS = (".dylib", ".deb", ".framework", ".bundle")
# Jailbreak hooking libraries that CydiaSubstrate.framework (ElleKit) replaces.
SUBSTRATE = {"cydiasubstrate", "libsubstrate.dylib", "libellekit.dylib", "ellekit", "libhooker.dylib",
             "libsubstitute.dylib", "substitute", "libsubstitute.0.dylib"}
BUNDLED = ("CydiaSubstrate", "Orion", "Cephei", "CepheiUI", "CepheiPrefs")


def library():
    if not os.path.isdir(TWEAKS):
        return []
    return [os.path.join(TWEAKS, n) for n in sorted(os.listdir(TWEAKS), key=str.lower)
            if n.lower().endswith(KINDS)]


def add(path):
    path = path.rstrip("/")
    if not path.lower().endswith(KINDS):
        raise SignError("Supported: " + ", ".join(KINDS))
    if not os.path.exists(path):
        raise SignError("File not found: " + path)
    if path.lower().endswith(".dylib") and not is_macho(path):
        raise SignError("Not a valid dylib: " + os.path.basename(path))
    os.makedirs(TWEAKS, exist_ok=True)
    dest = os.path.join(TWEAKS, os.path.basename(path))
    if os.path.exists(dest):
        if os.path.samefile(path, dest):
            return dest
        raise SignError("A tweak named %s already exists" % os.path.basename(path))
    if os.path.isdir(path):
        shutil.copytree(path, dest, symlinks=True)
    else:
        shutil.copy2(path, dest)
    return dest


def size(path):
    if os.path.isfile(path):
        return os.path.getsize(path)
    return sum(os.path.getsize(os.path.join(d, f)) for d, _, fs in os.walk(path) for f in fs
               if not os.path.islink(os.path.join(d, f)))


class Parts:
    """What a selection of tweaks contributes to the app."""

    def __init__(self):
        self.inject = []      # dylibs that get a load command
        self.dylibs = []      # dylibs that are only copied (dependencies)
        self.frameworks = []
        self.bundles = []
        self.inject_frameworks = []


def _unpack_deb(path, dest):
    outer, inner = os.path.join(dest, "ar"), os.path.join(dest, "data")
    os.makedirs(outer)
    os.makedirs(inner)
    # bsdtar reads the ar container and every compression used in .deb files,
    # and refuses absolute paths and "..".
    if subprocess.run(["/usr/bin/tar", "-xf", path, "-C", outer], capture_output=True).returncode:
        raise SignError("Cannot open " + os.path.basename(path))
    data = [n for n in os.listdir(outer) if n.startswith("data.tar")]
    if not data:
        raise SignError("No content in " + os.path.basename(path))
    r = subprocess.run(["/usr/bin/tar", "-xf", os.path.join(outer, data[0]), "-C", inner],
                       capture_output=True, text=True)
    if r.returncode and not any(os.scandir(inner)):
        raise SignError("Cannot unpack %s: %s" % (os.path.basename(path), r.stderr.strip()[-200:]))
    return inner


def collect(paths, tmp):
    parts = Parts()
    for i, path in enumerate(paths):
        ext = os.path.splitext(path)[1].lower()
        if ext == ".dylib":
            parts.inject.append(path)
        elif ext == ".framework":
            parts.frameworks.append(path)
            parts.inject_frameworks.append(os.path.basename(path)[:-10])
        elif ext == ".bundle":
            parts.bundles.append(path)
        elif ext == ".deb":
            root = _unpack_deb(path, os.path.join(tmp, "deb%d" % i))
            before = len(parts.inject)
            for folder, dirs, names in os.walk(root):
                for d in list(dirs):
                    full = os.path.join(folder, d)
                    if os.path.islink(full) or d in ("PreferenceBundles", "PreferenceLoader", "DEBIAN"):
                        dirs.remove(d)
                    elif d.endswith(".framework"):
                        parts.frameworks.append(full)
                        dirs.remove(d)
                    elif d.endswith(".bundle"):
                        parts.bundles.append(full)
                        dirs.remove(d)
                for n in names:
                    full = os.path.join(folder, n)
                    if n.endswith(".dylib") and not os.path.islink(full) and is_macho(full):
                        tweak = os.path.basename(folder) in ("DynamicLibraries", "TweakInject")
                        (parts.inject if tweak else parts.dylibs).append(full)
            if len(parts.inject) == before and not parts.frameworks:
                raise SignError("%s contains no tweak dylib" % os.path.basename(path))
    return parts


def _framework_binary(folder):
    return os.path.join(folder, os.path.basename(folder)[:-10])


def _copy(src, dest):
    if os.path.isdir(dest) and not os.path.islink(dest):
        shutil.rmtree(dest)
    if os.path.isdir(src):
        # Links could point outside the app, and iOS does not need them here.
        shutil.copytree(src, dest, symlinks=True,
                        ignore=lambda d, ns: [n for n in ns if os.path.islink(os.path.join(d, n))])
    else:
        shutil.copy2(src, dest)


def _extensions(app):
    """Executables of the app extensions."""
    for path in sorted(glob.glob(os.path.join(glob.escape(app), "PlugIns", "*.appex")) +
                       glob.glob(os.path.join(glob.escape(app), "Extensions", "*.appex"))):
        try:
            with open(os.path.join(path, "Info.plist"), "rb") as f:
                binary = os.path.join(path, plistlib.load(f)["CFBundleExecutable"])
        except (OSError, KeyError, plistlib.InvalidFileException):
            continue
        if is_macho(binary):
            yield binary


def _load(binary, up, folders, refs):
    """Load dylibs at launch. `up` leads from the folder of the binary to the app."""
    main = MachO(binary)
    for s in main.slices:
        for folder in folders:
            s.add_rpath("@executable_path" + up + folder)
        for ref in refs:
            if os.path.basename(ref) not in [os.path.basename(d) for d in s.dylibs]:
                s.add_weak(ref.replace("@executable_path", "@executable_path" + up))
    main.save()


def inject(app, executable, paths, tmp, style="@rpath", folder="Frameworks", extensions=False, ellekit=False):
    """Copy tweaks into the app and load them at launch. Returns warnings.

    style: how load commands start, @rpath or @executable_path
    folder: where dylibs go, "Frameworks" or "" for the app itself. Frameworks always go to Frameworks.
    extensions: also load them in app extensions
    ellekit: replace the CydiaSubstrate.framework of the app, even without tweaks
    """
    parts = collect(paths, tmp)
    fw = os.path.join(app, "Frameworks")
    place = os.path.join(app, folder) if folder else app
    os.makedirs(fw, exist_ok=True)
    todo, load = [], []

    def ref_to(name, home):
        return "@rpath/" + name if style == "@rpath" else \
            "@executable_path/" + os.path.relpath(os.path.join(home, name), app)

    for src in parts.dylibs + parts.inject:
        dest = os.path.join(place, os.path.basename(src))
        _copy(src, dest)
        todo.append(dest)
        if src in parts.inject:
            load.append(ref_to(os.path.basename(src), place))
    for src in parts.frameworks:
        dest = os.path.join(fw, os.path.basename(src))
        _copy(src, dest)
        if is_macho(_framework_binary(dest)):
            todo.append(_framework_binary(dest))
    for name in parts.inject_frameworks:
        load.append(ref_to("%s.framework/%s" % (name, name), fw))
    for src in parts.bundles:
        _copy(src, os.path.join(app, os.path.basename(src)))

    warnings, seen, copied = [], set(), set(todo)

    def need_bundled(name):
        dest = os.path.join(fw, name + ".framework")
        if not os.path.exists(dest):
            _copy(os.path.join(FRAMEWORKS, name + ".framework"), dest)
            todo.append(_framework_binary(dest))
        return "@rpath/%s.framework/%s" % (name, name)

    substrate = os.path.join(fw, "CydiaSubstrate.framework")
    if ellekit and os.path.isdir(substrate):
        shutil.rmtree(substrate)
        need_bundled("CydiaSubstrate")

    while todo:
        path = todo.pop()
        if path in seen:
            continue
        seen.add(path)
        binary, me = MachO(path), os.path.basename(path)
        if not any(s.is_arm64 for s in binary.slices):
            warnings.append("%s has no arm64 code and will not load" % me)

        def resolve(cmd, ref):
            base = os.path.basename(ref)
            if cmd == ID:
                return "@rpath/" + os.path.relpath(path, fw if path.startswith(fw + os.sep) else place)
            if base.lower() in SUBSTRATE:
                return need_bundled("CydiaSubstrate")
            if os.path.isfile(os.path.join(fw, base)) or os.path.join(place, base) in copied:
                return "@rpath/" + base
            if os.path.isfile(os.path.join(fw, base + ".framework", base)):
                return "@rpath/%s.framework/%s" % (base, base)
            if base in BUNDLED:
                return need_bundled(base)
            if ref.startswith(("/System/", "/usr/lib/")) or base.startswith("libswift"):
                return None
            inside = ref.replace("@executable_path", app).replace("@loader_path", os.path.dirname(path))
            if ref.startswith("@") and os.path.exists(inside):
                return None
            text = "%s needs %s, which is not included" % (me, base)
            if text not in warnings:
                warnings.append(text)
            return None

        for s in binary.slices:
            s.rename(resolve)
        binary.save()

    if load:
        folders = ["/Frameworks"] + ([] if folder else [""])
        _load(os.path.join(app, executable), "", folders, load)
        for binary in _extensions(app) if extensions else ():
            try:
                _load(binary, "/../..", folders, load)
            except SignError as e:
                warnings.append("The tweaks are not in the extension %s: %s" % (os.path.basename(binary), e))
    return warnings
