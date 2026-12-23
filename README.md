# mifi-forge

**A better web UI and real controls for cheap Qualcomm MSM8916 4G MiFi hotspots**, the MF800 /
UZ801 / UFI001C / UF896 / H807 family, on their **stock Android 4.4 firmware**. It's built for
phones, and it adds what the stock panel lacks: managing connected devices, SMS, and a real battery
page. **Nothing is flashed, and one command undoes it.**

<p align="center">
  <img src="docs/media/before-after.gif" width="640"
       alt="Before and after: the stock MF800 web UI next to the mifi-forge UI, on a phone and on desktop">
</p>
<p align="center"><sub>Stock web UI vs. mifi-forge, both fed the same demo data. Regenerate with
<a href="newui/tools/before-after/"><code>newui/tools/before-after/</code></a>.</sub></p>

> **Status:** in daily use on an MF800-V2.4 (MSM8916, Android 4.4.4) with a live SIM (Vivo, Brazil).
> Every feature below is verified on that device. Other boards in the family should work, but
> haven't been tested (see [Is this your device?](#is-this-your-device)).

## What you get

| | Stock firmware | mifi-forge |
|---|---|---|
| **Layout** | Desktop page, unreadable on a phone | Phone-first with a bottom tab bar; sidebar on desktop. Light/dark, English/中文 |
| **Overview** | Basic status | Signal, carrier, data used, mobile-data switch, Wi-Fi, warnings (e.g. default admin password) |
| **Connected devices** | Read-only list | Live list (Wi-Fi/USB), nicknames, DNS, **disconnect, block, allow list** |
| **Messages** | None | **SMS inbox** with conversations and unread badge, **send and reply**, delete |
| **Battery** | 1–4 bars | **Exact %**, charging state, power draw (mA/W), **time-left estimate**, 24 h chart |
| **Wi-Fi / APN / SIM / Device** | Yes | Redesigned. Wi-Fi saves are confirmed by reading them back; restarts are tracked |

The UI talks to the stock API for everything the stock firmware already does. Messages, Battery and
device blocking come from **nui-api**, a small root backend on the hotspot (a busybox CGI on
`192.168.100.1:8088`, LAN-only, signed in with the same admin password).

## Is this your device?

You probably have one if:
- it's a pocket MiFi or USB dongle sold as MF800, UZ801, UFI001C/UFI003, UF896, H807 or similar, often
  just labelled "4G MIFI" or "4G LTE Modem";
- its admin page is at **`http://192.168.100.1`**, with the browser tab titled **"4G Modem"**;
- over USB it shows up as Qualcomm `05c6:f000` (a CD drive), or as `05c6:90b6` once USB debugging is on.

The installer checks the rest before changing anything: platform `msm8916`, Android 4.4, root adb,
and the vendor app `com.mifiservice.hello` that serves that admin page. If anything doesn't match it
stops (`--force` overrides it, at your own risk).

> Same name, different hardware: some "MF800" units use a ZTE or ASR chip instead. Those won't
> pass the check. Band support also varies by board and **can't be changed in software**: export
> units generally can't do US LTE ([`docs/research.md`](docs/research.md)).

## Install

You need a Linux or macOS computer with `adb` and `curl` (Debian/Ubuntu: `sudo apt install adb curl`),
a USB cable, and the hotspot's admin password.

```sh
git clone https://github.com/moacyrricardo/mifi-forge.git && cd mifi-forge
# plug the hotspot in over USB, then:
./install.sh --reboot
```

That's it. Open **http://192.168.100.1/** and sign in with the admin password (printed on the device
label if you never changed it). If the old page still shows, hard-refresh (Ctrl+Shift+R).

What `install.sh` does, step by step (it's [short and commented](install.sh)):
1. **Turns on USB debugging** if adb doesn't see the hotspot yet, using the vendor's hidden
   `usbdebug.html` switch. These units run a `userdebug` build, so adb is already root.
2. **Checks the device** (above).
3. **Gets two small binaries** for SMS, the send helper (`nui-sms.dex`) and the receiver app
   (`nui-smsrx.apk`), from the [latest release](https://github.com/moacyrricardo/mifi-forge/releases/latest),
   checked against `SHA256SUMS`. If they aren't available it builds them (needs `sudo apt install
   default-jdk dalvik-exchange aapt`).
4. **Copies the UI and nui-api** to `/data/local/nui` and adds **one guarded line** to the vendor boot
   script `/system/bin/initmifiservice.sh`. The original is saved first, and this is the only change
   outside `/data`.
5. **Turns on SMS** (`/data/local.prop` plus the receiver app). Skip this with `--no-sms`.
6. **Starts everything** and checks it: the UI, the backend and the background loop.

Re-running `./install.sh` upgrades an existing install. **To remove everything:** `./uninstall.sh`
(⚠️ not yet run on a device; see [What has been tested](#what-has-been-tested)). It
restores the original boot script, removes the app, `local.prop` lines and firewall rules, deletes
`/data/local/nui`, and reboots back to the stock UI.

## Using it

- **Connected devices:** tap a device for its menu: rename (a nickname stored in your browser),
  **disconnect** (it can rejoin), or **block**. Blocked devices lose internet and can't get an address.
  "Who can join" switches between a **block list** (everyone except blocked devices) and an
  **allow list** (only listed devices get internet). The device you're using and USB-connected
  computers are protected, so you can't lock yourself out.
- **Messages:** SMS to the SIM's number show up within about 10 s, even with no browser open. Replies
  are confirmed against the network before showing as sent. If a send times out, retrying the same
  text never sends it twice.
- **Battery:** the time-left estimate uses the last 30 minutes of power use and the battery's
  2100 mAh rating. It fills in over the first hour after install.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Still the old "4G Modem" page | Wait a minute after a reboot (the vendor app restores its UI at boot, and mifi-forge re-applies the new one right after), then hard-refresh. |
| Messages/Battery/blocking say "Sign in again" | Your add-on session ended (the hotspot restarted, or it's been 12 h). Sign out and back in. |
| Incoming SMS never appear | Reboot once after installing (`adb reboot`): Android reads the SMS switch at boot. |
| A device has no internet | Check Connected devices: it may be blocked, or the hotspot may be in allow-list mode. If the hotspot itself is offline, the Overview shows it. |
| `adb devices` is empty | Run `./install.sh` anyway: it turns USB debugging on. On Linux you may need a udev rule for `05c6`. |
| Anything else | `./uninstall.sh` puts the hotspot back to stock. Open an issue with `adb shell getprop ro.product.model` and what you saw. |

## What has been tested

Everything was tested on one MF800-V2.4 with a Vivo SIM (Brazil), on 2026-11-30 and 2026-12-01:

| Tested on the device | How |
|---|---|
| New UI, persistence across reboots | Several real reboots |
| SMS send and receive, duplicate-send protection | Real messages both ways; one `SEND_SMS` for a send plus a retry |
| Battery page | Live readings and the per-minute log |
| Disconnect / block / unblock | A real phone: kicked in 2 s, traffic dropped while blocked, back online 9 s after unblocking |
| Allow-list mode, guards | Through the backend: USB laptop exempt, self-block refused |
| `install.sh` | As an upgrade, three times, including from a fresh clone using the release downloads |

**Not tested yet:**
- **`uninstall.sh` has never been run.** Each step mirrors something tested by hand (restoring the
  boot script, removing `/data/local/nui`), but the script as a whole hasn't been run. If you run it,
  watch its output, and know how to restore by hand (see [`docs/architecture.md`](docs/architecture.md) §2).
- **`install.sh` on a never-touched unit.** Every install so far was an upgrade, so the "add the boot
  hook" and "turn on USB debugging" paths have only run by hand, not through the script.
- **Other boards** in the family (UZ801, UFI001C, UF896, H807): expected to work, but untested.
- **Sending with no SIM ready:** the "No SIM card ready" refusal needs the SIM removed to test.

## How it works

[`docs/architecture.md`](docs/architecture.md) explains the design:
- why nothing is flashed;
- how the UI survives the vendor app re-extracting its own UI at every boot;
- why there's a separate root backend;
- how SMS works on a firmware built as data-only (it can't have a default SMS app, so a tiny receiver
  app plus an import does the job);
- how access control is enforced.

## For developers

- **UI without a device:** `python3 newui/tools/devserver.py`, then open `http://127.0.0.1:8080/?mock`.
  Mock scenarios (no SIM, stale, rejected saves, no add-on…) are listed in [`newui/README.md`](newui/README.md).
- **Tests:** `node newui/tools/smoke.mjs` (headless Chromium, mock data; on Debian/Ubuntu prefix `CHROME=chromium-browser`).
- **Sidecar and Wi-Fi repeater tests:** `sh nui-api/tests/run.sh` (busybox + util-linux `flock` + python3;
  `repeater.sh` runs against a stubbed device, nothing touches the hotspot).
- **Wi-Fi repeater builds:** `nui-api/wifi-tools/build.sh` (pinned Zig/iw/wpa_supplicant; `--check` verifies
  offline) and `nui-api/mifiservice-patch/build.sh` (patches the stock vendor app at install time; needs a JDK 17+).
- **Binaries:** `nui-api/sms-helper/build.sh` and `nui-api/sms-receiver/build.sh`.
- **Deploy a change:** `./install.sh` again. It stamps cache-busting versions, copies, and restarts.
- **Device quirks** that cost real debugging time (32-bit shell arithmetic, missing busybox applets,
  close-on-exec fds, umask 000 at boot…): [`NOTES.md`](NOTES.md).

| Path | What |
|---|---|
| [`newui/`](newui/) | The web UI (HTML/CSS/vanilla JS, no build step), mock backend, dev tools |
| [`nui-api/`](nui-api/) | The backend: CGI (`cgi-bin/api`), boot script (`heal.sh`), helpers (`bin/`), SMS send helper (`sms-helper/`), SMS receiver app (`sms-receiver/`) |
| [`docs/`](docs/) | Architecture, plus the research and build logs: device inventory, bands, OS-replacement options, eSIM, UI roadmap, SMS |
| [`install.sh`](install.sh) · [`uninstall.sh`](uninstall.sh) | Install/upgrade and removal over adb |

## Safety, privacy & legal

- **Your device, your risk.** Everything is reversible and nothing is flashed, but this is
  unofficial software running as root on your hotspot.
- **The backend is LAN-only** (bound to `192.168.100.1`, with a firewall rule for the cellular
  side) and requires the admin password.
- **No vendor firmware is redistributed.** The stock UI, `MifiService.apk` and manuals are not in
  this repo, and neither are device dumps (they contain IMEI/MAC/SSID).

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
