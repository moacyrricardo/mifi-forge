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
   in effect (see Implementation §3, "LAN move").
5. **Three source modes,** matching the mockup: *4G only* (today's behaviour, the repeater is off),
   *Wi-Fi only*, and *Wi-Fi with 4G backup* (the default once a network has been joined). **Wi-Fi only
   never uses cellular,** including during retries and if routing breaks; the only exception is the
   reset button, which returns the device to stock.
6. **A watchdog is required, not optional.** It is the answer to the observed uplink drop.
7. **Switches are transactions.** Every step has a deadline and an undo. A failed switch rolls back to
   the previous working hotspot, releases the lock, and leaves a result the UI can read after
   reconnecting.
8. **One owner of the radio at a time.** The flag file decides whether the vendor app or the repeater
   owns the radio. It is reconciled at boot, after a reset, and after an interrupted switch.
9. **The upstream side is untrusted** (PR #1 review, D2·A). No new inbound connections are accepted
   on `wlan1`. The hotspot is always WPA2/AES, and an unsupported setting is refused rather than
   opened.
10. **Install by default, skip cleanly** (D4·A). `install.sh` adds the repeater when the PC has the
    patching tools and the stock vendor app checks out; otherwise it installs the rest and says why
    the repeater was skipped.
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

#### Install flow in `install.sh` (D4·A)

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
(`webui-backup/mifiservice-apk-stock/`) and the step is logged. If anything after that point fails,
`install.sh` runs `pm uninstall com.mifiservice.hello`, restarts the vendor service, runs `heal.sh`,
and reports that the repeater was rolled back. The base install is left in place.

When the repeater is skipped, the sidecar reports `repeater_installed=false` (§4) and the UI hides the
"Internet source" page.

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
  - `lan`: the LAN currently in effect (see "LAN move")
- **Saved networks** live in `/data/local/nui/wifi/wpa_supplicant.conf` (dir 700, file 600). Each
  network holds the **hashed** PSK from `wpa_passphrase`, never the plain password. Every file here is
  created with `umask 077` and is excluded from `heal.sh`'s permission sweep (§6).
- **One lock** `run/repeater.lock`, taken with `flock` and a timeout by `start`, `stop`, `reconcile`,
  every sidecar action that touches the radio, **and** `ensure`. `ensure` skips its turn when the
  lock is busy. A lock is stale when its holder's PID is gone, or when it is older than the longest
  transition deadline (120 s).

#### Accepted starting states

`start` runs only from one of these, each verified, never assumed:

- **Stock handoff:** the vendor hotspot is up (`hostapd` running from `netd`, `con_mode=1`, `wlan0`
  tethered), `repeater.on` is absent, and the journal is empty.
- **Our own state:** the flag, journal and live radio all agree (switching networks while repeating).

Anything else (for example the flag present but the driver in AP mode, or the journal incomplete)
goes to `reconcile` first. AP conversion runs only on a `wlan0` that exists, is `managed`, and with
`con_mode=0`. **`p2p0` is never retyped.**

#### `start <network-id>`: a transaction

Each step records itself in the journal before it acts, has a deadline, and has an undo. On any
failure or timeout, the completed steps are undone in reverse, the previous working hotspot is
restored (normally the stock one: remove the flag, then `am broadcast … --ez on false`, then check
that `wlan0` is tethered again within 30 s), `result` gets the error, and the lock is released. The
user loses the hotspot for the length of the attempt (up to about 2 minutes), then gets it back.

| # | Step | Deadline | Undo |
|---|------|----------|------|
| 1 | Verify the accepted starting state; take the lock | 10 s (lock wait) | release the lock |
| 2 | Pre-check the upstream: the saved network exists, and the hotspot settings are supported (WPA2/AES, see "Hotspot security") | n/a | none |
| 3 | Insert `nui_rep_in` (see "Upstream boundary") **before** `wlan1` gets any address | 5 s | remove the chain |
| 4 | Create `repeater.on`, broadcast `on=true`, wait for `hostapd` to exit and the `wlan` module to unload | 20 s | remove the flag, broadcast `on=false` |
| 5 | `insmod wlan.ko`, check `con_mode=0` | 15 s | `rmmod wlan` |
| 6 | `iw dev wlan0 set type __ap`, then `iw dev wlan0 interface add wlan1 type __p2pcl` | 10 s | `iw dev wlan1 del`, `rmmod wlan` |
| 7 | `wpa_supplicant -B -t -f <log> -iwlan1 -Dnl80211 -c<conf>` (`p2p_disabled=1`, **no `-d`**), wait for `COMPLETED`, read the channel | 30 s | `wpa_cli terminate` |
| 8 | `busybox udhcpc -i wlan1 -s <script>`. The script only sets the address and writes `ip`, `router`, `subnet` and `dns`; it never touches the main table | 20 s | release the lease, clear the address |
| 9 | If the upstream subnet overlaps the LAN, **move the LAN** (see "LAN move") | 30 s | move the LAN back |
| 10 | Write `/data/misc/wifi/nui-hostapd.conf` and start `/system/bin/hostapd` (see "Hotspot security"); wait for `AP-ENABLED` | 20 s | kill our `hostapd`, delete the config |
| 11 | Routing and firewall (see "Routing"); point `dnsmasq` at the upstream DNS with `ndc tether dns set` | 10 s | remove rules, table and chains; restore the DNS servers |
| 12 | Probe: the upstream router answers, and a DNS lookup through `dnsmasq` succeeds | 15 s | none (the steps above unwind) |
| 13 | Write `mode`, set `result=ok`, clear the journal, release the lock; run `heal.sh` if the vendor service was restarted | n/a | none |

`stop` is the same transaction run as undo: it unwinds whatever the journal and the live state show,
in reverse, then restores the stock hotspot and verifies it. It always ends with no `repeater.on`,
an empty journal, the LAN back on 192.168.100.0/24, and `result` set.

#### Routing

Table 100:

- `<upstream subnet> dev wlan1`, `default via <router> dev wlan1`, and an **`unreachable default`
  route with a higher metric**. If the real default disappears, lookups still end in table 100 and
  fail, instead of falling through to the main table and onto 4G.
- rules: `from <wlan1 ip>` (pref 90), `iif br0` (pref 91), and `to` each `dnsmasq` upstream server
  (pref 92+).

In *Wi-Fi only* mode, `nui_rep_fwd` also has `-i br0 -o rmnet+ -j DROP` and `-i br0 -o rmnet_data+
-j DROP`, so client traffic can never reach cellular, even if the rules above are lost.

`nui_rep_fwd` (`br0 → wlan1` ACCEPT, `wlan1 → br0` ESTABLISHED,RELATED) goes **after** `nui_acl_fwd`,
so blocked devices stay blocked. NAT is `-t nat POSTROUTING -o wlan1 -j MASQUERADE`.

#### Upstream boundary (D2·A)

`nui_rep_in` goes at the top of `INPUT`:

- `-i wlan1 -m state --state ESTABLISHED,RELATED -j ACCEPT`
- `-i wlan1 -p udp --sport 67 --dport 68 -j ACCEPT` (DHCP replies)
- `-i wlan1 -j DROP`

It goes in before `wlan1` has an address, and `ensure` re-applies it. This closes Jetty (`:::80`,
whose `/ajax` checks no login: funcNo 2001 turns on debug mode for anyone who can reach it), the
sidecar, and any other listener to the upstream network.

**Acceptance check on hardware:** from another host on the upstream network, probes to
`<wlan1 ip>:80`, `:8088` and `:22345` must all fail, while the same ports still answer from a hotspot
client.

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
   subnet nor any route on the device.
2. Record the old and new LAN in `run/repeater/lan` (journalled).
3. Re-address `br0` to `<new>.1`. Restart DHCP for the new range: `netd`'s tethering `dnsmasq` gets the
   new range through `ndc tether stop` and `ndc tether start <new>.100 <new>.200`. The vendor's
   `DHCPrangeLow` / `DHCPrangeHigh` in `mificonfig.json` are updated to match, so the vendor UI reports
   the truth.
4. Restart the sidecar `httpd` bound to `<new>.1:8088`. Every firewall rule is interface-based (`br0`,
   `wlan1`), so none of them hard-code the address.
5. `3605` reports `lan_address`. The UI tells the user before the switch that the page will move to
   `http://<new>.1/`.

Moving back on `stop` runs the same steps in reverse. **At boot** the vendor recreates `br0` at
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
     on our hotspot with no internet, and the blackhole keeps them off cellular.
- **Back-off** for retrying the uplink: 2, 5, 10, then every 30 minutes. In backup mode a retry means a
  full `start` (it briefly drops the hotspot). It is attempted only if the network was seen in the last
  scan, and it is cancelled if the user changes the mode.
- **Recovery is reported only after** the channel, lease, routes, DNS and `nui_rep_in` have all been
  refreshed. If the upstream changed channel, our `hostapd` is restarted on the new channel first.
- **Re-apply** the routing, `nui_rep_in`, `nui_rep_fwd` and NAT if `netd` dropped them, and log each
  re-apply, so the exposure window (D2·A) can be measured.
- **Reset guard:** if `/data/mificonfig.json` has disappeared (the reset button), run `stop`, delete
  the saved mode and networks, and let the vendor reset finish. This is the one case where *Wi-Fi
  only* ends on the stock 4G hotspot.

#### `reconcile` (run by `heal.sh` at boot, before the first `ensure`, and whenever the state is inconsistent)

1. If `mificonfig.json` is missing: treat it as a reset (above).
2. If the journal is not empty: an interrupted transition. Undo it fully (`stop`), and set
   `result=interrupted`.
3. If `repeater.on` exists but nothing of ours is running (for example after a reboot): remove the flag
   so the vendor guard works again. Then, if the saved mode is `wifi` or `wifi_backup`, wait for the
   stock hotspot to come up (the handoff state) and run `start`.
4. If the flag is absent but our processes, rules or interfaces exist: `stop`.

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
  - `repeater_installed` (false when the install skipped it; the UI then hides the page)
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
  - Before a switch that will move the LAN, tell the user that the page will move to the new address.
    After reconnecting, read `lan_address` from 3605.
  - After any switch, read `result` from 3605. On a rollback, explain why (for example "wrong password"
    or "hotspot must use WPA2-AES").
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
- Call `repeater.sh reconcile` once at boot, then `repeater.sh ensure` from the existing loop.

**No secrets in logs anywhere:** `wpa_supplicant` and `hostapd` run without `-d` / `-dd`, since debug
levels dump keys. Scripts never echo a password, PSK or the `wpa_passphrase` output, and generated
config files carry no comments containing them.

### 7. `uninstall.sh` changes (D3·A)

Before the existing steps, while the device is still reachable:

1. `repeater.sh stop`, which restores the stock hotspot and the original LAN.
2. Remove `nui_rep_in`, `nui_rep_fwd`, the NAT rule and table-100 rules, in case `stop` couldn't run.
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
- **Exposure window** (D2·A). If `netd` drops `nui_rep_in` between two `ensure` runs, `:80` is reachable
  from the upstream network until the next run. The re-apply log measures this. Revisit if it happens
  often.
- **Jetty is reachable over 4G**, unauthenticated, as it is today. That's an existing issue, not caused
  by this spec; binding Jetty to the LAN (the rejected D2·B) would fix both.
- **Install results depend on the host** (D4·A). A PC with Java and `apktool` gets the repeater and a
  patched vendor app; one without them doesn't. Support has to ask which path ran; the install log
  says so. Revisit if keeping the vendor app stock matters more to most users.
- **Hotspot downtime during a switch** can last up to about 2 minutes on a failed attempt, before the
  rollback restores it.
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
