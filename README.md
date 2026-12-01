# mifi-forge

**Open customization toolkit for cheap Qualcomm MSM8916 "MF800" 4G MiFi hotspots** (the
UZ801 / UFI001C / UF896 / H807 / OpenStick dongle family). Turn a locked-down $15 pocket
hotspot into something you actually control — a modern, responsive web UI and a root-backed
backend for features the stock firmware never had — **without flashing anything, and fully
reversible**.

> Status: working on an **MF800-V2.4** (Qualcomm MSM8916, Android 4.4.4). The persistence
> mechanism, the replacement UI, and the SMS/inbox backend are built and verified on real
> hardware. See [`docs/`](docs/) for the full research and build record.

---

## What it does

- **Root, the non-destructive way.** These units ship Android in an *engineering* build, so
  `adb` already runs as root — you just flip the vendor's own factory USB-debugging toggle
  (`POST /ajax {"funcNo":2001}`). No exploit, no bootloader unlock. See [`docs/device.md`](docs/device.md).
- **A responsive replacement web UI** (`newui/`) — phone-first, light/dark, EN/中文, with honest
  no-SIM / offline states. A drop-in for the stock Jetty web panel.
- **A tiny root backend sidecar** (`nui-api/`) — a `busybox httpd` CGI on a LAN-only port that
  adds features the stock API lacks: **SMS inbox/read/delete**, with a roadmap for client
  access-control, live LTE signal, DNS ad-block, data-usage quotas, and more
  ([`docs/ui-improve.md`](docs/ui-improve.md)).
- **Reversible persistence.** Nothing is flashed. Everything lives under `/data/local/nui`, and a
  small boot hook re-applies it after each reboot (the vendor app re-extracts its own UI on boot).
  To undo *everything*: `rm -rf /data/local/nui` + reboot. See [`docs/reboot-revert.md`](docs/reboot-revert.md).

## Why "no flashing" matters

The whole design avoids touching `/system` partitions, the bootloader, the modem, or NV — the
things that brick these devices. A reboot cleanly reverts the UI to stock, which makes the file-copy
deploy safe to experiment with. (For a *full* OS replacement — OpenWrt / Debian / postmarketOS — see
the honest assessment and backup-first procedure in [`docs/android-update.md`](docs/android-update.md).)

## Repository layout

| Path | What |
|---|---|
| [`newui/`](newui/) | The replacement web UI (HTML/CSS/vanilla JS), its mock/dev tools, and the SMS mockup |
| [`nui-api/`](nui-api/) | The root backend sidecar: the CGI dispatcher (`cgi-bin/api`), the boot hook (`heal.sh`), and the SMS send helper (`sms-helper/`) |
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
3. Open `http://192.168.100.1/` — you should see the new UI. (See [`docs/sms-management.md`](docs/sms-management.md)
   for bringing up the SMS backend.)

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

## License

[GPL-3.0](LICENSE).

---

*Built and documented end-to-end as an experiment in AI-agent-orchestrated reverse engineering and
development. The `docs/` folder is the honest, blow-by-blow record — including dead ends and
corrections.*
