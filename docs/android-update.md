# Can Android 4.4.4 on the MF800 MiFi Be Updated?

*Web-research findings (2026-11-30). Read-only research — no hardware, ADB, or network changes were performed.*

## Verdict

**No — the stock Android 4.4.4 (KitKat) on this MF800 MiFi cannot realistically be updated to a newer version of Android.**

- **KitKat 4.4.4 (`msm8916_32_512`, Linux 3.10.28) is the end of the Android line** for this hardware. White-label Shenzhen vendors never shipped Android 5/6/7+ upgrades for `MF800-V2.4`, and **zero community projects (LineageOS, AOSP, or XDA custom ROMs)** build newer Android for these headless 512 MB / 4 GB MSM8916 MiFi dongles.
- **The real OS upgrade path is replacing Android entirely with mainline Linux** — specifically **Debian (`OpenStick-Builder`)**, **OpenWrt (`msm8916-openwrt`)**, or **postmarketOS (`zhihe-generic`)**, booted via `lk2nd` on a modern 64-bit (`aarch64`) Linux 6.x kernel.
- **Crucial caveat for *this specific unit*:** Our device is an **LED-only MF800-2** (`msm8916_32_512`, board `ALK`, firmware `MF800-V2.4`, 376.7 MiB usable RAM, 3.61 GiB eMMC, 32-bit `armv7l` stock boot chain — see [device.md](device.md)). Existing MF800 Linux targets (`fy-mf800` in OpenStick-Builder and `mf800b` in `akbar-npj/msm8916-openwrt`) were built and validated primarily on the **MF800B / MF800B-E / HM-MIFIB LCD** variant (128×128 SPI LCD + battery), not confirmed against an LED-only `ALK` PCB.
- **Practical recommendation:** Since this unit already has a verified, reversible custom web UI deployed on `/data` with zero flashing risk ([SESSION-SUMMARY.md](../SESSION-SUMMARY.md)), **staying on rooted stock Android 4.4.4 + `newui` is the safest daily-driver hotspot configuration**. Replacing Android with Linux is only worthwhile if you specifically want a modern Linux/OpenWrt router or pocket server (WireGuard/Tailscale, modern WPA3/TLS, SSH, Debian/opkg packages) and are willing to perform a verified full EDL backup and open the case to confirm the exact PCB revision first.

---

## 1. Why Newer Android Doesn't Exist Here (Phones vs. Headless MiFi Dongles)

Searching the web for *"Qualcomm MSM8916 Android update"* or *"MSM8916 LineageOS"* yields abundant results — almost all of which are for **smartphones, tablets, or reference dev boards**, not MiFi dongles. Distinguishing those two ecosystems is essential:

| Dimension | MSM8916 Smartphones / Dev Boards | MSM8916 Headless MiFi / USB Dongles (MF800, UZ801, UFI001C, UF896) |
| --- | --- | --- |
| **Examples** | Moto G 3rd Gen / G4 Play, Xiaomi Redmi 2, Samsung Galaxy J5 / A3 / A5 / Tab A, BQ Aquaris X5, YU Yureka, 96Boards DragonBoard 410c ([LineageOS Devices][los], [msm8916-mainline][mainline-org]). | UZ801 (v3.0/v3.2), UFI001C / UFI003, UF896, HM-MIFIB, MF800 / MF800B-E, SP970 ([OpenStick Identification][openstick-id], [openstick.de][osde-guide]). |
| **RAM / Flash** | Typically 1–2 GB RAM, 8–16 GB eMMC. | Typically **512 MB RAM (~377–384 MiB usable)** and **4 GB eMMC (~3.6 GiB user area)** ([device.md](device.md), [OpenWrt UF896 thread][ow-forum]). |
| **Vendor Android BSP** | Many shipped with or received official Android 5.1 / 6.0 BSPs (64-bit or 32-bit) and open kernel source drops. | Stripped-down headless **Android 4.4.4 KitKat** (`userdebug`, kernel 3.10.28, `msm8916_32_512`) bundled with a Jetty/HiMI web server (`192.168.100.1`) and proprietary RIL — no kernel source, no vendor updates ([device.md](device.md), [XDA MSM8916 thread][xda-4402631], [MF800 research][mf800-res]). |
| **Newer Android / LineageOS** | Historically received official & unofficial **LineageOS** (Android 6–11+, though most official builds are now discontinued due to age) ([LineageOS Devices][los]). | **None.** Zero LineageOS, AOSP 5/6/7+, or Android Go ports exist for these dongles ([OpenStick][openstick], [XDA MSM8916 thread][xda-4402631]). |
| **Mainline Linux (`msm8916-mainline`)** | Dozens of phones & tablets supported with DSI display, audio, sensors, and mobile UIs ([msm8916-mainline][mainline-org]). | A **small subset** of dongle boards have upstream Linux DTS (`thwc-uf896`, `thwc-ufi001c`, `yiming-uz801v3`), plus downstream OpenStick/OpenWrt DTS for `fy-mf800` / `mf800b` ([OpenStick-Builder][os-builder], [akbar-npj OpenWrt][ow-akbar]). |

### Why nobody ported Android 5/6/7+ to these MiFis

1. **RAM and storage ceiling:** Newer Android (5.0 ART runtime, 6.0+ SELinux/Bionic changes, 7.0+ Treble/HAL layers) is far heavier than Dalvik-based KitKat 4.4.4. Fitting modern Android into **376.7 MiB usable RAM** and an **800 MiB `/system` partition** (3.61 GiB total eMMC) is impractical, especially when the device has no screen and only exists to run `hostapd`, `dnsmasq`, a modem daemon, and a small web UI ([device.md](device.md)).
2. **Closed 3.10.28 kernel & KitKat binary blobs:** The stock radio/RIL stack (`MD8610 1935 14W23`, `MF800_V01R01B03`), `modem_at`, and `com.mifiservice.hello` Jetty app are compiled against KitKat's 32-bit Bionic/RIL ABI and proprietary Qualcomm blobs with no vendor source release ([device.md](device.md), [mf800-modem-research][mf800-res]).
3. **Zero motivation once mainline Linux works:** Because Qualcomm's MSM8916 SoC has unusually mature mainline Linux support (via `msm8916-mainline`, `wcn36xx` Wi-Fi, `qcom_q6v5_mss` modem remoteproc, and `ModemManager`), every developer who wanted a modern OS on these sticks went straight to **Debian, postmarketOS, or OpenWrt** rather than porting Android 5/6/7 to a headless modem ([OpenStick][openstick], [openstick.de][osde-saga], [akbar-npj OpenWrt][ow-akbar]).

*(Note: Some retail listings and community summaries mention other white-label MSM8916 dongles shipping from the factory with Android 5.1 or 6.0 builds, or 4.3 builds on older units. Those are factory-bundled images for different boards, not upgrade paths for an Android 4.4.4 `MF800-V2.4` unit, and flashing foreign stock Android images risks bricking or losing radio calibration ([Mio-sha512 stock dumps][stock-dumps], [OpenStick Identification][openstick-id]).)*

---

## 2. Projects Overview: What Actually Runs on This MiFi Family

| Project | What it targets | Works on THIS MiFi family? | Maturity | Primary Link |
| --- | --- | --- | --- | --- |
| **LineageOS / Newer AOSP (Android 5/6/7+)** | MSM8916 smartphones & tablets (Moto G, Redmi 2, Galaxy J5/A3/A5, etc.). | **No.** Zero builds or device trees for UZ801, UFI001C, UF896, or MF800 dongles. | N/A for dongles (legacy/discontinued on most MSM8916 phones) | [wiki.lineageos.org/devices][los] |
| **`msm8916-mainline` (`lk2nd`, `qhypstub`, Linux DTS)** | Shared foundation for MSM8916 phones, DragonBoard 410c, and select LTE dongles. | **Partially (foundation layer).** `lk2nd` boots these sticks; upstream Linux includes DTS for `thwc-uf896`, `thwc-ufi001c`, and `yiming-uz801v3`. No upstream DTS for LED-only `MF800-2` (`ALK`). `qhypstub` bridges 32-bit stock `hyp` → 64-bit EL2. | High (actively maintained core infrastructure) | [github.com/msm8916-mainline/lk2nd][lk2nd] · [qhypstub][qhypstub] |
| **OpenStick (`OpenStick/OpenStick`)** | Original HandsomeYingyan project putting Debian Linux on MSM8916 LTE sticks (UFI001B/C, UZ801, etc.). | **Yes for family; board-dependent.** Proved Debian + LTE + Wi-Fi AP on UZ801/UFI sticks when preserving stock modem/WLAN blobs; some boards suffer SIM-switching GPIO issues. | Legacy / foundational (largely superseded by newer builders) | [github.com/OpenStick/OpenStick][openstick] |
| **OpenStick-Builder (`kinsamanka/OpenStick-Builder`) + `openstick.de`** | Modern Debian/Alpine image builder + `lk2nd` for `yiming-uz801v3`, `thwc-uf896`, `thwc-ufi001c`, and **`fy-mf800`**. | **Closest Debian match (`fy-mf800`), with caveat.** `fy-mf800` + `openstick.de` explicitly support **MF800B-E / HM-MIFIB LCD** (including PM8916 battery gauge & charging via `extcon`, LTE, Wi-Fi, GC9107 LCD). **Unverified on LED-only `MF800-2` (`ALK`).** | High for listed boards; experimental/unverified on LED-only `ALK` | [github.com/kinsamanka/OpenStick-Builder][os-builder] · [openstick.de/saga-en.html][osde-saga] |
| **OpenStick Installer (`Basistiy/openstick-installer`)** | Automated EDL backup & flashing scripts for UZ801, UFI001C, HM-MIFIB/MF800, HMUF02/UF05. | **Yes for family (`HM-MIFIB`/`MF800`), board-dependent.** Automates calibration inventory (`modem`, `fsg`, `persist`, etc.), but targets the battery/LCD `HM-MIFIB` board layout. | Medium (useful reference for partition backup & install flow) | [github.com/Basistiy/openstick-installer][os-installer] |
| **postmarketOS (`zhihe-generic`, formerly `generic-zhihe`)** | Alpine-based mainline Linux package for Zhihe-series MSM8916 LTE dongles. | **Yes for USB stick siblings; not specifically MF800-2.** Has kernel subpackages for `uf896`, `ufi001c`, and `uz801` + `nonfree-firmware` for Wi-Fi/modem. No MF800 LED or battery/charger validation in the upstream port. | Medium–High on UZ801/UFI001C/UF896; unverified on MF800-2 | [pkgs.postmarketos.org `device-generic-zhihe`][pmos-pkg] · [pmaports MR !3988][pmos-mr] |
| **OpenWrt (`akbar-npj/msm8916-openwrt`)** | Community OpenWrt port for MSM8916/MSM8939 dongles & MiFis on Linux 6.12. | **Closest router-OS match (`mf800b`), with caveat.** Explicitly includes **`mf800b`**, `uz801v3`, and `mifib-v12` targets, ModemManager, WCN36xx WPA3 Wi-Fi, persistent EXT4 overlay, EDL/fastboot recovery scripts. Built around `mf800b`, not verified on LED-only `ALK`. | Active community port (not in upstream `openwrt/openwrt`) | [github.com/akbar-npj/msm8916-openwrt][ow-akbar] |
| **OpenWrt (`hkfuertes/msm8916-openwrt`) & `HandsomeMod`** | Community OpenWrt snapshots for MSM8916 4G sticks (`uz801`, `uf02`, UFI variants). | **Sibling boards only.** Supports cellular data via ModemManager, Wi-Fi, WireGuard/TUN, and Tailscale; LuCI modem traffic counter has a documented limitation; no verified MF800-2 battery/charger target. | Medium (active on UZ801/UF02; not upstream OpenWrt) | [github.com/hkfuertes/msm8916-openwrt][ow-hk] · [github.com/HandsomeMod/HandsomeMod][handsome] |
| **ImmortalWrt (`Primeunix/immortalwrt` & upstream Discussion #1927)** | ImmortalWrt fork targeting `UFI003 MB V02`; upstream discussion tracks adding `target/linux/msm89xx`. | **Sibling board only; no `fy-mf800` target.** Confirmed boot, USB networking, LuCI, and Wi-Fi on UFI003; SIM/mobile data unverified in the build report; LED patch pending validation. Upstream ImmortalWrt has not merged `msm89xx`. | Early / board-specific | [github.com/Primeunix/immortalwrt][imm-prime] · [immortalwrt Discussion #1927][imm-disc] |

---

## 3. Deep Dive by Project & XDA Findings

### 3.1 `msm8916-mainline` (`lk2nd`, `qhypstub`, Mainline Linux)
- **`lk2nd`** ([github.com/msm8916-mainline/lk2nd][lk2nd]) is a Little Kernel secondary bootloader that sits on top of (or alongside `lk1st` in place of) the stock Qualcomm `aboot`. It exposes standard `fastboot` and parses `/boot/extlinux/extlinux.conf` so standard Linux kernels and DTBs can boot cleanly on MSM8916 hardware.
- **Mainline Linux DTS:** Upstream Linux merged Device Tree files for three dongle variants — `msm8916-thwc-uf896.dts`, `msm8916-thwc-ufi001c.dts`, and `msm8916-yiming-uz801v3.dts` — sharing the common `msm8916-ufi.dtsi` base. The `fy-mf800` / `mf800b` device trees remain downstream in `OpenStick-Builder`, `openstick.de`, and `akbar-npj/msm8916-openwrt` ([OpenStick-Builder][os-builder], [akbar-npj OpenWrt][ow-akbar]).
- **32-bit stock vs. 64-bit mainline (`qhypstub`):** Our MF800 boots a 32-bit (`armv7l`) Android 4.4.4 kernel (`msm8916_32_512`) ([device.md](device.md)). On 32-bit-booting MSM8916 dongles, stock `hyp` / `tz` / `sbl1` firmware can block 64-bit (`aarch64`) Linux kernels or EL2/KVM execution; community guides (such as the UZ801 V3.2 postmarketOS install) replace `hyp` with [`msm8916-mainline/qhypstub`][qhypstub] and sometimes substitute 64-bit-capable `sbl1`/`tz` components derived from DragonBoard 410c ([UZ801 V3.2 pmOS writeup][pmos-uz801]). Modifying `sbl1`/`tz`/`hyp` is revision-sensitive and significantly raises hard-brick risk if done without a verified EDL backup.

### 3.2 OpenStick & `kinsamanka/OpenStick-Builder` + `openstick.de`
- **Original OpenStick** ([github.com/OpenStick/OpenStick][openstick]) pioneered turning $10–$15 MSM8916 USB sticks into Debian ARM64 servers. Owner reports confirm that LTE data and Wi-Fi AP mode work under Debian **only when the unit's original proprietary modem files (`modem.*`, `mba.mbn`, `mcfg_sw.mbn`) and stock WLAN NV calibration file are copied into `/lib/firmware`** ([OpenStick Issue #46][os-issue46]). Some dongle variants with internal eSIM/multi-SIM GPIO switching lose modem support unless the SIM switch GPIO is handled in the device tree.
- **`kinsamanka/OpenStick-Builder`** ([github.com/kinsamanka/OpenStick-Builder][os-builder]) builds Debian/Alpine images and explicitly includes **`fy-mf800`** alongside `yiming-uz801v3`, `thwc-uf896`, and `thwc-ufi001c`, selectable via `/boot/extlinux/extlinux.conf`. It merged MF800-specific charging patches (`feat/add-charging-to-mf800`) and partition-layout tweaks (such as omitting CDT handling on certain MF800 layouts).
- **`openstick.de` MF800B-E documentation** ([guide-en.html][osde-guide], [saga-en.html][osde-saga]) documents getting **LTE, Wi-Fi, 128×128 GC9107 SPI LCD, battery monitoring (`pm8916-bms-vm`), and battery charging (`pm8916-lbc`)** working on an **MF800B-E LCD** by wiring `extcon` bindings so USB state detection does not conflict with the charger and USB gadget networking. **Gap for our unit:** that work targets the LCD-equipped `MF800B-E` / `HM-MIFIB` board; our **LED-only `MF800-2` (`ALK`)** may have different GPIO LED wiring, PMIC/charger circuitry, or thermistors.

### 3.3 postmarketOS (`zhihe-generic`, formerly `generic-zhihe`)
- Packaged in postmarketOS under `device-generic-zhihe` (subsequently renamed `zhihe-generic`), originally submitted in [`pmaports` MR !3988][pmos-mr] ([package listing][pmos-pkg]).
- Provides `aarch64` kernel subpackages targeting **UF896**, **UFI001C**, and **UZ801**, plus a `nonfree-firmware` subpackage bundling Wi-Fi/BT/modem loaders.
- **Status:** SSH over USB, mainline kernel, GPS, and LTE registration work on supported stick variants once stock firmware blobs are supplied; the original MR explicitly left full modem coverage incompletely tested, and Wi-Fi reliability depends on exact PCB revision and firmware blobs ([pmaports MR !3988][pmos-mr]). There is **no MF800-2 LED mapping or battery-charging validation** in upstream postmarketOS.

### 3.4 OpenWrt & ImmortalWrt (`msm89xx` / `msm8916`)
- Neither upstream `openwrt/openwrt` nor upstream `immortalwrt/immortalwrt` has merged an official `msm89xx` target (tracked as an open request in [ImmortalWrt Discussion #1927][imm-disc] and the long-running [OpenWrt UF896 forum thread][ow-forum]). All builds live in community forks:
  - **[`akbar-npj/msm8916-openwrt`][ow-akbar]**: Currently the most active OpenWrt fork for these boards — runs mainline Linux 6.12, ModemManager, WCN36xx Wi-Fi with WPA3-SAE, persistent EXT4 overlay on eMMC, failsafe USB rescue shell, and automated EDL/migration scripts. Explicitly includes **`mf800b`**, `uz801v3`, and `mifib-v12` profiles.
  - **[`hkfuertes/msm8916-openwrt`][ow-hk]**: Targets `yiming-uz801v3` and `generic-uf02` with cellular data, Wi-Fi, WireGuard/TUN, and Tailscale support (documents a LuCI modem traffic-counter limitation and script-driven LEDs; installer can rewrite GPT over EDL). No dedicated `fy-mf800` battery/charger target.
  - **[`HandsomeMod/HandsomeMod`][handsome]**: Early community OpenWrt/Debian port for MSM8916 sticks; target list focuses on USB sticks rather than LED-only MF800-2.
  - **[`Primeunix/immortalwrt`][imm-prime]**: Built specifically for `UFI003 MB V02` (confirmed boot, USB networking, LuCI, and Wi-Fi; SIM/mobile data unverified and activity LED patch awaiting validation). No `fy-mf800` target.

### 3.5 XDA Developers Findings (MF800 / UZ801 / MSM8916)
Searching XDA Developers confirms the exact same conclusion — **zero newer-Android ROMs exist**, and all threads focus on stock 4.4.4 inspection, rooting, EDL backup/unbricking, or replacing Android with Debian/OpenStick:
- **[Qualcomm MSM 8916 LTE/4G USB Modem (Chinese Firmware) — Thread 4402631][xda-4402631]** and **[Thread 4406213][xda-4406213]**: The main XDA threads on generic Chinese MSM8916 4G dongles (UZ801, UFI001C, MF800, UF896). Discuss stock Android 4.4.4 firmware versions (e.g., V2.3.x), local web admin panels (`192.168.100.1`), complete stock Android 4.4.4 EDL backup/restore dumps, and flashing OpenStick/Debian — **no Android 5/6/7+ port**.
- **XDA *"MF800B - Android 4G Modem - info and root"***: Documents the stripped-down Android 4.4.4 / HiMI firmware on the 120×120 LCD MF800B; users struggled for permanent root and resorted to temporary Dirty COW exploits (whereas our `MF800-V2.4` already exposes clean permanent root ADB via the vendor's `/usbdebug.html` `funcNo:2001` toggle — [NOTES.md](../NOTES.md), [EFF Rayhunter UZ801][rayhunter-uz801]).
- **[How to break the boot sequence of UZ801 LTE Modem Dongle after corrupting boot partition — Thread 4720976][xda-4720976]**: Highlights the real-world bricking hazard when flashing mismatched boot partitions/DTBs on these sticks, requiring forced EDL (test-point shorting) or UART recovery to restore raw partitions.

---

## 4. What Breaks & Risks Specific to This MF800-2

Even on supported boards, migrating from stock Android 4.4.4 to Linux (`OpenStick-Builder` Debian or `akbar-npj/msm8916-openwrt`) carries concrete hardware risks that are amplified on an **unverified LED-only `ALK` PCB**:

1. **Modem calibration & IMEI loss (IRREVERSIBLE without backup):** Partitions `modemst1`, `modemst2`, `fsg`, `fsc`, `persist`, and `sec` hold unique factory RF calibration and IMEI data ([device.md](device.md), [OpenStick-Builder][os-builder], [openstick-installer][os-installer]). Overwriting or repartitioning eMMC without a verified dump permanently breaks cellular connectivity.
2. **Modem firmware & carrier profiles:** Mainline Linux needs the proprietary DSP/baseband blobs (`modem.*`, `mba.mbn`, `mcfg_sw.mbn`) extracted from this device's stock `modem` partition (`p1`, 64 MiB) placed in `/lib/firmware` ([OpenStick Issue #46][os-issue46]). On top of that, hardware RF limits still apply (this unit's NV 6828 enables B1/3/5/7/8/20/38/40/41 — replacing Android with Linux cannot add US LTE bands; see [research.md](research.md)).
3. **Wi-Fi (`wcn36xx`) calibration:** Qualcomm WCN3620 Wi-Fi needs the stock `WCNSS_qcom_wlan_nv.bin` / calibration data from stock firmware/persist; wrong or missing NV files cause broken AP mode, bad TX power, or missing MAC addresses ([OpenStick Issue #46][os-issue46]).
4. **Battery charging, fuel gauge, and thermals (HIGH RISK on battery MiFis):** Unlike USB-only sticks (UZ801/UFI001C), this MF800-2 contains a Li-ion battery. Under Linux, battery gauge (`pm8916-bms-vm`) and linear battery charger (`pm8916-lbc`) behavior depend on exact PMIC/extcon/thermistor device-tree wiring ([openstick.de saga][osde-saga]). Running an `MF800B-E` LCD DTB on an unverified LED-only `ALK` PCB risks **non-working charging, inaccurate battery %, or unsafe charge termination / thermal throttling**.
5. **LEDs and buttons:** Front-panel LED GPIOs differ across every PCB revision; using a wrong DTB commonly leaves LEDs dead or inverted ([OpenStick Issue #46][os-issue46], [Primeunix ImmortalWrt][imm-prime]).
6. **32-bit stock boot chain → 64-bit Linux & GPT rewrites:** Some OpenWrt/OpenStick installers rewrite the eMMC GPT and replace `aboot` with `lk2nd` (and on 32-bit-booting boards, `hyp`/`sbl1`/`tz` with `qhypstub`/64-bit blobs) ([UZ801 V3.2 pmOS writeup][pmos-uz801], [hkfuertes OpenWrt][ow-hk]). A wrong `sbl1` or corrupted GPT can hard-brick the device so that only PCB test-point EDL recovery works — and **no verified test-point diagram exists for this LED-only MF800-2 PCB** ([research.md](research.md)).

---

## 5. Safe Backup-First & Flashing Procedure (If You Ever Choose Linux)

This unit starts from an unusually favorable baseline compared to most generic sticks:
- **Root ADB (`uid=0`)** works cleanly via the vendor toggle (`POST /ajax {"funcNo":2001}` from `usbdebug.html`) ([NOTES.md](../NOTES.md)).
- **Stock web UI backup** is already saved on the host (`webui-backup/jetty-full-20261130-1308/`) ([SESSION-SUMMARY.md](../SESSION-SUMMARY.md)).
- **Recovery-friendly 28-partition layout:** Stock eMMC includes backup copies of every early boot partition (`sbl1bak`, `abootbak`, `rpmbak`, `tzbak`, `hypbak`) alongside `modem`, `modemst1`, `modemst2`, `fsg`, `fsc`, `persist`, and `sec` ([device.md](device.md)).

### Required Steps (Do Not Skip Any Step Before Writing Flash)

1. **Positive PCB identification first (non-destructive hardware check):**
   - Do **not** assume the plastic shell label (`MF800-2`) matches `fy-mf800` / `mf800b`. Open the enclosure and photograph the exact PCB silkscreen (board code, revision, PMIC, Wi-Fi chip, and any labeled `EDL`/`GND`/`USB D+` test points) and compare against [openstick.org device identification][openstick-id], [PTHyperdrive/MF800-H907Pro][mf800-hw], and [akbar-npj/msm8916-openwrt][ow-akbar] / [kinsamanka/OpenStick-Builder][os-builder].
2. **Pre-flash extraction over root ADB (while Android still boots):**
   - Save `getprop`, `/proc/partitions`, `/dev/block/bootdevice/by-name`, stock `/firmware` (modem DSP + `mcfg_sw.mbn`), and stock `/persist` / WLAN NV calibration (`WCNSS_qcom_wlan_nv.bin`). Avoid reading `/dev/smdcntl*` rmnet control ports (known to soft-hang this unit until power-cycled; see [NOTES.md](../NOTES.md)).
3. **Enter Qualcomm EDL mode (`05c6:9008`) without guessing pads:**
   - First test software entry via root ADB (`adb reboot edl`) on a direct USB cable with stable power ([bkerler/edl][edl], [u0d7i/uz801][u0d7i]). Only use physical test points if positively documented for this exact PCB.
4. **Take and verify a full eMMC backup with `bkerler/edl`:**
   - Using a compatible MSM8916 eMMC Firehose programmer in an empty private host directory ([bkerler/edl][edl], [UZ801 V3.2 backup log][uz801-v32]):
     ```bash
     edl printgpt
     edl rf stock-mf800-userarea.bin
     edl rl stock-mf800-parts --genxml
     ```
   - **Verify before any write:** Confirm `stock-mf800-userarea.bin` equals `sector_count × sector_size` (~3,875,536,896 bytes), verify all 28 partitions match [device.md](device.md), run a **second raw read** and compare SHA-256 hashes, and archive the backup + matching Firehose programmer in two places. Specifically confirm intact copies of `modem`, `modemst1`, `modemst2`, `fsg`, `fsc`, `persist`, `sec`, `sbl1`/`sbl1bak`, `aboot`/`abootbak`, `rpm`/`rpmbak`, `tz`/`tzbak`, `hyp`/`hypbak`, and GPTs ([research.md](research.md)).
5. **Select the matching target & flash cleanly:**
   - **For a dedicated 4G/Wi-Fi travel router:** Evaluate [`akbar-npj/msm8916-openwrt`][ow-akbar] (`mf800b` profile — Linux 6.12, LuCI, ModemManager, WPA3).
   - **For a general-purpose Debian pocket server:** Evaluate [`kinsamanka/OpenStick-Builder`][os-builder] (`fy-mf800` profile — Debian + `lk2nd` + PM8916 charging patches).
   - Follow **only** that project's exact `lk2nd` / `fastboot` / EDL procedure, **never erase or overwrite `modemst1`, `modemst2`, `fsg`, `fsc`, `persist`, or `sec`**, and check before flashing whether the target requires `qhypstub` or 64-bit `sbl1`/`tz` for a 32-bit stock `msm8916_32_512` board.
6. **Staged post-flash validation (before trusting it on battery):**
   - Verify USB gadget recovery (`usb0` SSH / `fastboot` via `lk2nd`) first → install stock modem/WLAN blobs into `/lib/firmware` → test Wi-Fi AP → test SIM/LTE registration & data → map LEDs → **closely monitor battery voltage, charge current, charge cutoff, and PCB temperature** before unattended battery use.
   - **Rollback:** Re-enter EDL (`05c6:9008`) and restore the verified `stock-mf800-userarea.bin` (or individual partitions via `rawprogram0.xml`) using the archived Firehose programmer.

---

## Sources

- [LineageOS Devices Wiki](https://wiki.lineageos.org/devices/) — LineageOS supported devices index (MSM8916 support is strictly phones/tablets; zero MiFi dongles)
- [msm8916-mainline Organization](https://github.com/msm8916-mainline) — `msm8916-mainline` GitHub organization (mainline kernel, phone/tablet ecosystem, bootloaders)
- [msm8916-mainline/lk2nd](https://github.com/msm8916-mainline/lk2nd) — `lk2nd` secondary bootloader for Qualcomm MSM8916 devices
- [msm8916-mainline/qhypstub](https://github.com/msm8916-mainline/qhypstub) — Open-source `hyp` firmware replacement enabling 64-bit EL2/mainline Linux on MSM8916
- [OpenStick/OpenStick](https://github.com/OpenStick/OpenStick) — Original OpenStick project (HandsomeYingyan) for MSM8916 4G LTE dongles
- [OpenStick Issue #46](https://github.com/OpenStick/OpenStick/issues/46) — Owner report restoring LTE & Wi-Fi AP under Debian with stock modem and WLAN NV files (plus LED caveats)
- [kinsamanka/OpenStick-Builder](https://github.com/kinsamanka/OpenStick-Builder) — Debian/Alpine OpenStick builder with `fy-mf800`, `yiming-uz801v3`, `thwc-uf896`, `thwc-ufi001c` targets and MF800 charging patches
- [Basistiy/openstick-installer](https://github.com/Basistiy/openstick-installer) — Automated OpenStick installer and calibration partition inventory (`UZ801`, `UFI001C`, `HM-MIFIB`/`MF800`)
- [openstick.org Device Identification](https://openstick.org/getting-started/device-identification/) — Community PCB identification guide for MSM8916 sticks vs. non-Qualcomm clones
- [openstick.de Guide](https://www.openstick.de/guide-en.html) — OpenStick flashing and MF800B-E recovery guide
- [openstick.de MF800B-E Saga](https://www.openstick.de/saga-en.html) — MF800B-E LCD Debian porting log (PM8916 BMS/LBC battery charging, `extcon`, GC9107 LCD, LTE, Wi-Fi)
- [postmarketOS `device-generic-zhihe` Package](https://pkgs.postmarketos.org/package/v25.06/postmarketos/aarch64/device-generic-zhihe) — postmarketOS `device-generic-zhihe` (renamed `zhihe-generic`) package and kernel subpackages
- [postmarketOS `pmaports` MR !3988](https://gitlab.com/postmarketOS/pmaports/-/merge_requests/3988) — Upstream postmarketOS merge request adding Zhihe-series LTE dongle support
- [UZ801 V3.2 postmarketOS Install Guide](https://ryjelsum.me/homelab/uz801-v3.2-postmarketos/) — UZ801 V3.2 postmarketOS installation guide (including early-boot 64-bit firmware replacement)
- [akbar-npj/msm8916-openwrt](https://github.com/akbar-npj/msm8916-openwrt) — Active OpenWrt port for MSM8916/MSM8939 (Linux 6.12, ModemManager, WPA3, `mf800b` / `uz801v3` / `mifib-v12` targets)
- [hkfuertes/msm8916-openwrt](https://github.com/hkfuertes/msm8916-openwrt) — OpenWrt builds for MSM8916 dongles (`uz801`, `uf02`, WireGuard/TUN, Tailscale, GPT/EDL install notes)
- [HandsomeMod/HandsomeMod](https://github.com/HandsomeMod/HandsomeMod) — HandsomeMod OpenWrt/Debian MSM8916 dongle port
- [Primeunix/immortalwrt](https://github.com/Primeunix/immortalwrt) — ImmortalWrt build report for `UFI003 MB V02`
- [ImmortalWrt Discussion #1927](https://github.com/immortalwrt/immortalwrt/discussions/1927) — Upstream ImmortalWrt discussion tracking `target/linux/msm89xx` support request
- [OpenWrt Forum UF896 / MSM8916 Thread](https://forum.openwrt.org/t/uf896-qualcomm-msm8916-lte-router-384mib-ram-2-4gib-flash-android-openwrt/131712) — OpenWrt forum tracking thread for MSM8916 4G LTE dongles/routers
- [PTHyperdrive/MF800-H907Pro](https://github.com/PTHyperdrive/MF800-H907Pro) — Hardware documentation for MF800/H907Pro/MF601 MSM8916 LCD hotspots
- [restuhaqza/mf800-modem-research](https://github.com/restuhaqza/mf800-modem-research) — Reverse-engineering and firmware architecture notes for MF800 (`msm8916_32_512`)
- [Mio-sha512/openstick-stuff Releases](https://github.com/Mio-sha512/openstick-stuff/releases) — Community stock eMMC firmware dump archive (including MF800 V3.0 / V4.1 references)
- [bkerler/edl](https://github.com/bkerler/edl) — Qualcomm Sahara/Firehose EDL backup and flashing tool
- [u0d7i/uz801](https://github.com/u0d7i/uz801) — UZ801 board photos, USB descriptors, and EDL Firehose session reference
- [iterminatorheart/UZ801-USB_MODEM](https://github.com/iterminatorheart/UZ801-USB_MODEM) — UZ801 V3.2 EDL backup comparison and bad-dump lessons
- [EFF Rayhunter UZ801 Docs](https://efforg.github.io/rayhunter/uz801.html) — EFF Rayhunter UZ801/MSM8916 USB-debug toggle documentation (`funcNo:2001`)
- [XDA Thread 4402631](https://xdaforums.com/t/qualcomm-msm-8916-lte-4g-usb-modem-chinese-firmware.4402631/) — XDA Developers main thread on Qualcomm MSM8916 Chinese-firmware 4G USB modems (stock 4.4.4, backups, OpenStick/Debian)
- [XDA Thread 4406213](https://xdaforums.com/t/qualcomm-msm-8916-lte-4g-usb-modem-chinese-firmware.4406213/) — XDA Developers thread on Qualcomm MSM8916 Chinese-firmware 4G modems (V2.3.x, web admin, modifications)
- [XDA Thread 4720976](https://xdaforums.com/t/how-to-break-the-boot-sequence-of-uz801-lte-modem-dongle-after-corrupting-boot-partition.4720976/) — XDA Developers thread on unbricking a UZ801 after corrupting the boot partition (EDL/test-point recovery)

[los]: https://wiki.lineageos.org/devices/
[mainline-org]: https://github.com/msm8916-mainline
[lk2nd]: https://github.com/msm8916-mainline/lk2nd
[qhypstub]: https://github.com/msm8916-mainline/qhypstub
[openstick]: https://github.com/OpenStick/OpenStick
[os-issue46]: https://github.com/OpenStick/OpenStick/issues/46
[os-builder]: https://github.com/kinsamanka/OpenStick-Builder
[os-installer]: https://github.com/Basistiy/openstick-installer
[openstick-id]: https://openstick.org/getting-started/device-identification/
[osde-guide]: https://www.openstick.de/guide-en.html
[osde-saga]: https://www.openstick.de/saga-en.html
[pmos-pkg]: https://pkgs.postmarketos.org/package/v25.06/postmarketos/aarch64/device-generic-zhihe
[pmos-mr]: https://gitlab.com/postmarketOS/pmaports/-/merge_requests/3988
[pmos-uz801]: https://ryjelsum.me/homelab/uz801-v3.2-postmarketos/
[ow-akbar]: https://github.com/akbar-npj/msm8916-openwrt
[ow-hk]: https://github.com/hkfuertes/msm8916-openwrt
[handsome]: https://github.com/HandsomeMod/HandsomeMod
[imm-prime]: https://github.com/Primeunix/immortalwrt
[imm-disc]: https://github.com/immortalwrt/immortalwrt/discussions/1927
[ow-forum]: https://forum.openwrt.org/t/uf896-qualcomm-msm8916-lte-router-384mib-ram-2-4gib-flash-android-openwrt/131712
[mf800-hw]: https://github.com/PTHyperdrive/MF800-H907Pro
[mf800-res]: https://github.com/restuhaqza/mf800-modem-research
[stock-dumps]: https://github.com/Mio-sha512/openstick-stuff/releases
[edl]: https://github.com/bkerler/edl
[u0d7i]: https://github.com/u0d7i/uz801
[uz801-v32]: https://github.com/iterminatorheart/UZ801-USB_MODEM
[rayhunter-uz801]: https://efforg.github.io/rayhunter/uz801.html
[xda-4402631]: https://xdaforums.com/t/qualcomm-msm-8916-lte-4g-usb-modem-chinese-firmware.4402631/
[xda-4406213]: https://xdaforums.com/t/qualcomm-msm-8916-lte-4g-usb-modem-chinese-firmware.4406213/
[xda-4720976]: https://xdaforums.com/t/how-to-break-the-boot-sequence-of-uz801-lte-modem-dongle-after-corrupting-boot-partition.4720976/
