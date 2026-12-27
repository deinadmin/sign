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
        done = self.ask("ipa.sign", path=ipa, options={"signature": "none", "remove_original": True})["result"]
        self.assertEqual((done["installable"], done["originalRemoved"]), (False, True))
        self.assertFalse(os.path.exists(ipa))
        self.assertTrue(os.path.exists(os.path.join(tmp, ".Trash", "Demo.ipa")))
        self.assertEqual([i["installable"] for i in self.ask("signed.list")["result"]["items"]], [False])
        self.assertIn("error", self.ask("signed.open", path=done["path"]))
        self.p.stdin.close()
        self.assertEqual(self.p.wait(5), 0)


if __name__ == "__main__":
    unittest.main()
