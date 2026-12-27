"""The JSON-lines interface that the Mac app uses."""
import json
import os
import subprocess
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class Bridge(unittest.TestCase):
    def setUp(self):
        self.p = subprocess.Popen([sys.executable, "-B", "-m", "signcli.bridge"], cwd=ROOT, text=True,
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


if __name__ == "__main__":
    unittest.main()
