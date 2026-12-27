"""End-to-end checks with a tiny app compiled on the fly.

Run: /usr/bin/python3 -m unittest discover -s tests
Signing uses the first usable certificate in the project, or is skipped.
"""
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
import urllib.request
import zipfile
from unittest import mock

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from signcli import app as cli, certs, devices, ipa, ota, paths, tui, tweaks  # noqa: E402
from signcli.macho import MachO  # noqa: E402

APP_C = """#import <UIKit/UIKit.h>
int main(int c, char **v) { @autoreleasepool { return UIApplicationMain(c, v, nil, nil); } }"""
TWEAK_C = """extern void MSHookFunction(void *, void *, void **);
__attribute__((constructor)) static void go(void) { if (0) MSHookFunction(0, 0, 0); }"""


def clang(src, out, *args):
    subprocess.run(["xcrun", "-sdk", "iphoneos", "clang", "-target", "arm64-apple-ios15.0", "-fobjc-arc",
                    "-w", "-x", "objective-c", "-", "-x", "none", "-o", out] + list(args), input=src.encode(), check=True)


def write_plist(path, **d):
    with open(path, "wb") as f:
        plistlib.dump(d, f)


def make_ipa(tmp):
    root = os.path.join(tmp, "src", "Payload", "Demo.app")
    ext = os.path.join(root, "PlugIns", "Share.appex")
    os.makedirs(ext)
    os.makedirs(os.path.join(root, "de.lproj"))
    clang(APP_C, os.path.join(root, "Demo"), "-framework", "UIKit", "-framework", "Foundation")
    clang(APP_C, os.path.join(ext, "Share"), "-framework", "UIKit", "-framework", "Foundation")
    common = dict(CFBundleShortVersionString="1.0", CFBundleVersion="1", MinimumOSVersion="15.0",
                  CFBundleSupportedPlatforms=["iPhoneOS"], UIDeviceFamily=[1, 2])
    write_plist(os.path.join(root, "Info.plist"), CFBundleIdentifier="com.demo.app", CFBundleName="Demo",
                CFBundleExecutable="Demo", CFBundlePackageType="APPL", UISupportedDevices=["iPhone1,1"],
                UILaunchScreen={}, LSRequiresIPhoneOS=True, **common)
    write_plist(os.path.join(ext, "Info.plist"), CFBundleIdentifier="com.demo.app.share", CFBundleName="Share",
                CFBundleExecutable="Share", CFBundlePackageType="XPC!",
                NSExtension={"NSExtensionPointIdentifier": "com.apple.share-services"}, **common)
    with open(os.path.join(root, "de.lproj", "InfoPlist.strings"), "w", encoding="utf-16") as f:
        f.write('CFBundleDisplayName = "Demo DE";\nNSCameraUsageDescription = "Kamera";\n')
    out = os.path.join(tmp, "Demo.ipa")
    subprocess.run(["/usr/bin/zip", "-qry", out, "Payload"], cwd=os.path.join(tmp, "src"), check=True)
    return out


def make_tweaks(tmp):
    """A dylib and a rootless .deb that both use a jailbreak substrate path."""
    stub = os.path.join(tmp, "libsubstrate.dylib")
    old = "/var/jb/usr/lib/libsubstrate.dylib"
    clang("void MSHookFunction(void *a, void *b, void **c) {}", stub, "-dynamiclib", "-install_name", old)
    one = os.path.join(tmp, "One.dylib")
    clang(TWEAK_C, one, "-dynamiclib", "-install_name", "/Library/MobileSubstrate/DynamicLibraries/One.dylib", stub)
    root = os.path.join(tmp, "deb", "var", "jb", "Library")
    lib = os.path.join(root, "MobileSubstrate", "DynamicLibraries")
    os.makedirs(lib)
    os.makedirs(os.path.join(root, "Application Support", "Two.bundle"))
    write_plist(os.path.join(root, "Application Support", "Two.bundle", "Info.plist"), CFBundleIdentifier="two.res")
    missing = os.path.join(tmp, "libmissing.dylib")
    clang("int gone(void) { return 1; }", missing, "-dynamiclib", "-install_name", "/var/jb/usr/lib/libmissing.dylib")
    clang(TWEAK_C + "\nextern int gone(void); int keep(void) { return gone(); }", os.path.join(lib, "Two.dylib"),
          "-dynamiclib", stub, missing)
    subprocess.run(["/usr/bin/tar", "-cJf", os.path.join(tmp, "data.tar.xz"), "-C", os.path.join(tmp, "deb"), "."], check=True)
    with open(os.path.join(tmp, "debian-binary"), "w") as f:
        f.write("2.0\n")
    deb = os.path.join(tmp, "two.deb")
    subprocess.run(["/usr/bin/ar", "-qcS", deb, "debian-binary", "data.tar.xz"], cwd=tmp, check=True, capture_output=True)
    return one, deb


class Core(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.root = tempfile.mkdtemp()
        cls.ipa = make_ipa(cls.root)
        cls.one, cls.deb = make_tweaks(cls.root)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.root)

    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)

    def unpacked(self):
        ipa.unpack(self.ipa, self.tmp)
        return ipa.find_app(self.tmp)

    def test_inspect(self):
        app = ipa.App(self.ipa)
        self.assertEqual((app.name, app.bundle_id, app.version, app.extensions, app.has_watch, app.encrypted),
                         ("Demo", "com.demo.app", "1.0", ["Share"], False, False))

    def test_options(self):
        app, folder = ipa.App(self.ipa), self.unpacked()
        icon = os.path.join(self.tmp, "i.png")
        clean = "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericApplicationIcon.icns"
        subprocess.run(["sips", "-s", "format", "png", clean, "--out", icon], check=True, capture_output=True)
        opt = ipa.Options(app)
        opt.name, opt.bundle_id, opt.version, opt.build, opt.min_ios = "Neu Ä", "de.test.neu", "2.5", "77", "16.0"
        opt.file_sharing = opt.promotion = True
        opt.icon = icon
        self.assertEqual(ipa.modify(folder, app, opt, self.tmp), [])
        with open(folder + "/Info.plist", "rb") as f:
            d = plistlib.load(f)
        self.assertEqual([d[k] for k in ("CFBundleDisplayName", "CFBundleIdentifier", "CFBundleShortVersionString",
                                         "CFBundleVersion", "MinimumOSVersion", "UIFileSharingEnabled")],
                         ["Neu Ä", "de.test.neu", "2.5", "77", "16.0", True])
        self.assertNotIn("UISupportedDevices", d)
        self.assertEqual(d["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconFiles"], ["SignIcon60x60"])
        self.assertTrue(os.path.isfile(folder + "/SignIcon60x60@3x.png"))
        with open(folder + "/PlugIns/Share.appex/Info.plist", "rb") as f:
            self.assertEqual(plistlib.load(f)["CFBundleIdentifier"], "de.test.neu.share")
        with open(folder + "/de.lproj/InfoPlist.strings", "rb") as f:
            self.assertEqual(plistlib.load(f), {"NSCameraUsageDescription": "Kamera"})

    def test_inject(self):
        app, folder = ipa.App(self.ipa), self.unpacked()
        warnings = tweaks.inject(folder, "Demo", [self.one, self.deb], self.tmp)
        self.assertEqual(warnings, ["Two.dylib needs libmissing.dylib, which is not included"])
        main = MachO(os.path.join(folder, "Demo")).slices[0]
        self.assertIn("@rpath/One.dylib", main.dylibs)
        self.assertIn("@rpath/Two.dylib", main.dylibs)
        self.assertIn("@executable_path/Frameworks", main.rpaths)
        self.assertIn("@rpath/CydiaSubstrate.framework/CydiaSubstrate",
                      MachO(folder + "/Frameworks/One.dylib").slices[0].dylibs)
        self.assertTrue(os.path.isdir(folder + "/Two.bundle"))
        before = len(main.dylibs)
        tweaks.inject(folder, "Demo", [self.one], os.path.join(self.tmp, "again"))
        self.assertEqual(len(MachO(os.path.join(folder, "Demo")).slices[0].dylibs), before)
        out = subprocess.run(["otool", "-l", os.path.join(folder, "Demo")], capture_output=True, text=True, check=True)
        self.assertIn("LC_LOAD_WEAK_DYLIB", out.stdout)

    def test_sign(self):
        usable = [i for i in certs.Library().identities if not i.problem]
        if not usable:
            self.skipTest("no certificate in the project")
        app = ipa.App(self.ipa)
        opt = ipa.Options(app)
        opt.name, opt.bundle_id, opt.tweaks = "Demo Test", "com.demo.other", [self.one, self.deb]
        with mock.patch.object(ipa, "SIGNED", self.tmp):
            folder, output, _ = cli.build(app, opt, usable[0], self.tmp, lambda s: None)
        self.assertEqual(os.path.basename(output), "Demo Test 1.0.ipa")
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "keys")))
        check = os.path.join(self.tmp, "check")
        ipa.unpack(output, check)
        for target in (folder, ipa.find_app(check)):
            r = subprocess.run(["codesign", "--verify", "--deep", "--strict", "-vv", target], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)
        r = subprocess.run(["codesign", "-dvv", "--entitlements", "-", "--xml", folder], capture_output=True)
        self.assertIn(b"Identifier=com.demo.other", r.stderr)
        self.assertEqual(plistlib.loads(r.stdout)["application-identifier"], usable[0].profile.app_id)

    def test_unsafe_zip(self):
        for name in ("Payload/../../evil", "Payload/A.app/../../../evil"):
            path = os.path.join(self.tmp, "bad.ipa")
            with zipfile.ZipFile(path, "w") as z:
                z.writestr(name, b"x")
            with self.assertRaises(paths.SignError):
                ipa.unpack(path, os.path.join(self.tmp, "out"))

    def test_server(self):
        with mock.patch.object(ota.Server, "restart"):
            s = ota.Server(self.ipa, "A <b> & Co", "com.demo.app", "1.0")
        self.addCleanup(s.close)
        base = "http://127.0.0.1:%d/%s/" % (s.port, s.token)
        with open(self.ipa, "rb") as f:
            data = f.read()
        self.assertEqual(urllib.request.urlopen(base + "app.ipa").read(), data)
        self.assertEqual(s.activity, "downloaded")
        for spec, want in (("bytes=10-19", data[10:20]), ("bytes=-5", data[-5:]), ("bytes=100-", data[100:])):
            r = urllib.request.urlopen(urllib.request.Request(base + "app.ipa", headers={"Range": spec}))
            self.assertEqual((r.status, r.read()), (206, want))
        m = plistlib.loads(urllib.request.urlopen(base + "manifest.plist").read())
        self.assertEqual(m["items"][0]["metadata"]["bundle-identifier"], "com.demo.app")
        self.assertIn(b"A &lt;b&gt; &amp; Co", urllib.request.urlopen(base).read())
        with self.assertRaises(urllib.error.HTTPError):
            urllib.request.urlopen("http://127.0.0.1:%d/app.ipa" % s.port)

    def test_install_errors(self):
        self.assertEqual(devices.explain("ERROR: The specified device was not found. (Name: x)"), "device is not reachable")
        self.assertEqual(devices.explain("ERROR: Failed to install\n  Failed to verify code signature (0xe8008015)"),
                         "device is not in the profile")
        self.assertEqual(devices.explain("ERROR: Something new\n   NSLocalizedDescription = Odd reason"), "Odd reason")

    def test_paths_and_text(self):
        odd = os.path.join(self.tmp, "My App (1).ipa")
        open(odd, "w").close()
        self.assertEqual(paths.clean_path(odd.replace(" ", "\\ ").replace("(", "\\(").replace(")", "\\)") + " "), odd)
        self.assertEqual(paths.clean_path("'%s'" % odd), odd)
        self.assertEqual(tui.width(tui.pad(tui.red("日本語テキスト"), 7)), 7)


if __name__ == "__main__":
    unittest.main()
