# MF800 4G MiFi — Web UI Improvement Roadmap & Backend Hook Designs

> **Scope:** Research + buildable architecture roadmap for expanding [`newui/`](../newui/README.md) on the rooted MF800-V2.4 (Qualcomm MSM8916, Android 4.4.4, kernel 3.10.28). All live checks were strictly **read-only**; no device files, flash partitions, or configs were modified.
>
> **Builds on:** [`findings/ui-features.md`](ui-features.md) (stock `/ajax` `funcNo` 1000–1029 / 2000–2004 catalog), [`findings/reboot-revert.md`](reboot-revert.md) (persistent `/data/local/nui/` stash + `heal.sh` boot hook), [`findings/device.md`](device.md), [`findings/research.md`](research.md), and the deployed [`newui/`](../newui/BUILD-NOTES.md).

---

## 1. What Changed Since `findings/ui-features.md`

Two concrete changes shift the engineering calculus:

1. **The responsive frontend foundation is already live.** [`newui/`](../newui/README.md) already ships the earlier frontend priorities: phone-first layout, light/dark/auto themes, EN/中文 i18n, SIM-first "no internet" diagnostics, connected client table (`1011`), DNS editor (`1012`), 5-slot APN editor (`1016–1018`), honest Wi-Fi reconnect verification (`1007`/`1010`), reboot/reset outage tracking (`1013`/`1014`), localStorage device nicknames, and the complete client-side UI for access control (`3001–3005`).
2. **Root + persistent boot hook makes backend helpers clean and reversible.** Per [`findings/reboot-revert.md`](reboot-revert.md), `/system/bin/initmifiservice.sh` (launched by `/init` via `/init.target.rc:113`) runs `/data/local/nui/heal.sh` via `busybox setsid` at every boot. With **697.9 MB free on `/data`** and **212 MB free RAM (`-/+ buffers/cache`)**, `heal.sh` can persist and supervise a tiny root-owned CGI sidecar (`busybox httpd`) alongside `newui/` — making previously "hard" backend features practical while remaining 100% reversible (`rm -rf /data/local/nui` + reboot).

### Live Read-Only Capability Verification (MF800-V2.4, 2026-11-30)

Direct read-only inspection of the live device surfaced several critical constraints (including SELinux, `ebtables`, `iwconfig`, OpenSSL, and sysfs scaling) that prevent real-world implementation traps:

| Subsystem | Verified Live State on MF800-V2.4 | Design Implication |
|---|---|---|
| **SELinux** | **`getenforce` = `Enforcing`**. `initmifiservice` runs in `u:r:init:s0`; `hostapd` runs in `u:r:hostapd:s0` (`uid=wifi`); `dnsmasq` runs in `u:r:dnsmasq:s0` (`uid=nobody`). `/system/bin/chcon` (toolbox) is present. | **Critical:** Any file read by `hostapd` (`/data/hostapd/*`) MUST be `chown wifi:wifi` and `chcon u:object_r:wifi_data_file:s0`. Any hosts file bind-mounted over `/system/etc/hosts` MUST be `chcon u:object_r:system_file:s0` so `u:r:dnsmasq:s0` is not blocked by AVC denials. |
| **BusyBox & Shell** | `/system/bin/busybox` (**BusyBox v1.31.0**) — binary strings confirm **`httpd` CGI support** (`cgi-bin/`, `REQUEST_METHOD`, `QUERY_STRING`, `CONTENT_LENGTH=%u`), plus `crond`, `crontab`, `flock`, `timeout`, `awk`, `sed`, `sha256sum`, `traceroute`, `nslookup`, `arping`, `tar`, `gzip`, `wget`, `nc`, `setsid`, `pidof`. `/system/bin/sh` (`mksh`) lacks symlinks for `head`, `tr`, `printf`, `basename`, `which`. | Zero external runtime needed for CGI API server, cron jobs, or diagnostics. Always invoke `/system/bin/busybox <applet>` explicitly (or prepend a private busybox shim directory to `PATH`). |
| **`ebtables`** | Binary exists, **but `ebtables -L` fails**: `The kernel doesn't support the ebtables 'filter' table.` | **Correction to earlier notes:** Never rely on `ebtables`. Use `hostapd` ACL + `SIGHUP` + `hostapd_cli deauthenticate` (L2) paired with `iptables -I oem_fwd -m mac` (L3). |
| **`hostapd` & `hostapd_cli`** | Running with `/data/misc/wifi/hostapd.conf` (`ctrl_interface=/data/misc/wifi/hostapd`, `max_num_sta=255`, `macaddr_acl=0`, `accept_mac_file=/data/hostapd/hostapd.accept`, `deny_mac_file=/data/hostapd/hostapd.deny`, `channel=6`, `ignore_broadcast_ssid=0`). Binary confirms `accept_mac_file`, `deny_mac_file`, and `SIGHUP` reload handler. `hostapd_cli` supports `deauthenticate`, `disassociate`, `all_sta`, `sta`, `mib`, `get_config`, `wps_pbc` (**not** `status`). `/data/hostapd/` does not yet exist. | Create `/data/hostapd/` (`wifi:wifi`, `0755`, `u:object_r:wifi_data_file:s0`). Update ACL files + `kill -HUP` + `hostapd_cli deauthenticate`. Reconcile `macaddr_acl` if `com.mifiservice.hello` rewrites `hostapd.conf` on `1007`/`1010`. |
| **Bridge & USB Guard** | `br0` bridges `rndis0` (`/sys/class/net/br0/brif/rndis0/port_no = 0x1`) and `wlan0` (`port_no = 0x2`); `brctl showmacs br0` lists every learned MAC with its exact port number. | Authoritative server-side USB-client detection (never dependent on unverified `1011` `media` strings) so USB management clients can never be kicked or blocked. |
| **`iptables` kernel modules** | `/proc/net/ip_tables_matches` confirms **`mac`, `time`, `quota`, `quota2`, `connlimit`, `comment`, `mark`, `string`, `hashlimit`, `ttl`, `iprange`, `multiport`**; targets confirm **`REDIRECT`, `DNAT`, `SNAT`, `MASQUERADE`, `TTL`, `REJECT`**. Empty `oem_fwd` (pos 1 in `FORWARD`) and `oem_nat_pre` (pos 1 in `nat/PREROUTING`) are untouched by `netd`. | Native kernel support for instant L3 client pause/block (`-m mac`), parental bedtime schedules (`-m mac -m time`), per-client byte counters, hard data-quota cutoff, and TTL control. |
| **`dnsmasq`** | `Dnsmasq version 2.51` started by `netd` with `--keep-in-foreground --no-resolv --no-poll --dhcp-authoritative --dhcp-option-force=43,ANDROID_METERED` — **without `--no-hosts`**. Leases at `/data/misc/dhcp/dnsmasq.leases`. | Bind-mounting a `system_file`-labeled `/data/local/nui/etc/hosts` onto `/system/etc/hosts` (`mount -o bind`, zero `/system` flash writes) + `kill -HUP $(busybox pidof dnsmasq)` delivers network-wide ad/tracker blocking with zero extra daemon RAM. |
| **Wi-Fi Driver (`wcnss`)** | `iwconfig wlan0` returns `no wireless extensions` (`wcnss` is pure `nl80211`), and `iw` is **not** installed. `/data/misc/wifi/WCNSS_qcom_cfg.ini` exposes `gTxPowerCap`, `gAPAutoShutOff`, `gApAutoChannelSelection`. | **Correction:** Do not use `iwconfig`/`iwlist`. Control channel & hide-SSID via `hostapd.conf` + `SIGHUP`, TX power/auto-channel via `WCNSS_qcom_cfg.ini`, and bundle a static ARMv7 `iw` binary only if live neighbor channel scan is desired. |
| **`curl` & TLS** | `curl 7.21.3` linked against **OpenSSL 1.0.1e** (2013) with 156 Android 4.4 CA certs (2014, predating Let's Encrypt ISRG Root X1 & modern TLS 1.3/ECDHE-only servers). | Modern HTTPS downloads from the device may fail TLS handshake/verification. Mitigate via: (a) bundled default ad-block list in `/data/local/nui/etc/`, (b) browser-proxied upload from the user's phone/laptop, and/or (c) a small static ARMv7 `curl` + CA bundle in `/data/local/nui/bin/`. |
| **Modem / Radio** | `/dev/diag` (`crw-rw---- system qcom_diag`) is safe (already used for NV 6828 → `B1/3/5/7/8/20/38/40/41`). `dumpsys telephony.registry` exposes `mSignalStrength` (GSM/LTE slots), `mServiceState`, `mCellInfo`. **Never open `/dev/smdcntl*`** (soft-hangs USB/data path; [`NOTES.md`](../NOTES.md)). | Two-tier RF design: Tier A `dumpsys telephony.registry` (instant shell) + Tier B passive `/dev/diag` daemon (`0xB193`, `0xB0C0`). |
| **SMS** | `/data/data/com.android.providers.telephony/databases/mmssms.db` (`sms`, `threads`, `canonical_addresses` tables), `/system/xbin/sqlite3`, `/system/bin/content`, `/system/bin/app_process`, and Binder `Service isms: found` are all present. | Read inbox via `sqlite3` / `content query`; mark-read/delete via `content`; send via tiny `app_process` DEX helper calling Android `SmsManager`. |
| **Sensors, LEDs & TUN** | `/sys/class/power_supply/battery/{capacity,status,health,temp,voltage_now,current_now,charge_type}` (units: `%`, `0.1 °C`, `µV`, `µA` where negative = charging). `/sys/class/thermal/thermal_zone0..4` (`tsens`, **`1 °C`**) and `zone5..7` (`pm8916/bms/battery`, **`0.001 °C`**). Writable GPIO LEDs: `wifi`, `sms`, `red`, `green`, `blue`, `bat_green`, `bat_red`. `/dev/tun` (`10, 200`) is present. | Replaces stock `1001`'s coarse 1–4 battery bars with exact `0–100%` + mV/mA/°C telemetry; enables LED Night/Stealth mode; confirms kernel TUN support for future userspace VPN. |

---

## 2. Industry Benchmark: Comparable 4G Pocket & Travel Routers

Features distilled from best-in-class cellular router UIs and filtered for what actually matters on a battery-powered 377 MB RAM pocket MiFi:

| Reference Product | Standout Web UI Features | Applicability to MF800 |
|---|---|---|
| **GL.iNet Firmware 4.x / Mudi (GL-E750 / V2)** — [Cellular Docs](https://docs.gl-inet.com/router/en/4/interface_guide/internet_cellular/) · [AdGuard Home](https://docs.gl-inet.com/router/en/4/interface_guide/adguardhome/) · [Parental Control](https://docs.gl-inet.com/router/en/4/interface_guide/parental_control/) · [GL-E750 Product](https://www.gl-inet.com/products/gl-e750/) | Wi-Fi **QR code** share; network-wide **DNS ad/tracker blocking** (AdGuard Home) with custom allow/deny rules; **SMS inbox/send** in cellular panel; per-client **custom names, internet pause, and scheduled time limits** (Parental Control); live **CPU/RAM/temp** status; WireGuard/Tailscale VPN; standby power saving. | QR code (Phase 1 pure frontend); `dnsmasq` hosts ad-block (lightweight AdGuard equivalent fitting 377 MB RAM); per-client pause & bedtime schedules (`iptables -m mac -m time`); real battery/temp/RAM telemetry; SMS inbox. WireGuard/Tailscale deferred to Phase 3 (needs static ARMv7 userspace binary over `/dev/tun` + policy routing alongside Android `netd`). |
| **Teltonika RUT241 (RutOS)** — [Mobile Status & Band Lock](https://wiki.teltonika-networks.com/view/RUT241_Mobile) · [TR-069 RF Definitions](https://wiki.teltonika-networks.com/view/RUT241_TR-069) · [SMS Utilities](https://wiki.teltonika-networks.com/view/RUT241_Mobile_Utilities) · [Maintenance & Diagnostics](https://wiki.teltonika-networks.com/view/RUT241_Maintenance) · [Speed Test](https://wiki.teltonika-networks.com/view/RUT241_Speed_Test) | Real-time **RSRP / RSRQ / SINR / RSSI / Band / EARFCN / Cell ID** dashboard & signal history; **band locking**; router-originated **ping / traceroute / nslookup** & opt-in **Speed Test** (with mobile-data usage warning); downloadable **Troubleshoot archive**; **billing-cycle data limits**; **SMS remote commands & alerts**. | Live LTE RF dashboard (`/dev/diag` + `dumpsys`), redacted diagnostics/troubleshoot bundle, router-side ping/traceroute/speedtest, billing-cycle quota with hard cap, low-signal reconnect watchdog. Band lock remains feasibility-gated (cannot add US RF bands; only selects among hardware-supported `B1/3/5/7/8/20/38/40/41`). |
| **TP-Link M7350** — [User Guide](https://www.tp-link.com/us/user-guides/m7350_v6.2/chapter-1-get-to-know-about-your-mobile) · [Data Limits FAQ](https://www.tp-link.com/us/support/faq/1648/) · [Power Saving & Blacklist](https://www.tp-link.com/us/user-guides/m7350_v6.2/chapter-3-customize-your-network) | Pocket-MiFi ergonomics: **monthly/total data cap** with warning & auto-disconnect + **manual usage calibration** to match carrier bills; **Wi-Fi range (Short/Medium/Long)** & **Wi-Fi auto-disable on idle** power saving; one-tap **Client Blacklist**; **SMS inbox** with carrier balance shortcode workflow. | Calibration offset on data quota (essential so router matches carrier meter), one-tap kick/block, Wi-Fi auto-sleep/power-saving schedule, carrier shortcode quick-send in SMS. |

---

## 3. Shared Backend Hook Architecture (`nui-api` Sidecar)

Rather than repackaging `/system/priv-app/MifiService.apk` (fragile, requires APK modification and risks breaking stock `/ajax`), every Phase 2 and Phase 3 backend feature shares **one tiny root-owned CGI sidecar** persisted under `/data/local/nui/api/` and launched by `heal.sh`:

```text
Browser (http://192.168.100.1)
  ├── funcNo 1000–1029 ──▶ Stock Jetty (:80 /ajax)           [unchanged, uid=system]
  └── funcNo 3000–3999 ──▶ nui-api (192.168.100.1:8088)      [busybox httpd, uid=root, u:r:init:s0]
                              │
                              ▼
                     /data/local/nui/api/cgi-bin/api         [POSIX sh dispatcher]
                       ├── 3000      auth (delegates to localhost :80 funcNo 1000 → mints token)
                       ├── 3001–3005 access control (hostapd ACL + chcon + SIGHUP + hostapd_cli + iptables -m mac)
                       ├── 3101–3103 LTE RF & cell info (dumpsys + passive /dev/diag daemon cache + NV 6828)
                       ├── 3201–3204 DNS ad-block & upstream presets (bind-mounted hosts + chcon + dnsmasq HUP)
                       ├── 3301–3304 data usage & quota (rmnet_data0 cron + iptables oem_fwd gate)
                       ├── 3401–3405 SMS inbox / mark-read / delete / send (sqlite3 + content + SmsManager DEX)
                       ├── 3501–3504 health, exact battery/thermals, redacted logs, ping/traceroute/speedtest
                       ├── 3601–3604 per-client stats, internet pause, bedtime schedules (iptables -m mac -m time)
                       └── 3701–3802 Wi-Fi/LED scheduler, AP channel/TX/TTL tuning, watchdogs & backup
```

### Key Architectural Properties
- **LAN-only binding & WAN drop:** Launched by `heal.sh` via:
  ```sh
  /system/bin/busybox setsid /system/bin/busybox httpd -f -p 192.168.100.1:8088 -h /data/local/nui/api >/dev/null 2>&1 &
  iptables -C fw_INPUT -i rmnet_data+ -p tcp --dport 8088 -j DROP 2>/dev/null || \
    iptables -I fw_INPUT 1 -i rmnet_data+ -p tcp --dport 8088 -j DROP
  ```
  Never exposed on `rmnet_data*` cellular interfaces.
- **Zero-preflight CORS + identical wire contract:** `newui/js/nui/api.js` routes `funcNo >= 3000` to `http://${location.hostname}:8088/cgi-bin/api` using `POST` with `Content-Type: text/plain; charset=UTF-8` (CORS simple request → no `OPTIONS` preflight). The CGI emits `Access-Control-Allow-Origin: http://192.168.100.1` and the exact `{flag, error_info, results:[...]}` envelope `newui` already parses.
- **Real server-side authentication (closing stock `/ajax`'s unauthenticated gap for root actions):**
  1. After stock `1000` login succeeds, `login.js` calls `{funcNo:3000, username, password}` on `:8088/cgi-bin/api`.
  2. The CGI verifies credentials against Jetty on loopback (`curl -sS -m 5 -X POST http://127.0.0.1/ajax -d ...`) — zero duplicate password store and automatic sync whenever the password changes via `1020`.
  3. On `flag == "1"`, `3000` reads 16 bytes from `/dev/urandom`, stores `token|REMOTE_ADDR|expiry_epoch` in `/data/local/nui/run/tokens` (`0600`), and returns `{token}`.
  4. All `3001+` requests must include `token` matching `$REMOTE_ADDR` and unexpired TTL; invalid/missing tokens receive `{flag:"0", error_info:"Unauthorized", auth_required:true}`.
- **Hardened shell execution:** Strict allowlist regex checks (`MAC`, `IPv4`, RFC-1035 hostname, integer ranges) before invoking any tool; zero `eval`; `/system/bin/busybox flock` around state writes; atomic `.tmp` → `mv` updates; explicit `/system/bin/busybox` applet calls.
- **Graceful degradation:** If `:8088` is unreachable or returns non-200, `api.js` marks `API.addon.available = false` independently of stock `/ajax` health, hides or cleanly labels add-on cards, and leaves all stock `1000–1029` functionality untouched.
- **100% reversibility:** `rm -rf /data/local/nui` + reboot restores factory stock UI and leaves zero background services or `/system` modifications behind.

---

## 4. Ranked Roadmap Table

Ranked within each phase by **user payoff ÷ implementation effort** for a pocket 4G hotspot.

### Phase 1 — Quick Wins (Frontend-Only on `newui/`, Zero Backend Changes)

Reuses existing stock `funcNo`s (`1000–1029`) or browser-local state; ships purely by updating `/data/local/nui/` HTML/CSS/JS.

| Rank | Feature | Value | Build Type | Device Tool / API Used | Difficulty | Risk | Graceful Degrade? |
|---:|---|---|---|---|---|---|---|
| **1.1** | **Wi-Fi QR Code & Share Card** (inline SVG `WIFI:T:WPA;S:...;P:...;;` on `#wifi` & `#home`; masked until tapped; printable/savable guest card) | **High** — fastest way for phones/guests to join a pocket MiFi without typing passphrases (GL.iNet / TP-Link parity) | Frontend | `funcNo 1006`, `1009` + tiny ~3 KB inline JS QR generator (zero CDN) | Easy | Low (keep password masked until deliberate reveal; escape `;`, `,`, `:`, `\` in SSID/key) | Yes (pure frontend; hidden when `wifi_status=="0"`) |
| **1.2** | **First-Run Security Onboarding Wizard** (guided 3-step modal/banner triggered on `admin`/`admin` or stock `4G - MIFI-*` SSID: 1. set admin password → 2. set SSID/WPA2 → 3. check DNS/APN) | **High** — closes factory `admin`/`admin` + `1234567890` exposure immediately instead of a passive banner | Frontend | `funcNo 1020`, `1007`, `1010`, `1012` + `localStorage` dismissal | Easy | Low (dismissible; reuses existing validated Wi-Fi reconnect & password flows) | Yes (pure frontend) |
| **1.3** | **Session Traffic Rate & Signal-Bar Sparklines** (in-memory `<svg>` charts for `1001` bars + `1003` up/down deltas with discontinuity markers & optional voluntary session budget warning) | **Medium–High** — exposes live signal stability and active drain while open; explicitly labels `1003` units as unverified/session-only | Frontend | `funcNo 1001`, `1003` + inline `<svg>` sparklines (capped 120-sample ring buffer) | Easy | Low (zero disk writes; handles counter resets/pauses cleanly) | Yes (pure frontend) |
| **1.4** | **Redacted Config Export & Selective Import** (versioned JSON export of SSID, security mode, DNS, non-secret APN metadata, device nicknames; diff preview + staged restore with Wi-Fi writes last) | **Medium** — portable setup across factory resets or spare units; omits secrets/IMEI/IMSI/ICCID by default | Frontend | Read `1006`, `1009`, `1011`, `1016`, `1029`; write `1012`, `1017`, `1018`, then `1007`, `1010` last | Easy | Low–Medium (Wi-Fi reconnect mid-apply can leave partial restore → run LAN/APN writes first, Wi-Fi last, show stage-by-stage status) | Yes (pure frontend; skips unsupported/missing fields) |
| **1.5** | **UX Polish: Notification Center, Accessibility, OLED/High-Contrast Themes & PWA** (persistent alert bell/drawer for low-battery/stale/default-pw/new-client events; WCAG focus-trap + focus-restore in `ui.js` `U.modal` & `app.js` `#sheetRoot`, skip-to-content link, `aria-current="page"`, `prefers-reduced-motion` in `nui.css`; pure-black OLED & high-contrast themes; offline `manifest.json` + SVG icon for Add-to-Home-Screen) | **Medium–High** — elevates `newui` into a phone-native hotspot companion and fixes concrete a11y gaps found in `ui.js`/`app.js`/`nui.css` | Frontend | Existing `ui.js`, `app.js`, `nui.css`, `main.html` + static `manifest.json` | Easy | Low (keep CSS `var()`/`rgba()` fallbacks for older mobile WebViews) | Yes (pure frontend) |

---

### Phase 2 — High-Value Backend Hooks (via `nui-api` Root CGI Sidecar)

Requires installing the shared `nui-api` sidecar (`busybox httpd` on `192.168.100.1:8088`, launched by `heal.sh` with `funcNo 3000` auth).

| Rank | Feature | Value | Build Type | Device Tool / API Used | Difficulty | Risk | Graceful Degrade? |
|---:|---|---|---|---|---|---|---|
| **2.1** | **Backend Hook Foundation (`nui-api`) + Client Access Control (Kick / Block / Allowlist)** (`funcNo 3000–3005`, lighting up controls **already built** in `page-devices.js`) | **Very High** — turns client inventory into real network security AND establishes the authenticated sidecar for all Phase 2/3 hooks | New backend hook (frontend already built!) | `/system/bin/busybox httpd`, `curl` (loopback `1000` auth), `hostapd_cli deauthenticate`, `/data/hostapd/hostapd.{accept,deny}` + `chcon u:object_r:wifi_data_file:s0` + `kill -HUP`, `iptables -I oem_fwd -m mac`, `/proc/net/arp`, `brctl showmacs br0` | Easy–Medium | Medium (self-lockout risk → server-side `your_mac` + `rndis0` bridge-port guards + allowlist auto-seeding) | **Yes** — `page-devices.js` already hides ACL controls and shows a clean hint when `3001` is unavailable |
| **2.2** | **Diagnostics, Exact Battery/Thermals & Redacted Log Viewer** (`funcNo 3501–3502`: true `0–100%` battery + mV/mA/°C, CPU/PMIC temps, RAM/storage/uptime, `hostapd_cli all_sta` link stats per client, bounded redacted `logcat`/`dmesg` + downloadable Troubleshoot bundle) | **High** — immediately valuable **without a SIM**; upgrades stock `1001`'s 4-step battery icon to real `%` and makes all later hooks debuggable | New backend hook + System Diagnostics tab | `/sys/class/power_supply/battery/*`, `/sys/class/thermal/thermal_zone*` (with verified per-zone scaling), `busybox free`/`df`, `/proc/uptime`, `hostapd_cli all_sta`, `logcat -d -t 200`, `dmesg` | Easy | Low (strictly read-only; `sed` redaction strips WPA keys, passwords, IMSI/ICCID/IMEI, tokens before output) | **Yes** — falls back to stock `1001` 4-bar battery & `1029` Device Info |
| **2.3** | **DNS Ad-Block & Upstream DNS Presets** (`funcNo 3201–3204`: toggle network-wide ad/tracker/malware blocking, bundled offline list + browser-proxied refresh, custom allow/deny domains, one-tap Cloudflare/Quad9/AdGuard upstream presets) | **High** — saves 10–25% of metered 4G data and speeds up every connected phone/laptop (GL.iNet AdGuard equivalent in <3 MB RAM, zero extra daemon) | New backend hook + DNS/Ad-Block card | `chcon u:object_r:system_file:s0` + `mount -o bind /data/local/nui/etc/hosts /system/etc/hosts` + `kill -HUP $(busybox pidof dnsmasq)` + bundled list / browser upload + stock `1012` | Medium | Low–Medium (oversized/malformed hosts could slow `dnsmasq` → validate format, cap ≤100K entries, instant kill-switch; verify SELinux label!) | **Yes** — stock `1012` DNS editor remains fully functional without sidecar |
| **2.4** | **Live LTE Signal & Cell Tower Dashboard** (`funcNo 3101–3102`: RSRP dBm, RSRQ dB, SINR dB, RSSI, serving Band, EARFCN, PCI, TAC, Cell ID, neighbor cells, NV 6828 enabled-band readout, live antenna-aiming sparkline) | **Very High** — essential for finding best window/spot & confirming serving band/carrier performance (Teltonika RUT parity) | New backend hook + native ARMv7 `/dev/diag` daemon + Mobile card | Tier A: `dumpsys telephony.registry` + NV 6828 cache; Tier B: passive ARMv7 `/dev/diag` reader (`0xB193` LTE ML1 Serving Cell Meas, `0xB0C0` RRC SIBs). **NEVER `/dev/smdcntl*`** | Medium–Hard (Tier A Easy; Tier B `/dev/diag` binary Medium–Hard) | Medium (passive `/dev/diag` read only; watchdog-bounded; never touch `/dev/smdcntl*`) | **Yes** — falls back from `diag` → `dumpsys` → stock `1001` 0–5 bars; explicit "No SIM" state when absent |
| **2.5** | **Persistent Data Usage, Billing-Cycle Quota & Auto-Cutoff** (`funcNo 3301–3304`: accurate `rmnet_data0` TX/RX across reboots, billing-day rollover, manual carrier-bill calibration, 80% warning banner, optional hard internet cutoff keeping admin UI reachable) | **High** — prevents carrier overage bills on metered SIMs; counts even when browser is closed (TP-Link M7350 + Teltonika parity) | New backend hook + `busybox crond` job + Overview/Mobile card | `/proc/net/dev` (`rmnet_data*`), `busybox crond`, `iptables -I oem_fwd -o rmnet_data+ -j DROP`, `/data/local/nui/state/usage.json` | Medium | Medium (flash wear → keep live counters in `/data/local/nui/run/` and checkpoint only every 10 min or ≥2 MB; never block `br0` admin UI) | **Yes** — falls back to Phase 1.3 browser-session `1003` chart |
| **2.6** | **Router-Side Network Tools: Ping, Traceroute, DNS Lookup & Opt-In Speed Test** (`funcNo 3503–3504`: run bounded `ping`/`traceroute`/`nslookup` from hotspot itself + opt-in byte-capped download speed check) | **Medium–High** — separates local Wi-Fi issues from cellular uplink failures in seconds (Teltonika RUT parity) | New backend hook + Diagnostics Tools tab | `ping -c 4 -W 2`, `busybox traceroute -n -m 15 -w 2`, `busybox nslookup`, bounded HTTP/HTTPS range download (bundled static `curl` or HTTP endpoint, opt-in MB warning) | Easy | Low (strict target regex, `busybox timeout`, single-job `flock`, explicitly disabled when no WAN/SIM) | **Yes** — Tools section hidden when sidecar absent |
| **2.7** | **SMS Inbox, Composer & Carrier Shortcode Helper** (`funcNo 3401–3405`: paginated inbox/sent threads, unread badge in shell nav, compose/reply with multipart support, mark-read/delete, quick-send carrier balance shortcodes) | **Medium–High** — read carrier OTPs, quota alerts, and top-up replies without pulling the SIM (GL.iNet / TP-Link / Teltonika parity) | New backend hook + SMS page | `/system/xbin/sqlite3` on `/data/data/com.android.providers.telephony/databases/mmssms.db`, `/system/bin/content`, tiny `app_process` DEX calling `SmsManager.sendMultipartTextMessage` | Medium–Hard (inbox read Easy; send DEX + SIM verification Medium–Hard) | Medium (duplicate-send risk on timeout → `req_id` idempotency cache + explicit queued/sent/failed states; strict phone/shortcode regex) | **Yes** — SMS nav hidden when sidecar absent; shows "Insert SIM" empty state when SIM absent |

---

### Phase 3 — Ambitious (Multi-Subsystem, Power/Hardware Control, or Feasibility-Gated)

| Rank | Feature | Value | Build Type | Device Tool / API Used | Difficulty | Risk | Graceful Degrade? |
|---:|---|---|---|---|---|---|---|
| **3.1** | **Per-Client Traffic Stats, Internet Pause & Parental Bedtime Schedules** (`funcNo 3601–3604`: per-MAC TX/RX bytes & live rate, one-tap "Pause internet" keeping Wi-Fi connected, recurring weekday/bedtime cutoffs per device) | **High** for family/shared travel hotspots (GL.iNet v4.9 parity) | New backend hook + Devices drawer | `iptables -N nui_acct` + per-MAC rules in `oem_fwd` (`-m mac`, `-m time --timestart/--timestop --weekdays`), `iptables -L -n -v -x` byte counters | Medium | Medium (requires accurate router clock/timezone via NITZ/NTP → display router clock prominently and warn if year < 2024) | **Yes** — Devices page keeps `1011` + Phase 2.1 kick/block |
| **3.2** | **Wi-Fi / Power-Saving Scheduler & LED Night Mode** (`funcNo 3701–3703`: scheduled Wi-Fi sleep/wake windows, idle auto-off timer when 0 STAs connected, hotel-room LED stealth/night toggle) | **Medium–High** — stretches pocket-MiFi battery runtime and silences bright blinking LEDs at night (TP-Link M7350 power-saving + hardware LEDs) | New backend hook + `crond` + Wi-Fi/System card | `busybox crond`, `hostapd_cli all_sta` (idle check), `ndc softap` / `WCNSS_qcom_cfg.ini` (`gAPAutoShutOff`), `/sys/class/leds/{wifi,sms,red,green,blue,bat_green,bat_red}/brightness` | Medium | **Medium–High** (lockout risk if Wi-Fi shuts off without verified physical wake button → require USB recovery warning, guaranteed auto-wake time, and verify `/system/bin/key` wakes AP before exposing idle-off) | **Yes** — controls hidden when sidecar absent |
| **3.3** | **Advanced Wi-Fi AP & TTL Tuning** (`funcNo 3704–3705`: manual Wi-Fi channel 1–11 or auto-channel, Hide SSID toggle, TX Power cap Short/Med/Long, TTL policy Factory-64 / 65 / Off, full `/data/local/nui` config archive download/restore) | **Medium** — solves crowded 2.4 GHz interference & carrier TTL edge cases; exposes `initmifiservice.sh`'s baked-in TTL=64 transparently | New backend hook + Advanced Wi-Fi/Network card | `hostapd.conf` (`channel`, `ignore_broadcast_ssid`) + `SIGHUP`; `/data/misc/wifi/WCNSS_qcom_cfg.ini` (`gTxPowerCap`, `gApAutoChannelSelection`); `iptables -t mangle` (`TTL --ttl-set`); `busybox tar -czf` (note: `iwconfig` does NOT work on `wcnss`!) | Medium | Medium (`com.mifiservice.hello` overwrites `hostapd.conf` on `1007`/`1010` saves → reconcile in `crond`/`heal.sh`; optional static ARMv7 `iw` needed if adding neighbor scan) | **Yes** — falls back to stock `1006`/`1007`/`1009`/`1010` |
| **3.4** | **Low-Signal Auto-Reconnect & SMS Webhook Forwarding** (`funcNo 3801–3802`: auto-cycle mobile data if RSRP stays below threshold for N min; forward incoming SMS to a webhook/ntfy/Telegram URL) | **Medium** — Teltonika/GL.iNet killer automation for unattended/travel use | New backend hook + `crond` | `/dev/diag` cache + loopback `funcNo 1004` toggle; `sqlite3` `mmssms.db` poll + static ARMv7 HTTPS `curl` (avoiding OpenSSL 1.0.1e TLS failures) | Medium | Medium (flapping risk → enforce cooldown max 1 cycle / 15 min; store webhook tokens `0600`) | **Yes** — optional background rules |
| **3.5** | **LTE Band Preference / Lock (Feasibility-Gated)** (`funcNo 3103`: read-only NV 6828 enabled-band table first; optional band pin among `B1/3/5/7/8/20/38/40/41` *only if* a safe reversible runtime preference method is proven) | **Conditional** — helpful to avoid a congested band on a multi-band carrier; **cannot add US RF bands** ([`findings/research.md`](research.md)) | New backend hook (read-only first; write gated) | `/dev/diag` NV 6828 read; write strictly gated on verified reversible runtime preference (never raw permanent NV writes from WebUI!) | Hard | **High** (bad band mask can drop service completely → require automatic revert-to-auto failsafe timer if no registration in 90 s) | **Yes** — read-only NV 6828 summary is always safe |
| **3.6** | **Guest Network & Captive Splash Portal** (isolated guest SSID or click-through splash redirect before internet) | **Low–Medium** for personal pocket MiFi; **High** for shared/rental deployment | New backend hook + multi-BSSID / `iptables` redirect | `hostapd` `bss=wlan0_0` (`wcnss` dual-BSS support on kernel 3.10 **unverified**), `iptables -t nat -A oem_nat_pre -p tcp --dport 80 -j REDIRECT`, guest→`192.168.100.1` DROP | Hard | **High** (`wcnss` on kernel 3.10 often fails dual-BSS; HTTP-only redirect fights HTTPS/HSTS; high risk of admin lockout if misconfigured) | **Yes** — completely optional; gate behind `wcnss` dual-BSS test |
| **3.7** | **Router-Side VPN Client (WireGuard / Tailscale)** (route hotspot clients through WireGuard or join Tailscale mesh) | **Medium–High** for travel privacy (GL.iNet Mudi signature feature) | Static ARMv7 binary + backend hook | Confirmed `/dev/tun` (`10, 200`) + static ARMv7 `wireguard-go` or `tailscaled` + `ip rule`/`iptables` policy routing | Hard | **High** (377 MB RAM + Android 4.4 `netd` routing tables conflict easily; Go binary uses ~25–40 MB RAM; better suited to an OpenWrt migration) | **Yes** — disabled by default |

---

## 5. Concrete Designs for the Top 5 Features

### Design 1: `nui-api` Sidecar & Client Access Control (`funcNo 3000–3005`)

**Why #1:** The frontend in [`newui/js/nui/page-devices.js`](../newui/js/nui/page-devices.js) and [`newui/js/nui/api.js`](../newui/js/nui/api.js) is **already implemented and smoke-tested** for `3001–3005`. Shipping this sidecar immediately activates client kick/block/allowlist AND creates the authenticated CGI backbone for every remaining Phase 2/3 feature.

#### Data Flow & Boot Persistence (`heal.sh`)
1. `heal.sh` (launched from `/system/bin/initmifiservice.sh` in `u:r:init:s0`) bootstraps directories, SELinux labels, firewall chains, and the HTTP sidecar:
   ```sh
   BB=/system/bin/busybox
   mkdir -p /data/local/nui/api/cgi-bin /data/local/nui/etc /data/local/nui/run /data/local/nui/state
   mkdir -p /data/hostapd
   touch /data/hostapd/hostapd.accept /data/hostapd/hostapd.deny
   chown wifi:wifi /data/hostapd /data/hostapd/hostapd.accept /data/hostapd/hostapd.deny
   chmod 755 /data/hostapd && chmod 644 /data/hostapd/hostapd.accept /data/hostapd/hostapd.deny
   chcon u:object_r:wifi_data_file:s0 /data/hostapd /data/hostapd/hostapd.accept /data/hostapd/hostapd.deny

   iptables -C fw_INPUT -i rmnet_data+ -p tcp --dport 8088 -j DROP 2>/dev/null || \
     iptables -I fw_INPUT 1 -i rmnet_data+ -p tcp --dport 8088 -j DROP
   /data/local/nui/api/handlers/acl-apply.sh boot
   $BB setsid $BB httpd -f -p 192.168.100.1:8088 -h /data/local/nui/api >/dev/null 2>&1 &
   ```
2. `newui/js/nui/api.js` routes `funcNo >= 3000` to `http://${location.hostname}:8088/cgi-bin/api` with `Content-Type: text/plain; charset=UTF-8`, attaching `token` from `sessionStorage.nui_token`.
3. `cgi-bin/api` caps stdin at `8192` bytes, extracts JSON fields via `$BB awk`, enforces token validation against `/data/local/nui/run/tokens` (except `3000`), resolves `your_mac` from `$REMOTE_ADDR` via `/proc/net/arp`, and checks USB-port membership via `/sys/class/net/br0/brif/rndis0/port_no` + `brctl showmacs br0`.

#### Endpoint Contract (`funcNo 3000–3005`)
| `funcNo` | Request | Response `results[0]` | Exact Device Commands |
|---:|---|---|---|
| **3000** | `username`, `password` | `{token, ttl:43200, api_ver:"1.0"}` | `curl -sS -m 5 -X POST http://127.0.0.1/ajax -d '{"funcNo":1000,...}'`; if `flag=="1"`, mint 16-byte hex token from `/dev/urandom` → `/data/local/nui/run/tokens` (`0600`). |
| **3001** | `token` | `{mode:"deny"\|"allow", deny_arr:[{mac,name}], allow_arr:[{mac,name}], your_mac}` | Reads `/data/local/nui/state/acl.mode`, `deny.tsv`, `allow.tsv`; resolves `$REMOTE_ADDR` in `/proc/net/arp` (omits if unknown). |
| **3002** | `token`, `mode` | `{}` (ack) | Guard: if `mode=="allow"`, auto-seeds `your_mac` (if Wi-Fi) + currently associated STAs from `hostapd_cli -p /data/misc/wifi/hostapd -i wlan0 all_sta` into `/data/hostapd/hostapd.accept`. Updates `macaddr_acl=0\|1` in `/data/misc/wifi/hostapd.conf`, syncs `iptables` `nui_acl` chain under `oem_fwd`, runs `kill -HUP $($BB pidof hostapd)`. |
| **3003** | `token`, `list`, `mac`, `name` | `{}` (ack) | Validates `^([0-9A-F]{2}:){5}[0-9A-F]{2}$`. Refuses if `list=="deny"` and (`mac == your_mac` or `mac` is on `br0` port matching `rndis0/port_no`). Under `$BB flock`: updates `/data/hostapd/hostapd.{deny,accept}` (preserving `wifi:wifi` + `wifi_data_file` label!), updates `iptables -I nui_acl 1 -m mac --mac-source <MAC> -j DROP` (instant L3 cut replacing unsupported `ebtables`), runs `kill -HUP $($BB pidof hostapd)` + `hostapd_cli -p /data/misc/wifi/hostapd -i wlan0 deauthenticate <MAC>`. |
| **3004** | `token`, `list`, `mac` | `{}` (ack) | Removes MAC from file + `nui_acl`, sends `kill -HUP`. If `list=="allow"` and active mode is `"allow"`, also runs `hostapd_cli ... deauthenticate <MAC>`. |
| **3005** | `token`, `mac` | `{}` (ack) | Refuses `your_mac` or `rndis0` MAC. Executes `hostapd_cli -p /data/misc/wifi/hostapd -i wlan0 deauthenticate <MAC>` (temporary kick; client may rejoin). |

#### Edge-Case Guardrails
- **Vendor overwrite of `hostapd.conf`:** Saving Wi-Fi via stock `1007`/`1010` makes `com.mifiservice.hello` rewrite `/data/misc/wifi/hostapd.conf` with `macaddr_acl=0`. A 1-minute `busybox crond` reconciliation check compares `macaddr_acl` in `hostapd.conf` against `/data/local/nui/state/acl.mode` and re-applies + `SIGHUP` if drifted.
- **SELinux Enforcing safety:** Writing ACL files via `cat tmp > /data/hostapd/hostapd.deny` (in-place truncate) or `mv` followed by `chown wifi:wifi` + `chcon u:object_r:wifi_data_file:s0` guarantees `u:r:hostapd:s0` always retains read access.

---

### Design 2: Live LTE Signal & Cell Tower Dashboard (`funcNo 3101–3102`)

**Why #2:** Upgrades stock `1001`'s opaque 0–5 bar integer into Teltonika-grade RF diagnostics (RSRP/RSRQ/SINR/Band/EARFCN/PCI/Cell ID) for antenna placement and carrier debugging.

#### Two-Tier Data Acquisition (Zero `/dev/smdcntl*` Risk)
```text
                    ┌─ Tier A (Immediate, shell-only): dumpsys telephony.registry + NV 6828 cache
nui-api (3101) ─────┤
                    └─ Tier B (Full RF, static ARMv7 daemon): nui-diagd passively reading /dev/diag
                       subscribes to 0xB193 (LTE ML1 Serving Cell Meas) & 0xB0C0 (RRC SIB1/MIB)
                       writes atomic JSON every 2–3 s → /data/local/nui/run/cell.json
```
- **Hard Safety Rule:** **NEVER open `/dev/smdcntl*`** (proven to soft-hang the USB/data path in [`NOTES.md`](../NOTES.md)). `/dev/diag` is proven safe on this unit (NV 6828 read succeeded in [`findings/device.md`](device.md)) and is the exact passive interface used by EFF's [Rayhunter](https://efforg.github.io/rayhunter/uz801.html) on MSM8916 devices.
- **Tier A (ships immediately):** Parses `dumpsys telephony.registry` (`mSignalStrength` already exposes the Qualcomm API 19 LTE RSRP/RSRQ/RSSNR slots when registered, plus `mServiceState` MCC/MNC/RAT/roaming) combined with the hardware enabled-band mask (`B1/3/5/7/8/20/38/40/41`, read once from NV 6828 at boot).
- **Tier B (full band/EARFCN/PCI/neighbors):** A tiny (~40 KB static musl-ARMv7 C or Rust) `nui-diagd` opens `/dev/diag`, enables passive log mask `0xB193` (Serving + Neighbor Cell RSRP/RSRQ/RSSI/EARFCN/PCI) and `0xB0C0` (LTE RRC OTA SIB1 for TAC, Cell ID, MCC/MNC, DL bandwidth), maps EARFCN → E-UTRA Band (3GPP TS 36.101), and atomically writes `/data/local/nui/run/cell.json` every 2 s while a client is viewing `#mobile` (throttled to 30 s when idle to save battery).

#### Endpoint Contract (`funcNo 3101–3102`)
| `funcNo` | Request | Response `results[0]` |
|---:|---|---|
| **3101** | `token` | `{source:"diag"\|"telephony"\|"none", ts, sim_ready, rat:"LTE"\|"WCDMA"\|"NONE", operator, mcc, mnc, band:"B3", earfcn:1300, bw_mhz:20, pci:214, tac:10421, ci:28491012, rsrp:-92, rsrq:-9, sinr:14.2, rssi:-64, neighbors:[{earfcn,pci,rsrp,rsrq}], enabled_bands:[1,3,5,7,8,20,38,40,41]}` (unavailable fields explicitly `null`) |
| **3102** | `token` | `{samples:[{ts, rsrp, rsrq, sinr, band, pci}]}` — last 120 samples kept in RAM (`/data/local/nui/run/rf_ring.jsonl`) for an antenna-aiming live graph |

#### Frontend UX (`page-mobile.js`)
- Color-coded KPI cards using standard LTE thresholds (RSRP `≥ -80` Excellent / `-80..-90` Good / `-90..-100` Fair / `< -100` Poor; SINR `≥ 20` / `13..20` / `0..13` / `< 0` dB).
- **"Placement / Aim mode"** toggle (2 s polling + oversized live RSRP/SINR digits + rolling sparkline) for walking around a room/window.
- Permanent **"Hardware Bands (NV 6828: B1/3/5/7/8/20/38/40/41 — non-US RF front-end)"** reference pill so the card stays informative even without a SIM.

---

### Design 3: DNS Ad-Block & Upstream DNS Presets (`funcNo 3201–3204`)

**Why #3:** Pocket hotspots run on metered cellular plans; blocking ad/tracker domains inside the existing `dnsmasq` saves 10–25% of mobile data and speeds up every client with **zero extra resident daemons**.

#### Mechanism (Verified on Live `dnsmasq 2.51` + SELinux Enforcing)
Live checks confirmed `netd` launches `/system/bin/dnsmasq` **without `--no-hosts`**, so `dnsmasq` loads `/etc/hosts` (`/system/etc/hosts`) and reloads it in-place on `SIGHUP`:
1. **SELinux-safe, non-destructive bind mount (`heal.sh`):**
   ```sh
   [ -f /data/local/nui/etc/hosts ] || printf '127.0.0.1 localhost\n' > /data/local/nui/etc/hosts
   chmod 644 /data/local/nui/etc/hosts
   chcon u:object_r:system_file:s0 /data/local/nui/etc/hosts
   mount -o bind /data/local/nui/etc/hosts /system/etc/hosts
   kill -HUP $(/system/bin/busybox pidof dnsmasq) 2>/dev/null
   ```
   Zero `/system` flash modifications; deleting `/data/local/nui` and rebooting leaves stock `/system/etc/hosts` untouched.
2. **Solving the 2013 OpenSSL 1.0.1e TLS constraint:** Because the stock `curl 7.21.3` (OpenSSL 1.0.1e + 2014 CA certs) will fail TLS handshakes against many modern HTTPS blocklist hosts:
   - **Out-of-the-box offline list:** Ship a curated HaGeZi Light hosts file (~45K domains, ~1.4 MB) in `/data/local/nui/etc/hosts.default` so Ad-Block works immediately with zero external downloads.
   - **Browser-proxied refresh (`3204`):** Allow the user's phone/laptop browser (which has modern TLS 1.3!) to upload an updated hosts/domain file directly to `nui-api` (or optionally invoke a bundled static ARMv7 `curl` + CA bundle if installed in `/data/local/nui/bin/`).
   - **Validation & kill-switch:** Rebuild script normalizes entries to `0.0.0.0 <domain>`, validates `^0\.0\.0\.0 [a-z0-9.-]+$`, applies `allow.txt`/`deny.txt`, hard-caps at `100,000` entries, writes into `/data/local/nui/etc/hosts` in-place (preserving bind-mount inode + `u:object_r:system_file:s0` label!), and sends `kill -HUP $($BB pidof dnsmasq)`. Toggling off writes only `127.0.0.1 localhost` + `SIGHUP` for an instant kill-switch.
3. **Upstream DNS presets:** One-tap presets on `#devices` / `#network` calling stock `funcNo 1012` (Carrier Auto, Cloudflare `1.1.1.1`/`1.0.0.1`, Quad9 `9.9.9.9`/`149.112.112.112`, AdGuard DNS `94.140.14.14`/`94.140.15.15`).

#### Endpoint Contract (`funcNo 3201–3204`)
| `funcNo` | Request | Response / Action |
|---:|---|---|
| **3201** | `token` | `{enabled, profile, domain_count, last_updated, allow_arr:[], deny_arr:[], mount_active}` |
| **3202** | `token`, `enabled`, `profile` | Toggles ad-block on/off or selects `lite`/`custom`; updates bind-mounted hosts + `kill -HUP dnsmasq` |
| **3203** | `token`, `action:"add"\|"remove"`, `list:"allow"\|"deny"`, `domain` | Validates RFC-1035 domain, updates override list, rebuilds hosts + `SIGHUP` |
| **3204** | `token`, `source:"upload"\|"fetch"`, `payload?` | Accepts browser-uploaded hosts text (bounded ≤4 MB) or runs bundled static HTTPS fetcher; validates & reloads |

---

### Design 4: Persistent Data Usage, Billing-Cycle Quota & Auto-Cutoff (`funcNo 3301–3304`)

**Why #4:** Stock `1003` counters have unverified units and reset unpredictably, and browser-side tracking halts whenever the tab closes. Metered travel SIMs need device-side accounting with carrier calibration and an automatic overage brake.

#### Accounting & Enforcement Architecture
1. **1-minute `busybox crond` sampler (`/data/local/nui/bin/nui-quota.sh`):**
   - Parses raw `rx_bytes` and `tx_bytes` for all `rmnet_data*` interfaces from `/proc/net/dev`.
   - Computes delta against last sample in RAM (`/data/local/nui/run/if_last`). If `current < last` (cellular reconnect or reboot), treats `current` as the delta — **no negative jumps, no lost usage across bounces**.
   - Accumulates cycle totals (`rx_total`, `tx_total`, plus manual `offset_bytes` calibration to match carrier SMS/app) and per-day buckets (`YYYY-MM-DD`).
   - **Flash-wear protection:** Writes live updates to `/data/local/nui/run/usage.json` and checkpoints to `/data/local/nui/state/usage.json` only every 10 minutes or when delta ≥2 MB.
   - Auto-rolls over at midnight on `billing_day` (1–28).
2. **Warning & Hard Cutoff (Admin-Safe):**
   - At `warn_pct` (default 80%): sets `state:"warn"` → persistent notification banner + amber meter on `#home`.
   - At 100% with `cutoff_enabled=1` and `override=0`: inserts:
     ```sh
     iptables -I oem_fwd 1 -o rmnet_data+ -m comment --comment nui_quota_cut -j DROP
     iptables -I oem_fwd 1 -i rmnet_data+ -m comment --comment nui_quota_cut -j DROP
     ```
     Because `INPUT`/`OUTPUT` on `br0` (`192.168.100.1`) remain untouched, the user can always open `newui`, see **"Data limit reached"**, and tap **"Override / Extend limit"**.

#### Endpoint Contract (`funcNo 3301–3304`)
| `funcNo` | Request | Response / Action |
|---:|---|---|
| **3301** | `token` | `{rx_bytes, tx_bytes, offset_bytes, used_bytes, limit_bytes, warn_pct, billing_day, cutoff_enabled, cutoff_active, override, daily:[{date,rx,tx}], updated_at}` |
| **3302** | `token`, `limit_mb`, `warn_pct`, `billing_day`, `cutoff_enabled` | Persists quota config and immediately evaluates/updates `oem_fwd` cutoff rule |
| **3303** | `token`, `action:"calibrate"\|"reset"\|"override"`, `used_mb` | Adjusts `offset_bytes` to match carrier meter, resets cycle, or toggles temporary cutoff override |
| **3304** | `token` | Returns 30-day daily usage array for a stacked bar chart on `#home`/`#mobile` |

---

### Design 5: Diagnostics, Exact Battery/Thermals & Network Tools (`funcNo 3501–3504`) + SMS (`3401–3405`)

> **Why paired here:** **Diagnostics + Exact Battery/Thermals + Network Tools (`3501–3504`)** works **today with no SIM** (Phase 2.2 & 2.6), while **SMS (`3401–3405`)** is designed concretely below ready for SIM validation (Phase 2.7).

#### 5A. System Health, Exact Battery/Thermals & Network Tools (`funcNo 3501–3504`)
- **`3501` Telemetry Snapshot (using live-verified sysfs scaling):**
  - **Battery (`/sys/class/power_supply/battery/`):** `capacity` (`%`), `status`, `health`, `charge_type`, `temp / 10` (`°C`, e.g. `312` → `31.2 °C`), `voltage_now / 1000000` (`V`, e.g. `4.327 V`), `-current_now / 1000` (`mA`, sign inverted so positive = charging). Upgrades `app.js` header pill from coarse `25/50/75/100%` bars to exact `%`!
  - **Thermals (`/sys/class/thermal/`):** `thermal_zone0..4` (`tsens`, already `1 °C`, e.g. `40 °C`); `thermal_zone5..7` (`pm8916_tz`, `bms`, `battery`, divide by `1000` → e.g. `38.2 °C`).
  - **Resources & Wi-Fi link quality:** `/proc/uptime`, `/proc/loadavg`, `busybox free`, `df /data`, daemon PID checks (`hostapd`, `dnsmasq`, `com.mifiservice.hello`, `nui-diagd`), and `hostapd_cli -p /data/misc/wifi/hostapd -i wlan0 all_sta` (per-MAC connected seconds, RX/TX bytes, inactive ms) to enrich `#devices`.
- **`3502` Bounded Redacted Logs & Troubleshoot Export:**
  - `logcat -d -t 200` and `dmesg | busybox tail -n 150` piped through a `busybox sed` redactor stripping `wpa_passphrase`, `pwd`, `newpwd`, `oldpwd`, `token`, IMSI, ICCID, and IMEI.
  - `format:"bundle"` returns a redacted JSON diagnostic report for offline troubleshooting.
- **`3503` Ping / Traceroute / DNS Lookup:**
  - Strict target allowlist `^[A-Za-z0-9][A-Za-z0-9.-]{0,127}$` (blocks leading `-` flags and shell metacharacters).
  - Serialized with `busybox flock` and capped by `busybox timeout 15`: `ping -c 4 -W 2 -- "$target"`, `busybox traceroute -n -m 15 -w 2 "$target"`, or `busybox nslookup "$target" 127.0.0.1`.
- **`3504` Opt-In Bounded Speed Test:**
  - Requires explicit click + byte-budget confirmation (e.g., 5 MB or 10 MB range download). Refuses immediately if `rmnet_data0` has no IP/default route ("Cellular uplink offline"). Uses a bundled static ARMv7 `curl` (avoiding OpenSSL 1.0.1e TLS failures) or HTTP test endpoint with `-m 15 -r 0-5242879 -o /dev/null`.

#### 5B. SMS Inbox, Composer & Carrier Shortcodes (`funcNo 3401–3405`)
- **Read / Manage (`3401` list, `3402` mark-read, `3403` delete, `3405` unread count):**
  - Queries `/data/data/com.android.providers.telephony/databases/mmssms.db` via `/system/xbin/sqlite3 -readonly` (or `/system/bin/content query --uri content://sms/`) with `limit`/`offset` pagination and safe JSON escaping.
  - `3405` returns `{unread}` so `app.js` can show an SMS unread badge in the nav bar without fetching full message bodies.
  - `3402` / `3403` mutate via `/system/bin/content update --uri content://sms/<id> --bind read:i:1` and `content delete --uri content://sms/<id>` to keep Android's `TelephonyProvider` notifications consistent.
- **Send (`3404`):**
  - Bundles a tiny (~5 KB) compiled Java/DEX helper `/data/local/nui/bin/nui-sms.dex` invoked as:
    ```sh
    CLASSPATH=/data/local/nui/bin/nui-sms.dex /system/bin/app_process /system/bin NuiSmsSend "$dest" "$b64_utf8" "$req_id"
    ```
    calling Android's public `SmsManager.getDefault().sendMultipartTextMessage(...)` with `PendingIntent` status capture (avoids fragile firmware-specific `service call isms` transaction IDs).
  - **Guardrails:** Destination regex `^\+?[0-9*#]{3,20}$` (allows international numbers + carrier shortcodes), 60 s `req_id` deduplication to prevent double-sends on flaky Wi-Fi, 480-char cap, and explicit disabled state when `1015` reports SIM absent/locked.

---

## 6. Recommended Build Order & Verification Plan

1. **Sprint A — Phase 1 Quick Wins (no SIM needed, pure `newui/`):**
   - Implement **1.1 Wi-Fi QR Code**, **1.2 First-Run Onboarding Wizard**, **1.3 Session Sparklines**, **1.4 Redacted Config Export/Import**, and **1.5 Notification Center / Accessibility / OLED & High-Contrast Themes / PWA Manifest**.
   - Extend `newui/js/nui/mock.js` and `newui/tools/smoke.mjs` for every new flow and check 320 / 375 / 1280 px before copying to `/data/local/nui/`.
2. **Sprint B — `nui-api` Sidecar + Access Control + Diagnostics (verifiable today, no SIM needed):**
   - Deploy `/data/local/nui/api/` (`busybox httpd` on `192.168.100.1:8088`, `3000` auth, `3001–3005` ACL with SELinux `chcon` + `br0` USB guard + `iptables -m mac`, `3501–3503` health/exact-battery/thermals/logs/ping).
   - Verify end-to-end with a real Wi-Fi client: kick, block, unblock, allowlist self-lockout guard, SELinux `dmesg | grep avc` clean check, reboot persistence via `heal.sh`, and graceful degradation when sidecar is stopped.
3. **Sprint C — DNS Ad-Block + Data Quota + `/dev/diag` RF Daemon:**
   - Ship **2.3 DNS Ad-Block** (`3201–3204` with `chcon system_file` + bind-mount + bundled HaGeZi Light list + browser upload — immediately verifiable via local `nslookup`), **2.5 Data Quota** (`3301–3304`), and **2.4 Live LTE RF** (`3101–3102` Tier A `dumpsys` + Tier B passive `nui-diagd`).
4. **Sprint D — SIM Validation & Phase 3:**
   - Once a SIM is installed: validate **2.4 live `/dev/diag` serving cell**, **2.5 live `rmnet_data0` quota cutoff**, **2.6 cellular speed test**, and **2.7 SMS inbox/send (`3401–3405`)**, then build **3.1 Per-Client Stats & Parental Schedules** and **3.2 Wi-Fi/LED Scheduler**.

---

## 7. Sources & References

### Project Evidence (Read-Only)
- [`findings/ui-features.md`](ui-features.md) — Reverse-engineered stock `/ajax` `funcNo` 1000–1029 & 2000–2004 catalog.
- [`findings/reboot-revert.md`](reboot-revert.md) — Persistent `/data/local/nui/` stash and `heal.sh` boot hook mechanism.
- [`findings/device.md`](device.md) · [`findings/research.md`](research.md) · [`NOTES.md`](../NOTES.md) — Hardware inventory, NV 6828 band mask, and `/dev/smdcntl*` hang warning.
- [`newui/README.md`](../newui/README.md) · [`newui/BUILD-NOTES.md`](../newui/BUILD-NOTES.md) — Current `newui/` implementation, `3001–3005` frontend contract, and smoke-test harness.
- `dumps/initmifiservice.sh` · `dumps/proc-net.txt` · `dumps/system-listing.txt` — Boot script, process/interface layout, and installed device binaries.

### External Feature & Protocol References
- **GL.iNet Firmware 4.x / Mudi (GL-E750):** [Cellular Modem & SMS Guide](https://docs.gl-inet.com/router/en/4/interface_guide/internet_cellular/) · [AdGuard Home](https://docs.gl-inet.com/router/en/4/interface_guide/adguardhome/) · [Parental Control](https://docs.gl-inet.com/router/en/4/interface_guide/parental_control/) · [GL-E750 Mudi Product Overview](https://www.gl-inet.com/products/gl-e750/).
- **Teltonika Networks Wiki (RutOS / RUT241):** [Mobile Signal & Band Selection](https://wiki.teltonika-networks.com/view/RUT241_Mobile) · [TR-069 Mobile RF Field Definitions (RSRP/RSRQ/SINR)](https://wiki.teltonika-networks.com/view/RUT241_TR-069) · [SMS Utilities](https://wiki.teltonika-networks.com/view/RUT241_Mobile_Utilities) · [Maintenance & Diagnostics](https://wiki.teltonika-networks.com/view/RUT241_Maintenance) · [Speed Test](https://wiki.teltonika-networks.com/view/RUT241_Speed_Test).
- **TP-Link M7350 Documentation:** [M7350 User Guide — Overview, SMS & Status](https://www.tp-link.com/us/user-guides/m7350_v6.2/chapter-1-get-to-know-about-your-mobile) · [Customize Network — Power Saving & Blacklist](https://www.tp-link.com/us/user-guides/m7350_v6.2/chapter-3-customize-your-network) · [Data Usage Limits FAQ](https://www.tp-link.com/us/support/faq/1648/).
- **Qualcomm `/dev/diag` on MSM8916:** [EFF Rayhunter — UZ801 / MSM8916 Documentation](https://efforg.github.io/rayhunter/uz801.html) · [EFF Rayhunter Repository (`diag` passive reader)](https://github.com/EFForg/rayhunter) · Qualcomm DIAG LTE log packets `0xB193` (LTE ML1 Serving Cell Measurement Result) & `0xB0C0` (LTE RRC OTA Packet).
