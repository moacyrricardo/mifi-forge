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
   overlaps the hotspot LAN, the repeater moves the LAN to a free /24 and moves it back on `stop`. Every
   upstream network can be repeated, at the cost of the management address changing while the move is
   in effect (see Implementation §3, "LAN move"). The sidecar follows the move by rebinding to the new
   LAN address, so it stays LAN-only (R2·D4). If no candidate /24 is free (an upstream covering
   192.168.0.0/16), the switch is refused and rolled back with `result=no_free_subnet` (R2·D3).
5. **Three source modes,** matching the mockup: *4G only* (today's behaviour, the repeater is off),
   *Wi-Fi only*, and *Wi-Fi with 4G backup* (the default once a network has been joined). **Wi-Fi only
   never uses cellular,** including during retries and if routing breaks; the only exception is the
   reset button, which returns the device to stock. Whenever the repeater isn't running in *Wi-Fi
   only* (at boot, after a failed or interrupted switch), the stock hotspot still comes up so the UI
   stays reachable, but a cellular block owned by the saved mode (`nui_nocell`) keeps clients and
   their DNS off cellular. Clients see "connected, no internet" until the uplink returns (R2·D1). The
   one gap is a boot window before `heal.sh` first runs (Known Gaps).
6. **A watchdog is required, not optional.** It is the answer to the observed uplink drop.
7. **Switches are transactions.** Every step has a deadline and an undo, and the whole transaction,
   undo included, has one total deadline. A failed switch rolls back to the previous working state
   (the stock hotspot, or the repeater session that was running before, when switching networks
   while repeating), verifies it, releases the lock, and leaves a result the UI can read after
   reconnecting.
8. **One owner of the radio at a time.** The flag file decides whether the vendor app or the repeater
   owns the radio. It is reconciled at boot, after a reset, and after an interrupted switch. A live
   lock holder is never displaced.
9. **The upstream side is untrusted** (PR #1 review, D2·A). No new inbound connections are accepted
   on `wlan1`, without exception: the boundary exists as two independent copies (`filter` and
   `mangle`), so losing either one opens nothing (R2·D2). The hotspot is always WPA2/AES, and an
   unsupported setting is refused rather than opened.
10. **Install by default, skip cleanly** (D4·A). `install.sh` adds the repeater when the PC has the
    patching tools and the stock vendor app checks out; otherwise it installs the rest and says why
    the repeater was skipped. **An upgrade keeps the working state** (R2·D5): re-running the
    installer from a PC without the tools never removes a repeater that is already installed.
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
- **Upgrade:** the installed package is our update: AOSP-test-key signer and our `versionCode` (above 1).
- Anything else (another update, a different signer): the repeater is skipped with a warning, as in a
  failed preflight.

**On an upgrade,** before the base install copies anything:

1. `repeater.sh stop` runs, so the device is on the stock hotspot with the LAN back on
   192.168.100.0/24. The saved `mode` and networks are **kept**.
2. The base install runs as today. It copies over the existing stash (`install.sh:71–81`) and restarts
   `heal.sh` (`install.sh:112–114`).
3. The preflight below runs. **If it skips** (missing tools, for example), the installed update stays
   in place, and the repeater keeps working with the new scripts.
4. At the end, `reconcile` resumes the saved mode.

The flag-and-broadcast interface between `repeater.sh` and the patched app (`repeater.on`,
`com.mififorge.REPEATER` with `on`) is a **stable contract**. A newer `repeater.sh` must work with an
older patched app, because an upgrade from a PC without the tools keeps the older patched app. Any change to
that contract needs a new broadcast name and a check in the preflight.

`repeater_installed` (§4) is derived **from the device** every time (our signer and version on the
installed package, plus `bin/repeater.sh` present), never from what the last install run did.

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
saved (`webui-backup/mifiservice-apk-nui/`). The step is logged. If anything after that point fails:

1. `repeater.sh stop` runs **first**, so the flag is gone and the LAN is back on 192.168.100.0/24
   before the vendor app changes underneath it.
2. **Fresh install:** `pm uninstall com.mifiservice.hello`. **Upgrade:** `pm install -r` of the saved
   previous patched APK, so the device lands on the last working version, not on stock.
3. Restart the vendor service, run `heal.sh`, check that the stock hotspot is tethered, and report
   what was rolled back. On an upgrade, `reconcile` then resumes the saved mode. The base install is
   left in place.

When the device has no repeater (a fresh install whose preflight skipped, or a rolled-back fresh
install), the sidecar reports `repeater_installed=false` (§4) and the UI hides the "Internet source"
page.

### 3. `nui-api/bin/repeater.sh` (`start` | `stop` | `ensure` | `status` | `reconcile`)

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
  - `prev`: when switching networks while repeating, the session being replaced (network id, mode,
    LAN), so a failed switch can restore it (S1)
- **Saved networks** live in `/data/local/nui/wifi/wpa_supplicant.conf` (dir 700, file 600). Each
  network holds the **hashed** PSK from `wpa_passphrase`, never the plain password. Every file here is
  created with `umask 077` and is excluded from `heal.sh`'s permission sweep (§6).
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

#### Accepted starting states

`start` runs only from one of these, each verified, never assumed:

- **Stock handoff:** the vendor hotspot is up (`hostapd` running from `netd`, `con_mode=1`, `wlan0`
  tethered), `repeater.on` is absent, and the journal is empty.
- **Our own state:** the flag, journal and live radio all agree, and a session is running (switching
  networks while repeating). This is the **active-to-active handoff** (S1):
  - Before anything else, the running session (network id, mode, LAN) is written to `run/repeater/prev`.
  - Steps 4–6 are replaced by one step, **4′**: stop only the old uplink and its routing (old
    `wpa_supplicant`, lease, table 100, NAT, our `hostapd`). The driver stays loaded in client mode,
    `wlan0` stays `__ap`, and `wlan1` is kept. `nui_rep_in`, its `mangle` twin and `nui_nocell` stay in
    place throughout.
  - Steps 7–13 then run for the new network.
  - **Undo restores the previous session, not the stock hotspot:** steps 7–12 run again with the
    network and LAN from `prev`, and step 12's probe must pass. Only if that restore also fails does
    the device fall back to the stock handoff, with `nui_nocell` kept in *Wi-Fi only*.
  - `result` records both outcomes (for example `wrong_password, restored=prev`). After a restored LAN
    move it is readable at the restored LAN's address.

Anything else (for example the flag present but the driver in AP mode, or the journal incomplete)
goes to `reconcile` first. AP conversion runs only on a `wlan0` that exists, is `managed`, and with
`con_mode=0`. **`p2p0` is never retyped.**

#### `start <network-id>`: a transaction

Each step records itself in the journal before it acts, has a deadline, and has an undo. On any
failure or timeout:

1. The completed steps are undone in reverse.
2. The previous working state is restored and verified. From the stock handoff, that means removing
   the flag, then `am broadcast … --ez on false`, then checking that `wlan0` is tethered again within
   30 s. From our own state, it means the `prev` session (above).
3. `result` gets the error.
4. The lock is released.

**Deadlines (S3).** The forward steps 3–12 add up to **175 s**. The undo has its own budget of
**90 s**, which includes the 30 s tether check, or a `prev` restore (steps 7–12 for the old network,
capped at 90 s). With the 10 s lock wait, the **total deadline is 275 s**, enforced by the transaction
itself. Once the total is reached, the remaining undo steps run without waiting for their checks,
`result=timeout` is written, and the process exits, which releases the lock. The worst case is about
4½ minutes without a hotspot on a failed attempt. A typical failure (a wrong password at step 7) costs
under a minute.

| # | Step | Deadline | Undo |
|---|------|----------|------|
| 1 | Verify the accepted starting state; take the lock | 10 s (lock wait) | release the lock |
| 2 | Pre-check the upstream: the saved network exists, and the hotspot settings are supported (WPA2/AES, see "Hotspot security") | n/a | none |
| 3 | Insert `nui_rep_in` and its `mangle` twin (see "Upstream boundary") **before** `wlan1` gets any address | 5 s | remove both chains |
| 4 | Create `repeater.on`, broadcast `on=true`, wait for `hostapd` to exit and the `wlan` module to unload | 20 s | remove the flag, broadcast `on=false` |
| 5 | `insmod wlan.ko`, check `con_mode=0` | 15 s | `rmmod wlan` |
| 6 | `iw dev wlan0 set type __ap`, then `iw dev wlan0 interface add wlan1 type __p2pcl` | 10 s | `iw dev wlan1 del`, `rmmod wlan` |
| 7 | `wpa_supplicant -B -t -f <log> -iwlan1 -Dnl80211 -c<conf>` (`p2p_disabled=1`, **no `-d`**), wait for `COMPLETED`, read the channel | 30 s | `wpa_cli terminate` |
| 8 | `busybox udhcpc -i wlan1 -s <script>`. The script only sets the address and writes `ip`, `router`, `subnet` and `dns`; it never touches the main table | 20 s | release the lease, clear the address |
| 9 | If the upstream subnet overlaps the LAN, **move the LAN** (see "LAN move"); if no candidate is free, fail with `result=no_free_subnet` | 30 s | move the LAN back |
| 10 | Write `/data/misc/wifi/nui-hostapd.conf` and start `/system/bin/hostapd` (see "Hotspot security"); wait for `AP-ENABLED` | 20 s | kill our `hostapd`, delete the config |
| 11 | Routing and firewall (see "Routing"); point `dnsmasq` at the upstream DNS with `ndc tether dns set` | 10 s | remove rules, table and chains; restore the DNS servers |
| 12 | Probe: the upstream router answers, and a DNS lookup through `dnsmasq` succeeds | 15 s | none (the steps above unwind) |
| 13 | Write `mode`, set `result=ok`, clear the journal, release the lock; run `heal.sh` if the vendor service was restarted | n/a | none |

`stop` is the same transaction run as undo: it unwinds whatever the journal and the live state show,
in reverse, then restores the stock hotspot and verifies it. It always ends with no `repeater.on`,
an empty journal, the LAN back on 192.168.100.0/24, and `result` set. **`stop` never removes
`nui_nocell`**: only a mode change (3604) or the reset guard does (see "Routing").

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
- `heal.sh` adds it on its **first pass** whenever `mode=wifi`, before `reconcile`. `ensure` and every
  `heal.sh` loop re-apply it.
- `stop`, undo, rollback and `reconcile` **never** remove it. Only a mode change through 3604 (to `4g`
  or `wifi_backup`) or the reset guard does.
- So whenever the repeater isn't running in *Wi-Fi only* (boot, a failed switch, an interrupted one),
  the stock hotspot is up, the UI at 192.168.100.1 is reachable to change the mode, and clients get
  no internet.

*To verify while building:* that this kernel has `xt_owner` (`-m owner`), and which UID `dnsmasq`
runs as on this firmware (`ps` while tethering). If `xt_owner` is missing, stop and ask before
choosing another way to block the resolver.

**Acceptance check on hardware:** in *Wi-Fi only* with the uplink unavailable:

- a client joins and reaches the UI, and has no internet;
- the `nui_nocell` counters and the `rmnet` interface counters show no client or resolver traffic
  reaching cellular.

Repeat after a reboot and after a failed switch (wrong password), and measure the **boot window**:
the time from the vendor hotspot coming up to `heal.sh`'s first pass.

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

Both go in at step 3, before `wlan1` has an address. Undo removes both. `ensure` checks both on every
pass (every 5 s while repeating) and re-adds whichever is missing. Each re-apply is logged with the
**last time both copies were seen** and the **repair time**, so any real window is bounded by the log.

Together they close Jetty (`:::80`, whose `/ajax` checks no login: funcNo 2001 turns on debug mode
for anyone who can reach it), the sidecar, and any other listener to the upstream network.

*To verify while building:* whether `netd` on 4.4 ever flushes `mangle PREROUTING`, and whether it
flushes `filter INPUT`. Neither was observed during the tests.

**Acceptance check on hardware:** from another host on the upstream network, probe `<wlan1 ip>:80`,
`:8088` and `:22345`:

1. With both copies in place: all three must fail.
2. With the `filter` copy deleted: all three must still fail.
3. With the `filter` copy back and the `mangle` copy deleted: all three must still fail.

Throughout, the same ports must keep answering from a hotspot client.

#### Hotspot security

`nui-hostapd.conf` (owner `system:wifi`, mode 660; **SELinux blocks `hostapd` from reading
`/data/local/tmp` or `/data/local/nui`**) takes the SSID, hidden flag and access-control files from the
vendor's settings, and sets:

- `channel=<upstream channel>`
- `bridge=br0`
- `ctrl_interface=/data/misc/wifi/nui-hostapd`
- `wpa=2`, `wpa_key_mgmt=WPA-PSK`, `rsn_pairwise=CCMP`
- `wpa_psk=<64 hex>`, computed with `wpa_passphrase <ssid> <password>`, so the plain password isn't
  written to the file

Only the vendor setting `WIFIencrypt=4` (WPA2-CCMP, the current setting) is supported. Open (0), WPA
(1, 2) and WPA2-TKIP (3) are **refused** at step 2 with `result=hotspot_security_unsupported`. The
hotspot is never silently opened or downgraded.

#### LAN move (D1·B)

Triggered at step 9, and by `ensure` if a renewed lease ever overlaps:

1. Pick the first /24 from `192.168.101.0` to `192.168.110.0` that overlaps neither the upstream
   subnet nor any route on the device. **If none is free** (for example an upstream on
   192.168.0.0/16), step 9 fails with `result=no_free_subnet`, the transaction undoes, and the
   previous hotspot or session comes back on its own LAN (R2·D3). No other private ranges are tried.
2. Record the old and new LAN in `run/repeater/lan` (journalled).
3. Re-address `br0` to `<new>.1`. Restart DHCP for the new range: `netd`'s tethering `dnsmasq` gets the
   new range through `ndc tether stop` and `ndc tether start <new>.100 <new>.200`. The vendor's
   `DHCPrangeLow` / `DHCPrangeHigh` in `mificonfig.json` are updated to match, so the vendor UI reports
   the truth.
4. **Rebind the sidecar (R2·D4).** Kill our `httpd` and start it again on `<new>.1:8088`, using the
   same code `heal.sh` uses, which reads `run/repeater/lan`. The sidecar stays LAN-only whatever the
   firewall state. Every firewall rule is interface-based (`br0`, `wlan1`), so none of them hard-code
   the address.
5. `3605` reports `lan_address`.

Moving back (on `stop`, on undo, and on a `prev` restore with a different LAN) runs the same steps in
reverse, including rebinding the sidecar to 192.168.100.1 (or the restored LAN).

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
  sidecar calls once after a transport error before reporting it. **At boot** the vendor recreates `br0` at
192.168.100.1. `reconcile` therefore restores `mificonfig.json`'s range if `run/repeater/lan` says it
was moved, before deciding whether to resume.

*To verify while building:* which component actually serves DHCP on `br0` in repeater mode, and
whether the vendor app rewrites `mificonfig.json`'s range or re-pushes 192.168.100.1 by itself. Adapt
step 3 to what is observed, and keep the move and its undo journalled.

#### `ensure` (called from the 60 s loop in `heal.sh`; while the repeater is on, its own 5 s probe loop runs inside the lock rules)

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
- **Recovery is reported only after** the channel, lease, routes, DNS and `nui_rep_in` have all been
  refreshed. If the upstream changed channel, our `hostapd` is restarted on the new channel first.
- **Re-apply** the routing, both copies of the upstream boundary, `nui_rep_fwd`, NAT and (in *Wi-Fi
  only*) `nui_nocell` if `netd` dropped them. Log each re-apply with the last-seen-good time and the
  repair time.
- **Reset guard:** if `/data/mificonfig.json` has disappeared (the reset button), run `stop`, remove
  `nui_nocell`, delete the saved mode and networks, and let the vendor reset finish. This is the one
  case where *Wi-Fi only* ends on the stock 4G hotspot with cellular allowed.

#### `reconcile` (run by `heal.sh` at boot, before the first `ensure`, and whenever the state is inconsistent)

1. If `mificonfig.json` is missing: treat it as a reset (above).
2. If the journal is not empty: an interrupted transition. Undo it fully (`stop`), and set
   `result=interrupted`.
3. If `repeater.on` exists but nothing of ours is running (for example after a reboot): remove the flag
   so the vendor guard works again. Then, if the saved mode is `wifi` or `wifi_backup`, wait for the
   stock hotspot to come up (the handoff state) and run `start`. In *Wi-Fi only*, `nui_nocell` is
   already in place from `heal.sh`'s first pass, so the stock hotspot never carries client traffic or
   DNS to cellular while this happens.
4. If the flag is absent but our processes, rules or interfaces exist: `stop`.

`reconcile` never removes `nui_nocell`. It also rebinds the sidecar to whatever `run/repeater/lan`
says after its undo, normally 192.168.100.1.

### 4. Sidecar API (`nui-api`, new funcNos in the 3600 range)

- `3601 scan` returns a list of networks with SSID, signal (dBm), channel and security.
  - Scan with `iw dev wlan1 scan` while the repeater is on. When it is off, scan through a short-lived
    `wlan1`, or say it isn't available.
  - Mark 5 GHz, WPA3-only and enterprise networks as unsupported.
- `3602 join {ssid, password, hidden}` hashes the password with `wpa_passphrase`, saves it, and runs
  `start`.
- `3603 forget {ssid}`.
- `3604 mode {4g | wifi | wifi_backup}`.
- `3605 status` returns:
  - `repeater_installed`, derived from the device on every call: our signer and version on the
    installed vendor package, and `bin/repeater.sh` present. It is never taken from what the last
    install run did. The UI hides the page when it is false.
  - the mode and the active source
  - the upstream SSID / signal / IP / gateway / channel
  - the hotspot channel
  - `lan_address` (192.168.100.1, or the moved LAN)
  - `result`: the last transition's outcome and failed step, kept across reconnects, so the UI can
    show why a switch was rolled back
  - the last watchdog event
  - the client count
- Server-side guards, the same as `3001–3005`:
  - validate every field
  - never pass the SSID or password to a shell unquoted (write them to the config file through a
    helper, never with `eval`), and never log them
  - take the repeater lock; answer "busy" while a transition runs
  - `3602` and `3604` return at once with "switching" (the hotspot is about to drop) and finish in the
    background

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
- **First pass at boot:** if the saved `mode` is `wifi`, add `nui_nocell` (§3, "Routing") before
  anything else. Then call `repeater.sh reconcile` once, then `repeater.sh ensure` from the existing
  loop. Every loop re-applies `nui_nocell` in *Wi-Fi only*.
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
2. Remove `nui_rep_in`, its `mangle` twin `nui_rep_in_m`, `nui_nocell`, `nui_rep_fwd`, the NAT rule and
   table-100 rules, in case `stop` couldn't run.
3. `pm uninstall com.mifiservice.hello`, **only** if the installed update is ours (AOSP-test-key signer
   and our version number). Any other update is left alone, with a warning.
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
  until the next `ensure` pass (at most 5 s while repeating). The re-apply log records last-seen-good
  and repair times. Whether `netd` on 4.4 touches either table is unverified. Revisit if testing shows
  both are flushed together.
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
- **Hotspot downtime during a switch** can last up to the total deadline (275 s, about 4½ minutes) on a
  failed attempt that also has a slow undo, before the rollback restores it. A typical failure, such as
  a wrong password, costs under a minute.
- **Switching between 4G and Wi-Fi drops hotspot clients for a few seconds.** The driver has to be
  reloaded either way.
- **The `com.mififorge.REPEATER` broadcast is unprotected,** like the vendor's own
  `com.android.Remote.SET.WIFI`. Acceptable on this device, which has no third-party apps.
- **Untested:**
  - captive-portal upstream networks
  - WPA3-only upstream networks (unsupported by this build)
  - hidden upstream SSIDs
  - more than one hotspot client at a time
  - running for hours
  - behaviour across a reboot while in repeater mode
- **Leftovers from testing on the dev unit** in `/data/local/tmp/` (binaries, logs, `sta.conf` with a
  hashed key, a world-writable patched APK). Clean them up when installing the real version.
