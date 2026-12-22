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
   `wlan1`. Hotspot clients stay on `br0`, 192.168.100.0/24, served by the existing `dnsmasq`.
4. **Three source modes,** matching the mockup: *4G only* (today's behaviour, the repeater is off),
   *Wi-Fi only*, and *Wi-Fi with 4G backup* (the default once a network has been joined).
5. **A watchdog is required, not optional.** It is the answer to the observed uplink drop.
6. **Fail safe.** Any unknown state, or a factory-style reset (the button deleting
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
  installed to `/data/local/nui/bin/`.

### 2. Vendor-app patch (`nui-api/mifiservice-patch/`)

- `patch-mifiservice.py` runs on an `apktool d -r` tree, so resources and the manifest stay as they
  are. Every edit asserts that its anchor occurs exactly once. The edits:
  1. A static `WifiApController.nuiRepeaterOn()` that checks for `/data/local/nui/run/repeater.on`.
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
  `pm uninstall com.mifiservice.hello`.

### 3. `nui-api/bin/repeater.sh` (`start` | `stop` | `ensure` | `status`)

State lives in `/data/local/nui/run/` (root-only). Saved networks go in
`/data/local/nui/wifi/wpa_supplicant.conf`, mode 600, holding the **hashed** PSK from
`wpa_passphrase` rather than plain text.

**`start <network-id>`**, in this order:
1. Refuse if the radio is in a state we didn't create.
2. Create `repeater.on`, then `am broadcast -a com.mififorge.REPEATER --ez on true`. Wait for
   `hostapd` to exit and the `wlan` module to unload.
3. `insmod wlan.ko` and check `con_mode=0`.
4. `iw dev wlan0 set type __ap`, then `iw dev wlan0 interface add wlan1 type __p2pcl`.
   **Never change `p2p0`'s type** (see Known Gaps).
5. Run `wpa_supplicant -B -t -f <log> -iwlan1 -Dnl80211 -c<conf>` with `p2p_disabled=1`. Wait for
   `COMPLETED` and read the channel.
6. Get an address with `busybox udhcpc -i wlan1 -s <script>`. The script only sets the address and
   writes `router`, `dns` and `ip` to a file. It never touches the main table.
7. Write `/data/misc/wifi/nui-hostapd.conf` (owner `system:wifi`, mode 660; **SELinux blocks
   `hostapd` from reading `/data/local/tmp` or `/data/local/nui`**). It copies the vendor's SSID,
   password, hidden flag and access-control files from `mificonfig.json` / `hostapd.conf`, sets
   `channel=<upstream channel>`, `bridge=br0` and `ctrl_interface=/data/misc/wifi/nui-hostapd`. Start
   `/system/bin/hostapd`; it runs in the `hostapd` SELinux domain as user `wifi`.
8. Routing, in table 100:
   - routes: `<upstream subnet> dev wlan1` and `default via <router> dev wlan1`
   - rules: `from <wlan1 ip>` (pref 90), `iif br0` (pref 91), and **`to` each `dnsmasq` upstream
     server** (pref 92+). `dnsmasq`'s own queries come from the device itself and otherwise use the
     main table, which may have no default route at all. Better still, point `dnsmasq` at the
     upstream's DNS with `ndc tether dns set`.
   - firewall: chain `nui_rep_fwd` (`br0 → wlan1` ACCEPT, `wlan1 → br0` ESTABLISHED,RELATED), inserted
     **after** `nui_acl_fwd` so blocked devices stay blocked; NAT with
     `-t nat POSTROUTING -o wlan1 -j MASQUERADE`.
9. Run `heal.sh` if the vendor service was restarted.

**`stop`:** tear down in reverse. Kill our `hostapd` and `wpa_supplicant`, remove the rules, table and
chains. Run `rmmod wlan`, or let Android reload it. Remove `repeater.on`, then
`am broadcast … --ez on false`. The vendor app's guard also brings the stock hotspot back within
about 20 s.

**`ensure`** (from the existing 60 s loop in `heal.sh`; more often while the repeater is on):
- **Watchdog.** Ping the upstream router through `wlan1`. After about 30 s without a reply:
  1. `wpa_cli reassociate`, then renew DHCP.
  2. If that fails, `stop` and `start` again.
  3. In *Wi-Fi with 4G backup* mode, after N failures, `stop` (fall back to 4G) and retry the uplink
     with a back-off.
- Re-apply the routing and firewall pieces if `netd` dropped them.
- **Reset guard.** If `/data/mificonfig.json` has disappeared (the reset button), call `stop` and clear
  `repeater.on` and the saved mode.
- **Subnet guard.** If the upstream subnet overlaps 192.168.100.0/24, refuse to start. Better: move the
  LAN, which means changing the vendor's DHCP range and `br0`.

### 4. Sidecar API (`nui-api`, new funcNos in the 3600 range)

- `3601 scan` returns a list of networks with SSID, signal (dBm), channel and security.
  - Scan with `iw dev wlan1 scan` while the repeater is on. When it is off, scan through a short-lived
    `wlan1`, or say it isn't available.
  - Mark 5 GHz, WPA3-only and enterprise networks as unsupported.
- `3602 join {ssid, password, hidden}` hashes the password with `wpa_passphrase`, saves it, and runs
  `start`.
- `3603 forget {ssid}`.
- `3604 mode {4g | wifi | wifi_backup}`.
- `3605 status` returns the mode, the active source, the upstream SSID / signal / IP / gateway /
  channel, the hotspot channel, the last watchdog event and the client count.
- Server-side guards, the same as `3001–3005`: validate every field; never pass the SSID or password to
  a shell unquoted (write them to the config file through a helper, never with `eval`); refuse while a
  `start` or `stop` is in progress (a lock file).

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
- **A change from the mockup:** show the uplink signal prominently and warn below about −70 dBm. The
  tests ran at −62 to −75 dBm, and that range lines up with the instability.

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
