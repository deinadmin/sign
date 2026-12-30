"""JSON-lines interface for the Mac app.

stdin:   {"id": 1, "method": "ipa.open", "params": {...}}
stdout:  {"id": 1, "result": ...} or {"id": 1, "error": "message"}
         {"event": "devices", "data": ...} at any time

Closing stdin ends the process, the tunnel and all temporary files.
"""
import base64
import calendar
import functools
import json
import os
import shutil
import signal
import sys
import threading
import time

from . import certs, core, devices, ipa, library, ota, tweaks
from .paths import CERTS, SIGNED, TWEAKS, SignError, remember_ipa, trash, workdir
from .vendor.qrcodegen import QrCode

NO_PROFILE = "The app contains no provisioning profile. It only installs on devices that already have the profile."


def b64(data):
    return base64.b64encode(data).decode() if data else None


@functools.lru_cache(maxsize=4)
def matrix(text):
    code = QrCode.encode_text(text, QrCode.Ecc.MEDIUM)
    n = range(code.get_size())
    return ["".join("1" if code.get_module(x, y) else "0" for x in n) for y in n]


class Session:
    """One signed app that is open on the install screen."""

    def __init__(self, folder, output, tmp, profile, info):
        self.folder, self.output, self.tmp, self.profile, self.info = folder, output, tmp, profile, info
        self.server, self.jobs = None, {}

    def close(self):
        for job in self.jobs.values():
            job.cancel()
        if self.server:
            self.server.close()
        shutil.rmtree(self.tmp, ignore_errors=True)


class Bridge:
    def __init__(self, out):
        self.out, self.lock = out, threading.Lock()
        self.lib = None
        self.session = None
        self.pairing = None
        self.companions = {}  # installations of the iPhone app from the page of a device
        self.updates = {}     # installations of new versions from there, by "UDID bundle ID"
        self.watch = None
        self.awake = threading.Event()  # set while there is something to report
        self.last = {}
        self.busy = threading.Lock()  # one signing or unpacking job at a time
        self.importing = threading.Lock()
        self.looking = threading.Lock()  # one device at a time

    def send(self, **msg):
        line = json.dumps(msg, separators=(",", ":")) + "\n"
        with self.lock:
            self.out.write(line)
            self.out.flush()

    def event(self, name, data):
        """Send an event, but only when its content changed."""
        if self.last.get(name) != data:
            self.last[name] = data
            self.send(event=name, data=data)

    def handle(self, msg):
        try:
            method = getattr(self, "do_" + msg["method"].replace(".", "_"))
            self.send(id=msg["id"], result=method(**msg.get("params", {})))
        except (SignError, OSError) as e:
            self.send(id=msg["id"], error=str(e))
        except Exception as e:
            self.send(id=msg["id"], error="Unexpected error: %s: %s" % (type(e).__name__, e))

    # -- library folder --------------------------------------------------
    def do_library_inspect(self, path):
        return library.inspect(path)

    def do_library_adopt(self, path):
        library.adopt(path)

    # -- certificates ----------------------------------------------------
    def library(self, fresh=False):
        if fresh or not self.lib:
            self.lib = certs.Library()
        return self.lib

    def identity(self, id):
        for i in self.library().identities:
            if self.identity_id(i) == id:
                return i
        raise SignError("This certificate is no longer available.")

    @staticmethod
    def identity_id(i):
        return i.key.digest[:16] + "-" + i.profile.digest[:16]

    def do_certs_list(self):
        lib = self.library(fresh=True)
        return {"folder": CERTS, "identities": [{
            "id": self.identity_id(i), "name": i.key.name, "kind": i.profile.kind, "team": i.profile.team, "teamID": i.profile.team_id,
            "profileName": i.profile.name, "appID": i.profile.app_id, "expires": calendar.timegm(i.expires.timetuple()),
            "days": i.days, "problem": i.problem, "allDevices": i.profile.all_devices,
            "devices": i.profile.devices or [], "path": i.key.path, "ppq": i.profile.ppq,
        } for i in lib.identities], "incomplete": [{
            "id": k.digest, "name": k.name, "locked": k.password is None, "path": k.path,
        } for k in lib.locked + lib.lonely]}

    def do_certs_status(self, id):
        return certs.revocation(self.identity(id).profile)

    def key(self, id):
        for k in self.library().keys:
            if k.digest == id:
                return k
        raise SignError("This certificate is no longer available.")

    def do_certs_unlock(self, id, password):
        key = self.key(id)
        if not key.unlock(password):
            raise SignError("Wrong password.")
        key.remember()

    def do_certs_add(self, path):
        certs.add(path)

    def do_certs_delete(self, id):
        if "-" in id:
            i = self.identity(id)
            certs.remove(i.key, i.profile)
        else:
            certs.remove(self.key(id))

    # -- tweaks ----------------------------------------------------------
    def do_tweaks_list(self):
        return {"folder": TWEAKS, "items": [{"path": t, "size": tweaks.size(t)} for t in tweaks.library()]}

    def do_tweaks_add(self, path):
        return tweaks.add(path)

    def do_tweaks_delete(self, path):
        if path not in tweaks.library():
            raise SignError("This tweak no longer exists.")
        trash(path)

    # -- apps --------------------------------------------------------------
    @staticmethod
    def describe(app):
        return {"path": app.path, "name": app.name, "bundleID": app.bundle_id, "version": app.version,
                "build": app.build, "minOS": app.min_ios, "size": app.size, "extensions": len(app.extensions),
                "hasWatch": app.has_watch, "encrypted": app.encrypted, "icon": b64(app.icon), "mark": app.mark}

    def do_imported_list(self):
        out = []
        for path in core.imported_files():
            try:
                out.append(dict(self.describe(ipa.App(path)), date=os.path.getmtime(path)))
            except (SignError, OSError):
                continue
        return {"items": out}

    def do_imported_add(self, path):
        with self.importing:
            return core.import_ipa(path)

    def do_imported_delete(self, path):
        if path not in core.imported_files():
            raise SignError("This file no longer exists.")
        trash(path)

    def do_ipa_open(self, path):
        if not core.is_ipa(path):
            raise SignError("This is not an IPA file.")
        info = self.describe(ipa.App(path))
        remember_ipa(path)
        return info

    def do_ipa_contents(self, path):
        found = ipa.App(path).contents()
        return dict(found, icons=[dict(i, data=b64(i["data"])) for i in found["icons"]])

    def prepare(self, path, options, identity):
        """The app, its options, and the certificate to sign it with."""
        app = ipa.App(path)
        opt = ipa.Options(app)
        for name, value in options.items():
            if not hasattr(opt, name):
                raise SignError("Unknown option: " + name)
            setattr(opt, name, value.strip() if isinstance(value, str) else value)
            problem = core.check_field(name, getattr(opt, name))
            if problem:
                raise SignError(problem)
        chosen = None
        if opt.signature == "certificate":
            chosen = self.identity(identity)
            if chosen.problem:
                raise SignError("This certificate cannot be used: " + chosen.problem)
        if opt.mark and chosen:
            opt.mark = dict(opt.mark, team=chosen.profile.team_id)
        return app, opt, chosen

    def do_ipa_sign(self, path, options, identity=None):
        with self.busy:
            app, opt, chosen = self.prepare(path, options, identity)
            tmp = workdir()
            try:
                self.last.pop("progress", None)
                folder, output, warnings = core.build(app, opt, chosen, tmp, lambda s: self.event("progress", s))
                signed = self.describe(ipa.App(output))
            except BaseException:
                shutil.rmtree(tmp, ignore_errors=True)
                raise
            result = dict(signed, warnings=warnings, installable=bool(chosen), note=NO_PROFILE if opt.no_profile else None,
                          devices=chosen.profile.devices or [] if chosen else [],
                          allDevices=bool(chosen and chosen.profile.all_devices), originalRemoved=False)
            if chosen:
                self.start(Session(folder, output, tmp, chosen.profile, signed))
            else:
                self.do_install_close()
                shutil.rmtree(tmp, ignore_errors=True)
            if opt.remove_original and not os.path.samefile(path, output):
                try:
                    trash(path)
                    result["originalRemoved"] = True
                except OSError as e:
                    result["note"] = "The original IPA could not be moved to the Trash: %s" % e
            return result

    def do_signed_list(self):
        out = []
        for path in core.signed_files():
            try:
                app = ipa.App(path)
                item = dict(self.describe(app), date=os.path.getmtime(path), installable=app.installable)
            except (SignError, OSError):
                continue
            try:
                profile = certs.Profile(path, app.profile) if app.profile else None
            except Exception:  # an app with a broken profile still belongs in the list
                profile = None
            if profile:
                item.update(expires=calendar.timegm(profile.expires.timetuple()), profile=profile.digest[:16])
            out.append(item)
        return {"folder": SIGNED, "items": out}

    def do_signed_open(self, path):
        with self.busy:
            app = ipa.App(path)
            if not app.installable:
                raise SignError("This app is not signed with a certificate, so it cannot be installed.")
            tmp = workdir()
            try:
                ipa.unpack(path, tmp)
                folder = ipa.find_app(tmp)
                profile = certs.Profile(os.path.join(folder, "embedded.mobileprovision")) if app.profile else None
            except BaseException:
                shutil.rmtree(tmp, ignore_errors=True)
                raise
            info = self.describe(app)
            self.start(Session(folder, path, tmp, profile, info))
            return dict(info, warnings=[], installable=True, note=None if profile else NO_PROFILE, originalRemoved=False,
                        devices=profile.devices or [] if profile else [], allDevices=not profile or profile.all_devices)

    def do_signed_delete(self, path):
        if path not in core.signed_files():
            raise SignError("This file no longer exists.")
        trash(path)

    # -- install -----------------------------------------------------------
    def start(self, session):
        self.do_install_close()
        self.last.pop("link", None)
        self.last.pop("installs", None)
        self.session = session
        self.awake.set()

    def do_install_link(self):
        """Open the link, or replace it with a new one."""
        s = self.session
        if not s:
            raise SignError("No app is open.")
        if s.server:
            s.server.restart()
        else:
            i = s.info
            s.server = ota.Server(s.output, i["name"], i["bundleID"], i["version"],
                                  base64.b64decode(i["icon"]) if i["icon"] else None)

    def do_install_device(self, udid):
        s = self.session
        if not s:
            raise SignError("No app is open.")
        if s.profile and not s.profile.allows(udid):
            raise SignError("This device is not in the profile.")
        if udid not in s.jobs or s.jobs[udid].state != "running":
            mac = devices.this_mac()
            s.jobs[udid] = (devices.MacInstall(s.output, s.info["bundleID"], workdir()) if mac and mac["udid"] == udid
                            else devices.Install(udid, s.folder))

    def do_mac_info(self):
        """This Mac in the form of the devices in the event. None if it cannot run iOS apps."""
        mac = devices.this_mac()
        return mac and {"id": mac["udid"], "name": "This Mac", "model": mac["model"], "type": mac["type"], "os": mac["os"],
                        "online": True, "link": ""}

    def do_install_close(self):
        s, self.session = self.session, None
        if s:
            s.close()

    def do_device_apps(self, udid):
        """All apps on a device that are not from Apple."""
        with self.looking:
            return {"items": devices.apps(udid)}

    def do_update_install(self, path, options, identity, udid):
        """Sign a new version and install it, apart from the app that is open on the install screen."""
        self.updates.pop(udid + " " + options.get("bundle_id", ""), None)
        self.last.pop("updates", None)  # it can end the same way as the last time
        with self.busy:
            app, opt, chosen = self.prepare(path, options, identity)
            if not chosen or not chosen.profile.allows(udid):
                raise SignError("This device is not in the profile.")
            tmp = workdir()
            try:
                folder, output, _ = core.build(app, opt, chosen, tmp, lambda step: None)
            except BaseException:
                shutil.rmtree(tmp, ignore_errors=True)
                raise
            self.updates[udid + " " + opt.bundle_id] = devices.Install(udid, folder, lambda: shutil.rmtree(tmp, ignore_errors=True))
            self.awake.set()
            if opt.remove_original and not os.path.samefile(path, output):
                try:
                    trash(path)
                except OSError:
                    pass  # it stays in the library, the update goes on

    # -- pairing -----------------------------------------------------------
    def companion(self, identity):
        with self.busy:
            return core.companion(self.identity(identity))

    def do_companion_info(self):
        """Which version of the iPhone app comes with Sign. The build number tells versions apart."""
        source = core.companion_source()
        app = source and ipa.App(source)
        return {"version": app.version, "build": app.build, "icon": b64(app.icon)} if app else None

    def do_companion_install(self, udid, identity):
        """Install the iPhone app that comes with Sign."""
        if not self.identity(identity).profile.allows(udid):
            raise SignError("This device is not in the profile.")
        path, tmp = self.companion(identity), workdir()
        try:
            ipa.unpack(path, tmp)
            self.companions[udid] = devices.Install(udid, ipa.find_app(tmp), lambda: shutil.rmtree(tmp, ignore_errors=True))
        except BaseException:
            shutil.rmtree(tmp, ignore_errors=True)
            raise
        self.awake.set()

    def do_pair_open(self, identity=None):
        """Open the link that pairs an iPhone, or replace it with a new one. The page installs the iPhone app if it is missing."""
        def prepare():
            if not identity:
                raise SignError("Add a certificate, and the page can also install Sign on your iPhone.")
            return ipa.App(self.companion(identity))
        if self.pairing:
            self.pairing.restart()
        else:
            self.last.pop("pairing", None)
            self.last.pop("pairing.hello", None)
            self.pairing = ota.Pairing(prepare)
            self.awake.set()

    def do_pair_close(self):
        p, self.pairing = self.pairing, None
        if p:
            p.close()

    def do_pair_answer(self, hello, reply=None):
        if self.pairing:
            self.pairing.answer(base64.b64decode(hello), base64.b64decode(reply) if reply else None)

    # -- sync --------------------------------------------------------------
    def do_sync_certs(self):
        """All certificates that work here, and the digests of all files."""
        for path in certs._files():
            with open(path, "rb"):  # a file that cannot be read must not look deleted
                pass
        lib = self.library(fresh=True)

        def read(path):
            with open(path, "rb") as f:
                return b64(f.read())
        return {"files": [item.digest[:16] for item in lib.keys + lib.profiles],
                "items": [{"p12": read(i.key.path), "profile": read(i.profile.path), "password": i.key.password}
                          for i in lib.identities]}

    def do_sync_put(self, p12, profile, password, name=None):
        with self.busy:
            certs.put(base64.b64decode(p12), base64.b64decode(profile), password, name)
            self.lib = None

    def do_sync_secret(self, name, value=None):
        """The secret all keys for sync come from. It lives in the keychain."""
        account = "sync-" + name
        if value:
            certs._keychain_set(account, value)
        stored = certs._keychain_get(account)
        if value and stored != value:
            raise SignError("The keychain did not keep the key for sync.")
        return stored

    # -- live state ----------------------------------------------------------
    def do_devices_watch(self, on):
        if self.watch:
            self.watch.stop()
        self.watch = devices.Watcher() if on else None
        self.awake.set()

    def pulse(self):
        """Turn the polled state of the worker threads into events. Sleeps while there are none."""
        while True:
            self.awake.clear()
            w, s, p = self.watch, self.session, self.pairing
            jobs = {u: {"state": j.state, "detail": j.detail} for u, j in list(self.companions.items())}
            if jobs:
                self.event("companions", jobs)
            updates = {u: {"state": j.state, "detail": j.detail} for u, j in list(self.updates.items())}
            if updates:
                self.event("updates", updates)
            if not (w or s or p or any(j["state"] == "running" for j in [*jobs.values(), *updates.values()])):
                self.awake.wait()
                continue
            if w and w.loaded:
                self.event("devices", {"error": w.error, "items": [
                    {"id": d.udid, "name": d.name, "model": d.model, "type": d.type, "os": d.os, "online": d.online, "link": d.link}
                    for d in w.devices]})
            if s and s.server:
                self.event("link", self.link(s.server))
            if s:
                self.event("installs", {u: {"state": j.state, "detail": j.detail} for u, j in list(s.jobs.items())})
            if p:
                self.event("pairing", dict(self.link(p), note=p.note))
                self.event("pairing.hello", {"hello": b64(p.guest) if p.reply is None else None, "link": p.link})
            self.awake.wait(0.15 if s or p else 0.5)

    @staticmethod
    def link(server):
        url = server.link
        return {"status": server.status, "url": url, "error": server.error, "activity": server.activity,
                "progress": round(server.sent / max(1, server.total), 2), "code": matrix(url) if url else None}


def main():
    out = os.fdopen(os.dup(1), "w", encoding="utf-8")
    os.dup2(2, 1)  # nothing else may write into the protocol
    bridge = Bridge(out)

    def leave(signum, frame):
        raise SystemExit(0)
    signal.signal(signal.SIGTERM, leave)
    threading.Thread(target=bridge.pulse, daemon=True).start()
    try:
        for line in sys.stdin:
            if line.strip():
                threading.Thread(target=bridge.handle, args=(json.loads(line),), daemon=True).start()
    finally:
        with bridge.busy:  # let a running job finish, so its files can be removed
            bridge.do_install_close()
            bridge.do_pair_close()
            for job in [*bridge.companions.values(), *bridge.updates.values()]:
                job.cancel()


if __name__ == "__main__":
    main()
