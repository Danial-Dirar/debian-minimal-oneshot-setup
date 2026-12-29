#!/usr/bin/python3
"""Homebox control room: a small web page to see the box and mount or unmount drives.

Runs unprivileged on 127.0.0.1:9090. `tailscale serve --http` puts it on the tailnet and adds the
visitor's Tailscale login to each request; only the box's owner (or CONTROL_USERS) gets in.
Actions go to homeboxd over a Unix socket.
"""
import json, re, socket
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

RUN, PAGE = "/run/homebox", "/opt/homebox/control.html"
HOSTS = re.compile(r"^([a-z0-9-]+(\.[a-z0-9-]+\.ts\.net)?|100\.\d+\.\d+\.\d+)(:80)?$", re.I)
CSP = ("default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; "
       "img-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")


class Handler(BaseHTTPRequestHandler):
    server_version, sys_version = "homebox", ""
    timeout = 20

    def reply(self, code, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        for k, v in {"Content-Type": kind, "Content-Length": len(data), "Cache-Control": "no-store",
                     "Content-Security-Policy": CSP, "X-Content-Type-Options": "nosniff",
                     "Referrer-Policy": "no-referrer"}.items():
            self.send_header(k, str(v))
        self.end_headers()
        self.wfile.write(data)

    def allowed(self):
        # A name check stops DNS rebinding; the login header is set by tailscaled, which drops forged ones.
        try:
            owners = open(RUN + "/owners").read().split()
        except OSError:
            owners = []
        if HOSTS.match(self.headers.get("Host", "")) and self.headers.get("Tailscale-User-Login") in owners:
            return True
        self.reply(403, {"ok": False, "message": "This Tailscale account may not use the control room."})
        return False

    def do_GET(self):
        if not self.allowed():
            return
        if self.path == "/":
            self.reply(200, open(PAGE, "rb").read(), "text/html; charset=utf-8")
        elif self.path == "/api/state":
            try:
                self.reply(200, open(RUN + "/state.json", "rb").read())
            except OSError:
                self.reply(503, {"ok": False, "message": "The box is still starting."})
        else:
            self.reply(404, {"ok": False, "message": "Not found."})

    def do_POST(self):
        if not self.allowed():
            return
        # Other websites cannot send this header without a CORS preflight, which is never granted.
        if self.path != "/api/action" or self.headers.get("X-Homebox") != "1":
            return self.reply(400, {"ok": False, "message": "Bad request."})
        try:
            size = int(self.headers.get("Content-Length", 0))
            req = json.loads(self.rfile.read(size)) if 0 < size <= 512 else None
            msg = json.dumps({"action": str(req["action"]), "part": str(req.get("part", ""))}).encode()
        except (ValueError, KeyError, TypeError, AttributeError):
            return self.reply(400, {"ok": False, "message": "Bad request."})
        try:
            with socket.socket(socket.AF_UNIX) as s:
                s.settimeout(240)
                s.connect(RUN + "/ctl.sock")
                s.sendall(msg)
                out = json.loads(s.recv(4096))
            self.reply(200 if out["ok"] else 409, out)
        except (OSError, ValueError):
            self.reply(503, {"ok": False, "message": "The box did not answer. Try again."})

    def log_message(self, *a):
        pass


ThreadingHTTPServer(("127.0.0.1", 9090), Handler).serve_forever()
