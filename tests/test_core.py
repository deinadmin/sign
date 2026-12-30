"""End-to-end checks with a tiny app compiled on the fly.

Run: /usr/bin/python3 -m unittest discover -s tests
Signing uses the first usable certificate in the project, or is skipped.
"""
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.request
import zipfile
from unittest import mock

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from signcli import app as cli, certs, core, devices, ipa, ota, paths, tui, tweaks  # noqa: E402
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

    def test_advanced_options(self):
        app, folder = ipa.App(self.ipa), self.unpacked()
        opt = ipa.Options(app)
        opt.document_browser = opt.game_mode = opt.fullscreen = opt.no_url_schemes = True
        opt.appearance, opt.liquid_glass = "Dark", "off"
        opt.remove_files = ["PlugIns/Share.appex"]
        self.assertEqual(ipa.modify(folder, app, opt, self.tmp), [])
        with open(folder + "/Info.plist", "rb") as f:
            d = plistlib.load(f)
        for key in ("UISupportsDocumentBrowser", "GCSupportsGameMode", "UIRequiresFullScreen", "UIDesignRequiresCompatibility"):
            self.assertIs(d[key], True)
        self.assertEqual(d["UIUserInterfaceStyle"], "Dark")
        self.assertNotIn("CFBundleURLTypes", d)
        self.assertFalse(os.path.exists(folder + "/PlugIns/Share.appex"))
        opt.liquid_glass, opt.remove_files = "on", []
        ipa.modify(folder, app, opt, self.tmp)
        with open(folder + "/Info.plist", "rb") as f:
            self.assertNotIn("UIDesignRequiresCompatibility", plistlib.load(f))
        opt.remove_files = ["../../evil"]
        with self.assertRaises(paths.SignError):
            ipa.modify(folder, app, opt, self.tmp)
        self.assertIsNone(core.check_field("appearance", "Light"))
        self.assertIsNotNone(core.check_field("appearance", "Blue"))

    def test_mark(self):
        folder = self.unpacked()
        opt = ipa.Options(ipa.App(self.ipa))
        opt.no_url_schemes = True
        for slot in (3, 49):  # signing again replaces the old one
            opt.mark = {"id": "com.demo.app", "version": "1.0", "slot": slot, "other": 1, "name": 5}
            ipa.modify(folder, ipa.App(self.ipa), opt, self.tmp)
        with open(folder + "/Info.plist", "rb") as f:
            d = plistlib.load(f)
        self.assertEqual(d["SignMark"], {"id": "com.demo.app", "version": "1.0", "slot": 49})
        self.assertEqual([t["CFBundleURLSchemes"] for t in d["CFBundleURLTypes"]], [["signapp-49"]])
        path = os.path.join(self.tmp, "Marked.ipa")
        root = os.path.dirname(folder)
        subprocess.run(["/usr/bin/zip", "-qry", path, "Payload"], cwd=os.path.dirname(root), check=True)
        self.assertEqual(ipa.App(path).mark["slot"], 49)
        self.assertIsNone(ipa.App(self.ipa).mark)

    def test_device_apps(self):
        rows = [{"bundleIdentifier": "a.b", "name": "B", "version": "1.2", "bundleVersion": "34", "builtByDeveloper": True},
                {"bundleIdentifier": "a.c", "bundleVersion": "7"}, {"bundleIdentifier": "a.d", "appClip": True},
                {"bundleIdentifier": "com.apple.mobilesafari"}, {"name": "no ID"}]

        def run(cmd, **_):
            with open(cmd[cmd.index("--json-output") + 1], "w") as f:
                json.dump({"result": {"apps": rows}}, f)
            return subprocess.CompletedProcess(cmd, 0, "", "")
        with mock.patch.object(devices.subprocess, "run", run):
            self.assertEqual(devices.apps("X"), [{"id": "a.b", "name": "B", "version": "1.2", "build": "34", "developer": True},
                                                 {"id": "a.c", "name": "a.c", "version": "7", "build": "7", "developer": False}])
        failed = subprocess.CompletedProcess([], 1, "", "ERROR: not connected")
        with mock.patch.object(devices.subprocess, "run", return_value=failed), self.assertRaises(paths.SignError):
            devices.apps("X")

    def test_contents_and_removal(self):
        folder = self.unpacked()
        fw = os.path.join(folder, "Frameworks")
        os.makedirs(fw)
        libs = []
        for name in ("First", "Last"):
            libs.append(os.path.join(fw, name + ".dylib"))
            clang("int %s(void) { return 1; }" % name, libs[-1], "-dynamiclib", "-install_name", "@rpath/%s.dylib" % name)
        clang("extern int First(void); extern int Last(void); int main(void) { return First() + Last(); }",
              os.path.join(folder, "Demo"), libs[0], "-framework", "UIKit", "-Wl,-needed_library," + libs[1])
        clean = "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericApplicationIcon.icns"
        for name in ("Alt@2x", "Alternate@3x"):
            subprocess.run(["sips", "-s", "format", "png", clean, "--out", os.path.join(folder, name + ".png")],
                           check=True, capture_output=True)
        ipa._edit_plist(folder + "/Info.plist", lambda d: d.update(CFBundleIcons={
            "CFBundleAlternateIcons": {"Night": {"CFBundleIconFiles": ["Alt"]}, "Catalog": {"CFBundleIconName": "x"}}}))
        path = os.path.join(self.tmp, "full.ipa")
        ipa.pack(folder, path)
        app = ipa.App(path)
        found = app.contents()
        self.assertEqual((found["frameworks"], found["plugins"]),
                         (["Frameworks/First.dylib", "Frameworks/Last.dylib"], ["PlugIns/Share.appex"]))
        self.assertEqual(found["dylibs"], ["@rpath/First.dylib", "@rpath/Last.dylib"])
        self.assertGreater(found["systemDylibs"], 0)
        self.assertEqual([(i["name"], i["file"]) for i in found["icons"]], [("Night", "Alt@2x.png")])

        before = MachO(os.path.join(folder, "Demo")).slices[0].dylibs
        opt = ipa.Options(app)
        opt.icon_file, opt.remove_files = "Alt@2x.png", ["Frameworks/Last.dylib"]
        opt.remove_dylibs, opt.liquid_glass = ["@rpath/First.dylib"], "on"
        self.assertEqual(ipa.modify(folder, app, opt, self.tmp), ["The app still loads Last.dylib, which you removed"])
        self.assertTrue(os.path.isfile(folder + "/SignIcon60x60@3x.png"))
        main = MachO(os.path.join(folder, "Demo")).slices[0]
        # The others must keep their position: symbols refer to it.
        self.assertEqual(main.dylibs, [d + ".removed" if "First" in d else d for d in before])
        main.unlink(before[-1:])
        self.assertEqual(len(main.dylibs), len(before) - 1)
        out = subprocess.run(["otool", "-l", os.path.join(folder, "Demo")], capture_output=True, text=True, check=True).stdout
        self.assertGreaterEqual(int(out.split("sdk ")[1].split(".")[0]), 26)

    def test_raise_sdk(self):
        main = MachO(os.path.join(self.unpacked(), "Demo")).slices[0]
        main.raise_sdk(99)
        cmd = next(d for c, d in main.cmds if c == 0x32)
        self.assertEqual(int.from_bytes(cmd[16:20], "little"), 99 << 16)
        main.raise_sdk(26)
        self.assertEqual(next(d for c, d in main.cmds if c == 0x32), cmd)

    def test_injection_options(self):
        for style, place, want, inner in (
                ("@rpath", "Frameworks", "@rpath/One.dylib", "@rpath/One.dylib"),
                ("@rpath", "", "@rpath/One.dylib", "@rpath/One.dylib"),
                ("@executable_path", "Frameworks", "@executable_path/Frameworks/One.dylib",
                 "@executable_path/../../Frameworks/One.dylib"),
                ("@executable_path", "", "@executable_path/One.dylib", "@executable_path/../../One.dylib")):
            tmp = os.path.join(self.tmp, "%s-%s" % (style, place))
            ipa.unpack(self.ipa, tmp)
            folder = ipa.find_app(tmp)
            self.assertEqual(tweaks.inject(folder, "Demo", [self.one], tmp, style, place, True), [])
            self.assertTrue(os.path.isfile(os.path.join(folder, place, "One.dylib")))
            for binary, ref, up in (("Demo", want, ""), ("PlugIns/Share.appex/Share", inner, "/../..")):
                s = MachO(os.path.join(folder, binary)).slices[0]
                self.assertIn(ref, s.dylibs)
                self.assertIn("@executable_path" + up + "/Frameworks", s.rpaths)
                self.assertEqual("@executable_path" + up in s.rpaths, place == "")

    def test_replace_substrate(self):
        folder = self.unpacked()
        tweaks.inject(folder, "Demo", [], self.tmp, ellekit=True)  # nothing to replace
        old = os.path.join(folder, "Frameworks", "CydiaSubstrate.framework")
        self.assertFalse(os.path.exists(old))
        os.makedirs(old)
        with open(os.path.join(old, "old"), "w"):
            pass
        self.assertEqual(tweaks.inject(folder, "Demo", [], self.tmp, ellekit=True), [])
        self.assertTrue(any(s.is_arm64 for s in MachO(old + "/CydiaSubstrate").slices))
        self.assertFalse(os.path.exists(os.path.join(old, "old")))

    def test_without_certificate(self):
        app = ipa.App(self.ipa)
        entitlements = os.path.join(self.tmp, "my.entitlements")
        write_plist(entitlements, **{"get-task-allow": True})
        for kind, name, custom in (("none", "Demo 1.0 unsigned.ipa", None), ("adhoc", "Demo 1.0 ad hoc.ipa", entitlements)):
            opt = ipa.Options(app)
            opt.signature, opt.entitlements = kind, custom
            tmp = os.path.join(self.tmp, kind)
            os.makedirs(tmp)
            with mock.patch.object(ipa, "SIGNED", self.tmp):
                folder, output, _ = core.build(app, opt, None, tmp, lambda s: None)
            self.assertEqual(os.path.basename(output), name)
            self.assertFalse(ipa.App(output).installable)
            self.assertEqual(os.path.exists(folder + "/_CodeSignature"), kind == "adhoc")
        r = subprocess.run(["codesign", "--verify", "--deep", "--strict", folder], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        r = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", folder], capture_output=True)
        self.assertEqual(plistlib.loads(r.stdout), {"get-task-allow": True})
        with open(entitlements, "w") as f:
            f.write("no plist")
        with self.assertRaises(paths.SignError):
            ipa._entitlements(None, "a.b", entitlements)

    def test_without_profile(self):
        usable = [i for i in certs.Library().identities if not i.problem]
        if not usable:
            self.skipTest("no certificate in the project")
        app = ipa.App(self.ipa)
        opt = ipa.Options(app)
        opt.no_profile = True
        opt.entitlements = os.path.join(self.tmp, "my.entitlements")
        write_plist(opt.entitlements, **{"keychain-access-groups": ["x"]})
        with mock.patch.object(ipa, "SIGNED", self.tmp):
            folder, output, _ = core.build(app, opt, usable[0], self.tmp, lambda s: None)
        self.assertFalse(os.path.exists(folder + "/embedded.mobileprovision"))
        self.assertFalse(os.path.exists(folder + "/PlugIns/Share.appex/embedded.mobileprovision"))
        self.assertIsNone(ipa.App(output).profile)
        self.assertTrue(ipa.App(output).installable)
        r = subprocess.run(["codesign", "--verify", "--deep", "--strict", folder], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        r = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", folder], capture_output=True)
        self.assertEqual(set(plistlib.loads(r.stdout)) - {"com.apple.developer.team-identifier"},
                         {"keychain-access-groups", "application-identifier"})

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
        with open(usable[0].profile.path, "rb") as f, open(folder + "/PlugIns/Share.appex/embedded.mobileprovision", "rb") as g:
            self.assertEqual(f.read(), g.read())

    def test_companion(self):
        usable = [i for i in certs.Library().identities if not i.problem]
        vpn = "com.apple.developer.networking.networkextension"
        usable.sort(key=lambda i: "packet-tunnel-provider" not in i.profile.entitlements.get(vpn, []))
        if not usable or not os.path.isfile(os.path.join(paths.BASE, "ios", "build", "Sign.ipa")):
            self.skipTest("no certificate in the project, or make ios has not run")
        with mock.patch.object(core, "SUPPORT", self.tmp):
            path = core.companion(usable[0])
        check = os.path.join(self.tmp, "check")
        ipa.unpack(path, check)
        r = subprocess.run(["codesign", "--verify", "--deep", "--strict", "-vv", ipa.find_app(check)], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(ipa.App(path).bundle_id, "local.sign.ios")
        # The app and its VPN extension need the same permission.
        app = ipa.find_app(check)
        tunnel = os.path.join(app, "PlugIns", "Tunnel.appex")
        self.assertTrue(os.path.isfile(os.path.join(tunnel, "embedded.mobileprovision")))
        for target in (app, tunnel):
            r = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", target], capture_output=True)
            self.assertEqual(plistlib.loads(r.stdout).get(vpn), usable[0].profile.entitlements.get(vpn))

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

    def test_pairing(self):
        with mock.patch.object(ota.Server, "restart"):
            def missing():
                raise paths.SignError("No certificate")
            empty, full = ota.Pairing(missing), ota.Pairing(lambda: ipa.App(self.ipa))
        for s in (empty, full):
            self.addCleanup(s.close)
            while not s.prepared:
                time.sleep(0.01)
            s.url = "https://x.trycloudflare.com/%s/" % s.token
            self.assertRegex(s.link, r"^https://x\.trycloudflare\.com/[\w-]+/#1\.[\w-]{43}$")
            base = "http://127.0.0.1:%d/%s/" % (s.port, s.token)
            page = urllib.request.urlopen(base).read().decode()
            self.assertIn("sign://pair?link=", page)
            self.assertNotIn(s.key, page)  # the key is only in the code, never sent to a server
            self.assertEqual("itms-services://" in page, s is full)
        with self.assertRaises(urllib.error.HTTPError):
            urllib.request.urlopen("http://127.0.0.1:%d/%s/manifest.plist" % (empty.port, empty.token))
        self.assertEqual((empty.note, full.note), ("No certificate", None))
        with open(self.ipa, "rb") as f:
            self.assertEqual(urllib.request.urlopen(base + "app.ipa").read(), f.read())

    def test_install_errors(self):
        self.assertEqual(devices.explain("ERROR: The specified device was not found. (Name: x)"), "device is not reachable")
        self.assertEqual(devices.explain("ERROR: Failed to install\n  Failed to verify code signature (0xe8008015)"),
                         "device is not in the profile")
        self.assertEqual(devices.explain("ERROR: Something new\n   NSLocalizedDescription = Odd reason"), "Odd reason")

    def test_install_on_mac(self):
        apps, given = os.path.join(self.tmp, "Applications"), []

        class Installer:
            works = True

            def __init__(self, cmd, **_):
                given.append(cmd[-1])
                if self.works:
                    folder = os.path.join(apps, "Test.app", "Wrapper", "Test.app")
                    shutil.rmtree(folder, ignore_errors=True)
                    os.makedirs(folder)
                    with open(os.path.join(folder, "Info.plist"), "wb") as f:
                        plistlib.dump({"CFBundleIdentifier": "com.example.test"}, f)

            def wait(self, timeout=None):
                return 0

        def install():
            job = devices.MacInstall(self.ipa, "com.example.test", tempfile.mkdtemp(dir=self.tmp))
            for _ in range(100):
                if job.state != "running" and not os.path.exists(job._tmp):
                    break
                time.sleep(0.05)
            return job.state
        with mock.patch.object(devices.MacInstall, "APPS", apps), mock.patch.object(devices.subprocess, "Popen", Installer), \
                mock.patch.object(devices.subprocess, "run", return_value=mock.Mock(returncode=1)):
            self.assertEqual(install(), "done")
            self.assertEqual(install(), "done")  # again, over the old one
            Installer.works = False
            self.assertEqual(install(), "failed")  # the old one is no success
        self.assertTrue(os.path.exists(self.ipa))
        self.assertNotIn(self.ipa, given)  # the installer may move its file to the Trash

    def test_paths_and_text(self):
        odd = os.path.join(self.tmp, "My App (1).ipa")
        open(odd, "w").close()
        self.assertEqual(paths.clean_path(odd.replace(" ", "\\ ").replace("(", "\\(").replace(")", "\\)") + " "), odd)
        self.assertEqual(paths.clean_path("'%s'" % odd), odd)
        self.assertEqual(tui.width(tui.pad(tui.red("日本語テキスト"), 7)), 7)


if __name__ == "__main__":
    unittest.main()
