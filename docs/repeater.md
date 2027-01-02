# Wi-Fi repeater: user guide

New in **v0.2.0**. The hotspot can join an existing **2.4 GHz** Wi-Fi network (your home router, an
office network) and share that connection through its own hotspot, with 4G as a backup. Your phones
and laptops stay on the hotspot as usual; only where the hotspot gets its internet changes.

```
phone / laptop ──Wi-Fi──▶ hotspot (MF800) ──Wi-Fi──▶ home router ──▶ internet
                          └─────── 4G (SIM) as a backup, or not at all ───────┘
```

This page covers setup, the three modes, what the screens and status codes mean, and how to remove it.
The design and its trade-offs are in [`specs/001-done-wifi-repeater.md`](../specs/001-done-wifi-repeater.md).

- [Before you start](#before-you-start)
- [Install](#install)
- [Join a network](#join-a-network)
- [The three modes](#the-three-modes)
- [What changes while repeating](#what-changes-while-repeating)
- [Status and messages](#status-and-messages)
- [Troubleshooting](#troubleshooting)
- [Turning it off and removing it](#turning-it-off-and-removing-it)
- [What has been tested](#what-has-been-tested)

## Before you start

- **Upstream networks:** 2.4 GHz only, with **WPA2-PSK** (a normal password) or no password.
  5 GHz, WPA3-only and enterprise (802.1X, "username and password") networks can't be joined; the
  scan list shows them greyed out. Open networks with a sign-in page (hotels, cafés) are untested.
- **Your hotspot must use WPA2-AES** (the default, and "Recommended" on the Wi-Fi network page). Any
  other setting is refused rather than weakened.
- **Speed depends on the uplink signal.** One radio does both jobs, so every packet goes over the air
  twice. Put the hotspot where it gets a good signal from the router: the page warns below −70 dBm,
  where the uplink tends to drop.
- **The vendor app is patched.** To hand the radio over cleanly, `install.sh` patches the stock vendor
  app (`com.mifiservice.hello`) on your PC and installs it as a system-app update in `/data/app`. The
  original in `/system` is never touched; `./uninstall.sh` (or `pm uninstall com.mifiservice.hello`)
  reverts to it. With the repeater off, the patched app behaves like stock.

## Install

The repeater installs with the rest of mifi-forge when the PC has the extra tools:

| On the PC | Why |
|---|---|
| `adb`, `curl` | as for the base install |
| **JDK 17+** (`java`, `jarsigner`, `keytool`) | patch and sign the vendor app at install time (`apktool` is fetched, pinned) |
| **`openssl`** | read the public AOSP platform test key used to sign it |
| **`python3`** | set the app's version and recognise it as ours on later upgrades |

Debian/Ubuntu: `sudo apt install adb curl openjdk-17-jdk-headless openssl python3`.

```sh
./install.sh          # install or upgrade; adds the repeater when the tools are there
./install.sh --no-repeater   # skip it (an already installed repeater is kept, never removed)
```

Without the tools the installer says why (for example `Wi-Fi repeater: skipped: …`) and installs
everything else; re-run it later from a PC that has them. On an upgrade it pauses a running repeater,
updates it, and resumes it at the end, reporting the package and the session separately
(`Session: resumed`).

The four small Wi-Fi binaries (`iw`, `wpa_supplicant`, `wpa_cli`, `wpa_passphrase`) come from the
release when they're attached to it. Otherwise `install.sh` builds them with
`nui-api/wifi-tools/build.sh`, which downloads a pinned Zig toolchain and the sources (needs `make`,
`git`, `xz`; a few minutes the first time).

## Join a network

Open the UI at **http://192.168.100.1/** and sign in. **Internet source** is the **Internet** tab on
a phone (its **Mobile network details** row, or the top of **More**, opens the 4G page), and in the side
menu on a laptop. The Overview's *Use a Wi-Fi network instead →* link goes there too. (If it's
missing, see [Troubleshooting](#troubleshooting).)

1. **First time:** tap **Scan**. Scanning only works while a Wi-Fi uplink is in use, so the first time
   it says so: tap **Hidden network…** and type the network's name (SSID) and password.
   Once you're connected, **Scan again** lists nearby networks with their signal, and you can tap one.
2. Tap **Join & restart Wi-Fi**. The hotspot's Wi-Fi restarts for about 30 seconds; every connected
   device drops off and rejoins by itself. Joining from *4G only* selects *Wi-Fi, 4G backup*.
3. Reconnect if your device didn't on its own, and reopen the page. A toast says *Connected to
   "HomeNet". Internet now comes via Wi-Fi.*; the Overview shows an *Internet via Wi-Fi* card for HomeNet (mode, signal and dBm, uplink IP, shared
channel, last reconnect, and a **Change** button), the header shows a **Wi-Fi** pill in front of the
LTE one, and *Online* now follows the Wi-Fi uplink. The Hotspot card's *Internet IP* is the uplink's
address.

If the switch fails, the hotspot goes back to where it was (the previous network, or 4G) and the page
explains why under **Last change** (see [result codes](#last-change-result-codes)).

> **The management address can move.** If the network you join uses the hotspot's own range
> (192.168.100.x), the hotspot moves its LAN to the next free one: **http://192.168.101.1/**, then
> .102.1 and so on, and you sign in again there. It moves back when you return to 4G only. If the page
> stops answering, reconnect to the hotspot and try http://192.168.100.1/ first, then
> http://192.168.101.1/. (The LAN move is implemented and host-tested, but hasn't been exercised on
> the device yet.)

## The three modes

| Mode | Internet comes from | When the Wi-Fi uplink drops |
|---|---|---|
| **4G only** | the SIM, as on stock | n/a: the repeater is off and the hotspot picks its own channel |
| **Wi-Fi, 4G backup** *(recommended)* | the Wi-Fi network while it's in range | the watchdog tries to reconnect; after a few minutes without it, the hotspot **goes back to 4G** and keeps retrying Wi-Fi in the background (after about 2, 5, 10, then 30 minutes) |
| **Wi-Fi only** | only the Wi-Fi network; **mobile data is never used** | devices stay connected to the hotspot but have **no internet** until the uplink is back; it retries on its own |

*Wi-Fi only* is for when you don't want to spend mobile data at all (no SIM data, a capped plan).
The page then shows *No internet: "HomeNet" isn't connected* with a **Use 4G backup** button.

Changing the mode restarts the hotspot's Wi-Fi for about 30 seconds. A change only sticks once it
works: a failed switch into *Wi-Fi only* leaves you on the previous mode.

How the watchdog decides (from `nui-api/bin/repeater.sh`): it checks the uplink's router every 5 s;
after about 30 s of misses it reassociates and renews the address, then restarts the uplink with the
hotspot left up. Three failed rounds in *Wi-Fi, 4G backup* fall back to 4G (`fallback_4g`).

## What changes while repeating

- **The hotspot keeps its name and password.** Your devices don't need to be set up again.
- **The hotspot channel follows the uplink.** One radio serves both, so the Wi-Fi network page shows
  the channel as *Set by uplink*. Change it on the router, or switch to 4G only.
- **Change the hotspot's name or password while on 4G only.** Those settings go through the vendor
  app, which restarts the hotspot its own way; doing that while repeating isn't designed yet.
- **LEDs:** the **Wi-Fi LED is lit** while repeating. The **signal LED shows red**, because it reflects
  4G data, not the Wi-Fi uplink. On battery the LEDs don't switch off by themselves while repeating
  (the vendor's idle standby is held off so it can't turn the hotspot off underneath the repeater).
- **Access control** (block / allow list) still cuts a blocked device's internet. One difference: a
  device that is already connected when you block it isn't kicked off the Wi-Fi while repeating; it
  just loses internet.
- **The upstream network is treated as untrusted:** nothing on it can open a connection to the
  hotspot, so the admin page and the backend are reachable only from your side.
- **Works on battery.** Battery life while repeating hasn't been measured over multi-hour runs.

## Status and messages

The page is driven by the backend's status call (`funcNo 3605`). You don't need to read it, but these
are the values the screens are built from, if you look at the API or ask for help.

| Field | Values | What it means |
|---|---|---|
| `mode` | `4g`, `wifi_backup`, `wifi` | the mode you chose (committed) |
| `mode_pending` | a mode, or empty | a switch is in progress |
| `active` | `wifi` | internet is coming through the Wi-Fi uplink ("Now using: Wi-Fi · HomeNet") |
| | `4g` | internet is coming from the SIM ("Now using: 4G") |
| | `none` | the mode wants Wi-Fi but the uplink is down ("Now using: nothing"); in *Wi-Fi only*, devices have no internet |
| `network`, `up_signal`, `up_ip`, `up_gateway`, `up_channel` | | the saved network and, while connected, its signal (dBm), address, router and channel |
| `lan_address` | `192.168.100.1`, or `192.168.10x.1` | where the admin page is right now |
| `result` | `code=… [step=…] [restored=prev\|stock] [recovery=…] at=…` | the outcome of the last change, kept across reconnects |
| `recovery` | `verified`, `pending`, `failed` | after a failed switch: restored and checked / still coming back / couldn't restore itself |
| `resume_blocked` | empty, `recovery_pending`, `recovery_failed`, `cleanup_pending` | why the repeater isn't resuming on its own |
| `hold` | `1` while `install.sh` is upgrading | changes are paused |
| `guard_state` | `ok`, `degraded`, `failclosed` | the firewall guard: fine / repairing / uplink cut for safety |
| `repeater_installed` | `true` / `false` | `false` hides the Internet source page |

### Last change: result codes

| Code | What the page says | What to do |
|---|---|---|
| `ok` | (nothing; a toast confirms) | |
| `wrong_password` | Wrong password: the network rejected it. | Retype it. Passwords are 8–63 characters. |
| `network_not_found` | The network didn't answer. | Check it's in range and on 2.4 GHz; check the name's spelling (case matters). |
| `no_dhcp_lease` | The network didn't give the hotspot an address. | Check the router's DHCP and any MAC filter. |
| `upstream_router_silent` | The network's router didn't answer. | Restart the router, or move closer. |
| `dns_failed` | The network has no working internet (name lookups failed). It may need a sign-in page. | Sign-in pages aren't supported; use another network. |
| `hotspot_security_unsupported` | Your hotspot must use WPA2-AES… | On **Wi-Fi network**, set security to *WPA2 · AES*, then join again. |
| `no_free_subnet` | This network uses every address range the hotspot can move to… | It can't be shared (the network covers all of 192.168.x.x). Use another one. |
| `nocell_unavailable` | Wi-Fi only isn't available on this firmware. | Use *Wi-Fi, 4G backup*. |
| `fallback_4g` | The Wi-Fi uplink was lost…, so the hotspot went back to 4G. It keeps retrying. | Nothing; it returns to Wi-Fi when the network is back. Check the signal if it happens often. |
| `lan_moved_on_renewal` | The Wi-Fi network changed its addresses, so the hotspot moved to a new address. | Open the new address shown on the page. |
| `interrupted` | The last switch was interrupted (restart or power loss) and was undone. | Try again. |
| `reset` | The reset button returned the hotspot to its stock settings. | Join again if you want the repeater back. |

`restored=prev` adds "The previous Wi-Fi network was restored."; `restored=stock` adds "The hotspot is
back on its own internet source." Busy answers while you tap: *A switch is in progress* (`busy`), or
*An update is being installed* (`busy_upgrade`, while `install.sh` holds the repeater).

### Banners

- **Restoring the hotspot…** (`recovery=pending`): a switch failed and the hotspot is coming back by
  itself. Wait a minute.
- **The hotspot couldn't restore itself** (`recovery=failed`): repeating stays off until you tap
  **Try again** or restart the hotspot. If Wi-Fi doesn't come back, restart it with its power button;
  it boots into the normal hotspot. The UI is also reachable over USB.
- **Uplink paused for safety** (`guard_state=failclosed`): the firewall guard couldn't confirm its
  rules, so it cut the uplink rather than leave the upstream side open. It resumes by itself, usually
  within seconds.
- **Weak signal** (below −70 dBm): expect drops; move the hotspot closer to the router.

## Troubleshooting

| Symptom | Fix |
|---|---|
| Internet source shows "Sign in again" | Your add-on session ended (the hotspot restarted, or 12 h passed). Sign out and back in; the entry stays in the menu meanwhile. |
| No **Internet source** page | The repeater isn't installed, or the hotspot was set up before v0.2.0's install record existed. Re-run `./install.sh` once from a PC with JDK 17+, openssl and python3, and read its `Wi-Fi repeater:` line. |
| The phone says "connected, no internet" after a switch | Forget the hotspot on the phone and join it again (same name and password). Phones sometimes keep a stale "no internet" verdict across the 30 s restart. In *Wi-Fi only*, also check the page: no uplink means no internet by design. |
| Slow | Speed follows the uplink signal. Check *Uplink signal* on the page; move the hotspot nearer the router, or away from a crowded channel. |
| The page stopped answering after a switch | Reconnect to the hotspot, then try http://192.168.100.1/ and http://192.168.101.1/. |
| `Wi-Fi repeater: skipped: …` during install | The message names what's missing (a tool, an unexpected vendor app, a failed patch). Everything else is installed. |

## Turning it off and removing it

- **Back to 4G only:** on **Internet source**, choose **4G only** (or **Forget network**, which also
  deletes the saved password from the hotspot). The hotspot is then exactly the stock hotspot; the
  patched vendor app stays installed but does nothing.
- **Remove everything:** `./uninstall.sh` stops the repeater (restoring the stock hotspot and the
  original LAN address), removes its firewall rules, uninstalls the patched vendor app (only if it's
  ours), deletes its files, removes the rest of mifi-forge, reboots, and checks that the device is stock
  again. ⚠️ `uninstall.sh` hasn't been run end to end on a device yet; watch its output.
- **Just the vendor app, by hand:** `adb shell pm uninstall com.mifiservice.hello` reverts to the copy
  in `/system`. Do this on *4G only*.
- There is no "remove only the repeater" option: removing the patched app means removing mifi-forge.

## What has been tested

On one MF800-V2.4, 2026-12-23 to 12-28, through a home router in one location:

| Verified on the device | |
|---|---|
| `install.sh` upgrade path, end to end | pause, re-patch, checkpoint, resume |
| Joining a WPA2 network (*Wi-Fi, 4G backup*) | committed in about 20 s |
| Running for more than two days | no reboot, on USB power |
| A phone browsing through it, with 4G idle | speed test: **13 Mbps down / 25 Mbps up, 11 ms** idle latency (after the hotspot gained 802.11n/WMM; 1.5 Mbps before) |
| Failed switches recovering to the stock hotspot | without a reboot |
| Wi-Fi LED lit while repeating; running on battery | |

**Not verified on hardware yet:** the fallback to 4G (the SIM had no data during the tests), the
isolation of the upstream side (probes from the upstream network), the LAN move on an address clash,
the firewall guard under contention, the reset button while repeating, `uninstall.sh` end to end, and
long multi-hour runs on battery. Also untested: hidden upstream networks, sign-in-page networks, and
several hotspot clients at once.

The speed numbers are from one device in one place; yours depend on the signal and the channel.
