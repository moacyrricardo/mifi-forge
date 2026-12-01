#!/usr/bin/env python3
"""Dev server for the new web UI.

Serves the newui/ folder and forwards POST /ajax to the hotspot, so a laptop browser can
drive the real device without CORS problems. If the hotspot is unreachable, /ajax returns
502 and the UI falls back to its mock transport (shown in a yellow "DEMO data" bar).

    python3 tools/devserver.py                  # http://127.0.0.1:8080 → device 192.168.100.1
    python3 tools/devserver.py --device 10.0.0.5 --port 9000
    open http://127.0.0.1:8080/?mock=nosim      # force a mock scenario

Standard library only.
"""
import argparse
import http.server
import os
import socketserver
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def make_handler(device, timeout):
    class Handler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *a, **kw):
            super().__init__(*a, directory=ROOT, **kw)

        def do_POST(self):
            if self.path.split("?")[0] != "/ajax":
                self.send_error(404)
                return
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            req = urllib.request.Request(
                f"http://{device}/ajax", data=body, method="POST",
                headers={
                    "Content-Type": self.headers.get("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8"),
                    "X-Requested-With": "XMLHttpRequest",
                    "Referer": f"http://{device}/main.html",
                })
            try:
                with urllib.request.urlopen(req, timeout=timeout) as r:
                    data = r.read()
                    self.send_response(r.status)
            except urllib.error.HTTPError as e:
                data = e.read()
                self.send_response(e.code)
            except Exception as e:  # unreachable / timeout
                msg = f"hotspot unreachable: {e}".encode()
                self.send_response(502)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(len(msg)))
                self.end_headers()
                self.wfile.write(msg)
                return
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def end_headers(self):
            if self.command == "GET":
                self.send_header("Cache-Control", "no-store")
            super().end_headers()

    return Handler


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--device", default="192.168.100.1", help="hotspot host[:port] (default 192.168.100.1)")
    ap.add_argument("--port", type=int, default=8080)
    ap.add_argument("--bind", default="127.0.0.1")
    ap.add_argument("--timeout", type=float, default=25.0, help="seconds to wait for /ajax (default 25)")
    a = ap.parse_args()
    socketserver.ThreadingTCPServer.allow_reuse_address = True
    with socketserver.ThreadingTCPServer((a.bind, a.port), make_handler(a.device, a.timeout)) as srv:
        print(f"serving {ROOT} on http://{a.bind}:{a.port}/  (/ajax → http://{a.device}/ajax)")
        try:
            srv.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
