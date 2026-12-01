#!/usr/bin/env python3
"""Fake MF800 /ajax that replays replies captured live from the real device
(dumps/ajax-live/live-funcno-responses.json: no SIM, USB-RNDIS, no Wi-Fi clients).

Unknown funcNo values (including the proposed 3001-3005) get HTTP 200 with an EMPTY body,
exactly like the real firmware. This exercises the UI's real XHR path, unlike the in-page mock.

    python3 tools/livereplay.py --port 8790 &
    python3 tools/devserver.py --device 127.0.0.1:8790
"""
import argparse
import http.server
import json

OK = lambda r: {"results": [r] if r is not None else [], "error_info": "none", "flag": "1"}
LIVE = {  # verbatim from the device, 2026-11-30 (imei redacted in the capture)
    1001: OK({"bat_percent": 4, "netmode": "UNKNOWN", "rssi": 0, "bat_charging": "0", "oper": "", "netstatus": "Disconnected"}),
    1015: OK({"sim_status": "Absent"}),
    1011: OK({"device_arr": [], "dns1": "8.8.8.8", "dns2": "8.8.8.8", "range_low": "192.168.100.100", "range_high": "192.168.100.200", "ip": "192.168.100.1"}),
    1003: OK({"up_bytes": 0, "maxSta": 10, "client_num": 0, "down_bytes": 0}),
    # Not captured yet: plausible shapes following the stock JS, marked as such.
    1002: OK({"IP": "", "mask": "255.255.255.0", "dns1": "8.8.8.8", "dns2": "8.8.8.8", "ssid": "4G - MIFI-469", "wlan_ip": "192.168.100.1", "pwd": "1234567890"}),
    1029: OK({"manufacture": "Qualcomm Technology", "fwversion": "V2.4"}),  # dumps/device-web-information.json
}


class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        try:
            q = json.loads(body or b"{}")
        except ValueError:
            q = {}
        f = int(q.get("funcNo", 0) or 0)
        if f == 1000:
            ok = q.get("username") == "admin" and q.get("password") == "admin"
            r = OK({"net_mode": 0, "fwversion": "MF800-V2.4", "conn_mode": "1", "imei": "861234567890147"}) if ok \
                else {"flag": "0", "error_info": "Username or password error"}
        else:
            r = LIVE.get(f)
        data = b"" if r is None else json.dumps(r).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8790)
    a = ap.parse_args()
    http.server.ThreadingHTTPServer(("127.0.0.1", a.port), H).serve_forever()
