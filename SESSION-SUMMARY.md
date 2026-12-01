# MF800 4G MiFi — session summary (2026-11-30)

> **Snapshot from day one.** For the current state read the [README](README.md) and
> [`docs/architecture.md`](docs/architecture.md); the day-two update is at the end. References to
> `findings/` mean [`docs/`](docs/) (the published copies). The root toggle below wasn't discovered
> here: see the README's "Prior work and credits".

Investigation + customization of a generic "MF800-2" 4G MiFi. Orchestrated from this session; heavy
lifting delegated to Codex/Antigravity agents via herdr panes. Everything here is non-destructive and
verified; raw evidence in `dumps/`, detailed reports in `findings/`.

## The device (confirmed via root ADB)
- **Qualcomm MSM8916** (Snapdragon 410), ARMv7, kernel 3.10.28, **Android 4.4.4** `userdebug`/`test-keys`.
- Model `MF800` / `msm8916_32_512` · **377 MB RAM** · **3.6 GiB eMMC** · system FW **MF800-V2.4**.
- Radio FW `MF800_V01R01B03 [Nov 2015]`, baseband `MD8610 1935 14W23`, Qualcomm RIL.
- Standard MSM8916 partition layout **with backup copies of every boot partition** (recovery-friendly).

## Key decisions
1. **Root via the vendor's own factory toggle**, not an exploit: `POST /ajax {"funcNo":2001}` (the firmware's
   `usbdebug.html`). USB re-enumerates `05c6:f000`(mass-storage) → `05c6:90b6`(rndis,serial_smd,diag,adb).
   `adbd` already runs as root (`uid=0`), because it's an engineering build.
2. **US 4G is a hardware limit, not fixable** — closed as "won't fix". NV item 6828 enables bands
   **1/3/5/7/8/20/38/40/41**; only B5 overlaps US carriers, and the RF front-end lacks US bands (B2/4/12/13/66/71).
   Rewriting the band mask can't add RF hardware. Verdict: use a US-band hotspot for the US.
3. **Customization lives above the radio.** Root on a stock unlocked Android → the web UI is plain
   HTML/CSS/JS in a Jetty docroot (`/data/data/com.mifiservice.hello/files/jetty/`), editable directly.
4. **Replace the web UI** (chosen direction) rather than reflash the OS first. Built `newui/` as a
   responsive drop-in. Division of labor: **modem4g-newui session builds**, **this session deploys + does
   all hardware actions**. Live passes kept **read-only** per user's "save only upon confirmation".
5. **Deploy is fully reversible** — files on `/data` only (no flashing), atomic install, `.stock` rollback
   copies, full host backup, and root-ADB recovery independent of the UI (`usbdebug.html` preserved).

## Findings (reports in findings/)
- `findings/device.md` — full hardware/root inventory.
- `findings/research.md` — band + custom-OS research (OpenStick/postmarketOS/OpenWrt), US-band verdict.
- `findings/ui-features.md` — reverse-engineered the full `/ajax` funcNo API (1000–1029, 2000–2004) +
  ranked feature proposals (frontend-only vs needs-root-backend).
- `findings/newui-validation.md` — independent Antigravity audit of newui: **yes-with-fixes**, 5 must-fix
  (all since fixed). Commands valid, lighter than stock, self-contained; caught a deploy-script `chown -R`
  bug and an XSS gap before deploy.

## Access control (designed, not yet built device-side)
Force-disconnect + MAC allow/deny are feasible: hostapd runs with `deauthenticate`/`disassociate`,
`macaddr_acl` + accept/deny files already wired; `ebtables` present. Needs a small root-backed hook
(`funcNo 3001–3005` proposed); the newui UI is built for it and degrades gracefully until it exists.
Correction logged: the **10-client cap is the vendor app, not hostapd** (hostapd `max_num_sta=255`).

## State at close
- **newui deployed to the live device — verified PASS.** Jetty serves new `index.html` + all 11
  `js/nui/*.js` (HTTP 200, JS MIME, no content.lst needed), `main.html` + CSS 200, `/ajax` login works,
  `usbdebug.html` recovery intact. Headless-browser pass (real device, not mock): sign-in works, **every
  page renders, zero JS console errors**, responsive switch confirmed (mobile bottom-tab-bar ↔ desktop
  sidebar at 1280px), correct No-SIM state ("No SIM card detected"), and the access-control hint shows the
  exact expected wording ("Disconnecting and blocking devices needs the access-control add-on, which isn't
  installed on this hotspot"). Screenshots saved in `dumps/newui-screens/`.
- **Rollback:** `adb shell 'sh /data/local/tmp/nui/rollback-on-device.sh'`, or restore
  `webui-backup/jetty-full-20261130-1308/` (103 files, pristine; a 2nd identical pre-deploy snapshot also saved).
- Device was flaky on USB earlier — caused by reading rmnet control ports (`/dev/smdcntl*`); avoid those,
  use `/dev/diag` for modem reads. Stable at close.

## Next steps (for a future session)
- **User will test newui with a real SIM** installed (did not have one in this session).
- Capture real client `media` values from `funcNo 1011` (needs a Wi-Fi client associated).
- Build the device-side access-control hook (`3001–3005`: hostapd_cli + ACL files + persistence).
- Optional bigger project: EDL full backup → OpenWrt (`fy-mf800`) / Debian-OpenStick.

## Update: 2026-12-01 (day two)

Built and verified on the device with a live SIM (Vivo), all committed and released as
[v0.1.0](https://github.com/moacyrricardo/mifi-forge/releases/tag/v0.1.0):
- **SMS send and receive.** The firmware is data-only, so: `/data/local.prop` turns SMS back on, a
  tiny receiver app (`nui-smsrx`) saves incoming messages for the sidecar to import, and sends run as
  the `radio` user through the `isms` service. Sends are confirmed against the database, protected
  against duplicates, and refused without a ready SIM. Dead ends are in `docs/sms-management.md`.
- **Battery page** (exact %, power draw, time-left estimate, 24 h chart).
- **Wi-Fi access control** (disconnect, block list, allow list) with iptables plus hostapd deauth,
  verified with a real phone.
- **Hardening:** boot-time permissions, umask, a firewall rule that never worked fixed, sessions that
  survive clock jumps, cache busting for UI deploys.
- **`install.sh` / `uninstall.sh`** and a README for newcomers. Prior work credited.
- **Not tested:** `uninstall.sh` end to end, `install.sh` on a never-touched unit, other boards (see
  the README's "What has been tested").
