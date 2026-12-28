<!--
  Canonical text of the public site (GitHub Pages, served from main /docs). docs/index.html lays this
  text out in mifi-forge's own design system (tokens and components from newui/css/nui.css); edit
  both together, in place. Translations: docs/pt-br/ and docs/zh/ (index.md + index.html each), kept in
  step with this page; the three pages share assets/site.css and assets/site.js. Images live in
  docs/assets/ and are mock-data screenshots only (newui/tools/.shots, the "?mock" demo backend; -pt and
  -zh suffixes for the translated pages): never a screenshot of a real device.
-->

# mifi-forge

**A better web UI and real controls for cheap MSM8916 4G MiFi hotspots, on their stock firmware.**

A phone-first web UI, SMS, an exact battery page, access control for connected devices and, new in
v0.2.0, a Wi-Fi repeater. Nothing is flashed, and one command undoes it.

Badges: Stock Android 4.4 firmware, nothing flashed · MF800 / MSM8916 · New: Wi-Fi repeater · GPL-3.0

Languages: **English** · [Português (Brasil)](pt-br/index.html) · [中文](zh/index.html)

## Install

One command over USB, from a Linux or macOS computer with `adb` and `curl`:

```sh
git clone https://github.com/moacyrricardo/mifi-forge.git
cd mifi-forge
./install.sh --reboot
```

Then open **http://192.168.100.1/** and sign in with the admin password. Releases:
[GitHub Releases](https://github.com/moacyrricardo/mifi-forge/releases). Undo: `./uninstall.sh`.

Hero image (mock data, assets/uplink-connected-crop.png): the Internet source page, repeating a network called "HomeNet".

## What you get

*What the stock panel lacks, on the firmware you already have.*

- **A UI built for phones** — bottom tab bar on a phone, sidebar on a laptop. Light and dark,
  English, Português (Brasil) and 中文. Wi-Fi saves are confirmed by reading them back.
- **Connected devices** — live list, nicknames, disconnect, block, and an allow list. The device
  you're using can't lock itself out.
- **SMS** — inbox with conversations and an unread badge; send and reply, confirmed against the
  network, never sent twice on a retry.
- **Battery** — exact %, charging state, power draw, a time-left estimate and a 24 h chart.
- **Wi-Fi repeater** (new) — join a 2.4 GHz Wi-Fi network and share it through the hotspot. Three
  modes: *4G only*, *Wi-Fi only*, *Wi-Fi with 4G backup*, with a watchdog that falls back to 4G.
- **Undo in one command** — nothing flashed; the only change outside `/data` is one guarded line in a
  boot script, saved first. `./uninstall.sh` restores stock.

Screenshots (mock data): Overview (light), Overview (dark, 中文), Connected devices in allow-list mode.

## How it works

*Beside the vendor app, not instead of it.*

**Beside the vendor app**
- The stock app keeps serving `/ajax`, the 4G watchdog, LEDs, the reset button and OTA.
- A boot hook re-applies the new UI after the app restores its own at every boot.
- **nui-api**, a small root busybox CGI on `192.168.100.1:8088` (LAN-only, same admin password), adds
  SMS, battery, access control and the repeater.

**The repeater path**
Path: phone → hotspot (`wlan0`, stock `hostapd`) → MiFi (NAT, own routing table) → home Wi-Fi
(`wlan1`, client) → internet, with 4G as the backup.
- One 2.4 GHz radio does both: the hotspot moves to the home network's channel.
- The vendor app is patched on your computer at install time, so it stands aside while the repeater
  owns the radio. The original in `/system` is untouched.
- A watchdog probes the uplink every 5 s, reconnects, and in *Wi-Fi with 4G backup* falls back to 4G.
- The upstream network is treated as untrusted: nothing on it can open a connection to the hotspot.

## Measured

*One device, one location* — MF800-V2.4 · a phone on the hotspot · a home router over 2.4 GHz.

| What | Result |
|---|---|
| Speed test through the repeater | **13 Mbps** down · **25 Mbps** up · **11 ms** idle latency |
| Before the hotspot used 802.11n/WMM | ~1.5 Mbps |
| Uptime while repeating | **> 2 days**, no reboot |
| Joining a network | about **20 s** to commit |

Your speed depends on the uplink signal and the channel; the page warns below −70 dBm.

## Install, step by step

1. **Get the tools.** `adb` and `curl`. For the repeater also a JDK 17+, `openssl` and `python3`;
   without them the repeater is skipped and everything else installs.
   ```sh
   sudo apt install adb curl openjdk-17-jdk-headless openssl python3
   ```
2. **Run the installer** with the hotspot on USB. It turns on USB debugging itself, checks the device,
   and stops if anything doesn't match. Variants (a switch on the page):
   ```sh
   ./install.sh --reboot              # everything
   ./install.sh --reboot --no-repeater  # without the Wi-Fi repeater
   ./install.sh --no-sms              # without the SMS pieces
   ```
3. **Open http://192.168.100.1/** and sign in with the admin password. Hard-refresh if the old page
   shows.
4. **Optional: join a Wi-Fi network.** *Internet source* → *Scan* → *Hidden network…*, type the name
   and password, *Join & restart Wi-Fi*. Full guide: [docs/repeater.md](repeater.md).

## Where it is

Tested on one MF800-V2.4 with a live SIM. Other boards in the family (UZ801, UFI001C, UF896, H807)
should work but haven't been tried.

- ✓ New UI, surviving reboots
- ✓ SMS send and receive, duplicate-send protection
- ✓ Battery page, live readings and log
- ✓ Disconnect / block / unblock, allow list
- ✓ `install.sh` upgrades, including the repeater's upgrade path end to end
- ✓ Repeater: joined a home network, up > 2 days, a phone browsing through it
- ✓ Repeater: Wi-Fi LED lit, works on battery
- ☐ Repeater: fallback to 4G (the SIM had no data during tests)
- ☐ Repeater: upstream isolation probes, address move on a subnet clash, guard contention
- ☐ Repeater: reset button while repeating, multi-hour runs on battery
- ☐ `uninstall.sh` end to end; `install.sh` on a never-touched unit
- ☐ Other boards in the family

Legend: ✓ verified on the device · ☐ not yet verified on hardware.

## Footer

**mifi-forge**: forging a better MiFi out of the one you already have. Unofficial; your device,
your risk.

[GitHub](https://github.com/moacyrricardo/mifi-forge) ·
[Releases](https://github.com/moacyrricardo/mifi-forge/releases) ·
[Repeater guide](https://github.com/moacyrricardo/mifi-forge/blob/main/docs/repeater.md) ·
[How it works](https://github.com/moacyrricardo/mifi-forge/blob/main/docs/architecture.md) ·
[Spec 001: Wi-Fi repeater](https://github.com/moacyrricardo/mifi-forge/blob/main/specs/001-done-wifi-repeater.md) ·
[Credits](https://github.com/moacyrricardo/mifi-forge#prior-work-and-credits) ·
[Report an issue](https://github.com/moacyrricardo/mifi-forge/issues) ·
[GPL-3.0](https://github.com/moacyrricardo/mifi-forge/blob/main/LICENSE)
