"""Over-the-air install: local web server plus a temporary HTTPS tunnel.

iOS only installs from an HTTPS address with a trusted certificate, so the
server (loopback only, random path) is published through a Cloudflare quick
tunnel for as long as the install screen is open.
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


class Server:
    def __init__(self, ipa, name, bundle_id, version, icon=None):
        self.ipa, self.name, self.bundle_id, self.version, self.icon = ipa, name, bundle_id, version, icon
        self.token = secrets.token_urlsafe(6)
        self.url = self.error = self._tunnel = None
        self.status, self.sent = "starting", 0
        self.total = os.path.getsize(ipa)
        self.activity = None  # None, "opened", "downloading", "downloaded"
        self._closed = False
        self._http = ThreadingHTTPServer(("127.0.0.1", 0), self._handler())
        self._http.daemon_threads = True
        self.port = self._http.server_address[1]
        threading.Thread(target=self._http.serve_forever, daemon=True).start()
        self.restart()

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

    def page(self, base):
        link = "itms-services://?action=download-manifest&url=" + quote(base + "manifest.plist", safe="")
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
                elif name == "manifest.plist":
                    self.reply(200, "application/xml", server.manifest(base))
                elif name == "icon.png" and server.icon:
                    self.reply(200, "image/png", server.icon)
                elif name == "app.ipa":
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
