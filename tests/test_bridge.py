"""The JSON-lines interface that the Mac app uses."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tests"))
from test_core import make_ipa  # noqa: E402


class Bridge(unittest.TestCase):
    def setUp(self):
        self.start()

    def start(self, **env):
        self.p = subprocess.Popen([sys.executable, "-B", "-m", "signcli.bridge"], cwd=ROOT, text=True, env=dict(os.environ, **env),
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.addCleanup(self.p.stdout.close)

    def ask(self, method, **params):
        self.p.stdin.write(json.dumps({"id": 1, "method": method, "params": params}) + "\n")
        self.p.stdin.flush()
        while True:
            msg = json.loads(self.p.stdout.readline())
            if msg.get("id") == 1:
                return msg

    def test_mac(self):
        mac = self.ask("mac.info")["result"]
        if mac:  # Intel Macs cannot run iOS apps
            self.assertRegex(mac["id"], r"^[0-9A-F]{8}-[0-9A-F]{16}$")
            self.assertEqual(mac["name"], "This Mac")
            self.assertTrue(mac["model"] and mac["type"].startswith("Mac") and mac["os"])

    def test_protocol(self):
        self.assertIn("identities", self.ask("certs.list")["result"])
        self.assertIn("items", self.ask("tweaks.list")["result"])
        self.assertEqual(self.ask("ipa.open", path="/etc/hosts")["error"], "This is not an IPA file.")
        self.assertEqual(self.ask("install.link")["error"], "No app is open.")
        self.assertIn("error", self.ask("nope"))
        self.assertIn("error", self.ask("tweaks.delete", path="/etc/hosts"))
        self.assertIn("error", self.ask("signed.delete", path="/etc/hosts"))
        self.p.stdin.close()
        self.assertEqual(self.p.wait(5), 0)

    def test_save_without_signing(self):
        self.p.stdin.close()
        self.p.wait(5)
        tmp = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        os.makedirs(os.path.join(tmp, ".Trash"))
        ipa = make_ipa(tmp)
        self.start(SIGN_LIBRARY=os.path.join(tmp, "library"), HOME=tmp)  # another Trash, too
        self.assertEqual(self.ask("ipa.contents", path=ipa)["result"]["plugins"], ["PlugIns/Share.appex"])
        self.assertIn("error", self.ask("ipa.sign", path=ipa, options={}))
        self.assertIn("error", self.ask("ipa.sign", path=ipa, options={"signature": "magic"}))
        self.assertEqual(self.ask("update.install", path=ipa, options={"signature": "none"}, identity="", udid="X")["error"],
                         "This device is not in the profile.")
        done = self.ask("ipa.sign", path=ipa, options={
            "signature": "none", "remove_original": True, "mark": {"id": "com.demo.app", "slot": 49}})["result"]
        self.assertEqual(done["mark"], {"id": "com.demo.app", "slot": 49})
        self.assertEqual((done["installable"], done["originalRemoved"]), (False, True))
        self.assertFalse(os.path.exists(ipa))
        self.assertTrue(os.path.exists(os.path.join(tmp, ".Trash", "Demo.ipa")))
        self.assertEqual([i["installable"] for i in self.ask("signed.list")["result"]["items"]], [False])
        self.assertIn("error", self.ask("signed.open", path=done["path"]))
        self.p.stdin.close()
        self.assertEqual(self.p.wait(5), 0)

    def test_import(self):
        self.p.stdin.close()
        self.p.wait(5)
        tmp = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        os.makedirs(os.path.join(tmp, ".Trash"))
        ipa, downloads = make_ipa(tmp), os.path.join(tmp, "library", "downloads")
        self.start(SIGN_LIBRARY=os.path.join(tmp, "library"), HOME=tmp)
        self.assertEqual(self.ask("imported.list")["result"]["items"], [])
        self.assertIn("error", self.ask("imported.add", path="/etc/hosts"))
        broken = os.path.join(tmp, "Broken.ipa")
        with open(broken, "w") as f:
            f.write("no zip")
        self.assertIn("error", self.ask("imported.add", path=broken))
        first = self.ask("imported.add", path=ipa)["result"]
        self.assertEqual(first, os.path.join(downloads, "Demo.ipa"))
        self.assertTrue(os.path.exists(ipa))
        self.assertEqual(self.ask("imported.add", path=ipa)["result"], first)  # the same app again
        self.assertEqual(self.ask("imported.add", path=first)["result"], first)
        with open(ipa, "ab") as f:
            f.write(b"\0")  # another file with the same name replaces nothing
        self.assertEqual(self.ask("imported.add", path=ipa)["result"], os.path.join(downloads, "Demo-2.ipa"))
        self.assertEqual(sorted(os.listdir(downloads)), ["Demo-2.ipa", "Demo.ipa"])
        self.assertEqual({i["name"] for i in self.ask("imported.list")["result"]["items"]}, {"Demo"})
        self.assertIn("error", self.ask("imported.delete", path=ipa))
        self.assertIsNone(self.ask("imported.delete", path=first)["result"])
        self.assertEqual(len(self.ask("imported.list")["result"]["items"]), 1)
        self.assertTrue(os.path.exists(os.path.join(tmp, ".Trash", "Demo.ipa")))
        self.p.stdin.close()
        self.assertEqual(self.p.wait(5), 0)


if __name__ == "__main__":
    unittest.main()
