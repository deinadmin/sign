"""The library folder: where it is, and copying one into another."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class Library(unittest.TestCase):
    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)

    def run_core(self, code, root=ROOT, **env):
        env = dict({k: v for k, v in os.environ.items() if k != "SIGN_LIBRARY"}, **env)
        r = subprocess.run([sys.executable, "-B", "-c", code], cwd=root, env=env, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout.strip()

    def write(self, *path):
        full = os.path.join(self.tmp, *path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w") as f:
            f.write(path[-1])
        return full

    def test_location(self):
        show = "from signcli.paths import LIBRARY; print(LIBRARY)"
        self.assertEqual(self.run_core(show), ROOT)
        self.assertEqual(self.run_core(show, SIGN_LIBRARY="/x"), "/x")
        app = os.path.join(self.tmp, "Sign.app", "Contents", "Resources")
        os.makedirs(os.path.join(app, "signcli"))
        for name in ("__init__.py", "paths.py"):
            shutil.copy(os.path.join(ROOT, "signcli", name), os.path.join(app, "signcli"))
        support = os.path.join(self.tmp, "Library", "Application Support", "Sign")
        self.assertEqual(self.run_core(show, app, HOME=self.tmp), support)
        with open(self.write("Library", "Application Support", "Sign", "location"), "w") as f:
            f.write("/Volumes/My Disk/Sign\n")
        self.assertEqual(self.run_core(show, app, HOME=self.tmp), "/Volumes/My Disk/Sign")

    def test_adopt(self):
        for path in (("certs", "a", "a.p12"), ("certs", "a", "password.txt"), ("certs", "b.p12"), ("other", "c.p12"),
                     ("other", "c.mobileprovision"), ("signed", "App 1.0.ipa"), ("tweaks", "T.dylib"),
                     ("downloads", "Raw.ipa"), ("downloads", ".store.json"), ("downloads", "Raw.ipa.partial"),
                     ("tweaks", ".DS_Store"), ("state.json",), ("sources.json",), ("notes.txt",)):
            self.write("old", *path)
        self.write("new", "signed", "App 1.0.ipa")
        kept = os.path.join(self.tmp, "new", "signed", "App 1.0.ipa")
        with open(kept, "w") as f:
            f.write("newer")
        old, new = os.path.join(self.tmp, "old"), os.path.join(self.tmp, "new")
        code = "import json; from signcli import library; print(json.dumps(library.inspect(%r))); library.adopt(%r)" % (old, old)
        counts = json.loads(self.run_core(code, SIGN_LIBRARY=new))
        self.assertEqual(counts, {"certificates": 3, "tweaks": 1, "apps": 2})
        found = sorted(os.path.relpath(os.path.join(d, n), new) for d, _, names in os.walk(new) for n in names)
        self.assertEqual(found, ["certs/a/a.p12", "certs/a/password.txt", "certs/b.p12", "certs/other/c.mobileprovision",
                                 "certs/other/c.p12", "downloads/.store.json", "downloads/Raw.ipa", "signed/App 1.0.ipa", "sources.json", "state.json", "tweaks/T.dylib"])
        self.assertEqual(os.stat(os.path.join(new, "certs", "b.p12")).st_mode & 0o777, 0o600)
        with open(kept) as f:
            self.assertEqual(f.read(), "newer")
        self.assertTrue(os.path.exists(os.path.join(old, "certs", "b.p12")))

    def test_launcher(self):
        link = os.path.join(self.tmp, "sign")
        os.symlink(os.path.join(ROOT, "bin", "sign"), link)
        with open(os.path.join(self.tmp, "json.py"), "w") as f:
            f.write("raise SystemExit('wrong json')")  # files in the current folder must not be imported
        r = subprocess.run([link, "--help"], cwd=self.tmp, capture_output=True, text=True)
        self.assertEqual((r.returncode, r.stderr), (0, ""))
        self.assertIn("re-sign IPA files", r.stdout)


if __name__ == "__main__":
    unittest.main()
