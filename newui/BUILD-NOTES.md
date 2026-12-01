# newui — build notes (2026-11-30)

Short history of decisions and state. The reference is [README.md](README.md): the funcNo
contract, mock mode, test, deploy and verification status.

## What it is
A replacement for the stock MF800 Jetty web UI (`index.html` + `main.html` + `css/nui.css` +
`js/nui/*.js`, about 130 KB, no build step, no CDN). It uses the stock `/ajax` funcNo backend
unchanged. Responsive and phone-first, light/dark/auto themes, EN/中文. The design came from the
clickable mockup at `../webui-backup/mockup/mifi-webui-redesign.html`, which has a toggle
between the original and the redesign.

## Roles
- **This (build) session** wrote the code, mock and tests. It never touches the device.
- **The modem-4g-custom-c9 session** owns deployment and every device action.
- **Live writes** need the user's explicit OK.

## Decisions
- **funcNo calls:** only these are used: 1000–1018, 1020 and 1029. Factory/debug IDs (1021/1022,
  2000–2004 incl. the IMEI write) are left out, and the stock `usbdebug.html` stays because it's
  the ADB recovery path. eSIM is shown but disabled, per the user.
- **Save behaviour (the user chose to keep it):**
  - disruptive actions ask first: Wi-Fi saves, switching APN profile, block, allow/block-list
    switch, restart, factory reset (type `RESET`);
  - switches apply on tap: mobile data, network mode;
  - DNS, APN profile save and password use a Save button with no prompt;
  - no auto-save.
- **Wi-Fi saves:** SSID (1007) and security (1010) are saved separately. A dropped request
  counts as "Wi-Fi restarting". Success is only reported after the read-back (1006/1009)
  matches.
- **Honest states:**
  - SIM status (1015) is checked before connection state;
  - "Hotspot not responding" appears after 15 s without an answer, and old values are dimmed;
  - mock data is never shown silently: there's always a yellow DEMO bar.
- **Access control:** uses a proposed add-on, funcNo 3001–3005 (spec in the README). Stock
  firmware answers unknown funcNos with HTTP 200 and an **empty body**, which `api.js` turns
  into "not supported", so the controls are hidden. The UI never kicks or blocks the requesting
  device or USB clients, and seeds the allow list before switching to allow mode.
- **Battery:** `bat_percent` is a level from 1 to 4, where 4 = full (stock `main.js`); it is not
  a percentage.

## Independent review (findings/newui-validation.md): fixes applied
1. **Deploy:** moved into `tools/install-on-device.sh` and `tools/rollback-on-device.sh`.
   - `.stock` backups are guarded, so a re-run never overwrites them.
   - Each file is staged as `.new`, given an explicit `chown 1000:1000` and `chmod 600` (toolbox
     `chown` has no `-R`), then `mv`'d into place, with `index.html` last.
   - Rollback restores with the same ownership.
2. **XSS:** every `data-mac` attribute is escaped.
3. **Wi-Fi status:** `wifi_status` is compared as a string, and `bat_charging` follows stock
   (anything but "0" means charging).
4. **Pollers:** recovery pollers (Wi-Fi read-back, reboot/reset, ACL `waitBack`) use a
   cancellable `U.task()` and are cancelled on navigation. `U.poll` pauses while the busy
   overlay is up, and `waitBack` rejects a null 3001 reply.
5. **CSS:** `inset` replaced with explicit offsets, and `rgba()`/`var()` fallbacks placed before
   every `color-mix()`.

Nice-to-haves done:
- 3001 decoupled from the 1011/1003 `Promise.all`;
- first Home calls staggered;
- nav rebuilt only when a badge changes;
- `#dataSw` isn't replaced while focused;
- the mobile-data switch stays off until 1015 says Ready;
- `renderPills` skips while the tab is hidden.

## State
- **Tests:** `node tools/smoke.mjs` passes 25/25. It covers the mock flows, regressions for the
  review fixes, the dev-server fallback, and a live replay of captured MF800 replies through the
  real XHR path (`tools/livereplay.py`).
- **Deployed** to the live modem by c9 and verified read-only (no SIM): every page renders with
  zero console errors at 390 and 1280 px, and Jetty serves `js/nui/*.js` without a
  `content.lst`. Screenshots are in `../dumps/newui-screens/`.

## Pending
- The real `media` values in 1011 (needs a Wi-Fi client). USB detection currently assumes a
  value matching `/usb|rndis|wired|eth|lan/`.
- Live radio fields with a SIM (`rssi` > 0, `netmode`, `oper`, `netstatus` "Connected").
- 1007/1010 write timing, i.e. whether a save answers before Wi-Fi restarts. Both cases are
  handled, but the check waits for the user's OK.
- The device-side access-control hook, funcNo 3001–3005 (hostapd deauth, ebtables, ACL files).
  The UI side is done and specified in the README.
