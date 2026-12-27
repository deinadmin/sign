"""JSON-lines interface for the Mac app.

stdin:   {"id": 1, "method": "ipa.open", "params": {...}}
stdout:  {"id": 1, "result": ...} or {"id": 1, "error": "message"}
         {"event": "devices", "data": ...} at any time

Closing stdin ends the process, the tunnel and all temporary files.
"""
import base64
import calendar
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


def b64(data):
    return base64.b64encode(data).decode() if data else None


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
        self.watch = None
        self.last = {}
        self.busy = threading.Lock()  # one signing or unpacking job at a time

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
            "id": self.identity_id(i), "name": i.key.name, "kind": i.profile.kind, "team": i.profile.team,
            "profileName": i.profile.name, "appID": i.profile.app_id, "expires": calendar.timegm(i.expires.timetuple()),
            "days": i.days, "problem": i.problem, "allDevices": i.profile.all_devices,
            "devices": i.profile.devices or [], "path": i.key.path,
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
                "hasWatch": app.has_watch, "encrypted": app.encrypted, "icon": b64(app.icon)}

    def do_ipa_recent(self):
        out = []
        for path in core.recent_ipas(scan=False)[:4]:
            try:
                out.append(self.describe(ipa.App(path)))
            except (SignError, OSError):
                continue
        return out

    def do_ipa_open(self, path):
        if not core.is_ipa(path):
            raise SignError("This is not an IPA file.")
        info = self.describe(ipa.App(path))
        remember_ipa(path)
        return info

    def do_ipa_sign(self, path, identity, options):
        with self.busy:
            chosen = self.identity(identity)
            if chosen.problem:
                raise SignError("This certificate cannot be used: " + chosen.problem)
            app = ipa.App(path)
            opt = ipa.Options(app)
            for name, value in options.items():
                if not hasattr(opt, name):
                    raise SignError("Unknown option: " + name)
                setattr(opt, name, value.strip() if isinstance(value, str) else value)
                problem = core.check_field(name, getattr(opt, name))
                if problem:
                    raise SignError(problem)
            tmp = workdir()
            try:
                self.last.pop("progress", None)
                folder, output, warnings = core.build(app, opt, chosen, tmp, lambda s: self.event("progress", s))
                signed = self.describe(ipa.App(output))
            except BaseException:
                shutil.rmtree(tmp, ignore_errors=True)
                raise
            self.start(Session(folder, output, tmp, chosen.profile, signed))
            return dict(signed, warnings=warnings, devices=chosen.profile.devices or [],
                        allDevices=chosen.profile.all_devices)

    def do_signed_list(self):
        out = []
        for path in core.signed_files():
            try:
                out.append(dict(self.describe(ipa.App(path)), date=os.path.getmtime(path)))
            except (SignError, OSError):
                continue
        return {"folder": SIGNED, "items": out}

    def do_signed_open(self, path):
        with self.busy:
            app, tmp = ipa.App(path), workdir()
            try:
                ipa.unpack(path, tmp)
                folder = ipa.find_app(tmp)
                profile = certs.Profile(os.path.join(folder, "embedded.mobileprovision"))
            except BaseException:
                shutil.rmtree(tmp, ignore_errors=True)
                raise
            info = self.describe(app)
            self.start(Session(folder, path, tmp, profile, info))
            return dict(info, warnings=[], devices=profile.devices or [], allDevices=profile.all_devices)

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
        if not s.profile.allows(udid):
            raise SignError("This device is not in the profile.")
        if udid not in s.jobs or s.jobs[udid].state != "running":
            s.jobs[udid] = devices.Install(udid, s.folder)

    def do_install_close(self):
        s, self.session = self.session, None
        if s:
            s.close()

    # -- live state ----------------------------------------------------------
    def do_devices_watch(self, on):
        if self.watch:
            self.watch.stop()
        self.watch = devices.Watcher() if on else None

    def pulse(self):
        """Turn the polled state of the worker threads into events."""
        while True:
            w, s = self.watch, self.session
            if w and w.loaded:
                self.event("devices", {"error": w.error, "items": [
                    {"id": d.udid, "name": d.name, "model": d.model, "os": d.os, "online": d.online, "link": d.link}
                    for d in w.devices]})
            if s and s.server:
                v = s.server
                url = v.url
                self.event("link", {"status": v.status, "url": url, "error": v.error, "activity": v.activity,
                                    "progress": round(v.sent / max(1, v.total), 2),
                                    "code": self.code(url) if url else None})
            if s:
                self.event("installs", {u: {"state": j.state, "detail": j.detail} for u, j in list(s.jobs.items())})
            time.sleep(0.15)

    def code(self, url):
        if self.last.get("_code", (None,))[0] != url:
            self.last["_code"] = (url, matrix(url))
        return self.last["_code"][1]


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


if __name__ == "__main__":
    main()
