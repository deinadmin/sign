"""Over-the-air install and pairing: local web server plus a temporary HTTPS tunnel.

iOS only installs from an HTTPS address with a trusted certificate, so the
server (loopback only, random path) is published through a Cloudflare quick
tunnel for as long as the install or pairing screen is open.
"""
import html
import http.client
import json
import os
import plistlib
import re
import secrets
import socket
import ssl
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import quote

from .paths import SignError, tool

PAGE = """<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">
<title>Install {name}</title><style>
:root{{color-scheme:light dark}}
body{{font:17px/1.45 -apple-system,system-ui,sans-serif;margin:0;min-height:100svh;display:grid;place-items:center;text-align:center}}
main{{padding:24px;max-width:340px}}img{{width:96px;height:96px;border-radius:22px}}
h1{{font-size:24px;margin:16px 0 2px}}p{{opacity:.65;margin:0 0 24px}}small{{display:block;opacity:.65;margin-top:20px}}
a{{display:block;background:#0a6cff;color:#fff;text-decoration:none;font-weight:600;padding:14px;border-radius:14px}}
</style></head><body><main>{icon}<h1>{name}</h1><p>{version}</p>
<a href="{link}">Install</a><small>Tap Install, confirm, then check your Home Screen.</small></main>
<script>location.href={link_js}</script></body></html>"""


# The part after # stays on the phone: browsers never send it, so neither the tunnel nor a log sees the key.
PAIR_PAGE = """<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">
<meta name="referrer" content="no-referrer"><title>Pair with Sign</title><style>
:root{color-scheme:light dark}
body{font:17px/1.45 -apple-system,system-ui,sans-serif;margin:0;min-height:100svh;display:grid;place-items:center;text-align:center}
main{padding:24px;max-width:340px}img{width:96px;height:96px;border-radius:22px;margin-bottom:16px}
h1{font-size:24px;margin:0 0 6px}p{opacity:.65;margin:0 0 24px}small{display:block;opacity:.65;margin-top:20px}
a{display:block;background:#0a6cff;color:#fff;text-decoration:none;font-weight:600;padding:14px;border-radius:14px;margin-top:10px}
a.second{background:rgba(120,120,128,.18);color:inherit}[hidden]{display:none}
</style></head><body><main>%(icon)s
<section id="opening"><h1>Opening Sign</h1><p>Tap Open when Safari asks.</p></section>
<section id="missing" hidden><h1>Pair with your Mac</h1><p>%(hint)s</p>
<a id="open" href="#">Open Sign</a>%(install)s<small>Keep the code open on your Mac until you are done.</small></section>
<section id="other" hidden><h1>Open this on your iPhone</h1><p>Scan the code on your Mac with the camera of your iPhone or iPad.</p></section>
<section id="broken" hidden><h1>This link is incomplete</h1><p>Scan the code on your Mac again.</p></section>
<noscript><p>Turn on JavaScript for this page, then scan the code again.</p></noscript>
</main><script>
const show = id => document.querySelectorAll("section").forEach(s => s.hidden = s.id !== id);
const phone = /iPhone|iPad|iPod/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);
if (!/^#1\.[\w-]{43}$/.test(location.hash)) show("broken");
else if (!phone) show("other");
else {
  const link = "sign://pair?link=" + encodeURIComponent(location.href);
  document.getElementById("open").href = link;
  // Without the app, Safari shows an error for this address. So try only once, then leave it to the button.
  let tried = false;
  try { tried = sessionStorage.tried; sessionStorage.tried = 1; } catch {}
  if (tried) show("missing");
  else { location.href = link; setTimeout(() => show("missing"), 2000); }
}
</script></body></html>"""


class Server:
    def __init__(self, ipa, name, bundle_id, version, icon=None):
        self.ipa, self.name, self.bundle_id, self.version, self.icon = ipa, name, bundle_id, version, icon
        self.token = secrets.token_urlsafe(6)
        self.url = self.error = self._tunnel = None
        self.status, self.sent = "starting", 0
        self.total = os.path.getsize(ipa) if ipa else 0
        self.activity = None  # None, "opened", "downloading", "downloaded"
        self._closed = False
        self._http = ThreadingHTTPServer(("127.0.0.1", 0), self._handler())
        self._http.daemon_threads = True
        self.port = self._http.server_address[1]
        threading.Thread(target=self._http.serve_forever, daemon=True).start()
        self.restart()

    @property
    def link(self):
        """What the QR code holds, once the tunnel is ready."""
        return self.url

    # -- tunnel -----------------------------------------------------------
    def restart(self):
        self._kill()
        self.url, self.error, self.status = None, None, "starting"
        threading.Thread(target=self._open_tunnel, daemon=True).start()

    def _open_tunnel(self):
        try:
            proc = subprocess.Popen(
                [tool("cloudflared"), "tunnel", "--config", "/dev/null", "--no-autoupdate",
                 "--url", "http://127.0.0.1:%d" % self.port],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                text=True, errors="replace")
        except (OSError, SignError) as e:
            self.error, self.status = str(e), "failed"
            return
        self._tunnel = proc
        if self._closed:
            self._kill()
            return
        host, last = None, ""
        for line in proc.stderr:  # keep draining, or cloudflared blocks
            m = re.search(r"https://([a-z0-9-]+\.trycloudflare\.com)", line)
            if m and not host and m.group(1) != "api.trycloudflare.com":
                host = m.group(1)
                threading.Thread(target=self._wait_ready, args=(host, proc), daemon=True).start()
            if " ERR " in line:
                last = line.split(" ERR ", 1)[1].strip()
        if self._tunnel is proc and not self._closed:
            self.url, self.status = None, "failed"
            self.error = last or "The tunnel closed"

    def _wait_ready(self, host, proc):
        """Show the code only once the public address really answers."""
        deadline = time.time() + 60
        while time.time() < deadline and proc.poll() is None and self._tunnel is proc:
            try:
                if _probe(host, "/%s/ping" % self.token):
                    self.url, self.status = "https://%s/%s/" % (host, self.token), "ready"
                    return
            except (OSError, ValueError, http.client.HTTPException):
                pass
            time.sleep(1)
        if self._tunnel is proc and not self._closed:
            self.error, self.status = "The tunnel did not become reachable", "failed"

    def _kill(self):
        proc, self._tunnel = self._tunnel, None
        if proc and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(3)
            except subprocess.TimeoutExpired:
                proc.kill()

    def close(self):
        self._closed = True
        self._kill()
        self._http.shutdown()
        self._http.server_close()

    # -- content ----------------------------------------------------------
    def manifest(self, base):
        assets = [{"kind": "software-package", "url": base + "app.ipa"}]
        if self.icon:
            assets += [{"kind": k, "url": base + "icon.png"} for k in ("display-image", "full-size-image")]
        return plistlib.dumps({"items": [{"assets": assets, "metadata": {
            "bundle-identifier": self.bundle_id, "bundle-version": self.version,
            "kind": "software", "title": self.name}}]})

    @staticmethod
    def install_link(base):
        return "itms-services://?action=download-manifest&url=" + quote(base + "manifest.plist", safe="")

    def hello(self, body):
        return 404, "text/plain", b"Not found"

    def page(self, base):
        link = self.install_link(base)
        return PAGE.format(name=html.escape(self.name), version=html.escape(self.version),
                           icon='<img src="icon.png" alt="">' if self.icon else "",
                           link=html.escape(link), link_js=json.dumps(link)).encode()

    def _handler(server):
        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            timeout = 120

            def log_message(self, *args):
                pass

            def do_HEAD(self):
                self.do_GET()

            def do_POST(self):
                size = int(self.headers.get("Content-Length") or 0)
                if self.path != "/%s/hello" % server.token or not 0 < size <= 4096:
                    self.close_connection = True  # the body stays unread
                    return self.reply(404, "text/plain", b"Not found")
                self.reply(*server.hello(self.rfile.read(size)))

            def do_GET(self):
                prefix = "/%s/" % server.token
                if not self.path.startswith(prefix):
                    return self.reply(404, "text/plain", b"Not found")
                name = self.path[len(prefix):].split("?")[0]
                base = "https://%s%s" % (self.headers.get("Host", ""), prefix)
                if name == "ping":
                    self.reply(200, "text/plain", b"ok")
                elif name == "":
                    if server.activity in (None, "downloaded"):
                        server.activity = "opened"
                    self.reply(200, "text/html; charset=utf-8", server.page(base))
                elif name == "manifest.plist" and server.ipa:
                    self.reply(200, "application/xml", server.manifest(base))
                elif name == "icon.png" and server.icon:
                    self.reply(200, "image/png", server.icon)
                elif name == "app.ipa" and server.ipa:
                    self.send_ipa()
                else:
                    self.reply(404, "text/plain", b"Not found")

            def reply(self, code, kind, body):
                self.send_response(code)
                self.send_header("Content-Type", kind)
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                if self.command != "HEAD":
                    self.wfile.write(body)

            def send_ipa(self):
                start, end = 0, server.total - 1
                m = re.fullmatch(r"bytes=(\d*)-(\d*)", self.headers.get("Range", ""))
                partial = bool(m and (m.group(1) or m.group(2)))
                if partial:
                    if m.group(1):
                        start = int(m.group(1))
                        end = min(int(m.group(2) or end), end)
                    else:
                        start = max(0, server.total - int(m.group(2)))
                    if start > end:
                        self.send_response(416)
                        self.send_header("Content-Range", "bytes */%d" % server.total)
                        self.send_header("Content-Length", "0")
                        self.end_headers()
                        return
                self.send_response(206 if partial else 200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Length", str(end - start + 1))
                self.send_header("Accept-Ranges", "bytes")
                self.send_header("Cache-Control", "no-store")
                if partial:
                    self.send_header("Content-Range", "bytes %d-%d/%d" % (start, end, server.total))
                self.end_headers()
                if self.command == "HEAD":
                    return
                server.activity, server.sent = "downloading", start
                try:
                    with open(server.ipa, "rb") as f:
                        f.seek(start)
                        left = end - start + 1
                        while left:
                            chunk = f.read(min(1 << 18, left))
                            if not chunk:
                                break
                            self.wfile.write(chunk)
                            left -= len(chunk)
                            server.sent = max(server.sent, end + 1 - left)
                    if end == server.total - 1:
                        server.activity = "downloaded"
                except OSError:  # phone went away, it resumes with a Range request
                    self.close_connection = True
                    server.activity = "opened"
        return Handler


class Pairing(Server):
    """The link in the pairing code. It opens Sign on the iPhone, or offers to install it.

    `prepare` returns the signed iPhone app (ipa.App) and may take a moment. If it fails, `note` says why, and
    pairing still works. The iPhone app then posts `hello`, and the Mac app answers. Both are encrypted, so
    the tunnel cannot read them (docs/pairing.md).
    """

    def __init__(self, prepare):
        self.talk = threading.Condition()
        self.guest = self.reply = None
        self.declined = set()
        self.note, self.prepared = None, False
        super().__init__(None, "Sign", None, None)
        threading.Thread(target=self._prepare, args=(prepare,), daemon=True).start()

    def _prepare(self, prepare):
        try:
            app = prepare()
            self.name, self.bundle_id, self.version, self.icon = app.name, app.bundle_id, app.version, app.icon
            self.ipa, self.total = app.path, os.path.getsize(app.path)
        except (SignError, OSError) as e:
            self.note = str(e)
        self.prepared = True

    @property
    def link(self):
        url = self.url
        return "%s#1.%s" % (url, self.key) if url and self.prepared else None

    def restart(self):
        self.url = None  # the old address never appears with the new key
        self.key = secrets.token_urlsafe(32)
        with self.talk:
            self.guest = self.reply = None
            self.talk.notify_all()
        super().restart()

    def hello(self, body):
        """The iPhone asks again and again with the same body until the Mac app has an answer."""
        with self.talk:
            if self.guest is None and body not in self.declined:
                self.guest = body
            elif self.guest not in (None, body):
                return 409, "text/plain", b"Busy"
            self.talk.wait_for(lambda: self.reply or self.guest != body, 20)  # less than tunnels allow
            if body in self.declined:
                return 403, "text/plain", b"Declined"
            if self.guest != body:
                return 404, "text/plain", b"Not found"  # the link was replaced
            return (200, "application/octet-stream", self.reply) if self.reply else (202, "text/plain", b"Wait")

    def answer(self, body, reply):
        """Without a reply the device is turned away, and others may ask."""
        with self.talk:
            if self.guest == body:
                if reply:
                    self.reply = reply
                else:
                    self.guest = None
                    self.declined.add(body)
                self.talk.notify_all()

    def page(self, base):
        install = '<a class="second" href="%s">Install Sign %s</a>' % (
            html.escape(self.install_link(base)), html.escape(self.version)) if self.ipa else ""
        hint = "If Sign is not installed yet, install it and then tap Open Sign." if self.ipa else \
            "If Sign is not on this device yet, install it with your Mac first."
        return (PAIR_PAGE % {"icon": '<img src="icon.png" alt="">' if self.icon else "",
                             "install": install, "hint": hint}).encode()


def _probe(host, path):
    """Fetch https://host/path. DNS goes over HTTPS so that an early miss is
    not cached by the Mac's resolver."""
    ctx = ssl.create_default_context()
    dns = http.client.HTTPSConnection("cloudflare-dns.com", timeout=6, context=ctx)
    try:
        dns.request("GET", "/dns-query?name=%s&type=A" % host, headers={"Accept": "application/dns-json"})
        answers = json.loads(dns.getresponse().read()).get("Answer", [])
    finally:
        dns.close()
    ips = [a["data"] for a in answers if a.get("type") == 1]
    if not ips:
        return False
    with socket.create_connection((ips[0], 443), timeout=8) as raw, \
            ctx.wrap_socket(raw, server_hostname=host) as s:
        s.sendall(("GET %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n" % (path, host)).encode())
        return s.recv(64).split(b"\r\n")[0].endswith(b"200 OK")
