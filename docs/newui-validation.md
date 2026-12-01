# Validation Report: `newui/` vs Stock MF800-V2.4 Web UI

**Scope:** Static, read-only pre-deploy audit of `newui/` against the stock Jetty backup (`webui-backup/jetty-full-20261130-1308/`), the verified API catalog (`findings/ui-features.md` §B), live `/ajax` captures (`dumps/ajax-live/live-funcno-responses.json`, `dumps/device-web-information.json`), and device inventory (`dumps/web-service-layout.txt`, `dumps/system-bin.txt`, `dumps/meminfo.txt`, `NOTES.md`). No device, USB, ADB, or network access was performed.

---

## Verdict: **`yes-with-fixes`**

The new UI is **fundamentally safe for the firmware API and lighter on `/ajax` than stock in steady state**, so it is close to deployable for a read-only test. Specifically:
- Every stock `funcNo` called (`1000–1007`, `1009–1018`, `1020`, `1029`) matches stock request/response field names, casing, and wire format (`POST /ajax`, `JSON.stringify`, `Content-Type: application/x-www-form-urlencoded; charset=UTF-8`).
- Zero factory/dangerous IDs (`1008`, `1021`, `1022`, `2000–2004`) are called anywhere.
- The unimplemented `3001–3005` access-control range degrades gracefully when the device returns an empty HTTP 200 body.
- Steady-state Home polling is **28 req/min vs stock's 36 req/min** (22% lower), drops to **0 req/min** when the tab is hidden, and uses in-flight guards (`U.poll`) that eliminate stock's `setInterval` XHR pile-up.
- It is 100% offline/self-contained (zero external CDN/font/script requests).

**Do not deploy as-is**, however, until **5 concrete issues** are fixed (4 small code fixes + 1 critical deploy-script fix):
1. **Deploy & rollback script hazards** (`newui/README.md:171-185, 197`): `chown -R` risks aborting mid-deploy under `set -e` on Android 4.4.4 `toolbox` *after* overwriting `index.html`/`main.html` as `root:root`; `.stock` backups are unconditionally overwritten on a second run; `adb push` lacks `mkdir -p`; rollback omits `chown 1000:1000` / `chmod 600`.
2. **Unescaped `data-mac` attribute injection (XSS)** (`newui/js/nui/page-devices.js:125-128, 136`): `c.mac`/`x.mac` are injected raw into HTML attributes without `esc()`.
3. **Uncancelled recovery pollers + overlapping `1001`/`3001` traffic** (`newui/js/nui/page-wifi.js:126-159`, `page-system.js:57,61-80`, `page-devices.js:210-219,232`): Navigating away during Wi-Fi save, reboot/reset, or ACL mode switch leaks background 2–3 s pollers for 60–180 s and stacks them on top of shell `1001` (peaking at 32–60 req/min while the modem is restarting).
4. **Strict string compare on `wifi_status === '0'`** (`newui/js/nui/page-wifi.js:34, 38`): Stock uses loose `== "0"`, and live firmware returns integers for several flags (`net_mode`, `rssi`, `bat_percent`, `maxSta`); numeric `0` would falsely show Wi-Fi as "On".
5. **2021–2023 CSS (`inset:0`, `color-mix()`) with no fallback** (`newui/css/nui.css:62,129-131,151,156,170,209,214,230`): Breaks `.switch`, `.modal-bg`, `.busy`, and `.sheet-bg` on older client browsers (Chrome <87/111, Safari <14.1/16.2).

---

## Check 1: Command Validity (`funcNo` Cross-Check)

### Wire Format Comparison
- **New UI** (`newui/js/nui/api.js:38-60`): `POST /ajax` (same origin), `JSON.stringify({ funcNo, ...params })`, `Content-Type: application/x-www-form-urlencoded; charset=UTF-8`, `X-Requested-With: XMLHttpRequest`, timeout 20 s default (25 s for `1007`/`1010`, 15 s for `1013`/`1014`, 4 s for reboot `1001` check). Treats HTTP 200 with empty/whitespace body as `{ flag: '0', error_info: 'Not supported by this firmware', empty: true }` (`api.js:50`).
- **Stock UI** (`webui-backup/jetty-full-20261130-1308/js/utils/ajax.js:1-106`): jQuery 1.8.3 `$.ajax({ url: "http://192.168.100.1:80/ajax", data: JSON.stringify(param), type: "post", dataType: "json", timeout: 20000 })` (25 s in `request2`). jQuery sends the exact same `Content-Type` and `X-Requested-With` headers. Switching to same-origin `/ajax` is strictly safer.

### Complete `funcNo` Matrix

| `funcNo` | New UI Call Site(s) | Request Fields (New vs Stock) | Reply Fields Read (New vs Stock / Live) | Status |
|---:|---|---|---|---|
| **1000** | `login.js:32` | `username`, `password` = stock `index.js:80` | `conn_mode`, `net_mode`, `imei`, `fwversion` = stock `index.js:88-91` & live (`net_mode:0` stringified on `login.js:36`) | **PASS** |
| **1001** | `app.js:29`, `page-system.js:72`, `login.js:52` (off-device only) | — = stock `main.js:46` | `rssi`, `netmode`, `oper`, `netstatus`, `bat_charging`, `bat_percent` = stock `main.js:59-95` & live (`rssi:0`, `bat_percent:4`, `bat_charging:"0"`). Note: `bat_charging` checks `=== '1'` vs stock `!== "0"` (`main.js:81`). | **PASS** (minor note) |
| **1002** | `page-home.js:100` | — = stock `status.js:55` | `IP` (uppercase), `dns1`, `dns2`, `ssid`, `wlan_ip` = stock `status.js:62-82` (`pwd` intentionally omitted; `mask` unused despite `README.md:47`) | **PASS** |
| **1003** | `page-home.js:99`, `page-devices.js:23` | — = stock `status.js:89` | `up_bytes`, `down_bytes`, `client_num`, `maxSta` = stock `status.js:97-99` & live (all numbers, `maxSta:10`) | **PASS** |
| **1004** | `page-home.js:90` | `conn_mode` (`"0"`/`"1"`) = stock `status.js:128`, `status.html:117-118` | ack (`flag == "1"`) | **PASS** |
| **1005** | `page-mobile.js:31` | `net_mode` (`"0"`/`"1"`/`"2"`) = stock `netsel.js:55`, `netsel.html:32-34` | ack | **PASS** |
| **1006** | `page-wifi.js:25,102` | — = stock `wifiSetting.js:43` | `wifi_status`, `ssid`, `maxSta`, `mac` = stock `wifiSetting.js:50-65`. **Type risk:** `page-wifi.js:34,38` checks `w.wifi_status === '0'` strictly (stock uses `== "0"` at `wifiSetting.js:76`). | **WARN (type)** |
| **1007** | `page-wifi.js:101` | `ssid` = stock `wifiSetting.js:201-204` | ack. **Validation diff:** `page-wifi.js:68` permits 1–32 chars; stock `wifiSetting.js:196` warned on `< 4` chars (though failed to `return`). | **WARN (bounds)** |
| **1009** | `page-wifi.js:25,112` | — = stock `wifiSecurity.js:45` | `encryp_type` (parsed with `parseInt`), `pwd` = stock `wifiSecurity.js:52-55` | **PASS** |
| **1010** | `page-wifi.js:111` | `encryp_type` (string `"0"`–`"4"`), `pwd` = stock `wifiSecurity.js:144-147` | ack. **Unverified open-mode diff:** for `encryp_type: "0"`, `page-wifi.js:107` sends `pwd: ""`, whereas stock `wifiSecurity.js:138` rejected empty `pwd` even for Open. | **WARN (unverified)** |
| **1011** | `page-devices.js:23` | — = stock `D_HCP.js:7` | `device_arr[]{name, ip, mac, media}`, `ip`, `dns1`, `dns2`, `range_low`, `range_high` = stock `D_HCP.js:14-45` & live | **PASS** |
| **1012** | `page-devices.js:225` | `dns1`, `dns2` = stock `D_HCP.js:52` | ack | **PASS** |
| **1013** | `page-system.js:50,64` | — = stock `deviceOperation.js:46` | ack (or transport drop on reboot) | **PASS** |
| **1014** | `page-system.js:55,64` | — = stock `deviceOperation.js:68` | ack (or transport drop on reset; guarded by typing `RESET`) | **PASS** |
| **1015** | `page-home.js:101`, `page-system.js:21` | — = stock `sim.js:54` | `sim_status`, `imsi`, `iccid` = stock `sim.js:66-85` & live (`imsi`/`iccid` absent when `Absent`, handled cleanly) | **PASS** |
| **1016** | `page-mobile.js:39` | — = stock `wwanConfig.js:47` | `profile_num`, `info_arr[]{no, name, apn, user, pwd, auth}` = stock `wwanConfig.js:54-83` | **PASS** |
| **1017** | `page-mobile.js:89` | `no`, `name`, `apn`, `user`, `pwd`, `auth` (all strings) = stock `wwanConfig.js:116-124` | ack | **PASS** |
| **1018** | `page-mobile.js:98` | `profile_num` (`"0"`–`"5"`) = stock `wwanConfig.js:159` | ack | **PASS** |
| **1020** | `page-system.js:104` | `oldpwd`, `newpwd` = stock `modifyPwd.js:86-89` | ack / `error_info` | **PASS** |
| **1029** | `page-system.js:41` | — = stock `deviceInformation.js:39` | `manufacture`, `fwversion`, `imei` = stock `deviceInformation.js:47-49` & `dumps/device-web-information.json` (missing `imei` falls back to `U.ss('imei')` then `Unavailable`) | **PASS** |
| **3001–3005** | `api.js:107,121-124`, `page-devices.js:26,151-215` | **NOT IN STOCK FIRMWARE** (proposed add-on) | On stock firmware, `3001` returns HTTP 200 empty body (`dumps/ajax-live/live-funcno-responses.json:8`). `api.js:50,115-119` sets `API.acl.available = false` and returns `null`; `page-devices.js:26` skips `3001` on all subsequent 10 s polls, hides ACL controls (`page-devices.js:51-56,65,127`), and never calls `3002–3005`. | **PASS (gated; 1 timeout edge case)** |

### Dangerous / Factory IDs Check
Grepped all of `newui/index.html`, `newui/main.html`, and `newui/js/nui/` for `1008`, `1021`, `1022`, `2000`, `2001`, `2002`, `2003`, `2004`:
- **Zero calls** exist in any runtime code path. The only matches are a comment (`newui/js/nui/page-system.js:2`), a `WRITES` array inside the offline mock (`newui/js/nui/mock.js:66`), a 2000 ms timeout (`page-devices.js:216`), and the `http://www.w3.org/2000/svg` namespace (`ui.js:63`).
- Stock `usbdebug.html` / `js/usbdebug.js` are left untouched on the device.

### Check 1 Findings Table

| Issue | Severity | `file:line` | Why It Matters | Suggested Fix |
|---|---|---|---|---|
| Strict string compare `w.wifi_status === '0'` | **Medium** | `newui/js/nui/page-wifi.js:34, 38` | Live MF800 replies return numbers for several status fields (`net_mode`, `rssi`, `bat_percent`, `maxSta`), and `1006` has not been captured live. Stock used loose `== "0"` (`wifiSetting.js:76`). If firmware returns `wifi_status: 0`, the UI will falsely display Wi-Fi as "On". | Change both checks to `String(w.wifi_status) === '0'`. |
| `3001` included inside `Promise.all` on `#devices` load | **Low** | `newui/js/nui/page-devices.js:23-28` | If an unknown `funcNo` ever hangs instead of returning a fast empty body (e.g., on a different firmware build or busy Jetty), `Promise.all([1011, 1003, 3001])` delays rendering the entire client list and DHCP card for up to 20 s. | Fetch `API.acl.read()` independently after or in parallel without blocking `1011`+`1003` render, and use a shorter timeout (e.g. 5 s) for the `3001` capability probe. |
| SSID min length relaxed to 1 char (vs stock 4) | **Low** | `newui/js/nui/page-wifi.js:68` vs stock `wifiSetting.js:196` | Stock warned `SSID is 4~32` (though it omitted `return`). If the backend rejects 1–3 char SSIDs, saving fails; if it accepts them, fine, but unverified live. | Verify on live firmware or enforce 4–32 if firmware rejects shorter SSIDs (non-blocking for read-only test). |
| `1010` sends empty `pwd: ""` for Open (`encryp_type: "0"`) | **Low** | `newui/js/nui/page-wifi.js:107, 111` vs stock `wifiSecurity.js:138-147` | Stock's regex forced an 8–64 char `pwd` even when `encryp_type` was `"0"`, so empty `pwd` is unverified against the vendor backend. | Test once writes are authorized; if firmware rejects `pwd: ""`, pass the previous `st.s.pwd || '12345678'` when `enc === 0`. |
| `bat_charging` checks `=== '1'` instead of `!== '0'` | **Low** | `newui/js/nui/app.js:43`, `newui/js/nui/page-home.js:75` vs stock `main.js:81` | Stock treats `"0"` as discharging and any other value as charging. If firmware emits `"2"` (e.g., AC vs USB) it would show as not charging. | Use `r.bat_charging != null && String(r.bat_charging) !== '0'`. |
| `README.md` lists `mask` under `1002` reply fields read | **Info** | `newui/README.md:47` vs `newui/js/nui/page-home.js:66-80` | Doc inaccuracy only (`mask` is not read or rendered). | Remove `mask` from the README table or display it. |

---

## Check 2: System Load, Polling & Resource Use

### Poller Inventory & Steady-State Rate vs Stock

Every timer in `newui/js/nui/` was enumerated (`U.poll`, `setInterval`, `setTimeout`). `U.poll` (`newui/js/nui/ui.js:194-203`) chains `setTimeout` **after** the async promise settles (proper per-poller in-flight guard) and skips network calls while `document.hidden` is true (**0 req/min** in background tabs). By contrast, stock `main.js:3`, `status.js:3,5`, and `sim.js:3` use bare `setInterval` with no in-flight guard and no visibility pause (if Jetty stalls, stock queues up to 12 concurrent pending XHRs before the 20 s timeout fires).

| View / State | Stock UI Pollers & Rate | New UI Pollers & Rate (visible tab) | Delta vs Stock |
|---|---:|---:|---|
| **Home / Overview** (default) | `1001` @ 5 s + `1002` @ 5 s + `1003` @ 5 s = **36 req/min** (36 req/min hidden) | Shell `1001` @ 5 s (12) + `1003` @ 5 s (12) + `1002` @ 30 s (2) + `1015` @ 30 s (2) = **28 req/min** (**0 req/min** hidden) | **−22% steady state** (t=0 burst: 4 concurrent POSTs vs stock 3) |
| **Connected devices / DHCP** | `1001` @ 5 s = **12 req/min** (`1011` once on load) | Shell `1001` @ 5 s (12) + `1011` @ 10 s (6) + `1003` @ 10 s (6) = **24 req/min** on stock firmware (`3001` probed once then skipped; **30 req/min** if ACL add-on exists) | **+100%** vs stock DHCP (still 33% below stock Home's 36 req/min) |
| **SIM card** | `1001` @ 5 s (12) + `1015` @ 20 s (3) = **15 req/min** | Shell `1001` @ 5 s (12) + `1015` @ 15 s (4) = **16 req/min** | +7% (+1 req/min) |
| **Wi-Fi / Mobile / Device / Password / Help** (idle) | `1001` @ 5 s = **12 req/min** | Shell `1001` @ 5 s = **12 req/min** | **Equal** |
| **Transient: Wi-Fi save read-back** | 1× `1007`/`1010` + shell `1001` @ 5 s = **12 req/min** | `1006`/`1009` @ 3 s (20) **+ shell `1001` @ 5 s (12)** = **32 req/min** (up to 120 s) | Stacks with shell `1001`; **not cancelled on route leave** |
| **Transient: Restart / Factory reset** | 1× `1013`/`1014` + single reload after 60–80 s (`deviceOperation.js:59,81`) | `1001` @ 3 s (20) **+ shell `1001` @ 5 s (12)** = **32 req/min** (up to 180 s) | **Overlapping duplicate `1001` pollers** during boot; **not cancelled on route leave** |
| **Transient: ACL mode switch** *(future add-on)* | N/A | `3001` @ 2 s (30) + `#devices` `1011`/`1003`/`3001` @ 10 s (18) + shell `1001` @ 5 s (12) = **60 req/min** (up to 60 s) | **Overlapping `3001` pollers** + stacks with all page/shell pollers; **not cancelled on route leave** |

### Assessment: Will It Overload the Device?
- **Steady-state read-only browsing: NO.** On the default Overview page, `newui` makes **fewer requests per minute (28 vs 36)** than stock, pauses completely in background tabs, never stacks timed-out XHRs on a single poller, and serves **12 small static files (~130 KB total, zero image requests)** vs stock's iframe reloads + jQuery + GIF/PNG sprites.
- **Transient write/recovery paths: MODERATE RISK (fix before write testing).** During Wi-Fi restart, reboot, or ACL mode switch — the exact moments Jetty/hostapd is restarting on 377 MB RAM — the shell `1001` poller is never paused, creating overlapping `1001` (or `3001`) loops at 32–60 req/min, and none of the three recovery loops stop if the user navigates away.
- **Retry storms:** None found. Every error path waits its full interval (2–30 s) before retrying; no tight/immediate retry loops exist.
- **Memory & DOM growth:** No unbounded arrays or listener leaks found (`onRadio` subscribers in `page-home.js:98` and `page-mobile.js:102`, `ageT` intervals in `page-home.js:103` and `page-devices.js:231`, `U.poll` timers, modals, and toasts are all properly cleaned up). `localStorage` key `nui_alias` (`page-devices.js:7-8`) only grows when a user manually renames a device (40-char cap per entry) and deletes cleared entries.

### Check 2 Findings Table

| Issue | Severity | `file:line` | Why It Matters | Suggested Fix |
|---|---|---|---|---|
| Wi-Fi save `apply()` poller leaks across route changes & stacks with shell `1001` | **High** | `newui/js/nui/page-wifi.js:126-159` (cleanup at `159`) | Cleanup only calls `U.busy.hide()` without setting `done = true` or clearing the `setTimeout`. Navigating away (e.g. Back button) leaves `1006`/`1009` polling every 3 s for up to 2 min and can pop up a modal/toast on another page. Also stacks with shell `1001` (32 req/min during Wi-Fi restart). | Store a page-level `aborted = false` + `timerId` cleared in cleanup (`page-wifi.js:159`), and add a `NUI.pauseRadio(bool)` helper to pause shell `1001` while `U.busy` is active. |
| Reboot/reset `maintenance()` duplicates `1001` poller & leaks across route changes | **High** | `newui/js/nui/page-system.js:57, 61-80` | Fires `1001` every 3 s while `app.js:181` simultaneously fires `1001` every 5 s (32 req/min of duplicate `1001` calls during boot). Cleanup at line 57 does not cancel the loop, so navigating away leaves background `1001` polling for 3 min and can unexpectedly log out / redirect (`line 76`). | Reuse `NUI.onRadio` (or pause shell `1001` during `maintenance`) and cancel the `setTimeout` chain in `page-system.js:57`. |
| ACL `waitBack()` overlaps `#devices` poll + shell `1001` (60 req/min) & leaks on route change | **Medium** | `newui/js/nui/page-devices.js:210-219, 232` | Only reachable once 3001–3005 backend exists, but combines 30 + 18 + 12 = 60 req/min (two overlapping `3001` pollers) during hostapd restart, and isn't cancelled in cleanup (`line 232`). Also `API.acl.read()` resolves `null` on `flag != "1"` (`api.js:118`), causing `waitBack` to falsely treat a `null` reply as ready. | Track/cancel `waitBack` timer in cleanup, pause `U.poll` + shell `1001` during switch, and reject in `waitBack` if `read()` resolves `null`. |
| 4 simultaneous `/ajax` POSTs at t=0 on `#home` load | **Low** | `newui/js/nui/app.js:180-181`, `newui/js/nui/page-home.js:99-101` | All four pollers (`1003`, `1002`, `1015`, `1001`) fire synchronously on initial load. On a single-threaded/serialized vendor `/ajax` handler, bursts increase queue latency. | Add a small concurrency limiter (max 1–2 in-flight XHRs) in `api.js` or stagger `1002`/`1015` initial ticks by 300–600 ms. |
| Full `#side` & `#tabbar` rebuild every 10 s on `#devices` | **Low** | `newui/js/nui/page-devices.js:34`, `newui/js/nui/app.js:74-102` | `load()` unconditionally calls `NUI.refreshBadges()` → `renderChrome()`, replacing `#side` and `#tabbar` `innerHTML` every 10 s even when `clientCount` did not change (wipes focus & causes minor DOM churn). | Only call `NUI.refreshBadges()` when `st.list.length !== NUI.clientCount` (or update only the badge node). |
| `#home` rebuilds `#hero` twice every 5 s (`1001` + `1003`) | **Low** | `newui/js/nui/page-home.js:54-63, 98-99` | Recreating `<input id="dataSw">` via `innerHTML` every ~2.5 s drops focus and can swallow a tap on slow mobile devices if a poll lands mid-tap. | Update dynamic text/meter nodes in place, or skip replacing `#dataSw` while it has focus. |
| `setInterval(renderPills, 5000)` runs even when tab is hidden | **Info** | `newui/js/nui/app.js:182` | No network calls (DOM-only), so zero modem impact, but wakes the browser tab every 5 s needlessly. | Add `if (D.hidden) return;` at the top of `renderPills()`. |

---

## Check 3: Self-Containment, XSS, Live-Sample Correctness & Deploy Safety

### 3a. Self-Containment (Offline Operation)
- **PASS.** Grepped all of `newui/index.html`, `newui/main.html`, `newui/css/`, and `newui/js/` for `http:`, `https:`, `//`, `@import`, `url(`, `src=`, `href=`.
- Zero external network calls, zero CDNs, zero web fonts (`css/nui.css:8-9` uses system font stacks), zero external images (all icons are an inline SVG sprite in `ui.js:28-66`).
- Only `http://` strings are static XML namespace URIs in `ui.js:63` (`xmlns="http://www.w3.org/2000/svg"`, `xmlns:xlink="http://www.w3.org/1999/xlink"`), which never trigger network requests.
- Help links (`page-system.js:115`) point to local `USER_Manual_en.pdf` and `USER_Manual_zh.pdf`, both confirmed present in the stock docroot (`dumps/web-service-layout.txt:6-7`).

### 3b. XSS & Output Escaping
- Almost all device-supplied fields (`ssid`, `oper`, `netmode`, `sim_status`, `imsi`, `iccid`, `manufacture`, `fwversion`, `imei`, client `name`, `ip`, `dns1`, `dns2`, APN `name`/`apn`/`user`/`pwd`, error messages) are properly escaped via `U.esc()` (`ui.js:9-13`, escaping `& < > " '`) or inserted via `.textContent`.
- **Exception found:** `page-devices.js:125, 126, 127, 128, 136` interpolate `c.mac` and `x.mac` directly into `data-mac="' + c.mac + '"` **without `esc()`**, while `api.js:128` (`normMac`) only trims, uppercases, and replaces `-` with `:` without stripping `"` or `<`.

### 3c. Correctness Against Live Device Samples (`dumps/ajax-live/live-funcno-responses.json` & `dumps/device-web-information.json`)
- **`rssi: 0` (number):** `app.js:30` parses with `parseInt(r.rssi, 10) || 0`; `app.js:47` and `page-home.js:59` render 0 lit bars + `0/5`, and `app.js:42` / `page-home.js:49` correctly treat `0` as "No signal" (fixing stock `main.js:59`'s falsy-skip bug). **PASS.**
- **`bat_percent: 4` (number, 1–4 level) & `bat_charging: "0"` (string):** `app.js:43-44` maps 1–4 → 25–100% bar width and 0/5 → 0%; `page-home.js:75-76` renders `"4 of 4 bars"` (not `"4%"`). **PASS.**
- **`sim_status: "Absent"` with no `imsi`/`iccid` keys:** `ui.js:185` matches `'absent'`; `page-home.js:26-36,47,62` prioritizes No SIM ahead of No signal and disables the mobile-data switch; `page-system.js:24-25` renders `—` and omits copy buttons. **PASS.** (Minor: before `1015` finishes on initial load, `page-home.js:52` defaults `simOk` to `true`, causing a brief ~100 ms flicker.)
- **`1003` all numeric zeros (`up_bytes: 0`, `down_bytes: 0`, `client_num: 0`, `maxSta: 10`):** `ui.js:163-169` renders `0 KB`; `page-home.js:70` renders `0 of 10 connected`; meter width is `0%`. **PASS.**
- **`1029` omitting `imei` (`dumps/device-web-information.json`):** `page-system.js:44` falls back to login-cached `U.ss('imei')`, then `Unavailable`. **PASS.**
- **Unknown `funcNo` (`9999`, `3001`) returning HTTP 200 empty body:** `api.js:50` converts blank body into `{ flag: '0', error_info: 'Not supported by this firmware', empty: true }`, cleanly hiding ACL controls. **PASS.**

### 3d. Deploy Safety & Device-Specific Quirks
- Target files are strictly inside `/data/data/com.mifiservice.hello/files/jetty/`: only `index.html` and `main.html` are overwritten, plus new `css/nui.css` and `js/nui/*.js`. `usbdebug.html`, all other stock HTML/JS/CSS/JSON/PDF files stay intact.
- **However, the deploy & rollback shell commands in `newui/README.md:169-198` have 4 real operational hazards** (detailed in table below), including Android 4.4.4 `toolbox chown` lacking `-R` under `set -e` and `.stock` backups being clobbered on re-deploy.
- Note on Jetty `content.lst`: `dumps/webui/index-headers.txt` confirms `Server: Jetty(8.y.z-SNAPSHOT)` and `dumps/web-service-layout.txt:83-125` confirms stock `js/`, `js/plugins/`, and `js/utils/` have no `content.lst`, while `css/content.lst` (`glob "*.css" mime text/css`) already covers `css/nui.css`.

### Check 3 Findings Table

| Issue | Severity | `file:line` | Why It Matters | Suggested Fix |
|---|---|---|---|---|
| Deploy script uses `chown -R` under `set -e` *after* overwriting `index.html`/`main.html` | **High** | `newui/README.md:175, 181` | On Android 4.4.4 (API 19), `/system/bin/chown` is `toolbox` which did not support `-R` (`busybox` is present in `dumps/system-bin.txt:20`). If `chown -R` fails under `set -e`, the script aborts leaving `index.html` and `main.html` owned by `root:root` and unreadable to Jetty (`uid 1000`), breaking the web UI until manually fixed via ADB. | Replace line 181 with explicit non-recursive `chown 1000:1000 $J/index.html $J/main.html $J/css/nui.css $J/js/nui $J/js/nui/*.js` (or `busybox chown -R`), and test `chown` before overwriting. |
| Deploy script unconditionally overwrites `.stock` rollback backups | **High** | `newui/README.md:176` | Running the deploy recipe a second time (e.g., to push a fix) overwrites `index.html.stock` and `main.html.stock` with `newui`, destroying the on-device rollback copy. | Guard with `[ -f $J/index.html.stock ] || cp $J/index.html $J/index.html.stock` (same for `main.html`), and `chmod 600` them (or back them up outside docroot). |
| Unescaped `c.mac` / `x.mac` in `data-mac` HTML attributes (XSS) | **High** | `newui/js/nui/page-devices.js:125-128, 136` | `normMac()` (`api.js:128`) does not strip `"` or `<`. A malformed/crafted `mac` string from `1011` or `3001` breaks out of `data-mac="..."` and injects HTML/event handlers. | Wrap all five occurrences in `esc(c.mac)` / `esc(x.mac)`. |
| `adb push` target directories not created beforehand; rollback omits `chown`/`chmod` | **Medium** | `newui/README.md:171-173, 197` | Android 4.4 `adbd` fails pushing into nonexistent `/data/local/tmp/nui/css` or `js`; rollback `cp` without `chown 1000:1000` / `chmod 600` can leave rolled-back files unreadable to Jetty if `index.html` was recreated as `root:root`. | Prepend `adb shell "mkdir -p /data/local/tmp/nui/css /data/local/tmp/nui/js"` before `adb push`, and add `chown 1000:1000 $J/index.html $J/main.html && chmod 600 $J/index.html $J/main.html` to rollback. |
| Modern CSS (`inset:0`, `color-mix()`) lacks fallbacks for older client browsers | **Medium** | `newui/css/nui.css:62, 129-131, 151, 156, 170, 209, 214, 230` | `inset:0` fails on Chrome <87 / Safari <14.1 (collapsing `.switch span`, `.modal-bg`, `.busy`, `.sheet-bg`); `color-mix()` fails on Chrome <111 / Safari <16.2 (leaving `.busy` transparent and unreadable). | Replace `inset:0` with `top:0;right:0;bottom:0;left:0;` and add a solid/rgba `background` fallback before `color-mix()` (especially on `.busy` at line 214). |
| `mock.js` deployed on device + auto-fallback when accessed via non-`192.168.100.1` host | **Low** | `newui/index.html:32`, `newui/main.html:14`, `newui/js/nui/api.js:80`, `newui/README.md:180` | Adds an extra 9.5 KB GET on every page load; if a user accesses the live device via SSH tunnel / port-forward (`127.0.0.1`), a single initial timeout silently flips the session into fake DEMO data. | Acceptable for dev/test; consider removing `<script src="js/nui/mock.js">` or gating auto-fallback behind an explicit query param for production. |
| Initial `#home` flicker before `1015` returns (`simOk` defaults `true`) | **Low** | `newui/js/nui/page-home.js:52` | If `1001` resolves before `1015`, `#hero` briefly shows "No signal" with an enabled mobile-data toggle before flipping to "No SIM card" (disabled). | Default `var simOk = !!(sim && sim.ok);` so the toggle stays disabled until `1015` confirms `Ready`. |
| Language sync writes `localStorage.language` instead of stock cookie | **Info** | `newui/js/nui/i18n.js:231, 246` vs stock `js/index.js:13,36` | Stock used cookies (`getCookie("language")`), not `localStorage`, so the two UIs don't actually share language preference if rolling back. | Harmless; update comment or also read/write the `language` cookie if cross-UI sync is desired. |
| Minor UI nits: unstable sort comparator & radio `.checked` prevented | **Info** | `newui/js/nui/page-devices.js:69`, `newui/js/nui/page-wifi.js:59` | `page-devices.js:69` never returns `0` on equal names; `page-wifi.js:59` calls `e.preventDefault()` on `<label>`, leaving the underlying `<input type="radio">` `.checked` out of sync. | Use `localeCompare` (or `a < b ? -1 : a > b ? 1 : 0`) and update `input.checked` or listen to `change`. |

---

## Summary: Must-Fix Before Deploy vs Nice-to-Have

### Must-Fix Before Deploy (even for a read-only test)
1. **Fix the deploy & rollback commands in `newui/README.md:169-198`**:
   - Pre-create `/data/local/tmp/nui/{css,js}` before `adb push`.
   - Guard `.stock` backups with `[ -f ... ] || cp ...` so re-deploys cannot destroy rollback copies.
   - Replace `chown -R` with explicit non-recursive `chown 1000:1000 $J/index.html $J/main.html $J/css/nui.css $J/js/nui $J/js/nui/*.js` (or `busybox chown -R`).
   - Add `chown 1000:1000` + `chmod 600` to the rollback command.
2. **Escape `data-mac` attributes in `newui/js/nui/page-devices.js:125-128, 136`**: change `data-mac="' + c.mac + '"` / `x.mac` to `esc(c.mac)` / `esc(x.mac)`.
3. **Fix `wifi_status` strict comparison in `newui/js/nui/page-wifi.js:34, 38`**: change `w.wifi_status === '0'` to `String(w.wifi_status) === '0'`.
4. **Cancel recovery pollers on route leave & pause shell `1001` during busy waits** (`newui/js/nui/page-wifi.js:126-159`, `page-system.js:57,61-80`, `page-devices.js:210-219,232`) — mandatory before any write/restart test, and strongly recommended even before read-only deploy so no stray timer leak exists.
5. **Add CSS fallbacks for `inset:0` and `color-mix()` in `newui/css/nui.css:62,129-131,151,156,170,209,214,230`** so switches, modals, and busy overlays render properly on older client browsers.

### Nice-to-Have (post-read-only-test polish)
- Decouple `3001` from `Promise.all([1011, 1003, 3001])` in `page-devices.js:23-28` and fix `waitBack()` null-resolution in `page-devices.js:215`.
- Serialize or stagger the 4 initial `/ajax` calls at t=0 on `#home` (`app.js:180-181`, `page-home.js:99-101`).
- Avoid rebuilding `#side`/`#tabbar` every 10 s when `clientCount` is unchanged (`page-devices.js:34`), and avoid replacing `#dataSw` while focused (`page-home.js:54-63`).
- Default `simOk` to `false` until `1015` resolves (`page-home.js:52`) and guard `renderPills()` with `if (D.hidden) return;` (`app.js:182`).
- Verify `1007` 1–3 char SSID and `1010` Open-mode `pwd: ""` behavior when live write tests are approved; check `bat_charging !== '0'` (`app.js:43`, `page-home.js:75`).
- Optionally omit `mock.js` from on-device deploy.
