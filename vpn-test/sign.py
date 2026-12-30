"""Signs the test app with a certificate of `sign` that allows a VPN: sign.py <unsigned.ipa> <output.ipa> [udid] [team]"""
import os
import plistlib
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
from signcli import certs, ipa  # noqa: E402
from signcli.paths import workdir  # noqa: E402

NEEDED = "com.apple.developer.networking.networkextension"


def allows_vpn(entitlements):
    return "packet-tunnel-provider" in entitlements.get(NEEDED, [])


def main(source, output, udid=None, team=None):
    found = [i for i in certs.Library().identities if not i.problem and allows_vpn(i.profile.entitlements)
             and (not udid or i.profile.allows(udid)) and (not team or i.profile.team_id == team)]
    if not found:
        sys.exit("No usable certificate allows a VPN" + (" for this device or team." if udid else "."))
    # Of several, prefer one that works on the most devices.
    chosen = max(found, key=lambda i: (i.profile.all_devices, len(i.profile.devices or [])))
    tmp = workdir()
    try:
        ipa.unpack(source, tmp)
        app = ipa.find_app(tmp)
        # zsign only adds the profile to the app itself. Apple does it for extensions too.
        shutil.copyfile(chosen.profile.path, os.path.join(app, "PlugIns", "Tunnel.appex", "embedded.mobileprovision"))
        ipa.sign(app, chosen, ipa.App(source).bundle_id, output, tmp)
        check = os.path.join(tmp, "check")
        ipa.unpack(output, check)
        app = ipa.find_app(check)
        for bundle in (app, os.path.join(app, "PlugIns", "Tunnel.appex")):
            raw = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", bundle], capture_output=True).stdout
            if not raw or not allows_vpn(plistlib.loads(raw)):
                sys.exit("%s was signed without the VPN entitlement." % os.path.basename(bundle))
            if not os.path.isfile(os.path.join(bundle, "embedded.mobileprovision")):
                sys.exit("%s was signed without a profile." % os.path.basename(bundle))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("Signed with %s (%s, until %s)" % (chosen.key.name, chosen.profile.kind, chosen.profile.expires.date()))


if __name__ == "__main__":
    main(*sys.argv[1:])
