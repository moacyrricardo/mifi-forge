# MF800 eSIM Investigation

**Date:** 2026-11-30  
**Scope:** Read-only live inspection (ADB + `/ajax`) and static analysis of `MifiService.apk` / modem firmware on this specific `MF800` (`msm8916_32_512`, firmware `MF800-V2.4`, Android 4.4.4 / API 19), combined with web research on MSM8916 MiFi hardware and community eSIM routes. Zero writes, zero NV modifications, zero calls to `funcNo 2003`, and `/dev/smdcntl*` was never opened.

---

## Verdict

1. **Does this MF800 hardware natively support GSMA eSIM (eUICC)? — NO.**
   - There is **no GSMA SGP.22 eUICC subsystem** in the OS, framework, RIL, or modem firmware.
   - Android 4.4.4 (API 19) predates native Android eSIM (`android.telephony.euicc.EuiccManager`, introduced in **Android 9 / API 28**), Open Mobile API (`android.se.omapi`, **Android 9 / API 28**), and even multi-SIM `SubscriptionManager` (`isub`, **Android 5.1 / API 22**). Neither `euicc`, `isub`, nor any SEEK-for-Android / OMAPI smartcard service exists on the device.
   - The Qualcomm RIL runs in **single-SIM single-standby** mode (`persist.radio.multisim.config=ssss`, `persist.radio.alk_msim=0`, `persist.radio.alk_sim_slot=1`), and the modem firmware (`/firmware/image/modem.b*`) contains no eUICC/LPA/SGP.22 strings.

2. **Is the commented-out `ESIM` option in the stock web UI (`funcNo 2002` / `2003`) real or vestigial? — It is a vestigial Chinese-OEM *internal IoT chip-SIM* slot switch, NOT real consumer eSIM.**
   - Static analysis of `dumps/apk/MifiService.apk` reveals that `funcNo 2002` does **not** query eUICC hardware at all — it merely returns the `SimSlot` integer cached in `/data/mificonfig.json` (currently `1`).
   - `funcNo 2003` (gated by hardcoded password `"admin8888"`) is real backend code inherited from a shared OEM firmware template (`WanDataController.setSimSlot`), which sends `AT+SLOT=1` or `AT+SLOT=2` via `/system/bin/modem_at` (`/dev/smd11`). The modem firmware even responds to `AT+SLOT?` with `+SLOT: 1` (observed in live `logcat`).
   - However, the vendor's own Chinese log strings inside `WanDataController` prove what slot 1 and slot 2 actually mean:
     - Slot 1 = **`外置卡 1`** ("external card 1" — the physical SIM tray).
     - Slot 2 = **`内置卡 2`** ("internal card 2" — the soldered MFF2 IoT chip-SIM / `贴片卡` that Chinese MiFi vendors mount on domestic "free-SIM / 免插卡" variants to lock buyers to a reseller QR-code data plan, which they routinely mislabel `"ESIM"` in English UI translations).
   - On this export/unlocked-tray MF800 unit, `persist.radio.alk_msim=0`, `persist.radio.alk_sim_slot=1`, and the vendor commented out `<div class="block" id="block2">` in `sim.html`. Even if unverified MFF2 pads exist on the PCB behind `AT+SLOT=2` (not physically inspected, and `funcNo 2003` was intentionally not called), slot 2 is **not** a user-provisionable GSMA consumer eSIM.

3. **Can you still use an eSIM carrier plan on this MF800? — YES, via a removable eUICC physical SIM adapter (e.g., 9eSIM, eSTK.me, JMP eSIM Adapter), provisioned on a PC or modern phone and inserted into the MF800's physical SIM slot.**
   - Because an eUICC adapter presents a standard ISO 7816-3 USIM interface once a profile is active, the MF800's modem sees it as an ordinary physical SIM — no hardware mod or Android 4.4 LPA required.
   - **Caveat:** An eSIM adapter does **not** bypass this unit's already-confirmed RF hardware band limitation (`B1/3/5/7/8/20/38/40/41`; see [findings/device.md](device.md) and [findings/research.md](research.md)). For most users, a normal physical SIM is simpler and cheaper; a removable eUICC adapter only pays off if your carrier is eSIM-only or you want to swap travel eSIM profiles without buying physical SIMs.

---

## 1. Live Device Evidence (Read-Only)

All commands below were executed read-only against the live `MF800` (`adb` root over USB `05c6:90b6`, plus HTTP `POST` to `http://192.168.100.1/ajax` over USB RNDIS) with no physical SIM inserted.

### 1.1 Android System Properties (`getprop` & `/system/build.prop`)

Command: `adb shell "getprop" | grep -iE 'sim|euicc|esim|multisim|dsds|subscription|uim|ruim|slot|card|telephony|ril|modem' | sort`

```text
[gsm.sim.state]: [ABSENT]
[gsm.version.ril-impl]: [Qualcomm RIL 1.0]
[init.svc.ril-daemon]: [running]
[keyguard.no_require_sim]: [true]
[persist.radio.alk_msim]: [0]
[persist.radio.alk_sim_slot]: [1]
[persist.radio.apm_sim_not_pwdn]: [1]
[persist.radio.multisim.config]: [ssss]
[persist.sys.ssr.restart_level]: [modem]
[rild.libargs]: [-d /dev/smd0]
[rild.libpath]: [/system/vendor/lib/libril-qc-qmi-1.so]
[ril.subscription.types]: [NV,RUIM]
[ro.ril.svdo]: [false]
[ro.ril.svlte1x]: [false]
[ro.telephony.call_ring.multiple]: [false]
[ro.telephony.default_cdma_sub]: [0]
[ro.telephony.default_network]: [10]
[telephony.lteOnCdmaDevice]: [1]
```

And from `/system/build.prop`:

```text
ro.product.board=ALK
rild.libpath=/system/vendor/lib/libril-qc-qmi-1.so
rild.libargs=-d /dev/smd0
ril.subscription.types=NV,RUIM
ro.telephony.default_network=10
telephony.lteOnCdmaDevice=1
persist.radio.multisim.config=ssss
persist.radio.alk_msim=0
persist.radio.alk_sim_slot=1
```

**Interpretation:**
- `persist.radio.multisim.config=ssss` configures Qualcomm RIL (`libril-qc-qmi-1.so`) for **Single-SIM, Single-Standby** (not `dsds`). Only `ril-daemon` (slot 0) is running.
- `persist.radio.alk_msim=0` and `persist.radio.alk_sim_slot=1` are board-specific (`ro.product.board=ALK`) vendor defaults pinning the board to single-SIM / slot 1.
- `ril.subscription.types=NV,RUIM` is a stock Qualcomm MSM8916 CDMA/LTE KitKat property (selecting between CDMA NV and RUIM subscriptions), unrelated to eSIM.
- Zero `euicc`, `esim`, `dsds`, or `omapi` properties exist.

### 1.2 Android Services, Features & Telephony Dumps (`dumpsys`, `service list`, `pm`)

Commands & raw output:

```text
$ adb shell "dumpsys euicc 2>&1"
Can't find service: euicc

$ adb shell "dumpsys isub 2>&1"
Can't find service: isub

$ adb shell "service list" | grep -iE 'euicc|isub|sim|phone|uim|telephony|icc|mifi'
3	phone: [com.android.internal.telephony.ITelephony]
4	isms: [com.android.internal.telephony.ISms]
5	iphonesubinfo: [com.android.internal.telephony.IPhoneSubInfo]
6	simphonebook: [com.android.internal.telephony.IIccPhoneBook]
15	uimode: [android.app.IUiModeManager]
64	telephony.registry: [com.android.internal.telephony.ITelephonyRegistry]

$ adb shell "pm list features" | grep -iE 'telephony|euicc|esim|omapi|se|sim|nfc|usb' | sort
feature:android.hardware.sensor.accelerometer
feature:android.hardware.sensor.compass
feature:android.hardware.telephony
feature:android.hardware.telephony.cdma
feature:android.hardware.telephony.gsm
feature:android.hardware.usb.accessory
feature:android.hardware.usb.host

$ adb shell "pm list packages" | grep -iE 'smartcard|omapi|seek|euicc|lpa|esim|vsim|softsim'
(none)

$ adb shell "dumpsys iphonesubinfo 2>&1"
Phone Subscriber Info:
  Phone Type = GSM
  Device ID = <redacted>
```

Excerpt from `adb shell "dumpsys telephony.registry 2>&1" | head -n 22`:

```text
last known state:
  mCallState=0
  mCallIncomingNumber=
  mServiceState=1 1 home null null null  Unknown Unknown CSS not supported -1 -1 RoamInd=-1 DefRoamInd=-1 EmergOnly=false
  mSignalStrength=SignalStrength: 99 0 -120 -160 -120 -1 -1 99 2147483647 2147483647 2147483647 2147483647 2147483647 gsm|lte
  mMessageWaiting=false
  mCallForwarding=false
  mDataActivity=0
  mDataConnectionState=-1
  mDataConnectionPossible=false
  mDataConnectionReason=roamingOff
  mDataConnectionApn=
  mDataConnectionLinkProperties=null
  mDataConnectionLinkCapabilities=null
  mCellLocation=Bundle[{baseStationLatitude=2147483647, baseStationLongitude=2147483647, systemId=-1, baseStationId=-1, networkId=-1}]
  mCellInfo=null
registrations: count=11
```

**Why this matters for Android 4.4.4 (API 19):**
- `EuiccManager` (`android.telephony.euicc`) and `SEService` / OMAPI (`android.se.omapi`) did not enter AOSP until **Android 9 (API 28)** ([Android Developers: EuiccManager](https://developer.android.com/reference/android/telephony/euicc/EuiccManager), [Android Developers: SEService](https://developer.android.com/reference/android/se/omapi/SEService), [AOSP eSIM Overview](https://source.android.com/docs/core/connect/esim-overview)).
- Even `SubscriptionManager` (`isub`) arrived in **Android 5.1 (API 22)** ([Android Developers: SubscriptionManager](https://developer.android.com/reference/android/telephony/SubscriptionManager)).
- There is also no backported SEEK-for-Android `SmartcardService` (`org.simalliance.openmobileapi`) installed. Therefore, even if an eUICC chip *were* wired to the modem, the stock OS has **no LPA and no OMAPI APDU bridge** to download or manage profiles.

### 1.3 Radio Logcat, Kernel `/dev`, `/sys`, GPIOs & Modem Firmware

- **Radio logcat (`adb shell "logcat -b radio -d"`):** Single RIL instance `RIL[0]`, reporting a single absent UICC card with zero applications:
  ```text
  D/UiccController(  968): Received EVENT_ICC_STATUS_CHANGED, calling getIccCardStatus
  D/RILJ    (  968): [3654]> GET_SIM_STATUS
  D/RILJ    (  968): [3654]< GET_SIM_STATUS IccCardState {CARDSTATE_ABSENT,PINSTATE_UNKNOWN,num_apps=0,gsm_id=-1,cdma_id=-1,ims_id=-1}
  D/UiccCard(  968): 0 applications
  D/IccCardProxy(  968): Broadcasting intent ACTION_SIM_STATE_CHANGED ABSENT reason null
  ```
- **Device nodes & sysfs:**
  - `adb shell "ls -l /dev" | grep -iE 'uim|sim|esim|icc|qmi|smd'` shows only standard Qualcomm `smd*` / `smdcntl*` / `smdcnt_rev*` ports — no `uim`, `uicc`, `sim`, `esim`, or `neo_gpio_dev` device node.
  - `adb shell "find /sys -maxdepth 4 -iname '*uicc*' -o -iname '*uim*' -o -iname '*sim*' -o -iname '*esim*'"` returned **empty**.
  - `adb shell "find /proc/device-tree -iname '*uim*' -o -iname '*sim*'"` returned **empty**.
- **GPIOs (`adb shell "cat /sys/kernel/debug/gpio"`):** The MSM8916 `msm_tlmm_v4_gpio` controller exports only LED, button, audio, and LCD pins — **no `sim_sel` / `esim_sel` / SIM-mux GPIO is exposed to Linux**:
  ```text
  GPIOs 902-1023, platform/1000000.pinctrl, msm_tlmm_v4_gpio:
   gpio-910 (wifi                ) out hi
   gpio-911 (sms                 ) out lo
   gpio-914 (mic_ext_bias        ) out hi
   gpio-918 (red                 ) out hi
   gpio-920 (green               ) out lo
   gpio-921 (blue                ) out lo
   gpio-922 (ext_pa_enable       ) out lo
   gpio-925 (key_reset           ) in  hi
   gpio-926 (bat_red             ) out lo
   gpio-927 (bat_green           ) out hi
   gpio-933 (ext_mbhc_det        ) in  lo
   gpio-938 (spilcd-bkl-gpio     ) in  lo
   gpio-1009 (volume_up           ) in  lo
   gpio-1022 (key_wps             ) in  hi
  ```
- **Modem firmware (`/firmware/image/modem.b*`):** Scanning all modem ELF segments (`modem.b00`–`modem.b26`, baseband `MF800_V01R01B03 [Nov 26 2015]`) for `EUICC`, `ESIM`, `SGP.22`, `LPA`, `MFF2`, `CCHO`, `CGLA` produced **zero eUICC/LPA hits** (the only `LPA` matches are `LPASS_*` audio subsystem symbols; the only UIM strings are standard Qualcomm hotswap NV paths `/nv/item_files/modem/uim/uimdrv/feature_support_hotswap` and `me_hotswap_configuration`).

### 1.4 Live `/ajax` Readings (`funcNo 1000`, `2002`, `1015`)

Executed over USB RNDIS (`192.168.100.1`) with cookie jar; `funcNo 2003` was **not** called:

```text
POST http://192.168.100.1/ajax  {"funcNo":1000,"username":"admin","password":"admin"}
HTTP/1.1 200 OK
{"results":[{"net_mode":0,"fwversion":"MF800-V2.4","conn_mode":"1","imei":"<redacted>"}],"error_info":"none","flag":"1"}

POST http://192.168.100.1/ajax  {"funcNo":2002}
HTTP/1.1 200 OK
{"results":[{"simslot":"1"}],"error_info":"none","flag":"1"}

POST http://192.168.100.1/ajax  {"funcNo":1015}
HTTP/1.1 200 OK
{"results":[{"sim_status":"Absent"}],"error_info":"none","flag":"1"}
```

---

## 2. What the UI's `ESIM` Option (`funcNo 2002` / `2003`) Actually Does

Inspecting the stock web backup (sim.html, js/sim.js, json/sim.json), the live config file `/data/mificonfig.json`, live `logcat`, and the Dalvik bytecode of `dumps/apk/MifiService.apk` (`com.mifiservice.hello`) gives a complete end-to-end trace:

1. **Stock UI markup (sim.html):** The entire "SIM Card Selection" block (`#block2`, with `<option value="1" lang="SIM">SIM</option>` and `<option value="2" lang="ESIM">ESIM</option>`, password box, and Apply button) is commented out in HTML. Meanwhile, `js/sim.js` still calls `getsim()` (`funcNo 2002`) on page load.
2. **Backend `funcNo 2002` (`AjaxSevlet.doPost` @`0x1231`):**
   - Does **not** query the modem or RIL.
   - Simply reads `MifiConfiguration.getInstance().simSlot`, which is persisted in `/data/mificonfig.json`:
     ```json
     { ..., "SimSlot": 1, ... }
     ```
3. **Backend `funcNo 2003` (`AjaxSevlet.doPost` @`0x1292`):**
   - Parses `simslot` and `password`, checks `password.equals("admin8888")` (hardcoded OEM technician password; returns `"password error!"` otherwise), and calls `WanDataController.setSimSlot(slot, true)`.
   - `WanDataController.setSimSlot` saves `MifiConfiguration.simSlot` to `/data/mificonfig.json`, then calls `getSlot()` / `setSlot(slot)` / `HandleSimSlot(slot)`:
     - `getSlot()` executes `/system/bin/modem_at AT+SLOT?` (which talks to `/dev/smd11` and logs under tag `Atfwd_Daemon`) and checks for `+SLOT: 1` or `+SLOT: 2`.
     - `setSlot(int)` executes `/system/bin/modem_at AT+SLOT=<slot>`.
   - Live `logcat -d` confirms `MifiService` actively polls `AT+SLOT?` via `RefreshAlarmReceiver` and the modem firmware *does* implement that proprietary AT command:
     ```text
     D/MifiService( 1280): RefreshAlarmReceiver one
     I/Atfwd_Daemon( 4780): at_main: request=AT+SLOT?
     I/Atfwd_Daemon( 4780): response=AT+SLOT?
     I/Atfwd_Daemon( 4780): +SLOT: 1
     D/WanDataController( 1280): getSlot: 1
     ```
4. **Proof that "Slot 2 = ESIM" is a vendor IoT chip-SIM switch, NOT GSMA eSIM:**
   - Inside `WanDataController.setSimDefault` and `WanDataController$1.run` (bytecode extracted from `dumps/apk/MifiService.apk`), the developer's own Chinese log messages explicitly label the two slots:
     - `'first 外置卡 1'` ("external card 1")
     - `'first 内置卡 2，接下来切换到外置卡 1'` ("internal card 2, next switching to external card 1")
     - `'外置卡不存在，切换到内置卡'` ("external card absent, switching to internal card")
   - Nowhere in `MifiService.apk` is there any SM-DP+ URL handling, QR-code activation parser, RSP/SGP.22 profile download, ISD-R APDU (`AT+CCHO`/`AT+CGLA`), or `EuiccManager` call. The ONLY SIM-related AT commands in the entire APK are `AT+CPIN?`, `AT+CFUN?`/`AT+CFUN=`, and `AT+SLOT?`/`AT+SLOT=`.
   - Note also that even though no physical SIM is inserted right now (`gsm.sim.state=ABSENT`), the device stays on `+SLOT: 1` and `"SimSlot": 1` (because `MifiService.onCreate` calls `setSimSlot(mifiConfiguration.simSlot, ...)` with slot `1`, and `persist.radio.alk_msim=0` / `persist.radio.alk_sim_slot=1`).
   - *Honest epistemic note:* Because we stayed strictly read-only (did not send `AT+SLOT=2` / `funcNo 2003` and did not open the enclosure to photograph the PCB), we cannot state whether the board has empty MFF2 solder pads or a populated Chinese reseller IoT chip-SIM wired to slot 2. Either way, **it is not a GSMA SGP.22 consumer eUICC**, and cannot load your carrier's eSIM QR code.

---

## 3. Web Research: MSM8916 MiFi Hardware, RIL & eSIM Ecosystem

### 3.1 Do MSM8916 MiFi Variants (MF800, UZ801, UFI001C, UF896, H807) Ever Ship a Real eUICC?

- **No consumer-provisionable GSMA SGP.22 eUICC has been documented on these cheap MSM8916 dongles.**
- Across the OpenStick / OpenWrt / Rayhunter communities (covering `UFI001C`, `UZ801`, `UF896`, `MF800`, and siblings), Chinese domestic units frequently ship with **one or two soldered MFF2 IoT chip-SIMs (`内置卡` / `贴片卡`)** pre-provisioned to a Chinese MVNO reseller (often marketed in Chinese listings as "免插卡 / 内置eSIM"), alongside either a populated or unpopulated physical SIM tray. Users in China routinely use technician-password web pages or `AT+SLOT` / `切卡` tools (or physically desolder the MFF2 chip) to switch away from the vendor's internal chip-SIM to their own external physical SIM.
  - Sources:
    - [EFF Rayhunter UZ801 documentation](https://efforg.github.io/rayhunter/uz801.html) (MSM8916 family overview & `/usbdebug.html` `funcNo 2001` heritage)
    - [OpenStick Project (GitHub)](https://github.com/OpenStick/OpenStick) & [HandsomeMod (GitHub)](https://github.com/HandsomeMod/HandsomeMod)
    - [OpenWrt Forum: UF896 Qualcomm MSM8916 LTE Router thread](https://forum.openwrt.org/t/uf896-qualcomm-msm8916-lte-router-384mib-ram-2-4gib-flash-android-openwrt/131712) (multi-page community teardown/DTS/SIM-switch discussion)

### 3.2 Does the MSM8916 / Qualcomm RIL Support eSIM?

- **Stock Android 4.4.4 + 2015 MSM8916 RIL:** **No.** Snapdragon 410 (MSM8916, launched 2014) and Android 4.4.4 (API 19) predate GSMA SGP.22 consumer RSP (v2.0 published 2016) and Android's `EuiccManager` / `OMAPI` framework (Android 9 / API 28, 2018).
  - Sources:
    - [Android Developers — `EuiccManager` (Added in API level 28)](https://developer.android.com/reference/android/telephony/euicc/EuiccManager)
    - [Android Developers — `SEService` / OMAPI (Added in API level 28)](https://developer.android.com/reference/android/se/omapi/SEService)
    - [Android Developers — `SubscriptionManager` (Added in API level 22)](https://developer.android.com/reference/android/telephony/SubscriptionManager)
    - [AOSP — Implementing eSIM Overview](https://source.android.com/docs/core/connect/esim-overview)
- **At the ISO 7816-3 electrical / USIM layer:** **Yes, transparently.** Once a GSMA SGP.22 eUICC has an enabled carrier profile, it behaves on the SIM bus (`VCC`/`RST`/`CLK`/`I/O`/`GND`) identically to a normal removable 3GPP USIM card. Any 4G modem — including a 2015 MSM8916 running Android 4.4.4 — can register on LTE using an already-enabled profile on an eUICC without needing to know it is an eUICC.
  - Source: [Osmocom eUICC / eSIM Developer Manual](https://euicc-manual.osmocom.org/docs/) and [Osmocom eSIM Wiki](https://osmocom.org/projects/eSIM/wiki)

### 3.3 Community eSIM-Mod & Profile-Download (LPA / SM-DP+) Routes

1. **Removable eUICC physical SIM adapters (4FF/3FF/2FF punch-out card with embedded SGP.22 eUICC):**
   - Products: **[9eSIM](https://www.9esim.com/en)**, **[eSTK.me](https://store.estk.me/)**, **[JMP eSIM Adapter](https://jmp.chat/esim-adapter/)**, **[eSIM.me](https://esim.me/)**. *(Note: **5ber** was an early popular option, but its vendor servers/app experienced a widely reported shutdown in 2025; open-standard cards like 9eSIM, eSTK.me, and JMP are preferred because they work with open-source LPAs and aren't tied to a single cloud backend.)*
   - **How provisioning works (no Android 4.4 LPA needed):** You download/enable/switch eSIM profiles via SM-DP+ on **another device** — either a PC/Mac with a cheap USB CCID smartcard reader using open-source **[`lpac`](https://github.com/estkme-group/lpac)** / **[`EasyLPAC`](https://github.com/creamlike1024/EasyLPAC)**, or an Android 9+ OMAPI-capable phone using **[`OpenEUICC` / `EasyEUICC`](https://openeuicc.com/)** — and then pop the card into the MF800's physical SIM slot. Some cards (e.g., eSTK.me, 9eSIM, JMP) also support profile switching via SIM Toolkit (STK) menus or even remote/cloud helpers ([`damonto/estkme-cloud`](https://github.com/damonto/estkme-cloud)).
2. **On-device LPA (`lpac`) on OpenWrt / Linux routers:**
   - OpenWrt maintains an official **`lpac`** package ([`openwrt/packages/utils/lpac`](https://github.com/openwrt/packages/tree/master/utils/lpac)) and community LuCI frontends such as **[`stich86/luci-app-epm`](https://github.com/stich86/luci-app-epm)**.
   - `lpac` talks to an eUICC inside a modem via AT logical-channel APDU commands (`AT+CCHO`, `AT+CGLA`, `AT+CCHC`), Qualcomm QMI (`uqmi` / `libqmi`), or MBIM (`libmbim`).
   - **On this MF800 specifically:** Stock Android 4.4.4 has neither `lpac` nor working `AT+CCHO`/`AT+CGLA` strings in its 2015 modem image, and opening `/dev/smdcntl*` QMI ports soft-hangs this unit (see [NOTES.md](../NOTES.md)). Running `lpac` *on-device* would require first flashing OpenStick/Debian or OpenWrt (`lk2nd` + mainline kernel with `qrtr`/`libqmi`) AND verifying that the 2015 MSM8916 baseband's QMI UIM service accepts `UIM_OPEN_LOGICAL_CHANNEL` / `UIM_SEND_APDU` cleanly.
3. **Soldering an MFF2 SGP.22 eUICC chip onto the PCB / SIM lines:**
   - Commercial GSMA-certificate SGP.22 MFF2 chips exist in small quantities (e.g., **[sysmocom `sysmoEUICC1`](https://sysmocom.de/products/sim/)** / [sysmocom shop](https://shop.sysmocom.de/) offers SGP.22 consumer eUICCs in MFF2 as well as plastic SIM form factors, plus MFF2 ZIF/breakout adapters).
   - However, soldering an MFF2 (5×6 mm QFN-8 package) directly onto the MF800's SIM traces or unpopulated slot-2 pads gives you **strictly less** functionality than putting a removable eUICC card in the physical slot: you still have **no on-device LPA on Android 4.4.4**, so you could not even download your first profile onto a soldered MFF2 chip without either wiring out a temporary PC/SC header or porting OpenWrt + QMI `lpac` first!
4. **Programmable USIM / ISIM cards (e.g., sysmoISIM-SJA2, OpenCells):**
   - **Not a commercial eSIM route.** Programmable JavaCard USIMs let you write `IMSI`/`Ki`/`OPc` for your *own* private LTE lab network (Osmocom/srsRAN/Open5GS). Commercial mobile carriers never give subscribers raw `Ki`/`OPc` keys, and standard consumer eSIM SM-DP+ profiles require a GSMA CI-signed eUICC (SGP.22), not a blank programmable USIM.
5. **Cloud-SIM / Soft-SIM (`vSIM`):**
   - Some commercial travel hotspots (e.g., GlocalMe, Skyroam) use proprietary cloud-SIM daemons that proxy SIM authentication challenges over an initial bootstrap connection. There is no open standard or carrier-compatible soft-SIM you can load a normal eSIM QR code into on this MF800.

---

## 4. Feasibility Ranking of eSIM Routes for THIS MF800

| Rank | Route | Works with real carrier eSIM? | Effort / Cost | Risk | Verdict / Payoff |
|---:|---|---|---|---|---|
| **Baseline** | **Standard physical nano/micro-SIM in the existing tray** | N/A (physical SIM) | Trivial / $0 hardware | None | **Best default.** Works out of the box with stock Android 4.4.4 and `newui`. |
| **1 (Best eSIM route)** | **Removable SGP.22 eUICC card (9eSIM / eSTK.me / JMP) + external provisioning** (`EasyLPAC` + $10 USB CCID reader on PC, or `EasyEUICC` on an Android 9+ phone) | **Yes** — full GSMA SGP.22 consumer eSIM profiles | Low / ~$20–$35 for card (+ ~$10 USB reader if no OMAPI phone) | Very low (zero device mods, fully reversible) | **Only practical eSIM route for stock MF800.** Provision/switch profiles externally, then insert card into the MF800's physical SIM slot; modem sees a normal USIM. |
| **2 (Tinkerer)** | **Removable eUICC card + flash OpenWrt/OpenStick + on-device `lpac` (QMI UIM)** | **Likely yes**, *if* 2015 baseband QMI UIM supports logical-channel APDU | High (EDL backup, `lk2nd`, custom OS, `lpac` + `luci-app-epm`, losing stock Android UI) | Medium–High (brick risk without full EDL backup; QMI APDU on 2015 FW unverified) | **Poor payoff on this unit.** Weeks of work for on-device profile switching on a 377 MB RAM modem whose RF bands already limit where it can travel. |
| **3 (Hard / Worse than #1)** | **Hardware mod: solder MFF2 SGP.22 eUICC** (`sysmoEUICC1` MFF2) onto SIM bus or slot-2 pads | Theoretically yes, *only* if you also solve LPA provisioning | Very High (hot-air micro-soldering, PCB reverse-engineering, plus still needs Route #2 or external wires to provision!) | High (easy to lift pads or destroy SIM interface; permanent) | **Do not do this.** Strictly worse than a removable eUICC card in the physical slot: harder to install, harder to provision, and impossible to move to another device. |
| **4 (Not applicable)** | **Programmable USIM (sysmoISIM-SJA2) / Soft-SIM** | **No** (private lab LTE only / proprietary vendor cloud-SIM) | Medium–High | Low–Medium | **Wrong tool** for commercial carrier eSIMs. |

### Bottom Line: Is It Worth It?

- **Do not attempt a hardware mod or try to enable the stock UI's `funcNo 2003` "ESIM" toggle.** The UI toggle is a leftover OEM internal chip-SIM switch (`AT+SLOT=2`), not consumer eSIM, and toggling it on a single-SIM SKU risks leaving the modem pointed at an empty slot.
- **If you only need cellular data on supported bands (`B1/3/5/7/8/20/38/40/41`):** just use a regular physical SIM in the existing slot.
- **If you specifically want to load commercial eSIM QR codes (e.g., travel eSIMs in Europe/Asia where B1/3/7/8/20/38/40/41 work well):** buy a **removable open-standard eUICC card** (such as **9eSIM**, **eSTK.me**, or **JMP eSIM Adapter**), provision profiles on a laptop (`EasyLPAC` + USB CCID reader) or modern OMAPI Android phone (`EasyEUICC`), and drop it into the MF800's physical SIM slot. Remember that eSIM will **not** add US LTE bands (`B2/4/12/13/66/71`) — that remains a permanent RF front-end limitation.
