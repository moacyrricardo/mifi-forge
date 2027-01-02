# mifi-forge

**A better web UI and real controls for cheap Qualcomm MSM8916 4G MiFi hotspots**, the MF800 /
UZ801 / UFI001C / UF896 / H807 family, on their **stock Android 4.4 firmware**. It's built for
phones, and it adds what the stock panel lacks: managing connected devices, SMS, and a real battery
page. It also has a **Wi-Fi repeater** (since v0.2.0), so the hotspot can share an existing Wi-Fi network
instead of (or as well as) 4G; since v0.3.0 the Overview and the header show which one is in use. **Nothing is flashed, and one command undoes it.**

**Site:** [moacyrricardo.github.io/mifi-forge](https://moacyrricardo.github.io/mifi-forge/)
([Português (Brasil)](https://moacyrricardo.github.io/mifi-forge/pt-br/) ·
[中文](https://moacyrricardo.github.io/mifi-forge/zh/)) ·
**Repeater guide:** [`docs/repeater.md`](docs/repeater.md)

The UI is available in **English**, **Português (Brasil)** and **中文**: it follows the browser's
language, and the EN · PT · 中文 switch in the header (or under *More* on a phone) changes it.

<p align="center">
  <img src="docs/media/before-after.gif" width="640"
       alt="Before and after: the stock MF800 web UI next to the mifi-forge UI, on a phone and on desktop">
</p>
<p align="center"><sub>Stock web UI vs. mifi-forge, both fed the same demo data. Regenerate with
<a href="newui/tools/before-after/"><code>newui/tools/before-after/</code></a>.</sub></p>

> **Status:** in daily use on an MF800-V2.4 (MSM8916, Android 4.4.4) with a live SIM (Vivo, Brazil).
> Every feature below is verified on that device, apart from the repeater pieces listed under
> [What has been tested](#what-has-been-tested). Other boards in the family should work, but
> haven't been tested (see [Is this your device?](#is-this-your-device)).

## What you get

| | Stock firmware | mifi-forge |
|---|---|---|
| **Layout** | Desktop page, unreadable on a phone | Phone-first with a bottom tab bar; sidebar on desktop. Light/dark, English / Português (Brasil) / 中文 |
| **Overview** | Basic status | Signal, carrier, data used, mobile-data switch, Wi-Fi, warnings (e.g. default admin password) |
| **Connected devices** | Read-only list | Live list (Wi-Fi/USB), nicknames, DNS, **disconnect, block, allow list** |
| **Messages** | None | **SMS inbox** with conversations and unread badge, **send and reply**, delete |
| **Battery** | 1–4 bars | **Exact %**, charging state, power draw (mA/W), **time-left estimate**, 24 h chart |
| **Wi-Fi / APN / SIM / Device** | Yes | Redesigned. Wi-Fi saves are confirmed by reading them back; restarts are tracked |
| **Internet source** | 4G only | **Wi-Fi repeater:** join a 2.4 GHz Wi-Fi network and share it through the hotspot. *4G only*, *Wi-Fi only*, or *Wi-Fi with 4G backup*, with a watchdog that falls back to 4G |

The UI talks to the stock API for everything the stock firmware already does. Messages, Battery and
device blocking come from **nui-api**, a small root backend on the hotspot (a busybox CGI on
`192.168.100.1:8088`, LAN-only, signed in with the same admin password). The repeater also runs from
nui-api, plus a small patch to the vendor app so it stands aside while the repeater has the radio.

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

**For the Wi-Fi repeater** the computer also needs a **JDK 17+, `openssl` and `python3`**
(Debian/Ubuntu: `sudo apt install openjdk-17-jdk-headless openssl python3`): `install.sh` patches the
vendor app on your computer at install time. Without them the repeater is skipped, with a message
saying why, and everything else installs. `--no-repeater` skips it on purpose.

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
7. **Wi-Fi repeater** (if the tools are there): pulls the stock vendor app, patches and signs it on
   your computer, keeps a copy of both in `webui-backup/`, and installs the patched one as a system-app
   update in `/data/app` (the `/system` copy is untouched). If it doesn't come up, it rolls back. It
   gets four small Wi-Fi binaries from the release, or builds them (`nui-api/wifi-tools/build.sh`).

Re-running `./install.sh` upgrades an existing install. **To remove everything:** `./uninstall.sh`
(⚠️ not yet run on a device; see [What has been tested](#what-has-been-tested)). It
restores the original boot script, removes the app, `local.prop` lines and firewall rules, uninstalls
the patched vendor app (only if it's ours), deletes `/data/local/nui`, and reboots back to the stock UI.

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

### Using the repeater

Open **Internet source**: the **Internet** tab on a phone (Mobile network moved to the top of
**More**), the side menu on a laptop. While repeating, the Overview shows an *Internet via Wi-Fi*
card (network, signal, uplink IP, channel, last reconnect) and the header adds a **Wi-Fi** pill in front
of the LTE one. The full guide, with every status message, is [`docs/repeater.md`](docs/repeater.md).

- **Join a network:** the first time, tap **Scan**, then **Hidden network…**, and type the network's
  name and password (scanning works only once an uplink is in use; after that, **Scan again** lists
  nearby networks). **Join & restart Wi-Fi** restarts the hotspot's Wi-Fi for about 30 s; your
  devices rejoin by themselves. The hotspot keeps its own name and password.
- **Three modes:** *4G only* (as stock), *Wi-Fi, 4G backup* (recommended: back to 4G after a few
  minutes without the uplink, then retries Wi-Fi), and *Wi-Fi only* (mobile data is never used; no
  uplink means no internet). If a switch fails, the page says why and the hotspot goes back to
  where it was.
- **Limits:** 2.4 GHz WPA2-PSK or open networks only; your hotspot must use WPA2-AES. Speed depends on
  the uplink signal (the page warns below −70 dBm).
- **LEDs:** the Wi-Fi LED stays lit while repeating. The signal LED shows **red**, because it reflects
  4G data, not the Wi-Fi uplink.
- **The page is still at http://192.168.100.1/**, unless the network you join also uses 192.168.100.x:
  then it moves to http://192.168.101.1/ (or the next free one) until you go back to 4G only.
- **Back to 4G only:** choose *4G only*, or **Forget network**. The patched vendor app then stays
  installed but idle; `./uninstall.sh` removes it with the rest.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Still the old "4G Modem" page | Wait a minute after a reboot (the vendor app restores its UI at boot, and mifi-forge re-applies the new one right after), then hard-refresh. |
| Messages/Battery/blocking say "Sign in again" | Your add-on session ended (the hotspot restarted, or it's been 12 h). Sign out and back in. |
| Incoming SMS never appear | Reboot once after installing (`adb reboot`): Android reads the SMS switch at boot. |
| A device has no internet | Check Connected devices: it may be blocked, or the hotspot may be in allow-list mode. If the hotspot itself is offline, the Overview shows it. |
| Internet source says "Sign in again" | Your add-on session ended (reboot, or 12 h): sign out and back in. |
| No **Internet source** page | Re-run `./install.sh` once, from a computer with a JDK 17+, `openssl` and `python3`, and check its `Wi-Fi repeater:` line. |
| Repeating, but the phone says "no internet" | Forget the hotspot on the phone and join it again. In *Wi-Fi only*, check the page: no uplink means no internet by design. |
| Repeating, but slow | Speed follows the uplink signal: check *Uplink signal* on Internet source and move the hotspot nearer the router. |
| `adb devices` is empty | Run `./install.sh` anyway: it turns USB debugging on. On Linux you may need a udev rule for `05c6`. |
| Anything else | `./uninstall.sh` puts the hotspot back to stock. Open an issue with `adb shell getprop ro.product.model` and what you saw. |

## What has been tested

Everything was tested on one MF800-V2.4 with a Vivo SIM (Brazil): the base features on 2026-11-30 and
2026-12-01, the Wi-Fi repeater from 2026-12-23 to 12-28.

| Tested on the device | How |
|---|---|
| New UI, persistence across reboots | Several real reboots |
| SMS send and receive, duplicate-send protection | Real messages both ways; one `SEND_SMS` for a send plus a retry |
| Battery page | Live readings and the per-minute log |
| Disconnect / block / unblock | A real phone: kicked in 2 s, traffic dropped while blocked, back online 9 s after unblocking |
| Allow-list mode, guards | Through the backend: USB laptop exempt, self-block refused |
| `install.sh` | As an upgrade, three times, including from a fresh clone using the release downloads; with the repeater, the upgrade path end to end (pause, re-patch, checkpoint, resume) |
| Wi-Fi repeater (*Wi-Fi, 4G backup*) | Joined a WPA2 home network; stayed up for more than two days with no reboot; a phone browsed through it with 4G idle; works on battery; Wi-Fi LED lit |
| Repeater speed | One phone, one location: **13 Mbps down / 25 Mbps up, 11 ms** idle latency (1.5 Mbps before the hotspot gained 802.11n/WMM). Yours depends on the uplink signal |

**Not tested yet:**
- **`uninstall.sh` has never been run.** Each step mirrors something tested by hand (restoring the
  boot script, removing `/data/local/nui`), but the script as a whole hasn't been run. If you run it,
  watch its output, and know how to restore by hand (see [`docs/architecture.md`](docs/architecture.md) §2).
- **`install.sh` on a never-touched unit.** Every install so far was an upgrade, so the "add the boot
  hook" and "turn on USB debugging" paths have only run by hand, not through the script.
- **Other boards** in the family (UZ801, UFI001C, UF896, H807): expected to work, but untested.
- **Sending with no SIM ready:** the "No SIM card ready" refusal needs the SIM removed to test.
- **Wi-Fi repeater, not yet on hardware:** the fallback to 4G (the SIM had no data during the tests),
  the isolation of the upstream side, the address move when the upstream also uses 192.168.100.x, the
  firewall guard under contention, the reset button while repeating, and long multi-hour runs on
  battery. Details in [`docs/repeater.md`](docs/repeater.md#what-has-been-tested) and
  [spec 001](specs/001-done-wifi-repeater.md).

## How it works

[`docs/architecture.md`](docs/architecture.md) explains the design:
- why nothing is flashed;
- how the UI survives the vendor app re-extracting its own UI at every boot;
- why there's a separate root backend;
- how SMS works on a firmware built as data-only (it can't have a default SMS app, so a tiny receiver
  app plus an import does the job);
- how access control is enforced.

The Wi-Fi repeater's design (radio handover with the vendor app, routing, the watchdog, the
firewall guard) is in [`specs/001-done-wifi-repeater.md`](specs/001-done-wifi-repeater.md).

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
| [`nui-api/`](nui-api/) | The backend: CGI (`cgi-bin/api`), boot script (`heal.sh`), helpers (`bin/`, including `repeater.sh`), SMS send helper (`sms-helper/`), SMS receiver app (`sms-receiver/`), Wi-Fi tools (`wifi-tools/`), vendor-app patch (`mifiservice-patch/`) |
| [`docs/`](docs/) | The [repeater guide](docs/repeater.md), architecture, plus the research and build logs: device inventory, bands, OS-replacement options, eSIM, UI roadmap, SMS |
| [`install.sh`](install.sh) · [`uninstall.sh`](uninstall.sh) | Install/upgrade and removal over adb |

## Safety, privacy & legal

- **Your device, your risk.** Everything is reversible and nothing is flashed, but this is
  unofficial software running as root on your hotspot.
- **The backend is LAN-only** (bound to `192.168.100.1`, with a firewall rule for the cellular
  side) and requires the admin password.
- **No vendor firmware is redistributed.** The stock UI, `MifiService.apk` and manuals are not in
  this repo, and neither are device dumps (they contain IMEI/MAC/SSID). For the repeater,
  `install.sh` patches *your device's own copy* of the vendor app on your computer; the repo holds
  only the patch.
- **The repeater's upstream side is untrusted:** nothing on the joined network can open a connection
  to the hotspot (not yet probed from the upstream network on hardware; see What has been tested).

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
  `MifiService.apk` to add signal and cell details to the stock UI. mifi-forge avoided that route for
  the UI; the repeater does patch the app, but only so it stands aside while the repeater owns the radio.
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
