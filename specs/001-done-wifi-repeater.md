Status: done · Branch: moacyrricardo/spec-001-wifi-repeater-impl (PR #2, merged) · Fixes: moacyrricardo/spec-001-wifi-repeater-fixes
Hardware: first real join works (2026-12-24); the post-merge fixes and the rest of the acceptance checklist are not yet run on the device

# 001 — Wi-Fi repeater (Wi-Fi uplink) mode

> **Design reference:** [`001-assets/wifi-repeater-mockup.html`](001-assets/wifi-repeater-mockup.html):
> a clickable mockup of the UI, cloned from the real `newui` and using made-up data. It is the source of
> truth for the screens. Where this spec disagrees with it, this spec wins; see §5 under Implementation.

## Context

Today the MF800 gets its internet from 4G and shares it over its own hotspot. The idea is to let it
also join an existing 2.4 GHz Wi-Fi network and share *that* connection through its hotspot: a routed
(NAT) repeater, with 4G as a fallback.

A two-day investigation (2026-12-21 and 2026-12-22) on the real device settled whether this is
possible and how. The summary: **the hardware can do it, and the whole path has run end to end**. A
phone joined the repeater's hotspot, got an address, and browsed over the Wi-Fi uplink with no 4G
traffic. Speed is low (about 0.5–1.3 Mbps in this location), and the user has said that is
acceptable. **The concern is reliability:** in one of two 10-minute runs the uplink dropped and passed
no traffic for about 7 minutes. That is what this spec's watchdog is for.

What was established, with the evidence:

- **Radio and driver.** The Wi-Fi is the Qualcomm Pronto (WCN36xx) inside the MSM8916, driven by
  `prima` **3.2.3.172** (`/system/lib/modules/pronto/pronto_wlan.ko`), 2.4 GHz only, 802.11n, 20 MHz,
  up to 72 Mbps on air. `iw list` advertises `#{ managed } <= 3, #{ IBSS, AP } <= 1,
  #{ P2P-client, P2P-GO } <= 1, total <= 3, #channels <= 2`. The firmware lists `MCC`, `P2P` and
  `SAP32STA`.
- **Android loads the driver for access point only** (`con_mode=1`, `fwpath=ap`). In that mode the
  driver refuses any second interface.
- **Two layers restart the hotspot if it goes away underneath them:**
  - Android's `WifiStateMachine` (`TetheredState`, AOSP 4.4.4): when Wi-Fi is untethered it logs
    "Tethering reports wifi as untethered!, shut down soft Ap" and immediately runs
    `setHostApRunning(false)` then `setHostApRunning(true)`. This happens within about 2 s.
  - The vendor app `MifiService` (`RefreshAlarmReceiver`, an alarm about every 20 s): if
    `WifiManager.getWifiApState()` is disabled or unknown, it calls `setWifiApEnabled(true)`. That call
    first runs `setWifiEnabled(false)`. The same alarm also turns the hotspot **off** after a long idle
    period (`LedController.idle_count >= 3000`).
  
  Turning the hotspot off *properly* through Android (`setWifiApEnabled(false)`) leaves Android idle,
  and it then leaves the radio alone.
- **The vendor app can be patched.** `MifiService.apk` runs as `android.uid.system` and is signed with
  the public **AOSP platform test key** (certificate SHA-256 `C8:A2:E9:BC:CF:59:7C:2F:…:2A:B8`). A
  patched copy signed with that key installs as a system-app update in `/data/app`, and the original in
  `/system/priv-app` (read-only) is untouched. `pm uninstall com.mifiservice.hello` reverts it.
- **The working interface layout** (the only one that worked with a real phone):
  1. Load the driver in client mode: `insmod /system/lib/modules/wlan.ko`, giving `con_mode=0`,
     `wlan0` and `p2p0`.
  2. `iw dev wlan0 set type __ap`. The driver deletes `p2p0` itself here, as its source comment says.
  3. `iw dev wlan0 interface add wlan1 type __p2pcl`. A second plain *managed* interface is refused
     ("Interface type 2 already exists"), but a P2P-client interface is exempt from that check.
  4. `wpa_supplicant` (with `p2p_disabled=1`) on `wlan1` joins the upstream network. `wlan1` then
     reports as `managed`.
  5. The stock `/system/bin/hostapd` on `wlan0` with `bridge=br0`, on the upstream's channel.
- **Routing.** Forwarding, NAT and DNS through `wlan1` all worked. Hotspot clients keep using the
  existing `br0` / `dnsmasq` on 192.168.100.1 (DHCP and our UI unchanged).
- **Firmware diagnostics.** While `wlan1` is up the driver prints
  `WDI_printRegInfo … scenario: 2 reasonCode: 4` every 60–100 s. There were none in 64 minutes of
  stock operation. Their meaning is in the closed firmware. In the second 10-minute run, lost pings did
  not line up with them, so they are treated as harmless noise.

## Decision

Build repeater mode as a **side-loaded add-on that coexists with the vendor app**, in the same style as
SMS, battery and access control. No reflashing, and nothing written to `/system`.

1. **The vendor app keeps every duty it has today**: Jetty and `/ajax`, the 4G "restart data"
   watchdog, LEDs, the reset button and OTA. It is patched only so that it stands aside while a flag
   file exists. It is installed as a system-app update with a **higher `versionCode`**, so that it
   survives reboots.
2. **Topology:** hotspot on `wlan0` (stock `hostapd`), uplink on `wlan1` (a P2P-client interface,
   our `wpa_supplicant`), both on the upstream's channel. **Not** a Wi-Fi Direct group owner: see
   Known Gaps.
3. **Routed, not bridged.** Uplink traffic goes through a dedicated policy-routing table with NAT on
   `wlan1`. Hotspot clients stay on `br0`, normally 192.168.100.0/24, served by the existing `dnsmasq`.
4. **Upstream subnet clash: move the LAN** (PR #1 review, D1·B). If the upstream network's subnet
   overlaps the hotspot LAN, the repeater moves the LAN to a free /24 and moves it back on `stop`. Any
   upstream network that leaves at least one of the ten candidate /24s free can be repeated, at the
   cost of the management address changing while the move is in effect (see Implementation §3, "LAN
   move"). The sidecar follows the move by rebinding to the new LAN address, so it stays LAN-only
   (R2·D4). If no candidate /24 is free (an upstream covering 192.168.0.0/16), the switch is refused,
   or on a lease renewal the session is stopped, with `result=no_free_subnet` (R2·D3).
5. **Three source modes,** matching the mockup: *4G only* (today's behaviour, the repeater is off),
   *Wi-Fi only*, and *Wi-Fi with 4G backup* (the default once a network has been joined). **Wi-Fi only
   never uses cellular,** including during retries and if routing breaks; the only exception is the
   reset button, which returns the device to stock. Whenever *Wi-Fi only* is committed and the
   repeater isn't running (at boot, after a failed network switch or an interrupted one), the stock
   hotspot still comes up so the UI stays reachable, but a cellular block owned by the saved mode (`nui_nocell`) keeps clients and
   their DNS off cellular. Clients see "connected, no internet" until the uplink returns (R2·D1).
   *Wi-Fi only* takes effect **at acceptance**: the moment the sidecar answers "switching". The
   block is installed and checked **before** that answer is sent. A failed switch returns to the
   previous mode and its block state (§3, "Mode and profile"). The same exceptions as the upstream
   boundary (Decision 9) apply to the block, all logged (Known Gaps):
   - a boot window before `heal.sh` first runs;
   - up to the guard bound if `netd` drops the block: ≤ 5 s, either until the guard's repair
     completes or, when the repair itself can't complete, until the guard fails closed and blocks
     forwarding from the hotspot without iptables (§3, "Rule guard");
   - up to 65 s if the guard and its respawn loop both die (`heal.sh`'s 60 s loop, which doesn't use
     the radio lock, restarts them; then the guard bound).
6. **A watchdog is required, not optional.** It is the answer to the observed uplink drop.
7. **Switches are transactions.** Every step has a deadline and an undo, and the whole transaction,
   recovery and its verification included, has one total deadline. A failed switch rolls back to the
   previous working state (the repeater session that was running before, or else the stock hotspot),
   verifies it, releases the lock, and leaves a result the UI can read after reconnecting. Checks are
   never skipped. Each way back has its own verification: a **restored previous session** (R1)
   counts as verified when its own probe passes (step 12: upstream router and DNS answer), and the
   stock hotspot is not required then, because the radio stays ours; a **stock fallback** (R2/R3)
   counts as verified only when the stock hotspot is tethered **and** the UI answers ("stock
   verified"). On a stock fallback the radio is always handed back to the vendor app (flag removed)
   inside the recovery budget: removing the flag is the **first** action of a reserved slice that
   earlier actions can't consume. If verification can't finish in time, the vendor's own guard
   re-enables the stock hotspot (observed within about 20 s), and `heal.sh` keeps verifying.
   `3605` reports `recovery=pending` until it verifies. **Recovery and resume are kept apart:** while
   recovery is pending, and after it has failed, nothing restarts the repeater on its own (the
   resume path is only taken after recovery is verified; after `failed`, only after a user action
   or a reboot), so an automatic resume can never undo the handoff or hide the failure. If it never
   verifies (`recovery=failed`), there is **no guaranteed return time**, and the user's ways back
   are listed in Known Gaps.
8. **One owner of the radio at a time.** The flag file decides whether the vendor app or the repeater
   owns the radio. It is reconciled at boot, after a reset, and after an interrupted switch. A live
   lock holder is never displaced.
9. **The upstream side is untrusted** (PR #1 review, D2·A). No new inbound connections are accepted
   on `wlan1`. The boundary exists as two independent copies (`filter` and `mangle`), so losing
   either one opens nothing (R2·D2). A rule guard that does not wait for the radio lock re-checks
   both every 2 s, including during a switch. Two accepted exceptions, both logged (Known Gaps):
   - both copies vanishing at once, bounded by the guard: **≤ 5 s** from loss to repair (including a
     respawn, waiting for `rules.lock` and the repair itself) when the repair completes, and the same
     **≤ 5 s** to failing closed when it doesn't: after the first incomplete pass the guard **fails
     closed**: it takes `wlan1` down without iptables or `rules.lock` (Decision 12 applied to the
     boundary: an unknown firewall state closes the upstream side rather than leaving it open);
   - the guard and its respawn loop dying together: up to 65 s (`heal.sh`'s 60 s loop, which
     doesn't use the radio lock, restarts them; then the guard bound).

   The hotspot is always WPA2/AES, and an unsupported setting is refused rather than opened.
10. **Install by default, skip cleanly** (D4·A). `install.sh` adds the repeater when the PC has the
    patching tools and the stock vendor app checks out; otherwise it installs the rest and says why
    the repeater was skipped. **An upgrade keeps the working state** (R2·D5): re-running the
    installer from a PC without the tools never removes a repeater that is already installed, and
    the saved mode is explicitly resumed and verified at the end.
11. **One removal path** (D3·A). `uninstall.sh` also removes the vendor-app update and every repeater
    file, and verifies stock afterwards. Removing only the repeater is a Known Gap.
12. **Fail safe.** Any unknown state, or a factory-style reset (the button deleting
    `/data/mificonfig.json`), turns the repeater off and hands the radio back to the vendor app.

## Implementation

### 1. Binaries (`nui-api/wifi-tools/`)

- `build.sh` downloads pinned, checksum-verified sources and builds static 32-bit ARM binaries with Zig.
  The versions that were proven:
  - **Zig 0.17.1**, target `arm-linux-musleabihf -mcpu=cortex_a7`.
  - **libnl-tiny** from OpenWrt, pinned to a commit (it was built from `40493a6`). The full libnl 3.12
    needs `bison` and `flex`. `iw` and `wpa_supplicant` only need what libnl-tiny provides.
  - **iw 6.17**, linked against libnl-tiny with `-DCONFIG_LIBNL20`, `NLLIBNAME=libnl-tiny`.
  - **wpa_supplicant 2.11** with this `.config`:
    ```
    CONFIG_DRIVER_NL80211=y   CONFIG_LIBNL_TINY=y      CONFIG_TLS=internal
    CONFIG_INTERNAL_LIBTOMMATH=y CONFIG_CTRL_IFACE=y   CONFIG_BACKEND=file
    CONFIG_NO_RANDOM_POOL=y   CONFIG_ELOOP_POLL=y      CONFIG_IEEE80211W=y
    CONFIG_DEBUG_FILE=y
    ```
    Pass `CFLAGS` and `LDFLAGS` through the **environment**, not on the `make` command line, or the
    Makefile's own include paths are lost. `CONFIG_P2P`, `CONFIG_AP` and `CONFIG_WPS` are **not**
    needed for this topology.
- The binaries are released like the existing ones (`install.sh` checks them against `SHA256SUMS`) and
  installed to `/data/local/nui/bin/`: `iw`, `wpa_supplicant`, `wpa_cli` and `wpa_passphrase`.
  `heal.sh` must keep all four executable (see §6).

### 2. Vendor-app patch (`nui-api/mifiservice-patch/`)

- `patch-mifiservice.py` runs on an `apktool d -r` tree, so resources and the manifest stay as they
  are. Every edit asserts that its anchor occurs exactly once. The edits:
  1. A static `WifiApController.nuiRepeaterOn()` that checks for `/data/local/nui/run/repeater.on`.
     The vendor app runs as the system UID (1000), not root, so this file must be **readable by
     others** (see §3, "Ownership"). The test worked because `/data/local` is 751 and `nui/` and
     `run/` are 755.
  2. `RefreshAlarmReceiver` skips the hotspot guard **and** the idle auto-off while the flag exists. The
     Jetty start check after it still runs.
  3. `setWifiApEnabled(false)` skips `setWifiEnabled(true)` while the flag exists.
  4. A new broadcast `com.mififorge.REPEATER`, with a boolean extra `on`:
     - `on=true` runs `HandleUnBindCommand()`, which stops the hotspot through Android.
     - `on=false` runs `HandleBindCommand(ssid, password)` with the saved settings, which starts it
       again.
  5. **New:** raise `versionCode` above the stock value (1). Without this, PackageManager reverts to
     `/system` at boot ("new version 1 better than installed 1"). With `-r` the manifest stays binary,
     so decode it with apktool `--force-manifest` and set `versionInfo` in `apktool.yml`, or patch the
     binary manifest directly.
  6. `LedController`, while the flag exists. On battery its 100 ms `handle_power` tick reaches the
     5-minute standby, turns every LED off and calls `stopAP()` (`setWifiApEnabled(false)`); later
     activity calls `startAP()`. Both would fight our `hostapd`. And the Wi-Fi LED follows Android's AP
     events, so it went dark when we stood aside, while our hotspot ran.
     - `setMode`: for LED 0 (Wi-Fi), colour 0 ("off") becomes 1, so the Wi-Fi LED stays lit.
     - `handle_power`: the flag counts as activity (as a blinking Wi-Fi LED does), so standby never
       starts.
     - `handle_wifi`: no `startAP()`/`stopAP()`. A restore (`action` ≠ 0) only relights the Wi-Fi LED.

  A re-patched app keeps versionCode 1001. `install.sh` sees the installed one as ours (an upgrade)
  and replaces it with `pm install -r`.
- `build.sh` runs `apktool 3.0.3` to rebuild, then `jarsigner -digestalg SHA-256 -sigalg SHA256withRSA`
  with the AOSP `platform.pk8` / `platform.x509.pem`. JDK 25 refuses SHA-1, and Android 4.4 accepts
  SHA-256 v1 signatures. Add `zipalign` if it is available.
- The stock APK is not in git. It comes from `adb pull /system/priv-app/MifiService.apk` (stock MD5
  `3d6e6dd3d13f945d073d42ee7dddb8d0`). The patch is applied at install time, so we never ship the
  vendor's APK.
- Install: `pm install -r`, then `am startservice -n
  com.mifiservice.hello/com.mifiservice.service.MifiService`, **then run `heal.sh`**. Any restart of
  the vendor service re-extracts the stock `index.html` and `main.html`. Uninstall:
  `pm uninstall com.mifiservice.hello` (see §7).

#### Install flow in `install.sh` (D4·A, R2·D5)

**Classify the device first, before changing anything on it:**

- **Fresh:** the installed `com.mifiservice.hello` is the `/system` copy at `versionCode` 1.
- **Upgrade:** the installed package is our update: a `/data/app` update (so the AOSP-test-key signer,
  which Android requires for an update of a `/system` app) at **exactly** our `versionCode`
  (`build.sh`'s `NUI_VERSION_CODE`, 1001), and **either** its SHA-256 matches the one recorded on the
  device by the last install run (`run/mifiservice.sha256`), **or** a pulled copy carries our patch
  (the `com.mififorge.REPEATER` broadcast in its code). A high `versionCode` alone is not enough. If
  this PC can't tell (no record matches and `python3` is missing), nothing is changed and an
  installed repeater is kept.
- Anything else (another update, a different signer): the repeater is skipped with a warning, as in a
  failed preflight.

**On an upgrade,** before the base install copies anything:

1. `repeater.sh hold` takes the radio lock (so no transaction is in flight), waiting up to **410 s**
   (the longest transaction). If it still can't get the lock, nothing is changed and the repeater
   part of the install reports `skipped: busy` (the base install still runs). Otherwise it writes
   `run/repeater/hold` with a random installer token, and releases the lock. This stops `heal.sh`'s
   restart during the install (`install.sh:112–114`) from resuming the repeater halfway through.
   **While a valid hold exists:**
   - `reconcile`, `ensure` and back-off retries do nothing. The rule guard keeps running.
   - **Manual actions are refused too.** `3602`, `3603` and `3604`, and any `start`, `stop` or
     `resume` without the installer's token, answer `busy_upgrade`. The UI shows "an update is being
     installed". Only `install.sh`, passing the token, can switch the radio.
   - A hold older than 30 minutes is ignored and logged, so a crashed installer can't park the
     repeater forever.

   The hold is a maintenance marker, not a lock: the radio lock still serializes everything.
2. `repeater.sh stop --token <t>` runs, so the device is on the stock hotspot with the LAN back on
   192.168.100.0/24. The saved `mode`, the saved networks and `nui_nocell` (in *Wi-Fi only*) are
   **kept**.
   - **Before any package change**, `install.sh` checks under the radio lock that **the radio is
     exclusively the vendor's** (`repeater.sh handoff-check`): no `repeater.on`, an empty journal,
     no `recovery` or `commit` file, and none of **our radio processes**, which are exactly: our
     `hostapd` (`nui-hostapd.conf`), our `wpa_supplicant`, our `udhcpc` on `wlan1` (and no `wlan1`
     interface), and the watchdog/probe loop (`repeater.sh ensure`, which exits by itself under the
     hold; the check gives it 10 s). **Not** radio processes, and kept running throughout: the rule
     guard and its respawn loop (the boundary and `nui_nocell` must stay guarded during the install)
     and the sidecar `httpd` (the UI needs it).
   - **Installing a new vendor app** (`pm install -r` in the preflight below) additionally needs
     **stock verified**: `hostapd` from `netd` running, `wlan0` tethered, and the UI (Jetty and the
     sidecar) answering. If either check fails, the package is left untouched, and the repeater part
     of the install reports `skipped: device not in stock handoff`.
   - **The new vendor app must bring back stock verified** within 60 s (after `am startservice` and
     `heal.sh`), or `install.sh` rolls back.
   - **Rolling back** (restoring the checkpoint: the previous patched APK on an upgrade, or `pm
     uninstall` back to the `/system` copy on a fresh install) needs only that the radio is
     exclusively the vendor's (`handoff-check --rollback`). **The UI answering is not required**,
     because the replacement may be exactly what broke Jetty. For the same reason a `recovery` file
     that lists no unfinished action while `netd`'s `hostapd` runs and `wlan0` is tethered (it only
     says the UI isn't answering) doesn't block the rollback; unfinished actions or a `commit` file
     still do. Then `install.sh` restarts the vendor
     service, runs `heal.sh`, and waits up to 60 s for **stock verified** (`repeater.sh
     stock-check`, which names the missing part). If it doesn't verify, the install reports
     `stock hotspot NOT verified after the rollback (<missing part>)` with the way back (reboot the
     hotspot; the checkpoint is in `webui-backup/`). If the radio isn't exclusively the vendor's,
     nothing is touched and the install reports `rollback not attempted` and why; if the restore
     itself fails (the package isn't back at the checkpoint's version, or still a `/data/app`
     update after `pm uninstall`), it reports `rollback failed`, never `rolled back`.
3. The base install runs as today. It copies over the existing stash (`install.sh:71–81`) and restarts
   `heal.sh` (`install.sh:112–114`).
4. The preflight below runs. **If it skips** (missing tools, for example), the installed update stays
   in place and keeps working with the new scripts.
5. **Resume, on every upgrade outcome** (preflight skipped, re-patch succeeded, re-patch rolled
   back): `repeater.sh resume` removes the hold and then runs **all of `reconcile`** (steps 1–8,
   §3). That finishes any commit or recovery left over, then takes the resume path, which starts from
   the saved mode, not from the flag. `install.sh` then waits up to **345 s** (the
   60 s handoff wait plus the 285 s `start` deadline) and reports two things **separately**:
   - **Package:** our update installed, which version, or rolled back to which version.
   - **Session:** `resumed` (with the network), `not needed` (saved mode `4g`), or `resume failed:
     <result>`, or `resume still running` if the wait ran out (with a pointer to the UI's status,
     `3605`). A failed or unfinished resume doesn't fail the install. The saved mode stays, and
     `ensure`'s back-off keeps retrying.

A fresh install has no saved mode, so it has nothing to hold or resume.

The flag-and-broadcast interface between `repeater.sh` and the patched app (`repeater.on`,
`com.mififorge.REPEATER` with `on`) is a **stable contract**. A newer `repeater.sh` must work with an
older patched app, because an upgrade from a PC without the tools keeps the older patched app. Any change to
that contract needs a new broadcast name and a check in the preflight.

`repeater_installed` (§4) is derived **from the device** every time (the installed `/data/app`
update's SHA-256 and `versionCode` match what `install.sh` recorded in `run/mifiservice.sha256` after
verifying it as ours, plus `bin/repeater.sh` present), never from what the last install run did. Each
install run refreshes that record (or drops it) after any package change.

The base install runs exactly as today. Then a **repeater preflight** runs. Every check must pass, or
the repeater is skipped with a message naming what is missing, and the install still succeeds:

1. Host tools: `java` (JDK 17 or newer, for `apktool` 3.x), `apktool`, `jarsigner`. `install.sh` may
   download the pinned `apktool` jar itself with a checksum, like the release binaries. The JDK is
   never installed for the user.
2. The stock APK, pulled to a temporary folder:
   - its MD5 must be `3d6e6dd3d13f945d073d42ee7dddb8d0`
   - its signer must be the AOSP platform test key (certificate SHA-256 `C8:A2:E9:BC…`)
   - the installed package must be the `/system` copy at `versionCode` 1, or our own earlier update
     (same signer, our version)
3. The patch script's anchors all match (it already refuses otherwise).

**Recovery checkpoint:** before `pm install -r`, the stock APK and its checksum are saved on the PC
(`webui-backup/mifiservice-apk-stock/`). On an upgrade, the currently installed patched APK is also
saved (`webui-backup/mifiservice-apk-nui/`), but only after the pulled copy is **verified**: non-empty,
our patched app (`build.sh --verify-ours`: our `versionCode`, the patch's broadcast in its code, the
AOSP platform signer). Each copy is named by its SHA-256 (`MifiService-nui-<sha256>.apk`, listed in
`SHA256SUMS`), so an upgrade never overwrites an earlier one, and `LAST_GOOD` names the last copy seen
working (stock verified with it installed: the previous app at the handoff check, the new one once
it verifies). **If the pull or the verification fails, the upgrade is aborted**: the installed
package is left as is and the install reports `skipped: no verified checkpoint of the installed
patched app (<why>)`; the resume (step 5 above) still runs. The step is logged. If anything after
that point fails:

1. `repeater.sh stop` runs **first**, so the flag is gone and the LAN is back on 192.168.100.0/24
   before the vendor app changes underneath it. On an upgrade it has already run, and the hold is
   still in place, so it is **not run again** (a second `stop` would wait for the UI the new app may
   have broken). On a fresh install it runs as `stop --rollback`, which counts a tether without the
   UI as done and writes a `recovery` file only for unfinished actions, never for the UI alone.
2. **Fresh install:** `pm uninstall com.mifiservice.hello`. **Upgrade:** `pm install -r` of the saved
   previous patched APK, so the device lands on the last working version, not on stock.
3. Restart the vendor service, run `heal.sh`, check that the stock hotspot is tethered, and report
   what was rolled back. On an upgrade, step 5 above (resume) then runs and is reported separately.
   The base install is left in place.

When the device has no repeater (a fresh install whose preflight skipped, or a rolled-back fresh
install), the sidecar reports `repeater_installed=false` (§4) and the UI hides the "Internet source"
page.

### 3. `nui-api/bin/repeater.sh` (`start` | `stop` | `ensure` | `status` | `reconcile` | `resume` | `hold` | `guard`)

#### Ownership and state

- **The flag** `/data/local/nui/run/repeater.on` is **root-writable and readable by others** (file
  644; `/data/local/nui` and `run/` 755; `/data/local` is 751 on this firmware). The vendor app (UID
  1000) only ever reads it. Its presence means "the repeater owns the radio".
- **Private state** lives in `/data/local/nui/run/repeater/` (700, root):
  - `mode`: `4g`, `wifi` or `wifi_backup`
  - `journal`: the steps a transition has completed, so an interrupted one can be undone
  - `result`: the outcome of the last transition (`ok`, or an error code plus the failed step and a
    time), which 3605 reports
  - `lan`: the LAN currently in effect (see "LAN move"). `heal.sh` and the sidecar CGI also read it,
    so it is the one source of truth for the sidecar's bind address, its allowed origin and `3605`'s
    `lan_address`. Both run as root (`heal.sh` starts `httpd`), so the 700 directory is no obstacle.
    A missing file means 192.168.100.
  - `prev`: when switching networks while repeating, the session being replaced: its mode, its LAN,
    and a **full copy of its network profile** (SSID and hashed PSK, as in the saved file), not just
    an id. A failed switch restores from this copy (S1).
  - `hold`: present only while `install.sh` is upgrading (§2); holds the installer's token
  - `mode.pending`: the mode a running transaction is trying to commit ("Mode and profile")
  - `network`: the committed network (SSID) the resume path joins
  - `commit`: present only between step 13's commit point and the end of its roll-forward
  - `commit.conf`: the candidate profile as committed (a copy taken just before the commit point),
    which the roll-forward merges; deleted with the candidate
  - `recovery`: present only while a recovery is `pending`, or verified with recovery actions still
    unfinished (`recovery=cleanup`); lists those actions and the attempt count
  - `lease.pending`: an overlapping renewed lease waiting for the renewal transaction
  - **Every file here is root-owned, mode 600, written atomically (temporary file, then rename)**,
    and covered by `heal.sh`'s exclusion (§6). Only root processes read them (`repeater.sh`,
    `heal.sh`, the sidecar CGI).
- **Firewall state** lives next to it in `/data/local/nui/run/`: `rules.want` and `rules.lock` (600,
  root), and `guard.pid`.
- **Saved networks** live in `/data/local/nui/wifi/wpa_supplicant.conf` (dir 700, file 600). Each
  network holds the **hashed** PSK from `wpa_passphrase`, never the plain password. Every file here is
  created with `umask 077` and is excluded from `heal.sh`'s permission sweep (§6).
- **Candidate profile** `wifi/candidate.conf` (600): a network being joined. See "Mode and profile".
- **One lock** `run/repeater.lock`, taken with `flock` by `start`, `stop`, `reconcile`, every sidecar
  action that touches the radio, **and** `ensure`. `ensure` skips its turn when the lock is busy;
  other callers wait up to 10 s and then answer "busy".
  - **A live holder is never displaced, and a lock is never broken because of its age.** `flock` is
    released by the kernel when the holding process exits, so there is no stale-lock case to detect.
  - A holder can't hang forever: every step runs under `busybox timeout`, and the transaction
    enforces its own total deadline (see below), undoing and exiting when it is reached.
  - **Recheck under the lock:** whoever takes the lock re-reads the flag, journal and live radio
    before acting. A non-empty journal means the previous owner died mid-transaction, so the new
    holder runs `reconcile` first.
  - **Firewall rules are not protected by this lock.** They have their own short lock
    (`run/rules.lock`) and their own guard (below), so protection never waits for a switch.

#### Mode and profile: intent vs. what is running (S1, S2)

Two things the user chooses (the **mode** and the **network profile**) are kept apart from what is
actually running. They change only at defined points.

**Mode.**

- `3604 mode` and `3602 join` record the requested mode as `mode.pending` and run a transaction.
  `mode` itself changes only at the transaction's commit (step 13). A failed transaction deletes
  `mode.pending`, so `mode` keeps its previous value.
- **Acceptance is the moment the sidecar answers "switching"**, and it is ordered like this inside
  the `3602` / `3604` handler, synchronously, before the answer is sent:
  1. Take the radio lock (step 1, 10 s wait; on timeout answer "busy", and nothing has changed).
  2. Write the candidate (for `3602`) and `mode.pending`.
  3. If the requested mode is *Wi-Fi only*: under `rules.lock`, add `nui_nocell` to `rules.want`,
     insert it, and check it with `iptables -C`.
  4. Answer "switching", then continue the transaction in the background. The background process
     inherits the lock's file descriptor, so the lock is never released in between.

  So from the instant the UI is told "switching", client and resolver traffic is already blocked
  from cellular, even if an existing 4G session was running.
- **The cellular block follows the requested mode:**
  - If the requested mode is *Wi-Fi only*, the block is in place from acceptance (above), before the
    hotspot drops. The attempt itself never uses cellular.
  - If the requested mode isn't *Wi-Fi only*, `nui_nocell` is removed only as part of the commit.
  - **Every removal of a guarded chain runs in this order, under `rules.lock`:** take it out of
    `rules.want`, delete the chain, then commit or continue. The guard can never see a chain that is
    missing from the kernel but still wanted.
  - **Undo restores the block state of the previous mode**: kept if the previous mode was *Wi-Fi
    only*, removed otherwise. A failed switch from *4G only* to *Wi-Fi only* (a wrong password, for
    example) therefore ends on *4G only* with cellular allowed, as before the attempt, and
    `result` says why.
  - An interrupted transaction is undone by `reconcile` the same way: `mode.pending` is dropped,
    and the block matches the committed `mode`.
- **Mode changes that don't touch the radio** run as short transactions under the lock (step 1,
  then the block change, then commit). Their total deadline is 10 s (lock) + 5 s (block change and
  commit), plus `stop`'s 90 s for → *4G only*, so **105 s** at most:
  - *Wi-Fi only* ↔ *Wi-Fi with 4G backup* while repeating only adds or removes `nui_nocell`.
  - → *4G only* runs `stop`. Then, as the commit and under `rules.lock`, it takes `nui_nocell` out
    of `rules.want`, deletes it, and writes `mode=4g`.
- After a **committed** *Wi-Fi only*, a later uplink loss, reboot or failed retry stays in *Wi-Fi
  only* with the block up, and retries with back-off (see `ensure`). That is the point of the mode.
- **Check on hardware:** from *4G only* with a client streaming, request *Wi-Fi only* with a wrong
  password. Record the time of the "switching" answer. From that instant until the failure is
  reported, the `rmnet` counters must show no client or resolver traffic. After the failure (back on
  *4G only*), traffic resumes.

**Network profile.**

- `3602 join` never edits the saved networks. It writes the new network, hashed, to
  `wifi/candidate.conf`, and `start` joins with that file.
- **Only at commit** (step 13) is the candidate merged into `wpa_supplicant.conf`, replacing any
  entry with the same SSID.
- **One durable commit decision (S9).** Step 13 first copies the candidate to
  `run/repeater/commit.conf` (temporary file, then rename), then writes `run/repeater/commit`
  atomically. It records the new mode, the selected network (SSID) and that copy's path, so the
  roll-forward never depends on what `candidate.conf` holds later. **That rename is the commit point:**
  - Before it, nothing durable has changed: a crash rolls back (candidate dropped, `mode`,
    `network` and the saved networks unchanged).
  - After it, the commit always **rolls forward**, idempotently:
    1. merge the committed copy of the candidate into the saved networks (new file, then rename),
       skipped if it is already gone;
    2. write `mode`, and `network` (the network the resume path joins);
    3. set the block for the new mode;
    4. delete `mode.pending`, `prev`, and finally the candidate;
    5. clear the journal and delete `commit`.

    `reconcile` finishes a roll-forward that a crash interrupted, before anything else. Until it
    has (while `commit` exists or the journal isn't empty), `3602`, `3603` and `3604` answer
    "busy" and change nothing, so a new join can't rewrite the candidate or the mode under it.
  - So after any crash, `mode`, `network` and the saved profile are either all old or all new, and
    the resume path joins the matching network.
- On failure the candidate is deleted, and the saved entry, possibly for the same SSID with the old
  password, is untouched.
- Re-joining the same network with a changed password therefore can't destroy the working entry.
  The `prev` restore uses its own full copy, not the saved file.
- **Check on hardware (commit):** kill the transaction (`kill -9`), and separately reboot, right
  after each write of step 13 (before `commit`, after `commit`, after each roll-forward write).
  After `reconcile`, `mode`, `network` and the saved entry must be consistently old or new, and the
  session that comes back must match them.
- **Check on hardware:** while repeating network X, join X again with a wrong password. The switch
  must fail at step 7, and the original session must come back on its original LAN with the old
  entry intact. `result` must read `wrong_password, restored=prev`.

#### Rule guard (S2, S5)

`repeater.sh guard` is a small loop started by `heal.sh` (pid file `run/guard.pid`; `heal.sh`
restarts it if it has died). It runs every **2 s**, independent of the radio lock and of the hold.

- It reads `run/rules.want`, the list of chains that must currently exist:
  - `nui_nocell` while it is wanted: from acceptance of a transaction into *Wi-Fi only*, or while
    *Wi-Fi only* is committed, until a removal (above) takes it out
  - `nui_rep_in` and `nui_rep_in_m` from step 3 until their undo
  - `nui_rep_fwd`, NAT and the table-100 rules while a session runs
- `rules.want` lists **every rule** of each chain (and the jump that hooks the chain in), not just
  the chain names.
- **Building a chain is atomic from the guard's point of view:** create the chain, add all its rules,
  and insert the jump into `INPUT` / `PREROUTING` / `FORWARD` / `OUTPUT` **last**. A half-built chain
  is never hooked in. If the critical section is killed mid-build, the next guard pass finds the jump
  missing (or a rule missing), flushes the chain and rebuilds it.
- **Each pass runs entirely under `run/rules.lock`:** it reads `rules.want`, checks **each rule** with
  `iptables -C` (or `ip rule show`), and rebuilds any chain with a missing rule as above. Transaction steps take the same
  lock whenever they change rules or `rules.want`. Removals always take the chain out of
  `rules.want` before deleting it. So the guard can never re-add a chain that an undo is
  deliberately removing.
- **Supervision:** `heal.sh` starts the guard under a one-line respawn loop (`while :; do repeater.sh
  guard; sleep 1; done`, under `setsid`), so a crashed guard is back within about 1 s. `heal.sh`'s
  60 s loop, which never takes the radio lock, restarts the respawn loop itself if it is gone. That is
  the only supervision the bound relies on: if both the guard and its respawn loop die, the bound
  is **≤ 65 s** (60 s + 5 s), to the repair or, when it can't complete, to failing closed (see
  "Repair that can't complete" below), also during a switch.
- Every re-add is logged with the chain, the **last time it was seen**, and the repair time.
- **Loss-to-repair bound: ≤ 5 s** when the repair completes (otherwise see "Repair that can't
  complete": the same ≤ 5 s to failing closed), measured from a chain disappearing to it being back,
  **including during a long switch** when `ensure` is skipping its turns. It is built from limits the
  spec enforces:
  - 2 s guard period;
  - ≤ 1 s respawn if the guard has just crashed;
  - ≤ 1 s waiting for `rules.lock`: **no holder keeps `rules.lock` longer than 1 s**, because the
    whole critical section (a guard pass, a transaction's rule change in steps 3 and 11, the
    renewal's rebuild, any removal) runs under **one** `busybox timeout 1`, not one per call;
  - ≤ 1 s for the repair itself (the guard's own critical section, under the same single timeout).

  The guard's own wait for `rules.lock` is capped at 1 s (other holders wait up to 2 s). If a
  critical section hits its timeout, the atomic-build rule above means the result is at worst "not
  hooked in yet", which the next pass repairs.
- **Repair that can't complete (S5).** A pass is **incomplete** when `rules.lock` isn't free within
  its 1 s, when its critical section hits the 1 s timeout, or when a repair doesn't verify (the
  rebuilt chain, ip rule or table-100 route is checked again; a repair is logged and reported in
  `guard.last` only once it verifies). Then:
  - The guard logs it (the first one of a run), counts it in `run/guard.fails`, and **retries on
    every pass** (every 2 s).
  - After the **first incomplete pass** it **fails closed** at once, using neither iptables nor
    `rules.lock` (either may be what is stuck): while the boundary is wanted and `wlan1` exists,
    `ip link set wlan1 down` (nothing from upstream reaches any listener, and nothing is forwarded);
    while `nui_nocell` is wanted, `ip rule add iif br0 unreachable pref 89` (forwarding from the
    hotspot stops; the device's own addresses, so the UI, DHCP and DNS, are still matched first by
    the `local` table). **Each action counts only once it verifies** (`wlan1` no longer `UP`; rule 89
    present). It writes `run/guard.failclosed`, logs it, and records `event=failclosed` in
    `guard.last`; `3605` reports `guard_state=failclosed` and the UI shows "Uplink paused for
    safety". If an action doesn't verify, `guard.failclosed` says `complete=0`, `guard.last` records
    `event=failclose_incomplete`, `3605` keeps `guard_state=degraded`, and every pass retries it
    (switches and the watchdog's ladder stay refused meanwhile).
  - While failed closed: it keeps retrying every pass; no switch starts (`result=guard_failclosed`,
    nothing touched); a running switch fails at its next step and recovers (R1 is refused too, so
    it ends on the stock fallback); the watchdog's ladder doesn't bring the uplink back.
  - The **first complete pass** lifts it: rule 89 is removed, `wlan1` goes back up (the running
    `wpa_supplicant` reconnects by itself, and the same pass's checks restore the table-100 routes
    the kernel dropped), `guard.failclosed` and `guard.fails` are deleted, and `guard.last` records
    `event=failclosed_lifted`.
  - **Bound when the repair can't complete:** 1 s respawn + 2 s period + the first pass (≤ 1 s lock
    wait + ≤ 1 s timeout), with the fail-closed actions at the end of that same pass = **≤ 5 s** from
    loss to failing closed, the same bound as a repair. Repeated timeouts don't extend it: the guard
    stays closed until a pass completes. (Only fail-closed actions that themselves don't take, the
    `complete=0` case above, leave it at `degraded` and retrying.)
  - Why fail closed instead of `stop` (Decision 12's usual answer): `stop` needs the radio lock,
    which a switch may hold for up to 410 s, and its own rule removals go through the same stuck
    `rules.lock`. Taking `wlan1` down needs neither, and the boundary's purpose (nothing from upstream
    reaches the device) holds the moment it is down. In *Wi-Fi with 4G backup*, a guard that stays
    closed ends in the watchdog's fallback to 4G (3 failed ladders), which is `stop`.
  - A spurious trip is possible under heavy `rules.lock` contention (one pass losing the 1 s wait);
    it costs the uplink a few seconds and lifts itself on the next complete pass, 2 s later if the
    contention is gone.

  `ensure` no longer re-applies rules; it only probes and recovers the uplink.
- **Check on hardware (contention):** start a switch that holds the radio lock (for example one
  that will time out at step 7). Meanwhile, in the worst combination:
  - kill the guard just before its pass;
  - have a test helper hold `rules.lock` for its full 1 s;
  - delete `nui_rep_in` and `nui_rep_in_m` together, then `nui_nocell`.

  Each must be back within 5 s while the switch is still running, with matching log entries. Probes from upstream to `:80`, `:8088` and `:22345` must fail except inside the logged
  window.
- **Check on hardware (repair that can't complete):** with a session running, delete both boundary
  copies and make the guard's repair time out (for example a test helper that holds `rules.lock`
  for 2 s). Within **5 s** of the deletion `wlan1` must be down,
  `3605` must report `guard_state=failclosed`, and the upstream probes must fail from then on. In
  *Wi-Fi only* on the stock hotspot, doing the same to `nui_nocell` must add rule 89, and a hotspot
  client must reach the UI but nothing beyond the device. Once the helper stops, the next pass must
  restore the chains, bring `wlan1` up (or remove rule 89), and log `failclosed_lifted`.

#### Accepted starting states

`start` runs only from one of these, each verified, never assumed:

- **Stock handoff:** the vendor hotspot is up (`hostapd` running from `netd`, `con_mode=1`, `wlan0`
  tethered), `repeater.on` is absent, and the journal is empty.
- **Our own state:** the flag, journal and live radio all agree, and a session is running (switching
  networks while repeating). This is the **active-to-active handoff** (S1):
  - Before anything else, the running session is written to `run/repeater/prev`: its mode, its LAN,
    and a full copy of its profile.
  - Steps 4–6 are replaced by one step, **4′** (deadline **15 s**, undo: none, because the `prev`
    restore rebuilds what it stopped). It stops only the old uplink and its routing: the old
    `wpa_supplicant`, the lease, table 100, NAT and our `hostapd`. The driver stays loaded in client
    mode, `wlan0` stays `__ap`, and `wlan1` is kept. `nui_rep_in`, its `mangle` twin and `nui_nocell`
    stay in place throughout.
  - Steps 7–13 then run for the new network, from the candidate profile.
  - **Recovery tries the previous session first** (stage R1 below): steps 7–12 run again with the
    profile and LAN from `prev`, and step 12's probe must pass. Only if that restore fails does
    recovery go on to the stock fallback (stage R2).
  - `result` records the error and how it was recovered, for example
    `wrong_password, restored=prev` or `wrong_password, restored=stock`. After a restored LAN move it
    is readable at the restored LAN's address.

Anything else (for example the flag present but the driver in AP mode, or the journal incomplete)
goes to `reconcile` first. AP conversion runs only on a `wlan0` that exists, is `managed`, and with
`con_mode=0`. **`p2p0` is never retyped.**

#### `start <network-id>`: a transaction

Each step records itself in the journal before it acts, has a deadline, and has an undo. Between
steps the transaction also checks that `/data/mificonfig.json` still exists. If it doesn't (the reset
button), the transaction recovers as below and then runs the reset guard. On any failure or timeout,
**recovery** runs in fixed stages, each with its own reserved budget and its own verification:

| Stage | What | Budget | Verified by |
|---|---|---|---|
| R1 | *Only from our own state, with the client-mode driver and `wlan1` still live:* tear down the failed attempt (undo of steps 11→7, 30 s), then restore the `prev` session (steps 7–12 with the `prev` profile and LAN, 125 s) | 155 s | step 12's probe passes |
| R2 | Stock fallback in three capped slices: **R2a** (15 s) stop our `hostapd`, `wpa_supplicant` and `udhcpc`, and release the lease; **R2b** (30 s) move the LAN back to 192.168.100; **R2c** (15 s, **reserved**: always runs, even if R2a or R2b ran out) **remove the flag first**, then `iw dev wlan1 del` and `rmmod wlan` (capped at 12 s), then `am broadcast … --ez on false` (capped at 3 s) | 60 s | `hostapd` from `netd` running and `wlan0` tethered |
| R3 | Wait for the stock hotspot (the whole wait, including restarting a stuck stock AP through `netd`, runs under one hard 30 s timeout) | 30 s | **stock verified** (below) |

**Stock verified** means all of: `hostapd` from `netd` running, `wlan0` tethered, `http://<lan>.1/`
answering from Jetty, and the sidecar answering on `<lan>.1:8088`. R3, `stop`, `install.sh` and
`reconcile` all use this same definition. A tether with a dead UI is **not** verified.

Removing the flag is a file delete that runs **first** in R2c, outside any timeout, so it always
completes, even if `rmmod` then hangs and uses the whole slice. If `rmmod` fails or times out, the
radio has already gone back to the vendor app, and the failed `rmmod` is recorded for `reconcile`.
The trade-off of this order: the vendor guard may fire while `rmmod` is still running (a window of at
most 12 s, against a guard period of about 20 s). Its hotspot start then fails against the
still-loaded client driver and is retried by its next tick, or by our broadcast right after `rmmod`.
`reconcile` step 4 removes the flag first too.

R1 is skipped from the stock handoff, and whenever the driver isn't in client mode or `wlan1` is
gone (after a reboot, for example). R2 runs if R1 is skipped or fails. R3 always follows R2. Inside a
stage, each undo action has the same deadline as its forward step, but **the stage budget wins**:
when a stage's budget runs out mid-stage, the stage counts as failed and recovery moves on at once.
R1 moves to R2, R2's slices move on as described, and R2 moves to R3. Anything left undone is
written to **`run/repeater/recovery`**, a file separate from the journal: the unfinished actions
plus `recovery=pending`. `reconcile` step 4 finishes them. The individual deadlines are upper bounds
per action, not a sum that must fit.

**R1 success is a commit of the old state:** `mode` stays as committed, `mode.pending` and the
candidate are deleted, `prev` is deleted, the journal is cleared, `result=<error>, restored=prev,
recovery=verified`, and the lock is released. Here `recovery=verified` means R1's own check (step
12's probe) passed; "stock verified" is not checked and not expected, since the restored session
owns the radio.

**Deadlines (S3).**

- **Forward budget:** step 2 is 5 s, steps 3–12 are 175 s and step 13 (the commit) is 5 s: **185 s**
  from the stock handoff. From our own state, 4′ (15 s) replaces steps 4–6 (45 s): **155 s**. After
  the commit point, step 13 only rolls forward, so a failure there doesn't trigger recovery.
- **Recovery budget, reserved up front:** from the stock handoff, R2 + R3 = **90 s**. From our own
  state, R1 + R2 + R3 = **245 s**.
- **Total deadline**, with the 10 s lock wait:
  - **From the stock handoff:** 10 + 185 + 90 = **285 s**. The forward phase is cut off at 195 s.
  - **From our own state:** 10 + 155 + 245 = **410 s**. The forward phase is cut off at 165 s.

  Recovery always gets its full budget.
- **Checks are never skipped.** If R3's check hasn't passed when its budget ends, the transaction
  still exits. But R2c has already removed the flag, so the **vendor's own guard**
  (`RefreshAlarmReceiver`, about every 20 s) re-enables the stock hotspot by itself. That is the
  behaviour observed during the investigation whenever the hotspot disappeared without the flag.
  - The transaction writes `result=<error>`, writes `run/repeater/recovery` (`recovery=pending` plus
    anything left undone), clears the journal, and releases the lock.
  - `heal.sh`'s next pass (within 60 s) sees the `recovery` file and runs `reconcile`, which handles
    it (see `reconcile` step 4). The file stays until recovery is `verified` or `failed`.
  - `3605` reports `recovery` alongside `result`. The UI shows "restoring the hotspot…" while it is
    `pending`.
- **Outage ceiling, for recoveries that verify:** the total deadline (285 s, or 410 s when switching
  networks while repeating), plus the `reconcile` passes if verification only succeeds through the
  vendor guard and `heal.sh`. That extra time is **approximate, not a guarantee**: there are up to
  three counted passes, each started on a 60 s supervision tick (`heal.sh`), and each can take up to
  10 s of lock wait, up to 60 s finishing the listed actions (R2a 15 + R2b 30 + `rmmod` 15) and up to
  33 s of verification (broadcast 3 + R3 30). A pass that can't get the radio lock within 10 s exits
  `busy`, isn't counted, and is retried on the next tick; a tick is skipped while the previous pass is
  still alive. So expect roughly 3 × 60–105 s, longer under lock contention. In practice the vendor
  guard brings the hotspot back within about 20 s and the first pass verifies. **A recovery that
  ends `failed` has no ceiling** (see Known Gaps for the ways back). A typical failure, such as a
  wrong password at step 7, costs under a minute.

| # | Step | Deadline | Undo |
|---|------|----------|------|
| 1 | Verify the accepted starting state; take the lock | 10 s (lock wait) | release the lock |
| 2 | Pre-check: the candidate (or saved) profile exists, and the hotspot settings are supported (WPA2/AES, see "Hotspot security"). If the requested mode is *Wi-Fi only*, **verify** that `nui_nocell` (installed at acceptance) is present | 5 s | restore the previous mode's block state; delete `mode.pending` and the candidate |
| 3 | Insert `nui_rep_in` and its `mangle` twin (see "Upstream boundary") **before** `wlan1` gets any address | 5 s | remove both chains |
| 4 | Create `repeater.on`, broadcast `on=true`, wait for `hostapd` to exit and the `wlan` module to unload | 20 s | remove the flag, broadcast `on=false` |
| 5 | `insmod wlan.ko`, check `con_mode=0` | 15 s | `rmmod wlan` |
| 6 | `iw dev wlan0 set type __ap`, then `iw dev wlan0 interface add wlan1 type __p2pcl` | 10 s | `iw dev wlan1 del`, `rmmod wlan` |
| 7 | `wpa_supplicant -B -t -f <log> -iwlan1 -Dnl80211 -c<conf>` (`p2p_disabled=1`, **no `-d`**), wait for `COMPLETED`, read the channel | 30 s | `wpa_cli terminate` |
| 8 | `busybox udhcpc -i wlan1 -s <script>`. The script only sets the address and writes `ip`, `router`, `subnet` and `dns`; it never touches the main table. **On a renewal that changes the lease (address, subnet, router or DNS servers), the script doesn't apply it:** it writes the lease to `run/repeater/lease.pending` and leaves the old address in place, so `wlan1` and `br0` never overlap. The renewal transaction applies it (see "LAN move"), moving the LAN first if the new subnet overlaps it. A `bound` while a lease is held (`udhcpc` starting over after the lease ran out) is handled the same way. An unchanged lease leaves `wlan1`'s address alone: removing it, even for a moment, makes the kernel drop every route through `wlan1`, table 100's included | 20 s | release the lease, clear the address |
| 9 | If the upstream subnet overlaps the LAN, **move the LAN** (see "LAN move"); if no candidate is free, fail with `result=no_free_subnet` | 30 s | move the LAN back |
| 10 | Write `/data/misc/wifi/nui-hostapd.conf` and start `/system/bin/hostapd` (see "Hotspot security"); wait for `AP-ENABLED` | 20 s | kill our `hostapd`, delete the config |
| 11 | Routing and firewall (see "Routing"); point `dnsmasq` at the upstream DNS with `ndc tether dns set` | 10 s | remove rules, table and chains; restore the DNS servers |
| 12 | Probe: the upstream router answers, and a DNS lookup through `dnsmasq` succeeds | 15 s | none (the steps above unwind) |
| 13 | **Commit** (see "Mode and profile", one durable commit decision): write `commit` atomically (the commit point), then roll forward: merge the candidate, write `mode` and `network`, set the block, delete `mode.pending`, `prev` and the candidate, set `result=ok`, clear the journal, delete `commit`, release the lock; run `heal.sh` if the vendor service was restarted | 5 s | none after the commit point (it only rolls forward) |

`stop` is the same transaction run as undo: it unwinds whatever the journal and the live state show,
in reverse, then restores the stock hotspot and verifies it. Its budget is R2 + R3 (**90 s**). If
R3's check doesn't pass in time, it writes the `recovery` file exactly as a failed `start` does. It
always ends with:
- no `repeater.on` (R2c is reserved);
- an empty journal;
- `result` set;
- the LAN back on 192.168.100.0/24 (with `lan` and the sidecar following), or, if R2b ran out, the
  unfinished LAN move recorded in the `recovery` file for `reconcile`. **`stop` never removes `nui_nocell`, and never changes `mode`**. See "Mode and profile"
for when the block changes.

#### Routing

Table 100:

- `<upstream subnet> dev wlan1`, `default via <router> dev wlan1`, and an **`unreachable default`
  route with a higher metric**. If the real default disappears, lookups still end in table 100 and
  fail, instead of falling through to the main table and onto 4G.
- rules: `from <wlan1 ip>` (pref 90), `iif br0` (pref 91), and `to` each `dnsmasq` upstream server
  (pref 92+).

**Cellular block for *Wi-Fi only*: `nui_nocell` (R2·D1).** This chain is owned by the saved mode, not
by the repeater transaction:

- `FORWARD -i br0 -o rmnet+ -j DROP` and `-i br0 -o rmnet_data+ -j DROP`, so client traffic can never
  reach cellular.
- `OUTPUT -o rmnet+ -m owner --uid-owner <dnsmasq uid> -j DROP` (and the same for `rmnet_data+`), so
  `dnsmasq`'s own upstream lookups, which come from the device itself rather than from `br0`, can't
  either. The tests showed those lookups follow the main table unless a rule redirects them.
- `heal.sh` adds it on its **first pass** whenever the committed `mode` is `wifi`, before
  `reconcile` and before starting the rule guard. From then on, the rule guard keeps it present
  (2 s period) for as long as `rules.want` lists it.
- **When it is added and removed** (see "Mode and profile"):
  - It is **added** at acceptance of a transaction whose requested mode is *Wi-Fi only* ("Mode and
    profile"); step 2 only verifies it.
  - It is **removed** at the commit of a mode other than *Wi-Fi only*, by the undo of a failed
    switch *into* *Wi-Fi only* (back to the previous mode's state), or by the reset guard.
  - `stop`, and the undo of a failed switch while *Wi-Fi only* is committed, never remove it.
  - `reconcile` makes it match the committed `mode`.
- So whenever *Wi-Fi only* is committed and the repeater isn't running (boot, a failed network switch,
  an interrupted one), the stock hotspot is up, the UI at 192.168.100.1 is reachable to change the mode, and clients get
  no internet.

*To verify while building:* that this kernel has `xt_owner` (`-m owner`), and which UID `dnsmasq`
runs as on this firmware (`ps` while tethering). If `xt_owner` is missing, stop and ask before
choosing another way to block the resolver.

**Acceptance check on hardware:** in *Wi-Fi only* with the uplink unavailable:

- a client joins and reaches the UI, and has no internet;
- the `nui_nocell` counters and the `rmnet` interface counters show no client or resolver traffic
  reaching cellular.

Repeat:

- after a reboot, and measure the **boot window**: the time from the vendor hotspot coming up to
  `heal.sh`'s first pass;
- after a failed network switch while *Wi-Fi only* is committed (the block must stay);
- after a failed switch from *4G only* into *Wi-Fi only* (the device must end on *4G only*, with the
  block gone and `result` saying why);
- **during repair:** delete `nui_nocell` while a client streams and resolves names. Client traffic
  and resolver traffic may reach `rmnet` only inside the guard's logged window (≤ 5 s), visible on
  the counters. With the repair made to time out, client traffic must stop reaching `rmnet` within
  5 s (rule 89, `guard_state=failclosed`).

`nui_rep_fwd` (`br0 → wlan1` ACCEPT, `wlan1 → br0` ESTABLISHED,RELATED) goes **after** `nui_acl_fwd`,
so blocked devices stay blocked. NAT is `-t nat POSTROUTING -o wlan1 -j MASQUERADE`.

#### Upstream boundary (D2·A, R2·D2)

The boundary exists as **two independent copies**, so losing either one opens nothing.

**Copy 1:** `nui_rep_in` at the top of `filter INPUT`:

- `-i wlan1 -m state --state ESTABLISHED,RELATED -j ACCEPT`
- `-i wlan1 -p udp --sport 67 --dport 68 -j ACCEPT` (DHCP replies)
- `-i wlan1 -j DROP`

**Copy 2:** `nui_rep_in_m` at the top of `mangle PREROUTING`:

- `-i wlan1 -p udp --sport 67 --dport 68 -j ACCEPT`
- `-i wlan1 -m state --state NEW -j DROP`

This copy also drops new connections that try to cross from `wlan1` to hotspot clients on `br0`,
before routing. A `DROP` in `mangle` is unconventional, so the script carries a comment saying it is
deliberate and must not be "cleaned up".

Both go in at step 3, before `wlan1` has an address, and are listed in `rules.want`. Undo removes them
from `rules.want` first, then deletes them, both under `rules.lock`. The **rule guard** checks both
every 2 s, also while a switch holds the radio lock, and re-adds whichever is missing. Each re-add is
logged with the **last time it was seen** and the **repair time**, so any real window is bounded by
the log.

Together they close Jetty (`:::80`, whose `/ajax` checks no login: funcNo 2001 turns on debug mode
for anyone who can reach it), the sidecar, and any other listener to the upstream network.

*To verify while building:* whether `netd` on 4.4 ever flushes `mangle PREROUTING`, and whether it
flushes `filter INPUT`. Neither was observed during the tests.

**Acceptance check on hardware:** from another host on the upstream network, probe `<wlan1 ip>:80`,
`:8088` and `:22345`:

1. With both copies in place: all three must fail.
2. With the `filter` copy deleted: all three must still fail.
3. With the `filter` copy back and the `mangle` copy deleted: all three must still fail.
4. With both deleted at once, during a switch that holds the lock: both copies must be back within
   5 s, and probes must succeed only inside the logged window (see "Rule guard").
5. With both deleted and the guard's repair made to time out (see "Rule guard", "Repair that can't
   complete"): `wlan1` must be down within 5 s, and all probes must fail from then on.

Throughout, the same ports must keep answering from a hotspot client.

#### Hotspot security

`nui-hostapd.conf` (owner `system:wifi`, mode 660; **SELinux blocks `hostapd` from reading
`/data/local/tmp` or `/data/local/nui`**) takes the SSID, hidden flag and access-control files from the
vendor's settings, and sets:

- `ssid=<name>` when the SSID is printable ASCII without leading or trailing spaces, else `ssid2=<hex>`
- `channel=<upstream channel>`, `hw_mode=g`, `ieee80211n=1`, `wmm_enabled=1`
- `auth_algs=1`, `max_num_sta=10` (with these and plain `ssid=`, a phone joined and browsed through the
  repeater on the MF800; without them it couldn't use the hotspot)
- `bridge=br0`
- `ctrl_interface=/data/misc/wifi/nui-hostapd`
- `wpa=2`, `wpa_key_mgmt=WPA-PSK`, `rsn_pairwise=CCMP`
- `wpa_psk=<64 hex>`, computed with `wpa_passphrase <ssid> <password>`, so the plain password isn't
  written to the file

Only the vendor setting `WIFIencrypt=4` (WPA2-CCMP, the current setting) is supported. Open (0), WPA
(1, 2) and WPA2-TKIP (3) are **refused** at step 2 with `result=hotspot_security_unsupported`. The
hotspot is never silently opened or downgraded.

#### LAN move (D1·B)

Triggered at step 9 of `start`, and by `ensure` when a renewed lease overlaps (see "Renewal" below).

**One LAN governs everything.** `run/repeater/lan` holds exactly **one** value: the LAN that is
actually in effect on `br0`. DHCP, the sidecar listener, its allowed origin and `3605`'s
`lan_address` all follow it. The move's *from* and *to* addresses live only in the journal, never in
`lan`. The move runs in this order:

1. Pick the first /24 from `192.168.101.0` to `192.168.110.0` that overlaps neither the upstream
   subnet nor any route on the device. **If none is free** (for example an upstream on
   192.168.0.0/16), step 9 fails with `result=no_free_subnet`, the transaction recovers (R1/R2), and
   the previous session or stock hotspot comes back on its own LAN (R2·D3). No other private ranges
   are tried.
2. Journal `lan_from` and `lan_to`.
3. Re-address `br0` to `<new>.1`. Restart DHCP for the new range: `netd`'s tethering `dnsmasq` gets the
   new range through `ndc tether stop` and `ndc tether start <new>.100 <new>.200`.
4. **Verify** that `br0` has `<new>.1`, then write `lan` **atomically** (temporary file, then rename).
   From this point on, `<new>` is the LAN in effect.
5. **Rebind the sidecar (R2·D4).** Kill our `httpd` and start it again on `<lan>.1:8088`, using the
   same code `heal.sh` uses, which reads `run/repeater/lan`. The sidecar stays LAN-only whatever the
   firewall state. Every firewall rule is interface-based (`br0`, `wlan1`), so none of them hard-code
   the address.
6. Update the vendor's `DHCPrangeLow` / `DHCPrangeHigh` in `mificonfig.json` to match, so the vendor
   UI reports the truth.
7. `3605` reports `lan_address` from `lan`.

Moving back (on `stop`, during recovery, and on a `prev` restore with a different LAN) runs the same
steps towards the target LAN, in the same order, rebinding the sidecar to 192.168.100.1 or the
restored LAN.

**Interrupted move.** If the process dies mid-move, `br0`'s actual address is the ground truth.
`reconcile` reads it, rewrites `lan` to match if they differ, rebinds the sidecar to it, and only then
undoes the journalled move back to `lan_from`, or to 192.168.100 if the whole session is being
stopped. So after any crash the listener, the origin and `3605` agree with `br0` before anything else
happens.

**Renewal.** When `ensure`'s probe loop (every 5 s) finds `run/repeater/lease.pending`, which the
`udhcpc` script writes instead of applying an overlapping lease, it doesn't improvise. Under the
lock, it runs a **renewal transaction**, journalled like `start`:

- Forward deadline 40 s: 30 s to move the LAN, then 10 s to apply the pending lease to `wlan1` and
  rebuild table 100 (including the pref-92+ `to <dns>` rules) and the `dnsmasq` upstreams. A renewal
  that changes only the DNS servers runs the same transaction without a LAN move and without
  re-addressing `wlan1`. Its fallback (`stop`) has its own 90 s, so the
  total is **130 s**.
- If a free /24 exists, the LAN moves to it (steps 1–7 above), and `result=lan_moved_on_renewal`.
- **If no /24 is free, or the renewal transaction fails,** it runs `stop` with
  `result=no_free_subnet` (or the failure). The device returns to the stock hotspot on
  **192.168.100.1**, the address the UI always tries first, so the user always has a reachable
  fallback.
  - The previous lease is not reused, since it may no longer be valid.
  - In *Wi-Fi only*, `nui_nocell` stays, and back-off retries rejoin later.
  - In *Wi-Fi with 4G backup*, the device stays on 4G until a retry succeeds.

**At boot** the vendor recreates `br0` at 192.168.100.1. `reconcile` therefore resets `lan` to
192.168.100 and restores `mificonfig.json`'s range if the journal or the old `lan` value says the LAN
was moved, before deciding whether to resume.

**How the browser follows the move (S7).** The new address is only known after step 8, and by then the
hotspot has already been down since step 4. So the UI can't announce the exact address in advance.
Instead:

- **Before any switch**, the UI warns that if the new network uses the hotspot's addresses, the page
  will move to `http://192.168.101.1/` (or the next free `192.168.10x.1`), and that reconnecting and
  opening the device's gateway address always works.
- **Jetty already follows:** it listens on `:::80`, so the page loads at any `br0` address.
- **The UI uses the page's own host.** `api.js` replaces the hard-coded `DEVICE_HOST = '192.168.100.1'`
  (`newui/js/nui/api.js:18`) with `location.hostname` for both `/ajax` and the sidecar URL (`:134`).
  The hard-coded value stays only as the fallback for local development.
- **No mock fallback at a moved address.** `api.js:80` switches to mock data when a call fails and the
  page isn't at `DEVICE_HOST`. That check must treat every possible LAN address (`192.168.100.1` and
  `192.168.101.1`–`192.168.110.1`) as the device, so a failing call there is an error, never mock
  data.
- **Allowed origin.** `cgi-bin/api` builds `Access-Control-Allow-Origin: http://<lan>.1` from
  `run/repeater/lan` instead of the fixed `http://192.168.100.1` (`nui-api/cgi-bin/api:46,50`).
- **Fresh login.** The session token is stored per origin (`sessionStorage`), so after a move the
  user logs in again at the new address. The UI says so, rather than failing silently.
- **After reconnecting**, the UI reads `lan_address` and `result` from `3605` at the new address. A
  rollback (including `no_free_subnet`) leaves the LAN on 192.168.100.0/24, or on the `prev` session's
  LAN, where `3605` answers again.
- Because the sidecar restarts on every move and undo, in-flight requests fail. The UI retries
  sidecar calls once after a transport error before reporting it.
- **If the page stops answering** (after a move, a renewal stop or a rollback), the UI tells the user to
  try `http://192.168.100.1/` first, then `http://192.168.101.1/`. Every recovery path ends on one of
  the LAN addresses in effect, and every rollback or stop ends on 192.168.100.1.
- **Check on hardware:** simulate a renewal overlap by having the `udhcpc` script report an
  overlapping subnet on renew. Run it once with a free candidate (the LAN moves; the UI follows after
  reconnecting and a fresh login), and once with all candidates blocked by test routes (the session
  stops; the UI answers on 192.168.100.1).

*To verify while building:* which component actually serves DHCP on `br0` in repeater mode, and
whether the vendor app rewrites `mificonfig.json`'s range or re-pushes 192.168.100.1 by itself. Adapt
step 3 to what is observed, and keep the move and its undo journalled.

#### `ensure` (called from the 60 s loop in `heal.sh`; while the repeater is on, its own 5 s probe loop runs too)

The probe loop takes the radio lock **only for the duration of one probe or one recovery action**,
never across sleeps. So `3602` and `3604` get the lock between probes. While a ladder step runs, they
answer "busy" for at most that step's deadline.

- **Probe:** every 5 s, ping the upstream router through `wlan1`. 6 consecutive misses (30 s) is a
  failure.
- **Recovery ladder**, the same in every mode, and **never through the stock 4G hotspot in *Wi-Fi
  only***:
  1. `wpa_cli reassociate`, then renew DHCP. Deadline 30 s.
  2. Restart the uplink only (`wpa_supplicant` and DHCP on `wlan1`), keeping our hotspot up.
     Deadline 60 s.
  3. *Wi-Fi with 4G backup:* after 3 failed ladders (about 5 minutes), run `stop`, which falls back to
     4G, and `result=fallback_4g`. *Wi-Fi only:* keep retrying the uplink with back-off; clients stay
     on our hotspot with no internet; the table-100 blackhole and `nui_nocell` keep them off cellular.
- **Back-off** for retrying the uplink: 2, 5, 10, then every 30 minutes. In backup mode a retry means a
  full `start` (it briefly drops the hotspot). It is attempted only if the network was seen in the last
  scan, and it is cancelled if the user changes the mode.
- **Recovery is reported only after** the channel, lease, routes and DNS have all been refreshed. The
  rule guard keeps the rules. If the upstream changed channel, our `hostapd` is restarted on the new channel first.
- **Rules are not `ensure`'s job.** The rule guard keeps every chain in `rules.want` present, even
  while `ensure` skips its turn because a switch holds the lock.
- **Hold:** while `run/repeater/hold` exists (an upgrade in progress), `ensure` does nothing.
- **Lease renewal** that overlaps the LAN runs the renewal transaction (see "LAN move").
- **Reset guard:** if `/data/mificonfig.json` has disappeared (the reset button), run `stop`, remove
  `nui_nocell`, delete the saved mode and networks, and let the vendor reset finish. This is the one
  case where *Wi-Fi only* ends on the stock 4G hotspot with cellular allowed.

#### `reconcile` (run by `heal.sh` at boot, before the first `ensure`, and whenever the state is inconsistent)

In order, under the lock:

1. If `mificonfig.json` is missing: treat it as a reset (above).
2. If the hold exists and is younger than 30 minutes: stop here.
3. If `run/repeater/commit` exists: finish the roll-forward (see "Mode and profile") and delete it.
   The committed `mode` and `network` now hold, and step 8's resume path brings the session up if
   none is running. `result=ok, committed_after_interrupt`.
4. If `run/repeater/recovery` exists:
   - First remove the flag (normally already gone, because R2c removes it first), then finish the
     unfinished actions the file lists (for example a LAN move back, or a failed `rmmod`).
   - Then check **stock verified** (tether **and** UI), repeating the broadcast if needed.
   - If verified: `recovery=verified`. If no action is left, delete the file; this pass goes on
     through steps 5–8, and step 8 may resume the saved mode from the verified stock hotspot. If
     actions are left (a LAN move back or an `rmmod` that failed again), **the file stays** as
     `recovery=cleanup` with what is left, `3605` reports `recovery=verified`, `cleanup=<actions>`
     and `resume_blocked=cleanup_pending`, and the pass ends without the resume path; the next pass
     retries them. R3 does the same: stock verifying never drops unfinished actions.
   - The verification is bounded like R3: one "stock verified" check under its own 8 s timeout,
     else the broadcast and one R3 wait (`ap_unstick` included) under a single 30 s timeout, so no
     poll, `wget` or `ndc` call can stretch a pass.
   - Otherwise count the attempt in the file, keep it for the next pass, and **end this pass**
     (steps 5–8 don't run, so nothing resumes while recovery is pending).
   - After the third failed pass: `recovery=failed`. Delete the file, write
     `run/repeater/recovery.failed` (holding the current boot id), and fall through to steps 6–7,
     which hand the radio back to the vendor app completely (Decision 12). **In this pass, step 7's
     `stop` neither writes a new `recovery` file nor overwrites `result`**: it logs its outcome and
     leaves the rest to the vendor guard, so the cycle can't repeat forever and `3605` keeps
     reporting the failure. **The pass ends after step 7: no resume.** While `recovery.failed` is
     from the current boot, the resume path (step 8, `ensure`'s back-off) does nothing, and `3605`
     reports `resume_blocked=recovery_failed`. It is cleared by a **user action** (`3602`, `3603`,
     `3604`, including re-selecting the current mode, which the UI offers as "Try again"; `start`,
     `stop`, or the installer's `resume`), by a successful commit, or by a **reboot** (a different
     boot id); after that, resume works as usual.
5. If the journal is not empty: an interrupted transition (crashed before its commit point).
   - First make `lan` match `br0`'s actual address and rebind the sidecar ("Interrupted move").
   - Then recover as a failed transaction would: R1 only if `prev` exists **and** the client-mode
     driver and `wlan1` are still live, otherwise R2/R3 (after a reboot that is always R2/R3, and
     the resume path in step 8 then restarts the committed session). This uses the same 245 s
     budget and the same `recovery` file handling.
   - Drop `mode.pending` and the candidate, and set the block to match the committed `mode`.
   - Set `result=interrupted`.
   - If that recovery left `recovery=pending`, steps 6–7 still run but **the pass ends without the
     resume path**; the next passes handle the `recovery` file as in step 4.
6. If `repeater.on` exists but nothing of ours is running (for example after a reboot): remove the
   flag so the vendor guard works again.
7. If the flag is absent but our processes, rules or interfaces exist: `stop`.
8. **Resume path.** It is driven by the saved mode, **not by the flag**. It is the same code
   `repeater.sh resume` reaches after an upgrade, once steps 1–7 have run. It applies when:
   - the committed `mode` is `wifi` or `wifi_backup`,
   - no session is running,
   - the journal is empty,
   - there is no hold,
   - this pass didn't end early (steps 4 and 5 above), and
   - no `recovery` file exists and no `recovery.failed` from the current boot (the same check guards
     `ensure`'s back-off retries).

   It waits up to **60 s** for the stock hotspot (the handoff state), then runs `start` with the
   committed `network`. If the hotspot doesn't come up in time, it sets
   `result=resume_no_handoff` and leaves the retry to back-off. If `start` itself fails, it schedules
   back-off retries (see `ensure`). In *Wi-Fi only*,
   `nui_nocell` is already in place from `heal.sh`'s first pass and the rule guard, so the stock
   hotspot never carries client traffic or DNS to cellular meanwhile.

After `reconcile`, `nui_nocell` matches the committed `mode`, `lan` matches `br0`, and the sidecar
is bound to `<lan>.1`, normally 192.168.100.1.

### 4. Sidecar API (`nui-api`, new funcNos in the 3600 range)

- `3601 scan` returns a list of networks with SSID, signal (dBm), channel and security.
  - Scan with `iw dev wlan1 scan` while the repeater is on. When it is off, scan through a short-lived
    `wlan1`, or say it isn't available.
  - Mark 5 GHz, WPA3-only and enterprise networks as unsupported.
- `3602 join {ssid, password, hidden, mode?}` hashes the password with `wpa_passphrase`, writes it to
  `wifi/candidate.conf` (never to the saved networks), records `mode.pending`, and runs `start`. The
  candidate becomes a saved network only at commit ("Mode and profile").
- `3603 forget {ssid}`.
- `3604 mode {4g | wifi | wifi_backup}` runs a mode transaction ("Mode and profile"). `mode` changes only
  at commit, and a failed change keeps the previous mode and its block state.
- `3605 status` returns:
  - `repeater_installed`, derived from the device on every call: the installed vendor package is
    the update `install.sh` recorded as ours (SHA-256 and `versionCode`, §2), and `bin/repeater.sh`
    is present. It is never taken from what the last
    install run did. The UI hides the page when it is false.
  - the committed mode, any `mode.pending` (a switch in progress), and the active source
  - the upstream SSID / signal / IP / gateway / channel
  - the hotspot channel
  - `lan_address` (192.168.100.1, or the moved LAN)
  - `result`: the last transition's outcome and failed step, kept across reconnects, so the UI can
    show why a switch was rolled back, and how it was recovered (`restored=prev` or `restored=stock`)
  - `recovery`: `verified`, `pending` (the vendor guard or `heal.sh` is still finishing the recovery)
    or `failed`
  - `resume_blocked`: `recovery_pending`, `recovery_failed` (no automatic resume until a user action
    or reboot), or empty
  - `hold`: true while an upgrade is in progress
  - `guard_state`: `ok`, `degraded` (a repair pass didn't complete and failing closed hasn't taken
    yet; retrying) or `failclosed`
    (§3, "Rule guard")
  - the last rule-guard repair (chain, last seen, repaired), if any
  - the last watchdog event
  - the client count
- Server-side guards, the same as `3001–3005`:
  - validate every field
  - never pass the SSID or password to a shell unquoted (write them to the config file through a
    helper, never with `eval`), and never log them
  - take the repeater lock; answer "busy" while a transition runs
  - `3602` and `3604` answer "switching" only **after** acceptance (lock taken, `mode.pending`
    written, and the block installed and checked if *Wi-Fi only* was requested; see "Mode and
    profile"), then finish in the background. The hotspot is about to drop.
  - Under a valid upgrade hold, `3602`, `3603` and `3604` answer `busy_upgrade`

### 5. UI (`newui/js/nui/`)

- Implement the mockup [`001-assets/wifi-repeater-mockup.html`](001-assets/wifi-repeater-mockup.html).
  Open it in a browser. The dock in the bottom-right corner switches between states, and "ⓘ annotations"
  shows what was cloned from the real UI and what was invented. It covers:
  - an "Internet source" page
  - scan and join screens
  - an uplink card
  - a read-only hotspot channel ("Set by uplink")
  - the source strip on the home page
  - failure states (wrong password, uplink lost)
- **Changes from the mockup:**
  - Show the uplink signal prominently, and warn below about −70 dBm. The tests ran at −62 to −75 dBm,
    and that range lines up with the instability.
  - Before any switch, warn that the page may move to `192.168.10x.1` (see §3, "How the browser follows
    the move"). After reconnecting, read `lan_address` from 3605, and ask for a fresh login at a moved
    address.
  - `api.js` uses the page's own host, and never falls back to mock data at a device address (§3).
  - After any switch, read `result` from 3605. On a rollback, explain why (for example "wrong password",
    "hotspot must use WPA2-AES", or "this network uses every address range the hotspot can move to"
    for `no_free_subnet`), and say whether the previous network was restored.
  - In *Wi-Fi only* without an uplink, say that clients have no internet by design, and offer the
    mode switch.
  - Hide the "Internet source" page when `repeater_installed` is false.

### 6. `heal.sh` changes

`heal.sh` currently sets every file under `/data/local/nui` to 644 and restores the execute bit only for
`heal.sh`, the CGI and `bin/*.sh` (`nui-api/heal.sh:14–17`). Left as it is, that would make the new
binaries non-executable and the saved-network file world-readable. Required changes:

- **Exclude** `wifi/` and `run/repeater/` from the recursive `chmod`, then set them explicitly: dirs
  700; `wpa_supplicant.conf` and every other file there 600; owner root.
- **Explicit execute bits:** `bin/iw`, `bin/wpa_supplicant`, `bin/wpa_cli`, `bin/wpa_passphrase`, plus
  `bin/repeater.sh`.
- `run/repeater.on` stays 644, readable by the vendor app.
- **Post-heal check:** verify those modes and log any mismatch to the sidecar log, and never log file
  contents.
- **First pass at boot:** if the committed `mode` is `wifi`, add `nui_nocell` (§3, "Routing") before
  anything else. Then start the **rule guard** (`repeater.sh guard`, §3).
- **Every pass of the 60 s loop starts with the guard check:** restart the respawn loop if its pid
  is gone. This is the first action of every pass, and it never waits for anything.
- **`reconcile` and `ensure` run in the background**, as separate `setsid` children with their own
  pid files. They are never started twice: a pass skips starting one whose pid is still alive. The
  60 s loop itself therefore never blocks on the radio lock, a recovery (up to 245 s) or a resume
  (up to 345 s), and the ≤ 65 s supervision bound holds at all times. At boot, `reconcile` is
  started once. On later passes it is started again if `run/repeater/recovery` or
  `run/repeater/commit` exists, or if the journal is not empty while nobody holds the radio lock
  (a non-blocking `flock` try: a transaction that died mid-way, which `ensure` leaves to
  `reconcile`), and `ensure` on every pass.
- **Sidecar bind follows the LAN (R2·D4):** start `httpd` on `<lan>.1:8088`, where `<lan>` comes from
  `run/repeater/lan` (default `192.168.100`), instead of the fixed `192.168.100.1:8088`
  (`nui-api/heal.sh:24`). The "already listening" check compares the **address and port**
  (`<lan>.1:8088`), not only `:8088` (`heal.sh:23`). A listener on a stale address is killed and
  restarted.

**No secrets in logs anywhere:** `wpa_supplicant` and `hostapd` run without `-d` / `-dd`, since debug
levels dump keys. Scripts never echo a password, PSK or the `wpa_passphrase` output, and generated
config files carry no comments containing them.

### 7. `uninstall.sh` changes (D3·A)

Before the existing steps, while the device is still reachable:

1. `repeater.sh stop`, which restores the stock hotspot and the original LAN.
2. Stop the rule guard **first** (so it can't re-add anything), then remove `nui_rep_in`, its `mangle`
   twin `nui_rep_in_m`, `nui_nocell`, `nui_rep_fwd`, the NAT rule and
   table-100 rules, in case `stop` couldn't run.
3. `pm uninstall com.mifiservice.hello`, **only** if the installed update is ours, by the same test
   as the installer's classification (§2: exactly our `versionCode`, and the recorded SHA-256 or our
   patch inside it). Any other update is left alone, with a warning saying why.
4. Delete `/data/misc/wifi/nui-hostapd.conf` and `/data/misc/wifi/nui-hostapd/`.
5. Then the existing steps (SMS, boot hook, `/data/local/nui`), then the reboot.
6. **After the reboot, verify stock:** `pm path com.mifiservice.hello` is the `/system` copy, `wlan0`
   is tethered by the vendor hotspot, and the stock UI answers on 192.168.100.1. Report each check.

Removing only the repeater while keeping the rest of mifi-forge is not provided (see Known Gaps).

## Known Gaps

- **Speed.** 0.5–1.3 Mbps through the uplink in this location, with this PC getting about 70 Mbps
  wired on the same network. It is slow even with the hotspot stopped, so the client link itself is
  slow: weak signal, a busy channel (a −33 dBm access point on the same channel), and possibly the
  firmware. The user accepts this. Not addressed here.
- **Uplink reliability is not solved, only mitigated.** Run 1 lost the uplink (`reason=0`, then
  `CONN_FAILED`) for about 7 minutes. Run 2 had 2.6% isolated loss and no disconnects. The watchdog
  mitigates this, but the root cause (signal or firmware) is unknown.
- **`WDI_printRegInfo scenario 2 reasonCode 4`.** Its meaning is not public. It is treated as noise
  based on one 10-minute run. Watch for it in longer tests.
- **No Wi-Fi Direct group owner.** It works on the radio (`p2p_group_add` comes up next to a client),
  but the driver **never sends `NL80211_CMD_NEW_STATION`** for its clients. `wpa_supplicant` never
  starts the WPA handshake, the driver's host side deauths the phone after about 4 s
  (`eLIM_HOST_DEAUTH`, reason 3), and the phone reports "wrong password". A group owner can't be made
  open either, because Wi-Fi Direct requires WPA2.
- **Driver crash to avoid.** `iw dev p2p0 set type __ap` crashes the kernel. The driver's AP conversion
  frees the `p2p0` adapter and then keeps using it (a use-after-free). The device reboots on its own and
  takes no damage, but scripts must never retype `p2p0`.
- **Driver source mismatch.** The analysis used `prima` 3.0.10 source (LineageOS
  `LA.BR.1.2.6_rb1.12`), while the device runs 3.2.3. One known difference: 3.2.3 refuses a second
  *managed* interface.
- **Hotspot settings while repeating.** Changing the Wi-Fi name or password from the UI goes through the
  vendor's `/ajax`, which restarts the hotspot through Android. In repeater mode the sidecar must handle
  these itself: rewrite `nui-hostapd.conf` and restart our `hostapd`. Not designed in detail yet.
- **Open UI questions** carried over from the mockup:
  1. Should "Mobile network" move off the phone tab bar to make room for "Internet source", or should
     the uplink live inside the Wi-Fi tab?
  2. When a network is joined while the mode is "4G only", should the mode switch to "Wi-Fi, 4G backup"
     automatically? The mockup does this.
  3. Should the device detect open upstream networks that have a sign-in (captive) page, or only warn
     about them?
- **No repeater-only removal** (D3·A). Removing the patched vendor app means removing all of mifi-forge.
  Mode "4G only" leaves the patch installed but dormant. Revisit if users who keep the UI and SMS want
  a guaranteed stock vendor app.
- **LAN move is a cross-cutting change for what may be an edge case** (D1·B). Clients lose the UI at
  the old address mid-switch, and the move adds a state to reconcile at boot and after a reset. Revisit
  if overlapping upstream networks turn out to be rare.
- **Upstreams covering all of 192.168.0.0/16 can't be repeated** (R2·D3). Every LAN candidate overlaps,
  so the switch is refused with `no_free_subnet`. Revisit if the networks to repeat are /16 office or
  mesh networks; trying 172.x / 10.x ranges was the rejected alternative.
- **The sidecar restarts on every LAN move and undo** (R2·D4), so in-flight requests fail and the UI
  retries. Revisit if moves turn out frequent (lease renewals flapping).
- **Upstream boundary is not literally continuous** (R2·D2). One flush of either `filter` or `mangle`
  opens nothing, but if `netd` flushed both at once, `:80` would be reachable from the upstream network
  for up to the guard bound (≤ 5 s, to the repair or, when it can't complete, to the guard failing
  closed by taking `wlan1` down), also during a switch, or longer if the guard and its respawn
  loop both die (next gap). The guard log records
  last-seen and repair times. Whether `netd` on 4.4 touches either table is unverified. Revisit if
  testing shows both are flushed together.
- **The cellular block can lapse for up to the guard bound** (R2·D1). If `netd` drops `nui_nocell`, client
  and resolver traffic can reach cellular for up to the guard bound (≤ 5 s), until the guard re-adds it
  (logged). Same bound as the boundary: if the repair can't complete, forwarding from the hotspot
  is blocked by rule 89 within the same ≤ 5 s. The resolver's own lookups (`nui_nocell_out`) have no
  iptables-free fallback, so while the guard stays failed closed in *Wi-Fi only*, `dnsmasq` itself
  may still resolve over cellular (clients' traffic can't follow). Reported as
  `guard_state=failclosed`.
- **A failed switch into *Wi-Fi only* ends on the previous mode** (for example *4G only*), not on
  *Wi-Fi only* with no internet. The user's choice takes effect only when it works once. Revisit if
  users expect the mode to stick even when the first join fails.
- **The rule guard is one more resident loop** (every 2 s, a few `iptables -C` calls). Its CPU and
  battery cost is unmeasured. Measure it during the long run.
- **Upgrade hold expiry.** A hold older than 30 minutes is ignored, so an installer that is still
  running after that (a very slow PC) could see the repeater resume mid-install. The radio lock still
  prevents concurrent radio changes.
- **Boot window in *Wi-Fi only*** (R2·D1). The vendor can bring the stock hotspot up before `heal.sh`'s
  first pass adds `nui_nocell`. During that window, clients and `dnsmasq` can reach cellular. Measure
  it on hardware. Revisit if it turns out long, because then the promise has gaps anyway.
- **`nui_nocell` depends on `xt_owner`** and on knowing `dnsmasq`'s UID on this firmware, both
  unverified (R2·D1). If `xt_owner` is missing, a different way to block the resolver is needed.
- **Patch contract across versions** (R2·D5). An upgrade from a PC without the tools keeps the older
  patched app, so the flag-and-broadcast interface must stay compatible across patch versions. The
  PC also keeps a second APK (the previous patched one) for upgrade rollback. Revisit if the patch has
  to change incompatibly.
- **Jetty is reachable over 4G**, unauthenticated, as it is today. That's an existing issue, not caused
  by this spec; binding Jetty to the LAN (the rejected D2·B) would fix both.
- **Install results depend on the host** (D4·A). A PC with Java and `apktool` gets the repeater and a
  patched vendor app; one without them doesn't. Support has to ask which path ran; the install log
  says so. Revisit if keeping the vendor app stock matters more to most users.
- **Hotspot downtime during a failed switch** can last up to the total deadline: 285 s from the stock
  hotspot, or 410 s (about 7 minutes) when switching networks while repeating. If verification only
  succeeds through the vendor guard and `heal.sh`, add the `reconcile` passes: roughly 3 × 60–105 s,
  approximate and not a guarantee (lock waits and skipped ticks can stretch it; see "Deadlines").
  Typical failures cost under a minute.
- **After `recovery=failed` the repeater stays off until a user action or a reboot** (S3). The saved
  mode is kept, but neither `reconcile` nor the watchdog resumes it on its own, so a hotspot that
  comes back late isn't taken over again and the failure stays visible. The UI's "Try again"
  (re-selecting the current mode) lifts the block.
- **A recovery that ends `failed` has no guaranteed return time** (S3). By then the flag is gone and
  the radio belongs to the vendor app, whose guard keeps retrying on its own, but nothing bounds when
  the hotspot and UI come back. The user's ways back are: reboot the device (power button, or unplug
  and replug), which boots into the stock hotspot; the UI over USB (rndis); or the reset button.
  Revisit if `failed` is ever seen in testing.
- **If the guard and its respawn loop both die,** protection falls back to `heal.sh`'s 60 s loop,
  which doesn't use the radio lock. Loss-to-repair is then ≤ 65 s (to failing closed, if the repair
  can't complete), also during a switch. This is logged.
- **A guard that fails closed cuts the uplink** (S5): until a guard pass completes, clients have no
  internet through Wi-Fi (and in *Wi-Fi only* none at all). That is the chosen trade-off: no
  firewall certainty, no upstream link. A spurious trip under `rules.lock` contention is possible and
  lifts itself on the next complete pass.
- **Switching between 4G and Wi-Fi drops hotspot clients for a few seconds.** The driver has to be
  reloaded either way.
- **The `com.mififorge.REPEATER` broadcast is unprotected,** like the vendor's own
  `com.android.Remote.SET.WIFI`. Acceptable on this device, which has no third-party apps.
- **Fault windows accepted, not handled** (PR #4 review, judged not worth the complexity for a one-person
  device with USB access, a reset button and the stock firmware as fallback). Each needs a crash, an I/O
  failure or a file vanishing at a precise moment; recovery is a reboot or a re-run of `install.sh`:
  - a request worker lost between answering "switching" and its first journal entry (leaves a stale
    `mode.pending`);
  - a crash between deleting the recovery file and writing `recovery.failed`;
  - the saved-profile rename failing at commit (flash full or failing);
  - short mode or forget changes not going through the durable commit record;
  - the guard's "lift" (`ip link set wlan1 up`) failing after a verified fail-close;
  - `ndc tether dns set` rejecting a renewal's DNS servers, or a renewal with no DNS servers;
  - the upgrade checkpoint file disappearing from the PC between saving and rollback;
  - the remaining deadline bookkeeping: commit and cleanup not on one shared absolute deadline.
- **Untested:**
  - captive-portal upstream networks
  - WPA3-only upstream networks (unsupported by this build)
  - hidden upstream SSIDs
  - more than one hotspot client at a time
  - running for hours
  - behaviour across a reboot while in repeater mode
- **Leftovers from testing on the dev unit** in `/data/local/tmp/` (binaries, logs, `sta.conf` with a
  hashed key, a world-writable patched APK). Clean them up when installing the real version.

## Implementation Notes

Built on `moacyrricardo/spec-001-wifi-repeater-impl` (PR #2, stacked on the spec's PR #1). It was first
verified on a PC (shell tests against a stubbed device, CGI tests, the patcher on a synthetic smali
fixture, the headless UI smoke test on mock data). Then **two hardware sessions on the MF800
(2026-12-23/24)** installed it and ran the first real join to completion. They found 15 bugs the PC tests
couldn't see; all are fixed, and the stubs now behave like the device at each of those points (see
"Hardware findings" below). **Most of the acceptance checklist is still open**, listed in PR #2 and to be
run with the owner's OK. Still open: isolation probes, the cellular block's counters, commit-point
crashes and reboots, guard contention, LAN-move renewal, the watchdog ladder and the fall back to 4G,
the reset button, `install.sh`/`uninstall.sh` end to end, client browsing end to end, and a long run.

### How the implementation differed from the spec

- **NAT is a chain.** `-o wlan1 -j MASQUERADE` lives in `nui_rep_nat`, hooked into `nat POSTROUTING`, so the
  rule guard checks and rebuilds it like every other chain.
- **`nui_nocell` is two chains:** `nui_nocell` (FORWARD, `br0 → rmnet+/rmnet_data+`) and `nui_nocell_out`
  (OUTPUT, owner match on `dnsmasq`'s uid). An owner match isn't allowed in a chain reached from FORWARD.
  Both belong to the one `nocell` group in `rules.want` and are added and removed together. `dnsmasq`'s uid
  is read live (`/proc/<pid>/status`), falling back to 9999 (`nobody`, from `dumps/ps.txt`). If the owner
  rule can't be inserted (no `xt_owner`), Wi-Fi only is refused at acceptance (`nocell_unavailable`) rather
  than choosing another blocking method.
- **`rules.want` format:** one line per chain hook, rule, ip rule (keyed by pref) or table-100 route, grouped
  as `boundary`, `nocell` and `session`. Every change and every guard pass is a separate process under a
  single `busybox timeout 1`, with `rules.lock` held by the parent.
- **`result` is machine-readable:** `code=<c> step=<n> restored=<prev|stock> recovery=<…> at=<epoch>` (for
  example `code=wrong_password step=7 restored=prev recovery=verified`). The UI turns it into sentences.
- **Recovery skips the radio when it was never touched:** a failure at steps 2–3 only undoes the rules; it
  sends no broadcast that would restart the stock hotspot. `stop` and the R2 path are otherwise as specified.
  R2c runs `rmmod` under its own hard timeout **first**, then deletes the flag (outside any timeout,
  so it always happens within the slice), then broadcasts. This reverses the S3 follow-up's
  "flag first", which on the device let the vendor guard start the stock AP on top of our driver.
- **Renewals:** any renewed lease that *changed* (not only an overlapping one) goes to `lease.pending` and
  through the renewal transaction, so table 100 and the `dnsmasq` upstreams are always rebuilt from it.
- **3601 while the repeater is off** answers "not available" (allowed by the spec). The UI then offers manual
  entry ("Hidden network…"). Scanning from the stock AP-mode driver or a short-lived `wlan1` is deferred until
  it can be tried on hardware.
- **`repeater_installed`** = `bin/repeater.sh` present and the vendor package is **ours**: a `/data/app`
  update at exactly our versionCode (1001, `NUI_VERSION_CODE` in `mifiservice-patch/build.sh`) whose
  SHA-256 matches the record `run/mifiservice.sha256` that `install.sh` writes after each run. (The
  first version accepted any update at versionCode ≥ 1000, which a vendor update could also match;
  fixed after the post-merge review, S9.)
- **Hotspot settings** come from `/data/mificonfig.json` (`WIFIssid`, `WIFIpassword`, `WIFIencrypt`,
  `WIFIssidhidden`, `DHCPrangeLow/High`, named after the `MifiConfiguration` fields). `nui-hostapd.conf`
  writes the SSID as `ssid2=<hex>`. SSIDs travel as hex everywhere (saved profiles, `network`, `prev`),
  so no SSID is ever quoted into a config file or a shell.
- **The radio lock and children:** every child the script starts closes fds 8 and 9 (`rules.lock` and the
  radio lock). Otherwise a daemon started inside a transaction (`hostapd`, `wpa_supplicant`, `udhcpc`,
  `httpd`) would inherit the lock and hold it forever. The CGI's background continuation is double-forked,
  and started with `"$BB" setsid` rather than through a shell function, so neither the CGI nor its shell
  waits for it. Without this, ash kept saved copies of the CGI's stdout open until the switch ended.
- **Supervision:** `heal.sh` calls `bin/repeater-supervise.sh` once at start and as the first action of
  every 60 s pass of its existing background loop, ahead of the SMS import. It only checks pid files and
  starts setsid children: the guard's respawn loop, `reconcile` (at boot, or while `recovery`/`commit`
  exist) and `ensure`. `ensure` is one long-lived 5 s probe loop that exits by itself in 4G-only mode.
  Mode mismatches found by the post-heal check go to `run/nui-api.log`.
- **Sidecar bind** is shared code, `bin/sidecar-bind.sh`, used by both `heal.sh` and the LAN move.
- **`install.sh`** classifies the vendor app before anything else. On an upgrade it takes the hold and stops
  the repeater before the base copy. `repeater.sh handoff-check` (new) verifies the stock handoff under the
  radio lock before `pm install` (radio exclusively the vendor's + stock verified) and, with `--rollback`,
  before a rollback (radio exclusively the vendor's only); `repeater.sh stock-check` verifies stock after
  either. The four Wi-Fi binaries come from the release, else
  from a local `wifi-tools/build.sh`. On a fresh install that ends without the patched app, the repeater
  scripts are removed from the device so no guard loop runs for nothing. The release pipeline for those
  binaries (GitHub assets + `SHA256SUMS`) is not part of this branch.
- **UI:** "Internet source" is in the side nav and the More sheet, not the phone tab bar (open UI question 1
  left open). Joining from "4G only" selects "Wi-Fi, 4G backup", as the mockup does (open question 2). The
  page and the Overview source strip appear only when 3605 reports `repeater_installed`.
- **Additions:** `repeater.sh scan`, `handoff-check` and `block-sync` commands; a 256 KB rotation for
  `run/repeater.log`; a `--no-repeater` installer flag; test-only hooks (`REPEATER_CRASH_AT` crash points;
  `NUI_TEST_ROOT` in the CGI, which httpd can't set because request headers only reach `HTTP_*` variables).
- **Follow-ups to PR #1's round-5 review (S3, S5, S10)**, made on this branch after the first finish:
  - **S3:** pending and failed `reconcile` passes end without the resume path; `recovery.failed` (boot id)
    blocks automatic resume until a user action or reboot, and `3605` reports `resume_blocked`; the
    terminal pass no longer overwrites the failed `result`; R1's verification is its own probe, not
    "stock verified"; the extra `reconcile` time is stated as approximate. (Its "remove the flag first"
    was reversed on hardware; see R2c above.)
  - **S5:** a guard pass that can't complete is retried every pass; after one (originally two; see the
    post-merge fixes below) the guard fails closed
    without iptables (`wlan1` down while the boundary is wanted, `ip rule 89 iif br0 unreachable` while
    `nui_nocell` is), refuses switches and ladders, reports `guard_state` in `3605`, and lifts it on the
    first complete pass. Bounds: ≤ 5 s / ≤ 65 s to a repair or to failing closed (the first version
    allowed ≤ 9 s / ≤ 69 s on the fail-closed path, which contradicted Decisions 5 and 9).
    The guard's own `rules.lock` wait is now 1 s (it was 2 s in the code). Also: recovery from our own
    state always runs R2 if R1 fails, even when the failure came before step 4′ (it used to only undo the
    rules while `wlan1` was still up).
  - **S10:** `handoff-check` names the radio processes it requires stopped (our `hostapd`, `wpa_supplicant`,
    `udhcpc`/`wlan1`, the `ensure` loop) and leaves the rule guard and sidecar alone; `handoff-check
    --rollback` drops the "UI answering" requirement so a vendor app that never starts Jetty can still be
    rolled back; `install.sh` checks the new vendor app with `stock-check` (tether + Jetty + sidecar, not
    only the tether) and verifies stock after a rollback, reporting a failure with the missing part.
    `install.sh`'s adb flow itself is not host-tested; the decisions it relies on live in `repeater.sh`
    and are.
- **Not done:** step 13's "run `heal.sh` if the vendor service was restarted". No transaction restarts the
  vendor service, so it never applies. Hotspot settings changes while repeating remain a Known Gap.

### Hardware findings (sessions 1–2, 2026-12-23/24)

**Verified on the MF800:**
- The patcher on the real stock APK (MD5 and anchors). The update installs as `/data/app` at versionCode
  1001 and **survives a reboot**. With no flag it behaves exactly like stock.
- `on=true` with the flag: the hotspot stops and the driver unloads within 5 s, and nothing restarts it for
  75 s (several vendor-guard cycles). `on=false` without the flag: the stock hotspot is back within 5 s.
- "To verify while building": `xt_owner` is present, `dnsmasq` runs as UID 9999, `mangle PREROUTING` is
  usable, busybox has `flock` and `timeout`, `/data/local` is 751, and **`hostapd` accepts `ssid2=`**.
  There is no `iptables-restore`, which doesn't matter because chains are hooked in last.
- **First join:** *Wi-Fi with 4G backup* on the home network (called HomeNet here) committed in about 20 s (`result=ok`).
  - Uplink: 192.168.68.148, gateway 192.168.68.1, channel 9, −66 dBm.
  - Our `hostapd` serves the hotspot on `wlan0`, with table 100, the rules and both boundary copies in
    place.
  - `3605` reports `active=wifi`.
  - Client DNS through the hotspot's `dnsmasq` resolved over the uplink.
- Failed attempts recovered to a verified stock hotspot without a reboot once the fixes below were in.

**Bugs found on the device and fixed** (each with a stub change so the host tests model it):
1. **The stock tether is `br0`**, with `wlan0` and `rndis0` as members; `wlan0` is never in
   `ndc tether interface list`. `tethered()` now requires `br0` tethered and `wlan0` enslaved to it.
2. **No `printf`** in Android 4.4's `mksh` or `/system/bin`: a `printf()` shim routes it through busybox.
3. **`wpa_passphrase` 2.11 exits without a terminal**, so the password couldn't be piped in.
   `wifi-tools/build.sh` patches one line, so that without a tty echo counts as off and stdin is read.
4. **`p2p_disabled=1` is a parse error** for our non-P2P `wpa_supplicant`, and it rejected the whole
   profile. It is no longer written.
5. **`wpa_cli` needs `-s`**: by default it binds its reply socket in `/tmp`, which Android lacks. Every
   call now passes `-s <ctrl dir>`.
6. **The driver sets `con_mode=1` as soon as `wlan0` is retyped to AP.** So `con_mode` can't tell our
   session from the stock AP:
   - `session_running` never saw a live session;
   - R2c's `rmmod` skipped the unload, so Android's own driver load then failed ("Failed to load driver
     for softap") and the stock AP got stuck in `ApEnabledState` with no `hostapd`.

   New `our_radio()` (driver loaded and `wlan1` present) replaces it, and `rmmod` unloads whenever the
   flag is up or `wlan1` exists.
7. **R2c order:** unload before deleting the flag (see above).
8. **Our `hostapd` runs as the wifi user (UID 1010)** and can't write a pid file into the root-only
   `run/repeater/`. With no pid file, `ap_up` never passed and recovery never killed it, and the orphan
   held `wlan0`. It is now found and stopped by its `nui-hostapd.conf` command line, and `-P` is
   dropped.
9. **The vendor `hostapd` ignores `ctrl_interface`** ("ctrl_iface not configured!"), so there is no
   socket and `hostapd_cli` can't reach it. The AP counts as up when `wlan0` is in `br0` in AP mode,
   with the socket and `hostapd_cli status` as fallbacks. Consequence: in repeater mode the access-control
   deauth (`acl.sh` → `hostapd_cli deauthenticate`) can't reach our `hostapd`. The iptables MAC block
   still applies, but an already-connected blocked device isn't kicked off the Wi-Fi.
10. **A stale control-socket path** from a killed `hostapd` blocked the next start. It is removed on stop
    and before step 10.
11. **A stock AP restarted outside Android:** after our driver had been used, Android may not restart the
    stock AP at all. Recovery (`ap_unstick`) then kills stale stock `hostapd` processes, loads the driver
    if missing, runs `ndc softap startap` and re-bridges `wlan0`. Step 4 stops such an orphaned stock AP
    with `ndc softap stopap` + `rmmod` when `on=true` doesn't.
12. **`ip route` prints two spaces** in `unreachable default  metric 1000`, so the guard re-added that
    route every 2 s. `route_ok` now squeezes spaces before comparing.
13. Step 10's `wait_for` was as long as the step's own timeout, so the outer timeout sometimes hid the
    real failure code. It now ends 3 s earlier.
14. `wifi-tools/build.sh` had dropped `-D_GNU_SOURCE`, which libnl-tiny's headers need with musl (seen
    on the first real build).
15. `apktool` 3.0.3 has no `--force-manifest`, and with `-r` `versionInfo` is never applied. New
    `axml-versioncode.py` sets versionCode in the binary manifest before signing (seen on the first real
    build).

**Other observations:**
- **The vendor app logs the hotspot password in plain text** to logcat (`WifiApController:
  setWifiApConfig <ssid> <enc> <password>`). That's stock behaviour, readable by anyone with adb.
- **4G had no data connection** during the session (network type `Unknown`), so the fall back to 4G and
  the cellular counters were not tested.
- Pushed APKs must be readable by others (644): with 600, the non-root package checker fails with
  `INSTALL_FAILED_INVALID_APK`.
- `adb shell` with piped input runs in a pseudo-terminal and echoes stdin. Pass secrets through a 600
  file on the device instead.

**Still to measure:** whether one guard pass (about 15 `iptables -C` calls) fits its 1 s critical
section; `ndc tether` re-ranging DHCP and the vendor rewriting `mificonfig.json` (needs a LAN move);
`netd` flushing `mangle`/`filter`.

### Post-merge review fixes (branch `moacyrricardo/spec-001-wifi-repeater-fixes`)

A post-merge review of PR #2 (head `ce97450`) raised 9 findings plus two of PR #1's open items. Each one
was checked against the merged code before it was fixed. One was not a defect: **S7** ("a disconnected
uplink looks healthy"). The probe pings the router bound to `wlan1`, so a disassociated uplink fails
it, and the remaining gap, a router that answers while its internet is down, is allowed by this spec.
The rest were fixed, one commit each:

- **S1 + #1-S10:** rollback no longer depends on the UI.
  - On an upgrade it doesn't run `stop` again: it already ran under the hold.
  - On a fresh install it runs `stop --rollback`, which counts "tethered without the UI" as done.
  - `handoff-check --rollback` is blocked only by a commit or by unfinished radio actions, never by the
    UI alone.
  - `ap_unstick` acts only when netd's `hostapd` or the tether is missing, never just because Jetty is
    down.
  - `install.sh` reports `rolled back`, `rollback not attempted` or `rollback failed`, after checking the
    restored package.
  - The repeater install steps moved to `nui-api/install-lib.sh`, tested by the new
    `tests/install_test.sh`.
- **S2:** the upgrade checkpoint is named by SHA-256 (`MifiService-nui-<sha256>.apk`, listed in
  `SHA256SUMS`, with `LAST_GOOD` naming the last copy seen working). Earlier copies are kept. Each pulled
  copy is checked with `build.sh --verify-ours`: non-empty, exactly versionCode 1001, the patch's
  `com.mififorge.REPEATER` marker present, AOSP platform signer. A failed pull or check aborts the
  repeater upgrade and leaves the package as it is.
- **S3:** the supervisor also starts `reconcile` when the journal is non-empty and the radio lock is free
  (a non-blocking `flock`), so a transaction killed mid-way no longer leaves the hotspot down until a
  reboot. New crash points `after<N>` follow each forward step.
- **S4:** before the commit point, the candidate is copied to `run/repeater/commit.conf`, and the
  roll-forward merges that copy, never the live `candidate.conf`. While a commit file exists or the
  journal is non-empty, 3602/3603/3604 answer `busy`.
- **S5:** the guard reports "failed closed" only once it has verified it (`wlan1` not UP, rule 89
  present). Until then it reports `degraded` and retries. ip rule and route repairs count only after
  `iprule_ok` / `route_ok` confirm them.
- **S6:** a renewal compares the whole lease, DNS included. A DNS-only change goes through the renewal
  transaction, which rebuilds `ndc tether dns set`, `dns.cur` and the "to <dns>" rules, and re-addresses
  `wlan1` only if the address changed.
- **S8:** a recovery whose stock check passes but has actions left keeps its file as `recovery=cleanup`.
  3605 then reports `recovery=verified`, `cleanup=<actions>` and `resume_blocked=cleanup_pending`; the
  next `reconcile` pass finishes the cleanup, and resume waits for it. R3, including `ap_unstick`, runs
  as one process under a single `B_R3` timeout, and reconcile's verification is bounded the same way, so
  recovery stays within its budget.
- **S9:** our vendor-app update is identified exactly (`pkg_is_ours`: versionCode 1001 plus the SHA-256
  record, or the patch marker in a pulled copy). `install.sh` classification, `uninstall.sh` and the
  CGI's `repeater_installed` all use it, so removing the add-on can't uninstall an unrelated vendor
  update.
- **#1-S5:** the guard fails closed after the **first** incomplete pass (`GUARD_FAILS=1`), so the spec's
  ≤ 5 s / ≤ 65 s bounds hold for every outcome, and the spec body says so everywhere.

**Behaviour changes from these fixes:**
- A device installed before them has no `run/mifiservice.sha256`, so the repeater page stays hidden
  until `install.sh` runs again. That run recognises the app by the patch marker (it needs `python3` on
  the PC) and writes the record.
- When nothing confirms the app is ours, `install.sh` skips the repeater with "can't confirm" and keeps
  the installed scripts.
- Fail-closed now comes after a single incomplete pass. A spurious trip under `rules.lock` contention is
  more likely; it lifts on the next complete pass, about 2 s later.

Host tests: patcher 15, `repeater.sh` 55, `install-lib` 9, CGI 30, UI smoke 37. **None of these fixes has
run on the MF800 yet.** `install.sh`'s full adb flow still isn't tested end to end; its decisions live in
`install-lib.sh` and are.

### PR #4 review triage (lightweight mode)

From this review on, the project uses the spec workflow in **lightweight mode**. Reviewer findings are
input, not a gate. Each is verified, then scored "does this happen in real use on this device?". Real
ones are fixed with a test; theoretical fault windows go to Known Gaps in one line. The reasons: the
hardware sessions found 15 real bugs that five spec-review rounds never predicted, and the review rounds
kept finding new layers without converging.

From the review of `0a0ce25`, three findings were real and fixed:
- **S8, the real part:** step 4′ looked up `DL_4p` instead of `DL_4P`, so stopping the old uplink when
  switching networks while repeating had 5 s instead of 15 s.
- **S7:** a ladder restart where `wpa_supplicant` can't start left the session "not running", so
  *Wi-Fi with 4G backup* never fell back to 4G. Such a session now counts as down: ladders keep counting,
  and 3605 reports `active=none`. With the router merely switched off, `wpa_supplicant` stays alive
  scanning, and the fallback already worked.
- **S10:** after a successful install, a flaky second `adb pull` left no install record (repeater page
  hidden). An APK this PC built or checkpointed is now recognised by its hash, and the record is read
  back. An unreadable copy counts as "unsure", which keeps the scripts.

S2, S3, S4, S5 and S6 from that review, and the rest of S8, are listed under Known Gaps ("Fault windows
accepted, not handled").

### Hardware session 3 (2026-12-24/26) and the device fixes

**Verified on the MF800:**
- `install.sh`'s upgrade path ran end to end on the device for the first time: classify as upgrade,
  hold, stop, re-patch, a checkpoint named by SHA-256, then resume. It reported the package and the
  session separately.
- The repeater then stayed up for more than two days on USB power with no reboot (*Wi-Fi with 4G
  backup*).
- **A phone browsed through the repeater** (fast.com about 1.5 Mbps, in line with this uplink), with 4G
  idle the whole time.

**Found on the device and fixed** (branch `moacyrricardo/spec-001-wifi-repeater-device-fixes`, one
commit each, with tests):
- **The hotspot config phones can use:** a phone couldn't use the hotspot until the config matched the
  investigation's proven one (`ieee80211n=1`, `wmm_enabled=1`, `auth_algs=1`, `max_num_sta=10`, plain
  `ssid=`). `write_hostapd_conf` now writes these, with plain `ssid=` when the name is printable ASCII
  and `ssid2=<hex>` otherwise. Session 2 had only proven that `hostapd` starts, not that a phone can
  join.
- **Rule 90 kept the old uplink address** after the lease changed (.148 → .165), because ip rules were
  checked by pref only. Rules are now compared by their full selector, and a stale rule at a pref is
  replaced.
- **Routes flushed about every 2 hours:** each time the lease expired, udhcpc rebound and the `bound`
  branch flushed and re-added `wlan1`'s address. That dropped table 100's routes (repaired by the guard
  within about 2 s) and skipped the renewal transaction when the address changed. While a lease is held,
  `bound` is now handled like `renew`. Why the upstream router lets the lease expire is still to be
  checked on the device.
- **Vendor-app `LedController` (patch edit 6):** in repeater mode the Wi-Fi LED was dark, because the
  vendor app sets it from Android's AP state. Worse, its 5-minute idle standby (on battery) would call
  `setWifiApEnabled(false)` and later `(true)` underneath our `hostapd`; the earlier patch only guarded
  the separate RefreshAlarmReceiver idle-off. While the flag exists, the Wi-Fi LED is forced on, standby
  doesn't start, and `handle_wifi` never starts or stops the vendor AP (a restore only relights the LED).
  The patched APK builds and decompiles to the intended logic. It has not been installed yet, so
  Dalvik's verifier hasn't seen it; `install.sh`'s checkpoint and rollback cover a failure. Cost: while
  repeating on battery, the LEDs never switch off by themselves.

**Other observations:**
- The signal LED shows red in repeater mode (it reflects 4G data). Making it show uplink health is
  feasible with the same mechanism, but not done.
- `iw station dump` doesn't list AP clients on this driver, so association can't be watched that way;
  `dnsmasq`'s leases and conntrack can.

### Change division

No `CONTRIBUTING.md`, so the global conventions apply: the status flip came first, then one concern per
commit (tools build → patcher → engine → sidecar → `heal.sh` → `install.sh` → `uninstall.sh` → `api.js` →
UI → test runner → eval fixes), each pushed as written, with tests landing next to the code they cover.
The whole change is one PR stacked on the spec PR. There is no separate pre-PR: the only enabling change
(`api.js` host/fallback) is its own commit before the UI commit. After the first finish, the round-5
follow-ups (one commit per finding) and the hardware-session fixes (one commit per bug or tightly coupled
pair, each with its test-stub change) landed as further commits on the same branch. The post-merge review
fixes are a separate branch and PR to `main`: one commit per finding (S1 and #1-S10 together, since they
share a root cause), each with its tests and any spec-body correction, followed by this spec-only commit.
