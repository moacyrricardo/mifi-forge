# MF800 4G MiFi — new web UI

A drop-in replacement for the stock Jetty pages on the MF800. It uses the stock `/ajax`
funcNo backend unchanged. It's one responsive app (phone first, also full width on a laptop),
with light and dark themes in English, Português (Brasil) and 中文. There's no build step, no CDN and nothing to
download at runtime: plain HTML, CSS and ES2017 JavaScript, about 130 KB unminified.

```
newui/
  index.html          sign-in (replaces stock index.html)
  main.html           app shell + all pages, hash-routed (#home, #devices, …) (replaces stock main.html)
  css/nui.css         the only stylesheet (+ css/content.lst copied from stock: Jetty MIME glob)
  js/nui/
    i18n.js           t() + English→pt-BR / 中文 dictionaries; keeps the stock `language` key in sync
    ui.js             DOM helpers, inline SVG icons, toasts, modals, busy overlay, polling
    api.js            /ajax transport + mock switch + access-control client (3001–3005)
    mock.js           mock backend with scenarios (fixtures)
    app.js            auth gate, nav (sidebar ≥ 821px, bottom tab bar below), header status (1001)
    login.js          index.html logic (1000)
    page-home.js      Overview            1001 1002 1003 1015 · toggle 1004
    page-devices.js   Connected devices   1011 1003 · DNS 1012 · access control 3001–3005
    page-mobile.js    Mobile network      1005 · APN 1016 1017 1018
    page-wifi.js      Wi-Fi               1006 1009 · save 1007 / 1010 + reconnect check
    page-system.js    SIM 1015 · Device 1029 · restart 1013 · reset 1014 · password 1020 · Help
  tools/
    devserver.py      serve newui/ locally and proxy /ajax to the hotspot (stdlib only)
    smoke.mjs         headless end-to-end test against the mock (Node ≥ 22 + Chromium)
    i18n-check.mjs    lists t() keys a translation is missing (pt-BR must have all of them)
```

Only `index.html`, `main.html`, `css/nui.css` and `js/nui/` are deployed. `tools/` and this
README are for development.

## The funcNo contract it depends on

The wire format is the same as the stock `js/utils/ajax.js`. The client sends `POST /ajax`
(same origin) with the body `JSON.stringify({funcNo, ...fields})`, header
`Content-Type: application/x-www-form-urlencoded; charset=UTF-8` and
`X-Requested-With: XMLHttpRequest`, just as jQuery sent it. The reply is
`{flag, error_info, results:[{…}]}`, and `flag == "1"` means success. Field names and
case match the stock code. Full catalogue:
[`findings/ui-features.md` §B](../findings/ui-features.md).

| funcNo | Used for | Request fields | Reply fields read |
|---:|---|---|---|
| 1000 | Sign in | `username`, `password` | `conn_mode`, `net_mode`, `imei`, `fwversion` (cached in sessionStorage, like stock `$.session`) |
| 1001 | Header + Overview, every 5 s | — | `rssi` (0–5 bars), `netmode`, `oper`, `netstatus`, `bat_charging`, `bat_percent` (level 1–4, not %) |
| 1002 | Overview, 30 s | — | `IP`, `mask`, `dns1`, `dns2`, `ssid`, `wlan_ip` (the Wi-Fi key `pwd` is deliberately not shown) |
| 1003 | Overview 5 s, Devices 10 s | — | `up_bytes`, `down_bytes` (shown as KB like the stock UI; units unverified), `client_num`, `maxSta` |
| 1004 | Mobile data switch | `conn_mode` `"0"` on / `"1"` off | ack |
| 1005 | Network mode | `net_mode` `"0"` auto / `"1"` 3G / `"2"` 4G | ack (no read-back exists, so the value cached at login is shown) |
| 1006 | Wi-Fi page | — | `ssid`, `wifi_status`, `maxSta`, `mac` |
| 1007 | Save SSID | `ssid` | ack (Wi-Fi restarts) |
| 1009 | Wi-Fi page | — | `encryp_type` 0 open · 1 WPA/TKIP · 2 WPA/AES · 3 WPA2/TKIP · 4 WPA2/AES, `pwd` |
| 1010 | Save security | `encryp_type`, `pwd` | ack (Wi-Fi restarts). Password must match `^[A-Za-z0-9]{8,63}$`, the stock rule |
| 1011 | Devices | — | `device_arr[]{name, ip, mac, media}`, `ip`, `dns1`, `dns2`, `range_low`, `range_high` |
| 1012 | Save DNS | `dns1`, `dns2` | ack |
| 1013 | Restart | — | ack |
| 1014 | Factory reset | — | ack |
| 1015 | SIM / Overview | — | `sim_status` (Ready / Absent / Pin Required / PUK Required / Network Locked), `imsi`, `iccid` |
| 1016 | APN list | — | `profile_num` (`0` auto, `1–5`), `info_arr[]{no, name, apn, user, pwd, auth}` |
| 1017 | Save APN slot | `no`, `name`, `apn`, `user`, `pwd`, `auth` | ack |
| 1018 | Use APN slot | `profile_num` | ack |
| 1020 | Admin password | `oldpwd`, `newpwd` | ack / `error_info` |
| 1029 | Device info | — | `imei`, `fwversion`, `manufacture` (missing ⇒ "Unavailable") |

The UI never calls the factory/debug IDs: 1021/1022 (USB mode), 2000 (bootloader),
2001 (USB debug), 2002/2003 (SIM slot) and 2004 (IMEI write). eSIM is shown but disabled.
The stock `usbdebug.html` and its JS stay on the device untouched, because that page is the
ADB recovery path.

### Behaviour worth knowing

- **Honest states.** If 1001 hasn't answered for over 15 s, the header and Overview show
  "Hotspot not responding" with the age of the last good reading, and the old values are dimmed.
  The SIM state (1015) is checked before connection state. For PIN, PUK or network lock the UI
  says it can't fix that itself.
- **Wi-Fi saves** go out as two separate changes (1007 for the name, 1010 for security),
  because each one restarts Wi-Fi. A transport failure after the save counts as "Wi-Fi went
  down", not as an error. The page then polls the matching read (1006 or 1009) every 3 s for up
  to 2 min and only reports success when the read-back matches. A rejected save (`flag != "1"`)
  is reported as a failure.
- **Restart and factory reset** wait until the hotspot has actually gone down and come back:
  1001 must fail, then answer again. Factory reset requires typing `RESET` and returns you to
  sign-in afterwards.
- **No server-side session**, same as stock. The sign-in gate is a sessionStorage flag, so it
  only keeps casual visitors on the sign-in page; `/ajax` itself has no authentication in the
  stock firmware. When you sign in with `admin`/`admin`, a "change the default password"
  warning appears until 1020 succeeds.
- **Device nicknames** are kept in this browser's localStorage, keyed by MAC address. There is
  no backend for them.

## Access control (nui-api sidecar, funcNo 3001–3005)

The Devices page has per-client **Disconnect** and **Block** actions plus a **block list / allow
list** switch. They call funcNo 3001–3005 on the nui-api sidecar (`:8088`, same token as Messages),
implemented in [`../nui-api/bin/acl.sh`](../nui-api/bin/acl.sh). The design is in
[`../docs/architecture.md`](../docs/architecture.md) §5. If `3001` doesn't answer with a valid `mode`
(stock firmware, add-on absent), the controls are hidden and the page explains why. If it fails at
the transport level, only the access-control part is affected.

| funcNo | Purpose | Request | Reply `results[0]` / expectations |
|---:|---|---|---|
| 3001 | Read policy | — | `mode` `"deny"`\|`"allow"`, `deny_arr[]{mac,name}`, `allow_arr[]{mac,name}`, optional `your_mac` (MAC of the requesting client, resolved from its IP via ARP; used for "This device" and to stop you locking yourself out) |
| 3002 | Set mode | `mode` | ack. `allow` ⇒ `macaddr_acl=1` + `hostapd.accept`; `deny` ⇒ `macaddr_acl=0`. Wi-Fi may blip; the UI waits for 3001 to answer again |
| 3003 | Add MAC | `list` `"deny"`\|`"allow"`, `mac` (upper-case, colon-separated), `name` | ack. Adding to `deny` **must also drop the live session** (ebtables drop + `hostapd_cli deauthenticate`) and persist to `/data/hostapd/hostapd.deny` |
| 3004 | Remove MAC | `list`, `mac` | ack. Removing from `allow` while in allow mode should deauthenticate that client |
| 3005 | Disconnect | `mac` | ack. `hostapd_cli -p /data/misc/wifi/hostapd -i wlan0 deauthenticate <MAC>`; the client may rejoin |

The UI refuses to block or disconnect `your_mac` and USB clients, and before switching to allow
mode it adds every connected Wi-Fi client plus `your_mac` to the allow list. **The backend enforces
the same guards.** As built, enforcement is iptables MAC matching plus `hostapd_cli deauthenticate`,
not hostapd's accept/deny files or ebtables (the kernel has no ebtables filter table), so the
`macaddr_acl`/`hostapd.deny` notes in the table describe the original proposal. In allow mode,
unlisted devices can still join the Wi-Fi but get no internet.

## Mock mode (offline development)

| How | Result |
|---|---|
| Open `index.html` from disk (`file://`) | mock, scenario `normal` |
| Add `?mock` or `?mock=<scenario>` to any URL | mock, remembered for this browser tab |
| `?mock=off`, or the "Use real hotspot" button in the yellow bar | back to the device |
| Served from somewhere other than 192.168.100.1, and the **first** `/ajax` call fails | automatic fallback to mock, labelled "Hotspot unreachable — DEMO data". After one successful device call, failures show as real outages and are never faked |

Mock mode always shows a yellow **DEMO data** bar with a scenario picker. Mock sign-in:
`admin` / `admin`.

| Scenario | What it shows |
|---|---|
| `normal` | SIM ready, 4/5 bars, connected, 5 clients (one on USB), access-control add-on present |
| `nosim` | SIM absent, zero bars, disconnected |
| `nosignal` | SIM ready, zero bars, disconnected |
| `pin` | SIM needs a PIN |
| `empty` | no clients |
| `reject` | every write returns `flag "0"` (rejected save) |
| `noacl` | stock firmware only: 3001–3005 unknown |
| `stale` | works for 15 s, then the hotspot stops answering |
| `norepeater` | the Wi-Fi repeater isn't installed (3605 `repeater_installed:false`) |
| `expired` | the sidecar session ended: Messages, Battery and Internet source ask you to sign in again |
| `repeating` | the Wi-Fi repeater is on: "HomeNet" in Wi-Fi, 4G backup (Overview card, header Wi-Fi pill) |

Mock writes persist for the tab (sessionStorage). Wi-Fi saves, restart and reset simulate the
hotspot dropping off the network for a few seconds.

### Run locally

```sh
python3 tools/devserver.py                 # http://127.0.0.1:8080 → proxies /ajax to 192.168.100.1
python3 tools/devserver.py --device 192.168.100.1 --port 8080
# laptop on the hotspot's Wi-Fi/USB: real device. Hotspot unreachable: automatic demo data.
```

### Test

```sh
node tools/smoke.mjs        # all flows (mock, dev-server fallback, live replay), page-error check, 320/375/1280 px screenshots → tools/.shots/
node tools/i18n-check.mjs   # pt-BR coverage: every t() key, placeholders match (also: `zh`, `--list`, `--unused`)
```

It covers sign-in (bad and good password), the mobile-data switch, block + undo, the lockout
guards, disconnect, MAC validation, switching to allow list, Wi-Fi rename with read-back
check, password validation, APN save + use, network mode, admin password change, restart
outage/recovery, a rejected save, no SIM, no add-on, stale data, no horizontal scroll at
320 px on every page, dark theme + 中文, a Português (Brasil) pass (sign-in, every page, no t() key
missing at runtime, no English labels left, pt-BR number/date formats, no horizontal scroll or cut
tab labels at 320 px), and the labelled demo fallback when the dev server can't reach the hotspot.

### Translations

English strings are the keys; `js/nui/i18n.js` holds `PT` (pt-BR) and `ZH` (中文). Language codes are
`en`, `pt-BR` and `zh` (`nui_lang` in localStorage; first visit follows `navigator.language`). The
stock UI's own `language` key only knows `English`/`Chinese`, so Portuguese writes `English` there.
A key can carry a context after `|` (`'Connected|network'`) where Portuguese needs another form;
without its own entry it falls back to the plain key. Strings that reach `t()` through a table
(not a literal) sit in objects marked `/* i18n */`, so `tools/i18n-check.mjs` finds them; values
the sidecar sends and the UI translates are listed in that script. Numbers go through `U.num`
(decimal comma in pt-BR) and dates through `U.locale()`.

## Deploy to the device

Docroot: `/data/data/com.mifiservice.hello/files/jetty` (files `1000:1000`, mode `600`;
directories `700`). A full backup of the stock docroot is in
`../webui-backup/jetty-full-20261130-1308/`. You need root adb; see `../NOTES.md`
(funcNo 2001 via `usbdebug.html`, then `adbd` as root).

Deployment is done by the device-owner session (see the role split). The device-side
steps live in two scripts that run **on the modem**:
- `tools/install-on-device.sh` checks the staging area is complete, backs up stock
  `index.html`/`main.html` to `*.stock` **once** (a re-run never overwrites them), copies each
  file to `<name>.new`, sets `chown 1000:1000` and `chmod 600` (directory `700`), then `mv`s it
  into place. `index.html` goes **last**, so if anything fails (`set -e`) Jetty is still serving
  the stock UI. Each path is chowned explicitly, because Android 4.4's toolbox `chown` has no `-R`.
- `tools/rollback-on-device.sh` restores the `.stock` pair the same way (copy to `.new`,
  chown, chmod, `mv`).

Both were tested off-device with `dash` against a copy of the stock docroot: install, a second
install that leaves the backups intact, permissions, rollback, and an aborted install that leaves
the stock UI in place. `mksh`, the device shell, wasn't available here.

```sh
# from newui/ on the host
tools/stamp-version.sh      # cache busting: Jetty sends no Cache-Control, so browsers keep old js/css
adb shell mkdir -p /data/local/tmp/nui/css /data/local/tmp/nui/js/nui
for f in index.html main.html css/nui.css js/nui/*.js; do adb push "$f" "/data/local/tmp/nui/$f"; done
adb push tools/install-on-device.sh tools/rollback-on-device.sh /data/local/tmp/nui/
adb shell sh /data/local/tmp/nui/install-on-device.sh
```

(Pushing files one at a time avoids `adb push <dir>` creating `nui/nui/` with newer adb.)

- Only `index.html` and `main.html` are overwritten. Every other stock file stays, including
  `usbdebug.html`, the manuals linked from Help, and the old per-page HTML.
- If `js/nui/*.js` comes back 404 or with the wrong MIME type, add a `js/nui/content.lst` with
  `glob "*.js" mime application/javascript`, owned `1000:1000`, mode `600`. The stock `css/` and
  `img/` folders use that format; the stock `js/` folders have none and are served fine.
- Then open `http://192.168.100.1/`. Hard-refresh if the browser shows the old page.

**Roll back:** `adb shell sh /data/local/tmp/nui/rollback-on-device.sh`. It sets owner and mode
on the restored files. As a last resort, restore the whole folder from
`../webui-backup/jetty-full-20261130-1308/` (then `chown 1000:1000` and `chmod 600` each file,
`700` each directory).

## Hardware verification status

**Confirmed against the live MF800** (no SIM, USB-RNDIS, no Wi-Fi clients; see
`../dumps/ajax-live/live-funcno-responses.json`). The exact replies are replayed by
`tools/livereplay.py`, and the smoke test runs the real XHR path against them.
- 1000 login with `admin`/`admin` returns `net_mode` (number), `conn_mode` (string),
  `imei` and `fwversion` (`"MF800-V2.4"`).
- 1001 with no SIM: `rssi` 0 (number), `bat_percent` 4 (number), `bat_charging` `"0"`
  (string), `netmode` `"UNKNOWN"`, `oper` `""`, `netstatus` `"Disconnected"`. The UI shows
  zero bars, "No signal" and the no-SIM state. Per the stock `main.js`, `bat_percent` 4 is the
  *full* icon (levels 1–4; 0 or 5 = empty).
- 1015 with no SIM: only `{sim_status:"Absent"}`, with no `imsi`/`iccid` keys.
- 1003: all four fields are numbers, `maxSta` 10. 1011: `device_arr` `[]`, pool `.100–.200`.
- An **unknown funcNo (incl. 3001)** gets HTTP 200 with an **empty body**. `api.js` turns that
  into `{flag:"0", empty:true}` ("not supported"), so the access-control controls are hidden.
  The mock's `noacl` scenario does the same.

**Deployed and checked read-only on the live modem (2026-11-30)** by the device-owner session
(screenshots in `../dumps/newui-screens/`):
- `install-on-device.sh` ran cleanly: files are `system:system` (uid 1000), mode 600, and the
  stock pages are backed up as `*.stock`.
- Jetty serves `js/nui/*.js` with HTTP 200 and `application/x-javascript`, so **no
  `content.lst` is needed**. `usbdebug.html` is intact.
- Sign-in works, and every page renders with zero console errors at 390 px and 1280 px. The
  no-SIM state, the empty device list, the access-control hint and the eSIM shown as
  "Not available" all match the mock.

**Still to check:**
- the real `media` values in 1011 (needs a Wi-Fi client)
- the radio fields with a SIM and signal
- whether a 1007/1010 save answers before Wi-Fi restarts (both cases are handled; it's a live
  Wi-Fi write, so wait for the user's OK)
