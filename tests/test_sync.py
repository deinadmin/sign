"""What the Mac app needs from the core to pair an iPhone and to sync certificates."""
import base64
import datetime
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from signcli import bridge, certs, core, devices, ipa, ota, paths  # noqa: E402


def make_certificate(folder, name, password="pass word"):
    """A key with a profile that contains its certificate. Both are only good for tests."""
    os.makedirs(folder, exist_ok=True)
    key, pem, p12, der = (os.path.join(folder, "tmp." + end) for end in ("key", "pem", "p12", "der"))
    for args in (["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "300", "-subj", "/CN=%s/OU=TEAM123456" % name, "-keyout", key, "-out", pem],
                 ["pkcs12", "-export", "-inkey", key, "-in", pem, "-out", p12, "-passout", "pass:" + password],
                 ["x509", "-in", pem, "-outform", "DER", "-out", der]):
        subprocess.run([certs.OPENSSL] + args, check=True, capture_output=True)
    with open(p12, "rb") as f, open(der, "rb") as g:
        data, cert = f.read(), g.read()
    now = datetime.datetime.now().replace(microsecond=0)
    plist = plistlib.dumps({
        "Name": name + " Profile", "TeamName": "Test", "TeamIdentifier": ["TEAM123456"], "AppIDName": name, "UUID": name,
        "CreationDate": now, "ExpirationDate": now + datetime.timedelta(days=200), "TimeToLive": 200, "Version": 1,
        "ApplicationIdentifierPrefix": ["TEAM123456"], "Platform": ["iOS"], "ProvisionedDevices": ["0000"],
        "Entitlements": {"application-identifier": "TEAM123456.*", "get-task-allow": True},
        "DeveloperCertificates": [cert], "DER-Encoded-Profile": b"x"})
    profile = subprocess.run([certs.OPENSSL, "smime", "-sign", "-nodetach", "-binary", "-outform", "DER", "-signer", pem, "-inkey", key],
                             input=plist, check=True, capture_output=True).stdout
    shutil.rmtree(folder)
    return data, profile


class Sync(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.root = tempfile.mkdtemp()
        cls.one = make_certificate(os.path.join(cls.root, "one"), "One")
        cls.two = make_certificate(os.path.join(cls.root, "two"), "Two")

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.root)

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)
        self.keychain, files = {}, certs._files
        for name, value in {"CERTS": os.path.join(self.tmp, "certs"), "_files": lambda: files(self.tmp),
                            "_keychain_get": self.keychain.get, "_keychain_set": self.keychain.__setitem__,
                            "forget": lambda key: self.keychain.pop(key.digest, None), "trash": os.remove}.items():
            patch = mock.patch.object(certs, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        self.bridge = bridge.Bridge(open(os.devnull, "w"))
        self.addCleanup(self.bridge.out.close)

    def put(self, pair, password="pass word", name=None):
        self.bridge.do_sync_put(*(base64.b64encode(data).decode() for data in pair), password, name)

    def files(self):
        return sorted(os.path.relpath(f, self.tmp) for f in certs._files())

    def test_certificates(self):
        self.put(self.one, name="My/Work: Cert")
        self.put(self.one)  # again
        self.assertEqual(self.files(), ["certs/My-Work- Cert/certificate.p12", "certs/My-Work- Cert/profile.mobileprovision"])
        reply = self.bridge.do_sync_certs()
        self.assertEqual([(base64.b64decode(i["p12"]), base64.b64decode(i["profile"]), i["password"]) for i in reply["items"]],
                         [self.one + ("pass word",)])
        self.assertEqual(len(reply["files"]), 2)
        self.assertEqual(os.stat(os.path.join(self.tmp, self.files()[0])).st_mode & 0o777, 0o600)

        # A second profile for the same key only adds the profile.
        self.put((self.one[0], self.one[1] + b" "))
        self.assertEqual(len(self.files()), 3)
        ids = [i["id"] for i in self.bridge.do_certs_list()["identities"]]
        self.bridge.do_certs_delete(ids[0])
        self.assertEqual(len(self.bridge.do_sync_certs()["items"]), 1)
        self.bridge.do_certs_delete(ids[1])
        self.assertEqual((self.files(), self.keychain), ([], {}))

    def test_refused(self):
        with self.assertRaisesRegex(paths.SignError, "password"):
            self.put(self.one, "wrong")
        with self.assertRaisesRegex(paths.SignError, "another certificate"):
            self.put((self.one[0], self.two[1]))
        with self.assertRaises(paths.SignError):
            self.put((self.one[0], b"junk"))
        self.assertEqual((self.files(), os.listdir(os.path.join(self.tmp, "certs"))), ([], []))

    def test_lost_password(self):
        self.put(self.one)
        self.keychain.clear()
        reply = self.bridge.do_sync_certs()
        self.assertEqual((len(reply["items"]), len(reply["files"])), (0, 2))  # locked, not deleted
        self.put(self.one)
        self.assertEqual((len(self.bridge.do_sync_certs()["items"]), len(self.files())), (1, 2))

    def test_secret(self):
        self.assertIsNone(self.bridge.do_sync_secret("a"))
        self.assertEqual(self.bridge.do_sync_secret("a", "x"), "x")
        self.assertEqual(self.bridge.do_sync_secret("a"), "x")

    def test_companion(self):
        """The iPhone app that comes with Sign is signed once per certificate and version."""
        if not os.path.isfile(os.path.join(paths.BASE, "ios", "build", "Sign.ipa")):
            self.skipTest("make ios has not run")
        self.put(self.one)
        identity = self.bridge.library().identities[0]

        def sign(app, identity, bundle_id, output, tmp):  # zsign only takes certificates from Apple, see test_core
            shutil.make_archive(output, "zip", os.path.dirname(os.path.dirname(app)), "Payload")
            os.rename(output + ".zip", output)
        with mock.patch.object(core, "SUPPORT", self.tmp + "/support"), mock.patch.object(ipa, "sign", sign):
            path = core.companion(identity)
            before = os.stat(path).st_mtime_ns
            self.assertEqual(core.companion(identity), path)
            self.assertEqual(os.stat(path).st_mtime_ns, before)
            app = ipa.App(path)
            self.assertEqual((app.name, app.bundle_id), ("Sign", "local.sign.ios"))
            info = self.bridge.do_companion_info()
            self.assertEqual((info["version"], info["build"]), (app.version, app.build))
            with mock.patch.object(core, "companion_source", lambda: None):
                self.assertIsNone(self.bridge.do_companion_info())

            # From the sidebar. The unpacked copy disappears afterwards.
            used = []
            with mock.patch.object(devices.Install, "_run", lambda job: (used.append(os.path.isdir(job._cmd[-1])), job._done())):
                with self.assertRaisesRegex(paths.SignError, "not in the profile"):
                    self.bridge.do_companion_install("other", self.bridge.identity_id(identity))
                self.bridge.do_companion_install("0000", self.bridge.identity_id(identity))
                job = self.bridge.companions["0000"]
            for _ in range(100):
                if used and not os.path.exists(job._cmd[-1]):
                    break
                threading.Event().wait(0.02)
            self.assertEqual((used, os.path.exists(job._cmd[-1])), ([True], False))

    def test_hello(self):
        with mock.patch.object(ota.Server, "restart"):
            server = self.bridge.pairing = ota.Pairing(lambda: ipa.App("/missing"))
        self.addCleanup(server.close)

        def post(body, path="hello"):
            try:
                url = "http://127.0.0.1:%d/%s/%s" % (server.port, server.token, path)
                with urllib.request.urlopen(url, body) as r:
                    return r.status, r.read()
            except urllib.error.HTTPError as e:
                return e.code, None

        def ask(body, reply):
            """Post, and answer as soon as the Mac app would hear of it."""
            answers = []
            thread = threading.Thread(target=lambda: answers.append(post(body)))
            thread.start()
            for _ in range(200):
                if server.guest == body:
                    break
                thread.join(0.02)
            self.assertEqual(post(b"someone else")[0], 409)
            self.bridge.do_pair_answer(base64.b64encode(body).decode(), reply and base64.b64encode(reply).decode())
            thread.join(5)
            return answers[0]

        self.assertEqual(post(b"x" * 5000)[0], 404)
        self.assertEqual(post(b"x", "else")[0], 404)
        self.assertEqual(ask(b"first", None)[0], 403)
        self.assertEqual(post(b"first")[0], 403)
        self.assertEqual(ask(b"second", b"welcome"), (200, b"welcome"))
        self.assertEqual(post(b"second"), (200, b"welcome"))  # if the answer got lost on the way
        self.assertEqual(post(b"third")[0], 409)


if __name__ == "__main__":
    unittest.main()
