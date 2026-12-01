# mifi-forge

**Open customization toolkit for cheap Qualcomm MSM8916 "MF800" 4G MiFi hotspots** (the
UZ801 / UFI001C / UF896 / H807 / OpenStick dongle family). Turn a locked-down $15 pocket
hotspot into something you actually control — a modern, responsive web UI and a root-backed
backend for features the stock firmware never had — **without flashing anything, and fully
reversible**.

> Status: working on an **MF800-V2.4** (Qualcomm MSM8916, Android 4.4.4). The persistence
> mechanism, the replacement UI, and SMS send and receive are built and verified on real
> hardware with a live SIM. See [`docs/`](docs/) for the full research and build record.

<p align="center">
  <img src="docs/media/before-after.gif" width="640"
       alt="Before and after: the stock MF800 web UI next to the mifi-forge UI, on a phone and on desktop">
</p>
<p align="center"><sub>Stock web UI vs. mifi-forge, both fed the same demo data (no real device
data). Regenerate with <a href="newui/tools/before-after/"><code>newui/tools/before-after/</code></a>.</sub></p>

---

## What it does

- **Root, the non-destructive way.** These units ship a `userdebug` Android build, so `adb` already
  runs as root once the vendor's hidden USB-debugging switch is turned on (`POST /ajax {"funcNo":2001}`,
  what the hidden `usbdebug.html` page does). No exploit, no bootloader unlock. **This switch was found
  by others**, not by this project: see [Prior work and credits](#prior-work-and-credits).
- **A responsive replacement web UI** (`newui/`) — phone-first, light/dark, EN/中文, with honest
  no-SIM / offline states. A drop-in for the stock Jetty web panel.
- **A tiny root backend sidecar** (`nui-api/`) — a `busybox httpd` CGI on a LAN-only port that
  adds features the stock API lacks: **SMS send and receive** (inbox, read, delete) and a **Battery page**
  (exact charge, power draw, time-left estimate, 24 h history), with a roadmap for client
  access-control, live LTE signal, DNS ad-block, data-usage quotas, and more
  ([`docs/ui-improve.md`](docs/ui-improve.md)).
- **Reversible persistence.** Nothing is flashed. Everything lives under `/data/local/nui`, and a
  one-line boot hook re-applies it after each reboot (the vendor app re-extracts its own UI on boot).
  To disable it: `rm -rf /data/local/nui` + reboot. See [Making it permanent](#making-it-permanent-surviving-reboots).

## Why "no flashing" matters

The design never touches the bootloader, the modem firmware, NV, or partition images — the
things that brick these devices. The only change outside `/data` is **one appended line** in a
boot script (below), and a backup of the original is kept. Everything else is plain files under
`/data/local/nui`. (For a *full* OS replacement — OpenWrt / Debian / postmarketOS — see the honest
assessment and backup-first procedure in [`docs/android-update.md`](docs/android-update.md).)

## Making it permanent (surviving reboots)

The first deploy copied the new UI into the stock web root, and **a reboot put the stock UI back**.
The web panel is served by an embedded Jetty inside the vendor app `com.mifiservice.hello`
(`/system/priv-app/MifiService.apk`). Its web root (`/data/data/com.mifiservice.hello/files/jetty/`)
is just an extraction target: **on every boot the app re-copies `assets/jetty/*` from the APK**,
overwriting any file with a stock name (`index.html`, `main.html`). New files like `js/nui/*.js`
survive, but nothing loads them once `index.html` is stock again.

Options considered ([`docs/reboot-revert.md`](docs/reboot-revert.md)):

| Option | Verdict |
|---|---|
| Repackage `MifiService.apk` with the new UI in `assets/jetty/` | Re-signing a system priv-app and remounting `/system`; one mistake breaks the stock `/ajax` API the UI depends on. Rejected. |
| Swap files inside the installed APK in place | Needs `/system` rw and a hand-edited zip. Rejected as too risky. |
| **Boot hook that re-applies the UI after the app extracts** | Small, guarded and easy to remove. **Chosen.** |

How the chosen hook works:

1. **Stash.** The UI files, the sidecar and `heal.sh` live in `/data/local/nui/`, which is outside
   the vendor app's reach and survives reboots.
2. **Hook.** `/system/bin/initmifiservice.sh` (the vendor's own script, started by `/init` at boot)
   gets one guarded line appended at the end:
   ```sh
   [ -x /data/local/nui/heal.sh ] && busybox setsid /system/bin/sh /data/local/nui/heal.sh >/dev/null 2>&1 &
   ```
   The original is backed up as `/data/local/nui/initmifiservice.sh.orig`. The line is written in
   place (`cat >`), so the file keeps its owner, permissions and SELinux label.
3. **Heal.** [`nui-api/heal.sh`](nui-api/heal.sh) starts the backend sidecar, then copies the new UI
   over the web root every 3 s for about 2 minutes. That outlasts the app's one-time extraction in
   the first seconds of boot. After the window it exits, and nothing re-extracts until the next boot.

Verified across a real reboot: the new UI and the sidecar both come up and SELinux logs no denials.

**To undo:**
- **Quick disable:** `adb shell 'rm -rf /data/local/nui'` and reboot. The `[ -x ]` guard turns the
  hook into a no-op and the vendor app restores the stock UI by itself.
- **Fully pristine:** also remount `/system` rw and
  `cat /data/local/nui/initmifiservice.sh.orig > /system/bin/initmifiservice.sh` (do this *before*
  deleting the stash), then remount ro and reboot.
- **SMS pieces** (only if you enabled SMS, see below):
  `adb uninstall io.mififorge.smsrx` and `adb shell 'rm /data/local.prop'`, then reboot.

### Enabling SMS on the device

The stock firmware is built as a data-only device, and that switches SMS off in three places. Out
of the box, every incoming SMS is confirmed to the carrier and then **thrown away**, and sends are
refused. What turns it on:

1. **`/data/local.prop`** (root, `644`) with `telephony.sms.receive=true` and `telephony.sms.send=true`.
   Debuggable (`userdebug`) builds load this file early in boot, before the phone process starts.
   Without it Android drops incoming SMS before any app sees them.
2. **The receiver app, `nui-smsrx`** ([`nui-api/sms-receiver/`](nui-api/sms-receiver/)). On Android 4.4
   only the *default SMS app* writes incoming messages to the inbox. A data-only device can't have one
   (`getPhoneType()` is `NONE`, so the default-SMS-app machinery is off), and the vendor SMS app skips
   every message. `nui-smsrx` is a 5 KB app with a single `SMS_RECEIVED` receiver. It saves each
   message to its private folder, and the sidecar moves it into the inbox when the UI checks for
   messages. It has to be a real installed app: Android only delivers SMS broadcasts to app processes.
   ```sh
   nui-api/sms-receiver/build.sh                       # needs: sudo apt install -y aapt dalvik-exchange
   adb install -r nui-api/sms-receiver/build/nui-smsrx.apk
   # wake it once: Android 4.4 skips broadcasts to an app that has never run
   adb shell am broadcast -f 0x20 -n io.mififorge.smsrx/.SmsRx -a io.mififorge.smsrx.WAKE
   ```
3. **Sending** runs the helper as the `radio` user and names `com.android.phone` as the caller. Android
   refuses SMS from root (it has no package) and from callers with no package name. `nui-api` already
   does this.

[`docs/sms-management.md`](docs/sms-management.md) has the full investigation.

## Why a sidecar backend

A new frontend alone can only call what the stock API offers. The vendor's Jetty `/ajax` endpoint
exposes a fixed set of `funcNo` calls (`1000–1029`, `2000–2004`): status, Wi-Fi, APN, clients,
reboot. It has **no SMS, no access control, no detailed signal data, and no way to add any**
without modifying and re-signing the vendor APK. It also runs as the `system` user, not root.

So the UX work ran into a wall: features that make a pocket hotspot pleasant to use (an SMS inbox,
blocking a client, real LTE signal, ad-blocking, data quotas) need root-level access to things like
`mmssms.db`, `iptables`, `hostapd` and `dumpsys`. The answer is a separate process, the **`nui-api`
sidecar**, that runs alongside the stock API instead of replacing it:

```text
Browser (http://192.168.100.1)
  ├── funcNo 1000–2004 ──▶ stock Jetty  :80   /ajax          (unchanged, uid=system)
  └── funcNo 3000+     ──▶ nui-api      192.168.100.1:8088   (busybox httpd CGI, uid=root)
```

- **No new runtime.** It is `busybox httpd` (already on the device) running a POSIX-shell CGI
  ([`nui-api/cgi-bin/api`](nui-api/cgi-bin/api)), started by `heal.sh`.
- **Same wire format.** It returns the stock `{flag, error_info, results}` envelope, so
  [`newui/js/nui/api.js`](newui/js/nui/api.js) just sends `funcNo >= 3000` to `:8088`. Requests are
  CORS "simple" (`text/plain` POST), so the browser makes no preflight.
- **Real auth.** `3000` checks your login against the stock API on loopback and issues a short-lived
  token bound to your IP. Every root action requires it, unlike the stock `/ajax`, which accepts
  unauthenticated requests.
- **LAN-only.** It binds to `192.168.100.1`, not `0.0.0.0`, and an `iptables` rule drops `:8088` on
  the cellular interfaces as a second layer.
- **Fails soft.** If the sidecar is down, the UI hides the add-on features and every stock feature
  keeps working.

Live today, verified with a SIM: SMS inbox, mark-read, delete, unread count and send (`3401–3405`),
and battery readings with history (`3501`).
Incoming SMS also needs a small receiver app; see [Enabling SMS](#enabling-sms-on-the-device).
The rest of the roadmap and its endpoint ranges are in
[`docs/ui-improve.md`](docs/ui-improve.md), and the SMS contracts in
[`docs/sms-management.md`](docs/sms-management.md).

## Repository layout

| Path | What |
|---|---|
| [`newui/`](newui/) | The replacement web UI (HTML/CSS/vanilla JS), its mock/dev tools, and the SMS mockup |
| [`nui-api/`](nui-api/) | The root backend sidecar: the CGI dispatcher (`cgi-bin/api`), the boot hook (`heal.sh`), the SMS send helper (`sms-helper/`) and the incoming-SMS receiver app (`sms-receiver/`) |
| [`docs/`](docs/) | The full research + build record (device inventory, bands, Android-update verdict, eSIM, UI roadmap, SMS design, persistence, validation) |
| [`NOTES.md`](NOTES.md) · [`SESSION-SUMMARY.md`](SESSION-SUMMARY.md) | Working technical notes and the project journey |

## Quickstart (on a unit you own)

> ⚠️ Do this only on **your own device**. It is reversible, but you accept the risk.

1. Plug the MiFi in via USB. Enable ADB via the vendor toggle:
   ```sh
   curl -X POST http://192.168.100.1/ajax -H 'Referer: http://192.168.100.1/usbdebug.html' -d '{"funcNo":2001}'
   adb devices   # should show a device; adb is already root on these units
   ```
2. Stash the UI + sidecar under `/data/local/nui`, deploy the UI into the vendor app's web root,
   and install the boot hook. The exact, commented commands are in
   [`nui-api/heal.sh`](nui-api/heal.sh) and [`docs/reboot-revert.md`](docs/reboot-revert.md).
3. Open `http://192.168.100.1/` — you should see the new UI.
4. Optional, for SMS: follow [Enabling SMS on the device](#enabling-sms-on-the-device).

## Supported / tested hardware

Verified on an **MF800-V2.4** (board `ALK`, LED-only, `msm8916_32_512`, 512 MB RAM, 3.6 GB eMMC,
Android 4.4.4, kernel 3.10). The same approach should apply across the MSM8916 MiFi family (UZ801,
UFI001C, UF896, H807, MF800B), but **band support and GPIO/LED/battery wiring vary per board** —
confirm against your unit. The RF band list is fixed in hardware; software can't add bands the radio
wasn't built for (notably US LTE on export units — see [`docs/research.md`](docs/research.md)).

## Safety, privacy & legal

- **No vendor firmware is redistributed here.** The stock web UI, the `MifiService.apk`, and the
  vendor PDF manuals are deliberately **not** in this repo.
- Device-specific dumps (which contain IMEI / MACs / SSIDs) are **not** committed.
- This is a tool for **owners to customize their own hardware**. Everything is reversible and
  non-destructive by design. Use at your own risk.

## Prior work and credits

This project stands on other people's work. Where we overlap with them, they got there first.

- **[restuhaqza/mf800-modem-research](https://github.com/restuhaqza/mf800-modem-research)** (MIT) is
  earlier work on this same MF800 (dated Sep–Oct 2026). It already deploys a custom web UI into the
  vendor Jetty docroot. A helper APK there serves a REST API with SMS, USSD and battery, and its notes
  include a `funcNo` table with 2001. mifi-forge was built without reading it first. We found it
  afterwards, in a prior-art check. The approaches differ: here it's a busybox CGI sidecar, a tiny
  SMS receiver app plus a provider import, and iptables access control. But the idea of a better UI and
  backend on the stock firmware is theirs too. If you're choosing a starting point, look at both.
- **The USB-debugging backdoor:** `usbdebug.html` was documented by the community on the
  [AlienWolfX UZ801 wiki](https://github.com/AlienWolfX/UZ801-USB_MODEM/wiki/Introduction) and in
  [Rayhunter discussion #479](https://untitaker.github.io/rayhunter-discussions-mirror/discussions/479.html)
  (Tunas1337, 2025). The direct `POST /ajax {"funcNo":2001}` call comes from EFF's
  **[Rayhunter](https://github.com/EFForg/rayhunter)** UZ801 installer
  ([`installer/src/uz801.rs`](https://github.com/EFForg/rayhunter/blob/main/installer/src/uz801.rs),
  [device page](https://efforg.github.io/rayhunter/uz801.html)).
- **[danyaPostfactum/MifiService](https://github.com/danyaPostfactum/MifiService)** patches the vendor
  `MifiService.apk` to add signal and cell details to the stock UI. That's the APK-patching route this
  project avoids.
- **Hardware references:** [PTHyperdrive/MF800-H907Pro](https://github.com/PTHyperdrive/MF800-H907Pro)
  (MF800/H907Pro teardown), [OpenStick device identification](https://openstick.org/getting-started/device-identification/),
  [u0d7i/uz801](https://github.com/u0d7i/uz801).
- **Replacing the OS instead** (a different route; this project flashes nothing):
  [OpenStick](https://github.com/OpenStick/OpenStick) and
  [OpenStick-Builder](https://github.com/kinsamanka/OpenStick-Builder) (Debian),
  [HandsomeMod](https://github.com/HandsomeMod/HandsomeMod) and
  [hkfuertes/msm8916-openwrt](https://github.com/hkfuertes/msm8916-openwrt) (OpenWrt),
  [postmarketOS](https://gitlab.com/postmarketOS/pmaports),
  [lk2nd](https://github.com/msm8916-mainline/lk2nd), and [bkerler/edl](https://github.com/bkerler/edl)
  for backups. [`docs/android-update.md`](docs/android-update.md) compares them.

Every research doc in [`docs/`](docs/) lists its own sources.

## License

[GPL-3.0](LICENSE).

---

*Built and documented end-to-end as an experiment in AI-agent-orchestrated reverse engineering and
development. The `docs/` folder is the honest, blow-by-blow record — including dead ends and
corrections.*
