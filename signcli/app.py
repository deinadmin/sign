"""The `sign` command: menus and flows."""
import os
import re
import shutil
import subprocess
import sys
import threading
import time

from . import certs, devices, ipa, ota, tweaks
from .core import build, check_field, is_ipa, recent_ipas, signed_files
from .paths import (CERTS, TWEAKS, SignError, clean_path, remember_ipa, short, trash,
                    workdir)
from .tui import (BACK, Item, Line, Term, accent, ask, ask_path, bold, choose, confirm, dim, error, green,
                  message, move, pad, red, run, size, spinner, width, window, wrap, yellow)
from .vendor.qrcodegen import QrCode

USAGE = """sign: re-sign IPA files and install them on your devices

  sign              open the menu
  sign <file.ipa>   go straight to the signing options
  sign --help       show this help

Certificates (.p12 + .mobileprovision) are found anywhere in this
folder: %s"""


class UI:
    def __init__(self, term):
        self.t = term
        self.ocsp = {}  # profile digest -> "checking" | "valid" | "revoked" | "expired" | None

    # -- menu ---------------------------------------------------------------
    def menu(self):
        cursor = 0
        while True:
            ready = signed_files()
            items = [Item("Sign IPA", self.sign_ipa),
                     Item("Install signed IPA", self.install_signed, dim("%d" % len(ready)) if ready else ""),
                     Item("Manage certificates", self.certificates),
                     Item("Manage tweaks", self.tweaks, dim("%d" % len(tweaks.library())) if tweaks.library() else ""),
                     Item("Quit", None)]
            action = choose(self.t, [], items, keys="↑↓ move   ↵ select   esc quit", cursor=cursor)
            if action in (BACK, None):
                return
            cursor = [i.value for i in items].index(action)
            self.guard(action)

    def guard(self, action, *args):
        try:
            return action(*args)
        except (SignError, OSError) as e:
            error(self.t, ["Error"], e)

    # -- sign ---------------------------------------------------------------
    def sign_ipa(self, path=None):
        crumbs = ["Sign IPA"]
        given = path is not None
        while True:
            if path is None:
                path = ask_path(self.t, crumbs, "Which IPA?", is_ipa, recent_ipas())
                if path is BACK:
                    return
            app = run(self.t, crumbs, lambda step: (step("Reading " + os.path.basename(path)), ipa.App(path))[1])
            if app.encrypted and not confirm(self.t, crumbs, [
                    yellow("This app is still encrypted by the App Store."),
                    "It will be signed, but it cannot start on any device.",
                    "You need a decrypted IPA."], "Continue anyway"):
                path = None
                if given:
                    return
                continue
            remember_ipa(path)
            opt = ipa.Options(app)
            while self.options(app, opt):
                identity = self.pick_identity(crumbs + [app.name, "Certificate"])
                if identity is not BACK and self.build(app, opt, identity):
                    return
            if given:
                return
            path = None

    def options(self, app, opt):
        """Edit options in place. Returns False when the user goes back."""
        crumbs, cursor, edit, problem = ["Sign IPA", app.name], 0, None, None
        while True:
            fields = [("text", "Name", "name"), ("text", "Bundle ID", "bundle_id"), ("text", "Version", "version"),
                      ("text", "Build", "build"), ("text", "Minimum iOS", "min_ios"), ("icon", "Icon", "icon"),
                      ("tweaks", "Tweaks", "tweaks"), None,
                      ("bool", "Remove device restrictions", "any_device")]
            if app.extensions:
                fields.append(("bool", "Remove app extensions (%d)" % len(app.extensions), "no_extensions"))
            if app.has_watch:
                fields.append(("bool", "Remove watch app", "no_watch"))
            fields += [("bool", "Show documents in Files app", "file_sharing"),
                       ("bool", "Allow 120 Hz", "promotion"), None, ("next", "Choose certificate", None)]
            active = [f for f in fields if f]
            cursor = min(cursor, len(active) - 1)
            w, h = self.t.size
            rows = []
            for f in fields:
                if not f:
                    rows.append([""])
                    continue
                on = f is active[cursor]
                kind, label, attr = f
                value = getattr(opt, attr) if attr else None
                head = (accent("❯ ") if on else "  ")
                if kind == "bool":
                    text = head + (accent("[✓] ") if value else dim("[ ] ")) + (bold(label) if on else label)
                elif kind == "next":
                    text = head + (accent(bold(label + " →")) if on else label + " →")
                else:
                    if on and edit:
                        shown = edit.render(max(10, w - 22))
                    elif kind == "text":
                        shown = (value or dim("not set")) if value == getattr(app, attr) else accent(value or "not set")
                    elif kind == "icon":
                        shown = accent(os.path.basename(value)) if value else dim("original")
                    else:
                        shown = accent(", ".join(map(os.path.basename, value))) if value else dim("none")
                    text = head + pad(bold(label) if on else label, 14) + shown
                rows.append([text])
            info = "%s   %s   iOS %s+" % (os.path.basename(app.path), size(app.size), app.min_ios or "?")
            body = [dim(info), ""] + window(rows, fields.index(active[cursor]), max(5, h - 7))[0]
            body += ["", red(problem)] if problem else []
            self.t.draw(crumbs, body, "↵ save   esc undo" if edit else "↑↓ move   ↵ change   esc back")
            key = self.t.key(0.5)
            kind, label, attr = active[cursor]
            if edit:
                if key == "esc":
                    edit = problem = None
                elif key in ("enter", "up", "down", "tab"):
                    value = edit.text.strip()
                    problem = check_field(attr, value)
                    if not problem:
                        setattr(opt, attr, value)
                        edit = None
                        cursor = move("down" if key == "enter" else key, cursor, len(active))
                else:
                    edit.handle(key)
            elif key == "esc":
                return False
            elif key in ("enter", " ") or (key == "right" and kind == "next"):
                if kind == "next" and key != " ":
                    return True
                if kind == "bool":
                    setattr(opt, attr, not getattr(opt, attr))
                elif kind == "text":
                    edit = Line(getattr(opt, attr))
                elif kind == "tweaks":
                    self.pick_tweaks(crumbs + ["Tweaks"], opt)
                elif kind == "icon":
                    self.pick_icon(crumbs + ["Icon"], opt)
            else:
                cursor = move(key, cursor, len(active))

    def pick_icon(self, crumbs, opt):
        if opt.icon:
            opt.icon = None
            return
        path = ask_path(self.t, crumbs, "Which image?", lambda p: p.lower().endswith((".png", ".jpg", ".jpeg", ".heic")),
                        hint="Square PNG or JPEG, ideally 1024 × 1024.")
        if path is not BACK:
            opt.icon = path

    def pick_tweaks(self, crumbs, opt):
        cursor = 0
        while True:
            lib = tweaks.library()
            opt.tweaks = [t for t in opt.tweaks if t in lib]
            items = [Item((accent("[✓] ") if t in opt.tweaks else dim("[ ] ")) + os.path.basename(t), t,
                          dim(size(tweaks.size(t)))) for t in lib]
            items += [Item("Add from file…", "add"), Item("Done", BACK)]
            pick = choose(self.t, crumbs, items, keys="↑↓ move   ↵ toggle   esc done", cursor=cursor, hotkeys=" ")
            pick = pick[1] if isinstance(pick, tuple) else pick
            if pick is BACK:
                return
            if pick == "add":
                new = self.add_tweak(crumbs)
                if new:
                    opt.tweaks.append(new)
                continue
            cursor = lib.index(pick)
            opt.tweaks.remove(pick) if pick in opt.tweaks else opt.tweaks.append(pick)

    # -- certificates --------------------------------------------------------
    def check_ocsp(self, profile, force=False):
        if profile.digest in self.ocsp and not force:
            return
        self.ocsp[profile.digest] = "checking"

        def work():
            self.ocsp[profile.digest] = certs.revocation(profile)
        threading.Thread(target=work, daemon=True).start()

    def status(self, identity):
        state = self.ocsp.get(identity.profile.digest)
        if identity.problem:
            return red("✗ " + identity.problem)
        if state == "revoked":
            return red("✗ revoked by Apple")
        days = "%d days left" % identity.days
        if state == "checking":
            return dim(spinner() + " checking")
        if state == "valid":
            return green("● valid") + dim("  " + days)
        return yellow("● not verified") + dim("  " + days)

    def identity_items(self, lib, names):
        items = []
        for i in lib.identities:
            p = i.profile
            if p.all_devices:
                who = "all devices"
            else:
                known = [names[u] for u in p.devices or [] if u in names]
                rest = len(p.devices or []) - len(known)
                who = ", ".join(known + (["%d %s" % (rest, "other" if known else "device" if rest == 1 else "devices")]
                                         if rest else []))
            items.append(Item(i.key.name, i, self.status(i), "%s for %s" % (p.kind, who or "no devices")))
        items += [Item(os.path.basename(k.path), k, yellow("password needed")) for k in lib.locked]
        items += [Item(k.name, k, red("no matching .mobileprovision")) for k in lib.lonely]
        return items

    def cert_list(self, crumbs, extra, keys, hotkeys=""):
        """Shared list for picking and managing. Yields the user's choice."""
        lib = run(self.t, crumbs, lambda step: (step("Reading certificates"), certs.Library())[1])
        for i in lib.identities:
            self.check_ocsp(i.profile)
        watch = devices.Watcher(5)
        intro = [] if lib.keys else ["No certificate found yet.",
                                     dim("Put your .p12 and .mobileprovision into " + short(CERTS))]
        try:
            return choose(self.t, crumbs, lambda: self.identity_items(lib, {d.udid: d.name for d in watch.devices})
                          + extra, intro=intro, keys=keys, hotkeys=hotkeys, live=True)
        finally:
            watch.stop()

    def unlock(self, crumbs, key):
        def check(text):
            return None if key.unlock(text) else "Wrong password."
        if ask(self.t, crumbs, "Password for " + os.path.basename(key.path), mask=True, check=check,
               intro=[dim("Saved in your macOS Keychain.")]) is not BACK:
            key.remember()

    def pick_identity(self, crumbs):
        while True:
            pick = self.cert_list(crumbs, [Item("Add certificate…", "add")], "↑↓ move   ↵ sign with it   esc back")
            if pick is BACK:
                return BACK
            if pick == "add":
                self.guard(self.add_cert, crumbs)
            elif isinstance(pick, certs.Key):
                if pick.password is None:
                    self.unlock(crumbs, pick)
                else:
                    message(self.t, crumbs, ["This certificate has no matching provisioning profile.",
                                             "Add the .mobileprovision file that belongs to it."])
            elif pick.problem:
                error(self.t, crumbs, "This certificate cannot be used: " + pick.problem)
            elif self.ocsp.get(pick.profile.digest) == "revoked":
                if confirm(self.t, crumbs, [red("Apple has revoked this certificate."),
                                            "Apps signed with it will not install or open."], "Sign anyway"):
                    return pick
            else:
                return pick

    def add_cert(self, crumbs):
        ok = (".p12", ".pfx", ".mobileprovision", ".zip")
        path = ask_path(self.t, crumbs + ["Add"], "Which certificate?", lambda p: p.lower().endswith(ok) or
                        (os.path.isdir(p) and any(n.lower().endswith(ok[:3]) for n in os.listdir(p))),
                        hint="A .p12, .mobileprovision, .zip, or a folder with both.")
        if path is not BACK:
            certs.add(path)

    def certificates(self):
        crumbs = ["Certificates"]
        while True:
            pick = self.cert_list(crumbs, [Item("Add certificate…", "add")], "↑↓ move   ↵ details   esc back")
            if pick is BACK:
                return
            if pick == "add":
                self.guard(self.add_cert, crumbs)
            elif isinstance(pick, certs.Key) and pick.password is None:
                self.unlock(crumbs, pick)
            else:
                self.guard(self.cert_details, crumbs, pick)

    def cert_details(self, crumbs, pick):
        key = pick.key if isinstance(pick, certs.Identity) else pick
        profile = pick.profile if isinstance(pick, certs.Identity) else None
        while True:
            rows = [("File", os.path.basename(key.path))]
            if profile:
                rows += [("Profile", os.path.basename(profile.path)), ("Name", profile.name), ("Team", profile.team),
                         ("Type", profile.kind), ("App ID", profile.app_id),
                         ("Expires", pick.expires.strftime("%d %b %Y")),
                         ("Devices", "all" if profile.all_devices else ", ".join(profile.devices or []) or "none")]
            items = ([Item("Check status with Apple", "check")] if profile else []) + \
                [Item("Show in Finder", "finder"), Item("Delete…", "delete")]
            intro = [pad(dim(a), 10) + b for a, b in rows]
            if profile:
                intro.append(pad(dim("Status"), 10) + self.status(pick))
            action = choose(self.t, crumbs + [key.name], items, intro=intro)
            if action is BACK:
                return
            if action == "finder":
                subprocess.run(["open", "-R", key.path])
            elif action == "check":
                self.check_ocsp(profile, force=True)
                run(self.t, crumbs + [key.name], lambda step: (step("Asking Apple"), self.wait_ocsp(profile)))
            elif confirm(self.t, crumbs + [key.name], ["Move this certificate to the Trash?"], "Move to Trash"):
                certs.remove(key, profile)
                return

    def wait_ocsp(self, profile):
        while self.ocsp[profile.digest] == "checking":
            time.sleep(0.1)

    # -- tweaks --------------------------------------------------------------
    def add_tweak(self, crumbs):
        path = ask_path(self.t, crumbs + ["Add"], "Which tweak?", lambda p: p.lower().endswith(tweaks.KINDS),
                        hint="A .dylib, .deb, .framework or .bundle.")
        return None if path is BACK else self.guard(tweaks.add, path)

    def tweaks(self):
        crumbs = ["Tweaks"]
        while True:
            lib = tweaks.library()
            items = [Item(os.path.basename(t), t, dim(size(tweaks.size(t)))) for t in lib]
            items += [Item("Add tweak…", "add"), Item("Open folder", "open")]
            pick = choose(self.t, crumbs, items, keys="↑↓ move   ↵ select   d delete   esc back", hotkeys="d",
                          intro=[] if lib else ["No tweaks yet.", dim("They are stored in " + short(TWEAKS))])
            hot = isinstance(pick, tuple)
            pick = pick[1] if hot else pick
            if pick is BACK:
                return
            if pick == "add" and not hot:
                self.add_tweak(crumbs)
            elif pick == "open" and not hot:
                os.makedirs(TWEAKS, exist_ok=True)
                subprocess.run(["open", TWEAKS])
            elif pick in lib:
                name = os.path.basename(pick)
                action = "delete" if hot else choose(self.t, crumbs + [name], [
                    Item("Show in Finder", "finder"), Item("Delete…", "delete")])
                if action == "finder":
                    subprocess.run(["open", "-R", pick])
                elif action == "delete":
                    if confirm(self.t, crumbs + [name], ["Move this tweak to the Trash?"], "Move to Trash"):
                        self.guard(trash, pick)

    # -- build and install ----------------------------------------------------
    def build(self, app, opt, identity):
        """Sign and open the install screen. True when finished."""
        crumbs = ["Sign IPA", opt.name]
        tmp = workdir()
        try:
            try:
                folder, output, warnings = run(self.t, crumbs, lambda step: build(app, opt, identity, tmp, step))
            except (SignError, OSError) as e:
                error(self.t, crumbs, e)
                return False
            if warnings:
                lines = [yellow("The app may crash at launch:")]
                for text in warnings:
                    lines += ["  " + l for l in wrap(text, max(20, self.t.size[0] - 8))]
                if choose(self.t, crumbs, [Item("Continue to install", True), Item("Back to options", False)],
                          intro=lines) is not True:
                    return False
            self.install(crumbs + ["Install"], folder, output, opt.name, opt.bundle_id, opt.version, app.icon,
                         identity.profile)
            return True
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def install_signed(self):
        crumbs = ["Install"]
        while True:
            files = signed_files()
            items = [Item(os.path.basename(p), p, dim("%s  %s" % (
                size(os.path.getsize(p)), time.strftime("%d %b %H:%M", time.localtime(os.path.getmtime(p))))))
                for p in files]
            pick = choose(self.t, crumbs, items, keys="↑↓ move   ↵ install   d delete   esc back", hotkeys="d",
                          intro=[] if files else ["No signed apps yet.", dim("Use “Sign IPA” first.")])
            if pick is BACK:
                return
            if isinstance(pick, tuple):
                if confirm(self.t, crumbs, ["Move %s to the Trash?" % os.path.basename(pick[1])], "Move to Trash"):
                    self.guard(trash, pick[1])
                continue
            tmp = workdir()
            try:
                def prepare(step):
                    step("Unpacking")
                    app = ipa.App(pick)
                    ipa.unpack(pick, tmp)
                    folder = ipa.find_app(tmp)
                    return app, folder, certs.Profile(os.path.join(folder, "embedded.mobileprovision"))
                app, folder, profile = run(self.t, crumbs, prepare)
                self.install(crumbs + [app.name], folder, pick, app.name, app.bundle_id, app.version, app.icon, profile)
            finally:
                shutil.rmtree(tmp, ignore_errors=True)

    def install(self, crumbs, folder, output, name, bundle_id, version, icon, profile):
        """Devices on the left (live), QR code on the right."""
        server = ota.Server(output, name, bundle_id, version, icon)
        watch = devices.Watcher()
        jobs, cursor, note, qr = {}, 0, "", (None, [])

        def start(d):
            job = jobs.get(d.udid)
            if d.online and profile.allows(d.udid) and not (job and job.state == "running"):
                jobs[d.udid] = devices.Install(d.udid, folder)
        try:
            while True:
                devs = watch.devices
                cursor = min(cursor, max(0, len(devs) - 1))
                if server.url != qr[0]:
                    qr = (server.url, qr_lines(server.url) if server.url else [])
                w, h = self.t.size
                right = self.qr_panel(server, qr[1])
                right_w = max(map(width, right))
                wide = w >= right_w + 40
                left_w = w - right_w - 7 if wide else w - 4
                left = self.device_panel(watch, devs, cursor, jobs, profile, left_w)
                left += ["", dim("Saved as " + os.path.basename(output))] + ([green(note)] if note else [])
                if wide:
                    n = max(len(left), len(right))
                    left += [""] * (n - len(left))
                    right += [""] * (n - len(right))
                    body = [pad(a, left_w) + "   " + b for a, b in zip(left, right)]
                elif len(left) + len(right) + 5 <= h:
                    body = left + [""] + right
                else:
                    body = left + ["", yellow("Make the window larger to see the QR code.")]
                self.t.draw(crumbs, body, "↵ install   a all   c copy link   r new link   f Finder   esc done")
                key = self.t.key(0.1)
                if key == "esc":
                    if any(j.state == "running" for j in jobs.values()) or server.activity == "downloading":
                        if not confirm(self.t, crumbs, ["An installation is still running."], "Stop it", "Keep going"):
                            continue
                    return
                if key == "enter" and devs:
                    start(devs[cursor])
                elif key == "a":
                    for d in devs:
                        start(d)
                elif key == "c" and server.url:
                    subprocess.run(["pbcopy"], input=server.url.encode())
                    note = "Link copied."
                elif key == "r" and server.status != "starting":
                    note = ""
                    server.restart()
                elif key == "f":
                    subprocess.run(["open", "-R", output])
                else:
                    cursor = move(key, cursor, len(devs))
        finally:
            watch.stop()
            for job in jobs.values():
                job.cancel()
            server.close()

    def device_panel(self, watch, devs, cursor, jobs, profile, w):
        out = [bold("Devices"), ""]
        if not devs:
            text = watch.error or ("No device found. Connect one by USB or Wi-Fi." if watch.loaded else None)
            return out + (wrap(text, w) if text else [dim(spinner() + " searching")])
        for i, d in enumerate(devs):
            job = jobs.get(d.udid)
            if job and job.state == "running":
                state = accent(spinner() + " installing")
            elif job and job.state == "done":
                state = green("✓ installed")
            elif job:
                state = red("✗ " + job.detail)
            elif not profile.allows(d.udid):
                state = red("✗ not in this profile")
            elif not d.online:
                state = dim("○ offline")
            else:
                state = green("● ready")
            usable = d.online and profile.allows(d.udid)
            name = bold(d.name) if i == cursor and usable else d.name if usable else dim(d.name)
            info = " · ".join(x for x in (re.sub(r" \(.*", "", d.model), "iOS " + d.os if d.os else "", d.link) if x)
            out.append((accent("❯ ") if i == cursor else "  ") + name)
            out.append("  " + dim(info))
            out += ["  " + (l if n == 0 else red("  " + l)) for n, l in enumerate(wrap(state, w - 4))] + [""]
        return out[:-1]

    def qr_panel(self, server, code):
        if server.status == "failed":
            return [bold("Scan to install"), ""] + [red(l) for l in wrap(server.error, 36)] + ["", "Press r to try again."]
        if not server.url:
            return [bold("Scan to install"), "", dim(spinner() + " opening secure link"), "", dim("This takes about 10 seconds.")]
        state = {None: dim("Scan with the Camera app"), "opened": accent("Link opened, waiting for download"),
                 "downloading": accent("%s downloading  %d %%" % (spinner(), 100 * server.sent // server.total)),
                 "downloaded": green("✓ downloaded by the device")}[server.activity]
        return code + [state]


# -- helpers ------------------------------------------------------------------
def qr_lines(text):
    """QR code drawn with half blocks, black on white in every theme."""
    code = QrCode.encode_text(text, QrCode.Ecc.LOW)
    n, edge = code.get_size(), 2
    rows = []
    for y in range(-edge, n + edge, 2):
        cells = ""
        for x in range(-edge, n + edge):
            cells += {(0, 0): " ", (1, 0): "▀", (0, 1): "▄", (1, 1): "█"}[
                int(code.get_module(x, y)), int(code.get_module(x, y + 1))]
        rows.append("\x1b[38;5;16;48;5;231m" + cells + "\x1b[0m")
    return rows


def main(args):
    if args and args[0] in ("-h", "--help"):
        print(USAGE % short(os.path.dirname(CERTS)))
        return 0
    path = clean_path(args[0]) if args else None
    if len(args) > 1 or (args and args[0].startswith("-")):
        print(USAGE % short(os.path.dirname(CERTS)), file=sys.stderr)
        return 2
    if path and not is_ipa(path):
        print("Not an IPA file: " + args[0], file=sys.stderr)
        return 1
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        print("sign needs an interactive terminal.", file=sys.stderr)
        return 1
    try:
        with Term() as term:
            ui = UI(term)
            if path:
                ui.guard(ui.sign_ipa, path)
            else:
                ui.menu()
    except KeyboardInterrupt:
        return 130
    return 0
