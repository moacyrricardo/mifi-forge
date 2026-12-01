# MF800-2 LTE compatibility and owner customization

Research date 2026-11-30. **For dependable US LTE, use a hotspot accepted by the SIM’s US network and sold with that network’s bands.** If the faint B1/3/5 label is accurate, B5 is the only overlap among the eight US LTE bands examined below. The inexpensive test worth doing first is to put the working phone on LTE at the problem location, identify its serving network and band, and compare those with the hotspot. A local B5 cell leaves a real possibility of service on stock firmware. I found no demonstrated software conversion of this MF800-2 to the missing US bands. [Project observations][unit] · [MF800-2 seller specification][narrow] · [AT&T LTE network][att] · [T-Mobile network][tm] · [UZ801 owner’s band experiment][experiment]

## 1. Which MF800 is this?

The owner’s unit is an LED-only, battery-powered MF800-2 that works in Brazil. The hardware agent recorded Android USB strings in two configurations, first mass storage (`05c6:f000`, three empty LUNs) and later USB networking (`05c6:f00e`) serving a “4G Modem” web page. Its board revision, operating system, baseband version and radio band list are still unknown. The Qualcomm 8916 family is the leading hypothesis. The closest published match is an LED-only Eurasian MF800 advertised with a Qualcomm MDM8916, RTR4905 RF chip and B1/3/5/40. A listing for the exact retail name MF800-2 gives the same bands. If the sticker lists **FDD** bands only, a separate TDD B40 would reconcile those descriptions. [Device inventory][unit] · [Owner’s label notes][notes] · [Eurasian MF800 specification][eur] · [MF800-2 seller specification][narrow]

| Identification lead | What the source establishes |
| --- | --- |
| Shenzhen Danone MF800 | The OEM advertises an LED model with MDM8916, RTR4905 and a broader regional band list. This establishes a supplier of an MF800 design. The owner’s unit has no confirmed link to that supplier. Qualcomm describes the Snapdragon 410 as having an integrated LTE modem. The labels MSM8916 and MDM8916 in project literature do not establish that two separate processor packages are fitted. [Danone OEM specifications][oem] · [Qualcomm product brief][soc] |
| FY/FuYi MF800, Yiming UZ801 and THWC dongles | The Debian builder distinguishes `fy-mf800`, `yiming-uz801v3`, `thwc-uf896` and `thwc-ufi001c` device trees. The community installer also distinguishes the HM-MIFIB battery/LCD board. H807pro/JZ08C, M9S and A8-E are comparison leads. Even a Rayhunter maintainer found that a similar pocket router had a different PCB from the UZ801. [Builder board names][builder] · [Community PCB guide][boards] · [Owner and maintainer reports][m9s] |
| Other silicon under similar names | A seller identifies its white MF800 as ZTE ZX297520V3. The community has also identified ASR and other Qualcomm modem-only parts in similar enclosures. Neither a ZX297520V3 listing nor a Qualcomm USB vendor ID identifies the processor in this particular unit. An MSM8916 Linux image requires positive board identification. [MF800 seller specification][zx] · [Community PCB guide][boards] |
| Stock firmware | One Qualcomm MF800 owner identified Android 4.4.4, build Z85/N958St, firmware V3.3.3 and baseband `N958St_Z85_CN`. A UZ801 owner logged `UZ801_V3.0_21_V01R01B10`. A community archive lists stock eMMC images for MF800 V3.0 and V4.1. None has a verified board and partition layout match to this LED-only MF800-2. Its own factory image is the recovery reference. [MF800 owner inventory][z85] · [UZ801 modem log][idle] · [Stock image release listing][stock] |

**USB modes.** Read the active interface descriptors when available. Product IDs identify a USB configuration and can change while the physical device stays the same. [Qualcomm USB compositions][usbq] · [UZ801 enumeration log][usb]

| Mode | VID:PID and scope |
| --- | --- |
| Factory mass storage | **`05c6:f000` observed on this unit.** One mass-storage interface. No ADB, RNDIS or modem interface appeared in that configuration. The optical eject attempt left it unchanged. [Local inventory][unit] |
| Stock USB networking | **`05c6:f00e` observed on this unit.** At 11:17 local time the hardware agent recorded RNDIS and reached the web UI over USB. Neither ADB nor an AT port was exposed. The transition trigger is unknown. [Local inventory][unit] |
| Android composite | **`05c6:90b6`** appears on an FY_UZ801_V2.1 with RNDIS. Debug and diagnostic interfaces depend on the composition. **`05c6:9024`** is a documented Qualcomm RNDIS + ADB configuration. Neither product ID has been observed on this MF800-2. [Owner’s USB descriptors][usb] · [Android USB configuration source][usba] |
| Bootloader / fastboot | Separate from both ADB and emergency download. `18d1:d00d` is an example in an lk2nd report for another device. The MF800-2 bootloader ID is unknown. Identify fastboot by its protocol. [lk2nd project][lk] · [Example bootloader ID][fbid] |
| Qualcomm emergency download (EDL) | **`05c6:9008`** observed on a UZ801. The boot ROM speaks Sahara and a compatible Firehose programmer provides storage access. Seeing 9008 alone establishes neither a working programmer nor a readable backup. No EDL ID is established here for the ZXIC alternative. [UZ801 capture and programmer log][usb] · [EDL tool][edl] |

## 2. LTE bands and the US diagnosis

The label gives a tentative B1/3/5. Two exact-name MF800-2 listings give B1/3/5/40 and B1/3/5/7/8/20/38/40 respectively. EFF gives B1/3/5/8/20 as common on UZ801s. One FY_UZ801_3.2 owner’s modem reported B1/3/5/7/8/20/38/40/41, while another V3.2 owner reported B1/3/5/40 and an idle registration state. Advertised bands, modem-reported capabilities, the enabled band preference, and an observed two-way data session answer different questions. [Label notes][notes] · [Narrow MF800-2 listing][narrow] · [Broad MF800-2 listing][broad] · [EFF device notes][uz] · [V3.2 owner inventory][v32] · [V3.2 registration log][idle]

| US LTE bands | Why they matter at the destination | Overlap if B1/3/5 is correct |
| --- | --- | --- |
| B2 (PCS, 1900 MHz) | AT&T lists B2. A federal-site survey also measured LTE at 1900 MHz on Verizon and T-Mobile. Local deployments change. [AT&T][att] · [National Park Service field survey, figures 7–8][survey] | None |
| B4 / B66 (AWS, 1700 MHz up / 2100 MHz down) | AT&T and T-Mobile list AWS LTE. B1 and B4 can share downlink frequencies, but B1 transmits at 1920–1980 MHz and B4 at 1710–1755 MHz. [AT&T][att] · [T-Mobile][tm] · [3GPP LTE radio specification, section 5.5][lte] | None |
| **B5 (850 MHz)** | **The one plausible overlap.** AT&T and T-Mobile both list LTE B5. The federal survey measured Verizon LTE at 850 MHz and AT&T **5G** at 850 MHz at one site. The claim that only Verizon can overlap is too narrow. Confirm **LTE B5** on the SIM’s actual host network at the test location. [AT&T][att] · [T-Mobile][tm] · [Field measurements][survey] | **Yes, if deployed and the hotspot can register** |
| B12 / B13 / B14 (different 700 MHz allocations) | AT&T and T-Mobile list B12. Verizon publishes a B13 network access specification. FirstNet uses B14 with AT&T. A “700 MHz” capability on another band does not establish any of these. [AT&T][att] · [T-Mobile][tm] · [Verizon B13 requirement][vzw] · [FirstNet B14 deployment][firstnet] · [3GPP][lte] | None |
| B71 (600 MHz) | T-Mobile lists B71 for extended-range LTE, separately from 5G n71. [T-Mobile][tm] | None |

### What a band change can accomplish

- **A profile can change what the modem attempts.** QPST handles Qualcomm provisioning data such as a QCN backup. QXDM exposes diagnostic logs and events. EfsTools can inspect EFS and extract the contents of `mcfg_sw.mbn`. QCSuper captures radio diagnostic traffic. A carrier MCFG, an NV band preference and a baseband firmware image are different artifacts. A file called `modem.mbn` from another region needs an exact board and firmware match before its meaning or compatibility can be assumed. [Qualcomm diagnostic tools][qxdm] · [EfsTools][efs] · [QCSuper][qcs] · [UZ801 stock-file experience][stockradio]
- **Owners have changed the reported bands.** In May 2026, r1bnc reported adding bands on a UZ801 with a method developed for a UF02. The same owner reported missing calibration data and uncertainty about antenna support. Another guide claims B7/20/28 and B38/40/41 additions, but its active-channel example shows B1, already a factory band. Neither supplies a before/after data session on a newly added US band on an MF800-2. A stronger positive result is a UZ801 owner restoring working LTE under Debian with the unit’s stock modem files. That establishes the value of preserving the original firmware. [Owner’s dated report][experiment] · [Band guide, sections 1 and 8][mask] · [Owner’s working Debian LTE][stockradio]
- **The hardware sets a ceiling.** The RF path needs a transmitter power amplifier, the appropriate switch and filter paths, a duplexer for the paired FDD frequencies, and an antenna with usable performance there. A band mask cannot populate missing components or generate the unit’s transmit calibration. Without an RF schematic or component-level identification, the exact missing parts in this unit remain unknown. A changed capability list or a visible cell is weaker evidence than a confirmed serving band, successful registration, and sustained upload and download. [RF front-end design, figure 1][rf] · [Owner’s calibration caveat][experiment]
- **Decision for this unit.** Keep the working Brazilian radio configuration. If the US phone camps on B5 in LTE mode, check the hotspot’s SIM readiness, registration/reject reason, roaming permission, APN and hotspot eligibility with the SIM provider. An APN can affect the initial LTE data bearer and sometimes attach. It cannot make a missing RF band reachable. If only other bands can be established locally, or the provider rejects this hotspot, a US-band model accepted for that plan is the practical answer. A phone camping on B2 once does **not** rule out a co-located B5 cell. [Android serving-cell fields][cell] · [LTE attach and APN][attach] · [Carrier hotspot eligibility][byod] · [AT&T’s market variation][att]

## 3. Owner access, backup and recovery

EFF documents a firmware-dependent USB-debug backdoor on some UZ801 builds. One pocket-router owner got Rayhunter running manually while another saw installation fail at autostart. Those reports establish the existence of debug access on particular builds. They do not establish a working exploit for MF800-2. On a device that exposes the normal owner USB-debug control, authorize the connected computer there. In an already authorized ADB session, `adb shell id` distinguishes a normal shell from UID 0. On a debuggable build, `adb root` is Android’s supported request to restart the debug daemon as root. The local inventory records mass storage and RNDIS, with no ADB interface in either configuration. [EFF device notes][uz] · [Owner reports][m9s] · [Android ADB documentation][adb] · [AOSP root behavior][root] · [Local status][unit]

**Read-only Firehose backup plan for the hardware owner.** Use it only after identifying a Qualcomm eMMC board. Root ADB is useful for recording the stock version, baseband, partition labels, and modem/WLAN files before reboot. For a confirmed compatible board, a documented software reboot to EDL (for example, `adb reboot edl` on the cited UZ801) avoids opening the case. Some revisions also have a hardware recovery test point. Its location and the electrical connections are board-specific. I found no verified test-point diagram for this LED-only MF800-2. Guessing pads risks permanent electrical damage. [Board-specific recovery report][v32] · [MF800B-E recovery guide][recovery] · [Debian builder prerequisites][builder]

1. On a stable power supply and direct USB connection, enter the matched board’s documented EDL mode, verify `05c6:9008`, and use a trusted, compatible MSM8916 **eMMC** Firehose programmer. Record programmer identity, storage size/sector geometry and the GPT. Stop if the reported storage or partition layout disagrees with the unit’s inventory. [EDL read commands][edl] · [UZ801 programmer session][usb]
2. From a private, empty host directory, the bkerler read operations are `edl printgpt`, `edl rf stock-user-area.bin` and `edl rl stock-parts --genxml`. Keep **all** partitions, including userdata. The raw image captures the selected eMMC user area and its GPT. The individual files and XML simplify inspection and selective recovery. Inventory any separate eMMC boot areas before claiming full-chip coverage. A user-area read does not establish a backup of boot areas, secure RPMB or hardware fuses. [bkerler eMMC usage][edl] · [eMMC area definitions][areas] · [Owner backup comparison][v32]
3. Keep this unit’s `modem`, `modemst1`, `modemst2`, `fsg`, `fsc`, `persist` and `sec` where present, plus boot-chain partitions and both GPTs. Keep the proprietary modem DSP, carrier configuration and WLAN calibration files from stock. A QCN alone omits the OS and boot chain. Protect the archive as private device data. [Builder’s original partitions][builder] · [Owner’s modem and WLAN file list][stockradio] · [Installer’s calibration inventory][installer]
4. Before **any write**, compare the raw file’s byte count with sector count × sector size. Inspect both GPTs offline. Check partition offsets/sizes against the manifest and compare the radio partitions to their byte ranges in the raw image. Make a second raw read in the same offline EDL session and compare SHA-256 hashes. Save the hashes, read logs and matching programmer with a second copy. A missing partition, short image or unexplained mismatch means the backup is unverified. A successful read improves recovery prospects but cannot guarantee restoration. [Owner’s experience with bad dumps][v32] · [EDL image and partition formats][edl]

## 4. Custom operating systems

| Option and maturity | Modem and Wi-Fi | LEDs and battery | Installation decision |
| --- | --- | --- | --- |
| **OpenStick** — community board port and boot/kernel work, originally demonstrated with Debian | The project reports that SIM switching prevents modem support on some variants. The right board files and proprietary firmware matter for both LTE and Wi-Fi. | Device-tree dependent. A stick without a battery cannot validate a MiFi charger. | Match the exact PCB and storage layout before selecting an OpenStick target. [Original project][openstick] · [Board-specific builder][builder] |
| **Debian on OpenStick** — practical for a known board | On UZ801 V3.0 an owner got LTE with stock modem files and AP-mode Wi-Fi with the original WLAN NV file. | LEDs initially failed on that build. A separate **MF800B-E LCD** owner reports LTE, Wi-Fi and working battery monitoring/charging after kernel and device-tree changes. This LED-only board’s charger, gauge and thermal behavior remain unverified. | The builder supports `fy-mf800` as a distinct choice. Its install can replace the bootloader and partition layout. Preserve stock blobs and verify its default board selection. [UZ801 report][stockradio] · [Debian builder][builder] · [MF800B-E battery work][battery] |
| **postmarketOS** — packaged `generic-zhihe` port | Named kernel subpackages exist for UF896, UFI001C and UZ801, with optional nonfree firmware. The original porter reported visible peripherals working and explicitly left modem functionality incompletely tested. | No MF800-2 LED mapping or battery/charging validation in that port report. | Use the matching board package and its documented boot chain. An owner’s UZ801 V3.2 procedure replaced early boot firmware. That procedure is revision-specific and high risk. [Package list][pm] · [Port submission][port] · [V3.2 installation report][pminstall] |
| **OpenWrt / HandsomeMod, msm89xx** — community router builds | The hkfuertes build reports cellular data, Wi-Fi and WireGuard/TUN on its supported targets. It documents a LuCI modem traffic-counter limitation. | Its LEDs are script-controlled. Its target list does not establish charging support on MF800-2. | Use a build whose target and revision match. One installer writes a new GPT over EDL. A release bearing an OpenWrt version alone does not identify the board. [OpenWrt port][ow] · [HandsomeMod target list][handsome] |
| **ImmortalWrt-related UFI builds** — check the individual build report | The Primeunix UFI003 MB V02 maintainer confirmed boot, USB networking, LuCI and Wi-Fi. The modem enumerated. The cited build report leaves SIM/mobile data unverified. | The project documents an activity LED patch awaiting on-device validation for the new image. Battery support on MF800-2 is unknown. | Initial installation uses the project’s board-specific fastboot images. Its later ext4 sysupgrade path has separate validation limits. [Maintainer’s build and test record][imm] |

**Flash sequence after the verified backup.** Choose a board-specific release and verify its published checksum if available. Check the required loader, partition map and device tree against stock. Prefer a documented temporary boot where the existing bootloader and image support one. For a permanent installation, follow **only that board’s** EDL/fastboot sequence and retain its original radio partitions. **Destructive:** a GPT rewrite, bootloader replacement, userdata overwrite or full-image restore can erase the only working copy or leave the unit unbootable. Bring up USB recovery first, then verify Wi-Fi AP, SIM detection, LTE registration, two-way data, LEDs, battery gauge, charge termination and temperature before depending on the result as a pocket hotspot. If a supported restore is needed, use this unit’s verified image and the matching geometry. No reviewed installation procedure identifies this exact unit well enough to select a flash image today. [lk2nd boot support][lk] · [Builder’s flashing warning and layout][builder] · [OpenWrt installation][ow] · [MF800B-E charger experience][battery]

## 5. Other uses

- **Rayhunter on stock firmware.** It observes signaling involving its own modem for indications of a cell-site simulator. Treat alerts as leads for review. EFF lists FY UZ801 as functional for Asia/Europe and recommends Orbic RC400L for the Americas. One M9S owner reports success with a manual installation, with battery and display behavior untested. Check for a nonempty capture before relying on it. The US band limit restricts which cells this unit can observe. [Rayhunter][ray] · [EFF device matrix][matrix] · [M9S field report][m9s]
- **VPN or pocket Linux server.** A known-supported Linux build can run SSH and small services over local Wi-Fi even without US LTE. The OpenWrt port includes WireGuard/TUN and offers Tailscale integration. If TUN is unavailable, Tailscale documents a userspace proxy mode for compatible apps. Do not assume transparent routing for hotspot clients in that mode. Budget memory and storage against the measured board. [Debian builder][builder] · [OpenWrt features][ow] · [Tailscale userspace operation][ts]
- **SMS gateway.** ModemManager supports listing, creating and sending SMS when the modem and subscription support it. One MF800 owner built a working texting device. Validate receiving and sending separately with this SIM before building automation. [ModemManager SMS interface][mm] · [MF800 texting build][texting]
- **Hotspot settings.** Start with the stock hotspot’s Wi-Fi and administrator settings. On a supported router image, AP settings and local routing can be customized independently of LTE registration. IPv4 TTL limits packet forwarding hops. Adjusting it has no effect on radio band coverage or LTE attach. [Owner’s stock configuration notes][notes] · [OpenWrt port][ow] · [IETF IPv4 router specification][ttl] · [LTE attachment][attach]

## 6. Repositories and wikis worth keeping

- [OpenStick/OpenStick][openstick] — original MSM8916 project and revision-specific owner reports.
- [kinsamanka/OpenStick-Builder][builder] — Debian image builder, supported device trees and required stock partitions.
- [postmarketOS Zhihe port][port] — upstream maintainer’s account of the port and its initial test coverage.
- [hkfuertes/msm8916-openwrt][ow] — OpenWrt hardware support, install behavior and known limitations on named boards.
- [Primeunix/immortalwrt][imm] — UFI003 build history with explicit on-device verification status.
- [bkerler/edl][edl] — authoritative command reference for raw and per-partition reads.
- [u0d7i/uz801][usb] — photographed board, USB descriptors, programmer session and backup comparison.
- [EFF Rayhunter device wiki][matrix] — project support and geographic fit by device.

[unit]: device.md
[notes]: ../NOTES.md
[narrow]: https://www.tiendamia.cr/p/amz/b0bj5t3tlz/ashata-enrutador-de-punto-de-acceso-movil-4g-portatil-ultrafino
[att]: https://www.att.com/support/article-modal/wireless/KM1008740/
[tm]: https://www.t-mobile.com/support/coverage/t-mobile-network
[experiment]: https://untitaker.github.io/rayhunter-discussions-mirror/discussions/479.html
[eur]: https://www.tvcmall.com/details/mf800-4g-lte-portable-mobile-wifi-router-150mbps-sim-card-slot-extender-modem-dongle-eurasian-version-white-sku6128000037b.html
[oem]: https://www.dnxtrouter.cn/products/4G-MIFI/MF800-Lte-mifis-Cat4-OEM-4g-router-with-sim-card-pocket-router-2100-mah.html
[soc]: https://www.qualcomm.com/content/dam/qcomm-martech/dm-assets/documents/snapdragon_product_brief_410.pdf
[boards]: https://openstick.org/getting-started/device-identification/
[m9s]: https://github.com/EFForg/rayhunter/discussions/1001
[builder]: https://github.com/kinsamanka/OpenStick-Builder
[zx]: https://tovar.uz/product/96891
[z85]: https://github.com/restuhaqza/mf800-modem-research
[idle]: https://github.com/OpenStick/OpenStick/issues/97
[stock]: https://github.com/Mio-sha512/openstick-stuff/releases
[usbq]: https://docs.qualcomm.com/bundle/publicresource/topics/80-70022-8SC/usb.html
[usb]: https://github.com/u0d7i/uz801
[usba]: https://android.googlesource.com/device/google/redbull/%2B/db347b9afb048a856d228cd7b157d5462880b491/init.qcom.usb.rc
[lk]: https://github.com/msm8916-mainline/lk2nd
[fbid]: https://github.com/msm8916-mainline/lk2nd/issues/278
[edl]: https://github.com/bkerler/edl
[broad]: https://business.walmart.com/ip/Portable-Wifi-Supports-10-Users-Portable-Wifi-Device-High-Speed-For-Tablet/3034452302?classType=REGULAR
[uz]: https://efforg.github.io/rayhunter/uz801.html
[v32]: https://github.com/iterminatorheart/UZ801-USB_MODEM
[survey]: https://www.nps.gov/articles/000/upload/Appendix-A-Development-Concept-Plan_Final_2025_12_05-2.pdf
[lte]: https://www.etsi.org/deliver/etsi_ts/136100_136199/136101/17.18.00_60/ts_136101v171800p.pdf
[vzw]: https://opendevelopment.verizonwireless.com/open-access/article/OA-LTE-Req-Band13
[firstnet]: https://www.firstnet.gov/newsroom/press-releases/new-firstnet-cell-site-launches-hokah-support-first-responders
[qxdm]: https://www.qualcomm.com/content/dam/qcomm-martech/dm-assets/documents/80-n9471-1_d_qxdm_professional_tool_quick_start.pdf
[efs]: https://github.com/JohnBel/EfsTools
[qcs]: https://github.com/P1sec/QCSuper
[stockradio]: https://github.com/OpenStick/OpenStick/issues/46
[mask]: https://github.com/akbar-npj/msm8916-openwrt/blob/main/Docs/QUALCOMM_MSM8916_BASEBAND_BAND_UNLOCKING_GUIDE.md
[rf]: https://www.mediatek.com/hubfs/MediaTek%20Assets/Pdfs/White_Papers/LTE-RFFE-for-Mass-Market.pdf?hsLang=en
[cell]: https://developer.android.com/reference/android/telephony/CellIdentityLte
[attach]: https://modemmanager.org/docs/modemmanager/ip-connectivity-setup-in-lte-modems/
[byod]: https://www.verizon.com/plans/devices/hotspots/
[byodcheck]: https://www.verizon.com/support/bring-your-own-device-faqs/
[adb]: https://developer.android.com/tools/adb
[root]: https://android.googlesource.com/platform/packages/modules/adb/%2B/HEAD/docs/dev/root.md
[recovery]: https://www.openstick.de/guide-en.html
[areas]: https://github.com/bkerler/edl/blob/master/edlclient/Library/streaming_defs.py
[installer]: https://github.com/Basistiy/openstick-installer
[openstick]: https://github.com/OpenStick/OpenStick
[battery]: https://www.openstick.de/saga-en.html
[pm]: https://pkgs.postmarketos.org/package/v25.06/postmarketos/aarch64/device-generic-zhihe
[port]: https://gitlab.com/postmarketOS/pmaports/-/merge_requests/3988
[pminstall]: https://ryjelsum.me/homelab/uz801-v3.2-postmarketos/
[ow]: https://github.com/hkfuertes/msm8916-openwrt
[handsome]: https://github.com/HandsomeMod/HandsomeMod
[imm]: https://github.com/Primeunix/immortalwrt
[ray]: https://efforg.github.io/rayhunter/
[matrix]: https://efforg.github.io/rayhunter/supported-devices.html
[ts]: https://tailscale.com/docs/concepts/userspace-networking
[mm]: https://www.freedesktop.org/software/ModemManager/man/latest/mmcli.1.html
[texting]: https://bkovac.github.io/modem-thing/
[ttl]: https://www.rfc-editor.org/info/rfc1812/
[discussion]: https://github.com/EFForg/rayhunter/discussions/479

## What to actually try first

Assume the hardware owner already has authorized root ADB for this ranking. The local inventory has yet to establish that access. [Device inventory][unit]

1. **Compare the working phone and stock hotspot at the same US location.** With the same SIM, record the phone’s LTE serving operator, band and EARFCN (channel number), then the hotspot’s registration status and any reject reason. A phone on 5G or a different roaming partner is a poor comparison. Record any B5 LTE result. [Android cell fields][cell] · [Carrier frequency guidance][tm]
2. **Identify the stock board and radio without writes.** Record `ro.board.platform`, `ro.product.board`, build fingerprint, baseband version, partition labels, and any readable PCB code or regulatory ID. Compare those to the seller and builder records. Where modem diagnostics are already available, save supported bands, enabled bands, and the actual serving band separately. [Owner’s board properties][discussion] · [Builder board list][builder] · [ModemManager interface][mm]
3. **If B5 is available, test the stock setup.** Ask the SIM provider which US host network and hotspot plan it permits, and verify the device’s eligibility, roaming setting and APN. Test both upload and download. If the phone uses another band, seek independent evidence of local B5 before spending time on the hotspot. [Carrier hotspot plans][byod] · [LTE attach and APN][attach]
4. **Choose the US modem once the limiting factor is clear.** Match the destination carrier’s low-band coverage and capacity bands as well as its device acceptance rules. An accepted US-band hotspot is a higher-payoff purchase than a donor radio image. Keep this unit working in Brazil. [AT&T bands][att] · [T-Mobile bands][tm] · [Verizon B13 specification][vzw] · [Carrier compatibility check][byodcheck]
5. **For a separate customization project, make the verified stock backup, then try one reversible use.** An SMS test or a supported Rayhunter installation on stock can establish value before replacing Android. If zero captures or missing service persist, check radio compatibility before changing firmware. [EDL][edl] · [Rayhunter device matrix][matrix] · [MF800 texting project][texting]
6. **Reserve destructive work for an identified board with a recovery path.** If Linux itself is the goal, select the exact port after verifying the backup. A foreign QCN, modem image, GPT or bootloader can destroy calibration, data or bootability. There is no verified US-band payoff for taking that risk on this MF800-2. [Owner band report][experiment] · [Builder warning][builder] · [Board-specific calibration inventory][installer]
