# MF800-2 4G MiFi — investigation notes

## Device (from label / photos)
- Model: MF800-2 "4G FDD LTE Mobile WiFi", generic Chinese MiFi with battery, SIM slot, LED-only front.
- Web UI: http://192.168.100.1, admin/admin. SSID `4G - MIFI-469`, key `1234567890` (factory defaults).
- Under the sticker there's faint text that looks like "Bands: 1/3/5" (not yet confirmed).

## USB (observed 2026-11-30)
- `05c6:f000` "Android/Android", serial 0123456789ABCDEF.
- Exposes ONLY one mass-storage interface (3 LUNs: 0B disk, empty CD-ROM, 0B disk; "Linux File-CD Gadget").
- No ADB, no RNDIS/network interface. `eject /dev/sr0` did NOT trigger a mode switch.

## CONSTRAINT (user, 2026-11-30)
- **No SIM card is installed in the modem** (SIM not available). So DO NOT use internet/cellular access, registration, AT+COPS, AT+CSQ, data throughput, or "it got online" as a success/failure signal for anything. Verify by READING config/capabilities only: NV items (band mask 6828, band capability), QMI/DIAG band-capability tables, modem firmware strings, partition/efs contents. `AT+CSQ`/`AT+COPS?` returning ERROR is expected with no SIM, not a fault.

## CONFIRMED (2026-11-30, via root ADB)
- Chipset: **Qualcomm MSM8916** (Snapdragon 410), `ro.board.platform=msm8916`, armv7l, kernel 3.10.28 (built 2023-08-23).
- OS: **Android 4.4.4**, product/model `MF800` (`msm8916_32_512` = 512MB RAM / 32... variant). Board `ALK`.
- Firmware: **MF800-V2.4**, manufacturer "Qualcomm Technology". Baseband `MD8610 1935 14W23`. Qualcomm RIL 1.0.
- **ROOT ADB achieved**: enabled via the vendor's OWN factory page (`/usbdebug.html` → `js/usbdebug.js` posts `{"funcNo":2001}` to `/ajax`). USB then re-enumerates `05c6:f000`(mass storage) → `05c6:90b6` (rndis+serial_smd+diag+adb). `adbd is already running as root`, `uid=0`.
- USB config string: `persist.sys.usb.config = rndis,serial_smd,diag,adb`.
- Partition layout: standard MSM8916 eMMC (mmcblk0), modem=p1, with backups present (aboot/abootbak, sbl1/sbl1bak, rpm/rpmbak, tz/tzbak, hyp/hypbak) → recovery-friendly. modemst1/2, fsg, fsc, persist, sec all present.
- `initmifiservice.sh` already sets **TTL=64** via iptables on rmnet_data0 (tether-detection workaround baked in), bridges rndis0→br0=192.168.100.1, runs `modem_at`, chmod 666 /dev/smd11.
- AT port /dev/smd11 is owned by the `modem_at` daemon; raw microcom AT got no reply. Band readout being done via /dev/diag (QCDM) instead.

## CAUTION / recovery
- Reading the rmnet control ports (`/dev/smdcntl*`, e.g. a QMI query on smdcntl6) SOFT-HANGS the modem data path: ADB goes offline, the rndis0/br0 bridge drops its 192.168.100.1 IP, web UI dies. USB still enumerates as 05c6:90b6 but is unresponsive. NON-destructive — fix is a power cycle.
- RECOVERY: power the MiFi off/on (or unplug+replug USB). It boots back to 05c6:f000 (mass storage) → then rndis. Re-enable ADB with the funcNo:2001 call if needed.
- For band reads prefer the DIAG path (/dev/diag, NV item 6828 worked) over QMI on smdcntl*. Avoid touching smdcntl* rmnet control ports.

## What it most likely is (community research)
- Qualcomm MSM8916 (Snapdragon 410) + MDM8916 modem, Android 4.4.4 (KTU84P userdebug), 384MB RAM, ~4GB eMMC.
  Same family as UZ801 / UFI001C / UF896 / M9S / A8 / H807 sticks.
- Typical LTE bands on these: B1/3/5/8/20 (some: B1/3/5/7/8/20/40). Only Verizon B5 overlaps in the US.
  US carriers mainly use B2/4/12/13/14/66/71, so the US failure is most likely a hardware band limit, not a setting.

## Getting ADB (UZ801 method, from EFF Rayhunter installer `installer/src/uz801.rs`)
> Credit: the hidden `usbdebug.html` switch was documented by the community (AlienWolfX UZ801 wiki;
> Rayhunter discussion #479, Tunas1337, 2025). The raw `/ajax {"funcNo":2001}` call is from Rayhunter's
> `uz801.rs`. Earlier MF800 work with a custom UI, SMS and battery: restuhaqza/mf800-modem-research.
> See README "Prior work and credits".
- `POST http://192.168.100.1/ajax`, body `{"funcNo":2001}`, Referer `http://192.168.100.1/usbdebug.html`.
- After that, USB re-enumerates as `05c6:90b6` (or `05c6:9024` on some units) with ADB.
- Root: `setprop service.adb.root 1; busybox killall adbd` (reported working on A8-E).
- Some units also listen on adb TCP port 22345.

## Paths for customization
- Root over ADB → inspect `getprop`, `/system/bin/initmifiservice.sh`, the modem, and the diag port.
- Qualcomm DIAG (QPST/QXDM, or open tools like `qcsuper`/`scat`) → read the NV band config (e.g. NV 65633 LTE bandpref).
- EDL mode (shorted test points) → full backup with `edl` (bkerler), then OpenStick (Debian/postmarketOS) or OpenWrt/ImmortalWrt.
- EFF Rayhunter (IMSI-catcher detector) has native support for this hardware family.

## Device shell quirks (cost real debugging time)
Everything below is Android 4.4's `mksh` (`/system/bin/sh`) plus BusyBox 1.31.0 on the MF800.
- **Missing builtins/applets:** no `printf`, `grep`, `head`, `cut` or `tail` in mksh, so always call
  `busybox <applet>`. BusyBox itself has **no `iptables`** (use `/system/bin/iptables`) and its
  **`flock` has no `-w`** (use `busybox timeout <s> busybox flock <fd>`).
- **32-bit arithmetic:** `$(( ))` overflows above 2^31. `1796093695*1000` gives `797365272`. Build epoch
  milliseconds by appending `000`, or do the math in `awk`.
- **`exec N>file` fds are close-on-exec** in mksh, so child processes (e.g. `flock`) can't use them.
  Redirect a subshell instead: `( busybox flock 8; … ) 8>file`.
- **umask 000 at boot:** anything started from init (heal.sh, httpd, the CGI) creates world-writable
  files unless it sets `umask` itself.
- **`pkill -f`/`pgrep -f` match their own launcher**, including an `adb shell` command line that contains
  the pattern.
- **Clock:** without a SIM the clock is wrong (it read 2025-06), and it jumps forward when the network
  time syncs. Anything time-based (tokens, averages) should use `/proc/uptime` plus
  `/proc/sys/kernel/random/boot_id`.
- **Never read `/dev/smdcntl*`** (it soft-hangs the modem data path); use `/dev/diag`.

## Sources
- https://efforg.github.io/rayhunter/uz801.html
- https://forum.openwrt.org/t/uf896-qualcomm-msm8916-lte-router-384mib-ram-2-4gib-flash-android-openwrt/131712?page=24
- https://untitaker.github.io/rayhunter-discussions-mirror/discussions/1001.html
- https://github.com/EFForg/rayhunter (installer/src/uz801.rs)
