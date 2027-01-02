Status: done · Branch: moacyrricardo/spec-002-internet-source-ui
Hardware: built and tested on the mock only; the on-device acceptance checks below are not yet run

# 002 — Internet source in the UI: reachability, Overview card and header

> **Design reference:** [`002-assets/internet-source-mockup.html`](002-assets/internet-source-mockup.html).
> It is cloned from the real `newui` pages (demo data) with these changes applied. Use the switcher at
> the top; "ⓘ annotations" marks every new element. Where this spec and the mockup disagree, this spec
> wins.

Lightweight spec: it holds decisions and on-device checks, not pre-designed fault handling.

## Context

Spec 001 added the Wi-Fi repeater and its **Internet source** page (`#uplink`). Using it on the MF800
showed that the UI still mostly tells a 4G-only story:

- **The page vanishes.** The menu shows it only when `3605` reports `repeater_installed`. The UI only
  calls `3605` while it holds a sidecar token, and that token expires when the MF800 reboots or after
  12 h. So after a reboot the entry silently disappears. Messages and Battery at least say "sign in
  again".
- **It's hard to reach on a phone.** It's only in the More sheet, not on the tab bar. That was spec
  001's open UI question 1.
- **The Overview hardly says where the internet comes from.** There's one thin strip with the mode and
  a Change button: no signal, no address, no last drop. On *4G only* it doesn't point to Wi-Fi at all.
- **The header is 4G-only.** Its pills come from funcNo 1001: 4G bars + "LTE", the operator,
  **Online/Offline from 4G data**, and battery. While repeating with a SIM that has no data, the header
  says **Offline** although every client has internet through Wi-Fi.
- **The Hotspot card's "Internet IP"** shows the 4G address even while the repeater carries the traffic.

## Decision

Owner's choices, made against the mockup on 2027-01-02:

1. **The nav entry stays visible.** The UI remembers that the repeater is installed (browser storage,
   set on the last good `3605`). Without a token, the Internet source page shows a **"Sign in again"**
   card in the same style as Messages' expired state.
2. **Phone navigation, variant A:** the bottom tab **"Network" becomes "Internet"** (globe icon). It
   lands on Internet source, and adds a **"Mobile network details"** row that opens the existing Mobile
   network page. Mobile network moves to the top of the More sheet. On desktop the side nav is
   unchanged, apart from the entry staying visible.
3. **The Overview gets a compact card while the repeater is on** (mode `wifi` or `wifi_backup`). It
   replaces today's thin strip:
   - title "Internet via Wi-Fi", the upstream SSID, and a mode chip;
   - one info row: signal bars + dBm, uplink IP, "Channel N (shared)", and the last watchdog event
     ("Reconnected 2 h ago", from `watchdog_last`, left out when empty);
   - a **Change** button.

   In *Wi-Fi only* with the uplink down, it shows the existing "no internet, by design" wording.
4. **The Overview, in the other states:**
   - *4G only* with the repeater installed: a slim line "Internet via 4G · Use a Wi-Fi network
     instead →".
   - Token missing or expired while the repeater is installed: a slim prompt "Sign in again to see the
     internet source".
5. **Header, variant B ("add, don't replace"):**
   - While repeating, a **Wi-Fi pill** goes in front of the unchanged LTE pill: Wi-Fi icon + bars from
     `up_signal`, with "Wi-Fi · <SSID>" on desktop and just "Wi-Fi" on a phone, so it fits next to the
     logo.
   - **Online/Offline follows the real internet source:** `active=wifi` means Online. Otherwise it
     stays on 4G data, as today.
   - The operator pill stays on desktop.
6. **The 4G card on the Overview stays as today** (the mockup's "4G backup" label was not chosen).
7. **Hotspot card "Internet IP":** while `active=wifi`, it shows the uplink's address (`up_ip`) instead
   of the 4G address.
8. **Every new string** gets PT and 中文 translations (`i18n-check` at 0 missing).

## Implementation

- `newui/js/nui/app.js`:
  - the `ROUTES` entry for `uplink` stays visible when a remembered flag says the repeater is
    installed;
  - the tab bar entry changes from `mobile` to `uplink`, labelled "Internet";
  - the More sheet order changes;
  - `renderPills()` gets the Wi-Fi pill and the Online rule.

  Header data comes from `NUI.repeater`, which is already polled every 30 s.
- `newui/js/nui/page-source.js`:
  - the "Sign in again" state when there's no token, which also triggers the existing sign-in flow;
  - a "Mobile network details" row.
- `newui/js/nui/page-home.js`: the compact card, the slim 4G-only line and the expired prompt, in place
  of `#srcStrip`; and the Hotspot card's Internet IP.
- `newui/css/nui.css`: only what the compact card and the header pill need, using existing tokens and
  components.
- `newui/js/nui/i18n.js`: PT and ZH for every new string.
- `newui/js/nui/mock.js`: demo `watchdog_last` so the card shows the last event.
- `newui/tools/smoke.mjs` covers:
  - the nav entry with no token;
  - the sign-in card;
  - the "Internet" tab;
  - the compact card, the 4G line and the expired prompt;
  - the header Wi-Fi pill and Online in repeater mode;
  - the Hotspot card's Internet IP;
  - no overflow at 320 px in EN, PT and ZH.

**Acceptance on the device:**
- After an MF800 reboot, Internet source is still in the menu and asks to sign in again.
- While repeating, the header shows the Wi-Fi pill and "Online" even with a SIM that has no data.
- The Overview card shows the real SSID, signal and IP.
- The Hotspot card shows the uplink IP.

## Implementation Notes

Built as specified on the mock; the on-device acceptance checks above are **still pending**.

- **Remembered flag:** `localStorage.nui_rep_installed` (`"1"`/`"0"`), written on every 3605 reply that
  carries `repeater_installed` (the shell's 30 s poll and the Internet source page's 15 s reads). The menu
  uses the live reply when there is one, else the flag. `NUI.repeater` is cleared and `NUI.repSignin` set
  when there's no token or 3605 answers `auth_required`, so the header and Overview never show a stale
  Wi-Fi state. "Sign in again" uses the existing flow (sign out → sign-in page), as Messages and Battery do.
- **Phone tab:** only while the repeater is installed (live or remembered). Without it the tab stays
  "Network" → Mobile network, so a hotspot without the add-on doesn't trade a working tab for a "not
  installed" page. The **Mobile network details** row is phone-only (hidden ≥ 821 px, as in the mockup):
  the desktop side nav already has Mobile network. It is also shown under the sign-in card.
- **dBm → bars** (`U.dbmBars`, shared by the header pill, the Overview card and the Internet source page,
  which already used it): ≥ -55 → 5, ≥ -62 → 4, ≥ -70 → 3, ≥ -78 → 2, weaker → 1, unknown → 0. -70 dBm is
  where spec 001's tests saw the uplink drop (the page's weak-signal warning).
- **Watchdog event** (`event=… at=<epoch>`): `recovered` → "Reconnected 2 h ago", `fallback_4g` →
  "Switched to 4G …", `ladder_failed` → "Reconnect failed …". Empty, unknown, unparseable, or more than
  5 min in the future (device clock ahead) → left out.
- **Card states not in the mockup:** in *Wi-Fi, 4G backup* while 4G has taken over (`active=4g`) the card
  stays, titled "Internet via 4G" with the SSID and mode chip but no signal/IP/channel row. In *Wi-Fi only*
  with the uplink down the title is the existing "No internet: Wi-Fi uplink down (Wi-Fi only)", in red.
- **Header:** the Wi-Fi pill is the first pill; phone label "Wi-Fi" fits at 320 px in EN, PT and 中文 next to
  the LTE and battery pills (checked by the smoke test). `NUI.onRepeater` lets the Overview re-render as
  soon as a 3605 reply lands.
- **Mock:** scenarios `expired` (every sidecar call answers `auth_required`) and `repeating` (HomeNet in
  *Wi-Fi, 4G backup*); the demo `watchdog_last` is "recovered" about 2 h earlier.
- **Commits:** translations travelled with each UI commit (the smoke test's i18n step must pass at every
  commit) instead of a separate i18n commit. Smoke: 56 checks (13 new). js/css cache-busting re-stamped.

## Known Gaps

- The remembered "installed" flag lives in one browser, per page address. After a LAN move (spec 001, on an
  address clash) the UI is at a new address, so the flag is empty there until the first signed-in `3605`.
  With browser storage blocked, it lasts only while the page stays open (PR #9 review N3).
- The remembered "installed" flag lives in one browser. A new browser or device sees the entry only
  after its first signed-in `3605`.
- While a sign-in is missing, the header and the Overview card can't show the repeater's state, because
  they need `3605`. They fall back to today's 4G view, plus the prompt.
- Captive-portal detection (hotels, airports) is a separate, later spec.
