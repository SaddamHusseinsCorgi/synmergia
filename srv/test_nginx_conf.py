"""
test_nginx_conf.py -- run the repo nginx.conf against a header-echo upstream.

nginx picks a location by rules that are easy to misread (a regex location
beats a plain prefix; a prefix ending in "/" 301s the bare path), so these
legs boot the real config with only its ports and paths rewritten, and assert
what reaches the upstream.

Needs an `nginx` binary (the Docker image has one); skips cleanly without it.

  python3 srv/test_nginx_conf.py
"""
from __future__ import annotations

import http.client
import json
import os
import shutil
import socket
import ssl
import subprocess
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

CONF = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "nginx.conf")
NGINX = shutil.which("nginx")


def _free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class _Echo(BaseHTTPRequestHandler):
    """Answers every request with the path and headers it received."""

    def log_message(self, *args):
        pass

    def do_GET(self):  # noqa: N802 (http.server API)
        body = json.dumps({"path": self.path,
                           "headers": {k.lower(): v for k, v in self.headers.items()}}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


@unittest.skipUnless(NGINX, "nginx binary not on PATH")
class NginxConfTest(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.mkdtemp(prefix="syn_nginx_")
        os.chmod(cls.work, 0o755)
        cls.upstream = ThreadingHTTPServer(("127.0.0.1", 0), _Echo)
        threading.Thread(target=cls.upstream.serve_forever, daemon=True).start()
        cls.http_port = _free_port()
        cls.https_port = _free_port()

        ssl_dir = os.path.join(cls.work, "ssl")
        os.makedirs(ssl_dir)
        subprocess.run(
            ["openssl", "req", "-x509", "-nodes", "-days", "1", "-newkey", "rsa:2048",
             "-keyout", os.path.join(ssl_dir, "privkey.pem"),
             "-out", os.path.join(ssl_dir, "fullchain.pem"), "-subj", "/CN=localhost"],
            check=True, capture_output=True)
        html = os.path.join(cls.work, "html")
        os.makedirs(html)

        with open(CONF) as fh:
            conf = fh.read()
        # The entrypoint's own upstream expansion, then ports and paths only.
        for old, new in (
            ("        # GODOT_UPSTREAM_SERVERS",
             "        server 127.0.0.1:%d;" % cls.upstream.server_address[1]),
            ("listen 80;", "listen 127.0.0.1:%d;" % cls.http_port),
            ("listen 443 ssl http2;", "listen 127.0.0.1:%d ssl;" % cls.https_port),
            ("/etc/nginx/ssl/current/", ssl_dir + "/"),
            ("/var/www/html", html),
            ("/var/log/nginx/", cls.work + "/"),
        ):
            assert old in conf, "nginx.conf no longer contains %r" % old
            conf = conf.replace(old, new)
        conf_path = os.path.join(cls.work, "nginx.conf")
        with open(conf_path, "w") as fh:
            fh.write(conf)

        cls.cmd = [NGINX, "-p", cls.work, "-c", conf_path, "-e", os.path.join(cls.work, "error.log"),
                   "-g", "pid %s/nginx.pid;" % cls.work]
        subprocess.run(cls.cmd, check=True, capture_output=True)
        deadline = time.time() + 5
        while time.time() < deadline:
            try:
                socket.create_connection(("127.0.0.1", cls.http_port), timeout=0.2).close()
                break
            except OSError:
                time.sleep(0.05)

    @classmethod
    def tearDownClass(cls):
        subprocess.run(cls.cmd + ["-s", "stop"], capture_output=True)
        cls.upstream.shutdown()
        time.sleep(0.2)
        shutil.rmtree(cls.work, ignore_errors=True)

    def _get(self, path, headers=None, tls=False):
        if tls:
            conn = http.client.HTTPSConnection(
                "127.0.0.1", self.https_port, timeout=5,
                context=ssl._create_unverified_context())  # self-signed test cert
        else:
            conn = http.client.HTTPConnection("127.0.0.1", self.http_port, timeout=5)
        conn.request("GET", path, headers=headers or {})
        res = conn.getresponse()
        body = res.read()
        conn.close()
        return res, body

    def test_websocket_upgrade_reaches_the_shard(self):
        # web/config.js connects to the bare /ws; /ws/ is the documented route.
        upgrade = {"Upgrade": "websocket", "Connection": "Upgrade",
                   "Sec-WebSocket-Key": "dGhlIHNhbXBsZSBub25jZQ==",
                   "Sec-WebSocket-Version": "13"}
        for tls in (False, True):
            for path in ("/ws", "/ws/", "/ws/session"):
                with self.subTest(path=path, tls=tls):
                    res, body = self._get(path, upgrade, tls=tls)
                    self.assertEqual(res.status, 200, "no proxy (redirected?) for %s" % path)
                    seen = json.loads(body)["headers"]
                    self.assertEqual(seen.get("upgrade"), "websocket")
                    self.assertEqual(seen.get("connection"), "upgrade")

    def test_api_routes_still_proxy(self):
        res, body = self._get("/api/auth/login")
        self.assertEqual(res.status, 200)
        self.assertEqual(json.loads(body)["path"], "/api/auth/login")


if __name__ == "__main__":
    unittest.main()
