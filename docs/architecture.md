# How mifi-forge works

The README covers installing and using it. This page explains the design: why nothing is flashed,
how changes survive reboots, why there's a separate backend, and how SMS and access control work on
a firmware that was built without them. The full investigation logs are in the other files in
[`docs/`](.).

## 1. Why "no flashing" matters

The design never touches the bootloader, the modem firmware, NV, or partition images — the
things that brick these devices. The only change outside `/data` is **one appended line** in a
boot script (below), and a backup of the original is kept. Everything else is plain files under
`/data/local/nui`. (For a *full* OS replacement — OpenWrt / Debian / postmarketOS — see the honest
assessment and backup-first procedure in [`android-update.md`](android-update.md).)

## 2. Making it permanent (surviving reboots)

The first deploy copied the new UI into the stock web root, and **a reboot put the stock UI back**.
The web panel is served by an embedded Jetty inside the vendor app `com.mifiservice.hello`
(`/system/priv-app/MifiService.apk`). Its web root (`/data/data/com.mifiservice.hello/files/jetty/`)
is just an extraction target: **on every boot the app re-copies `assets/jetty/*` from the APK**,
overwriting any file with a stock name (`index.html`, `main.html`). New files like `js/nui/*.js`
survive, but nothing loads them once `index.html` is stock again.

Options considered ([`reboot-revert.md`](reboot-revert.md)):

| Option | Verdict |
|---|---|
| Repackage `MifiService.apk` with the new UI in `assets/jetty/` | Re-signing a system priv-app and remounting `/system`; one mistake breaks the stock `/ajax` API the UI depends on. Rejected. |
| Swap files inside the installed APK in place | Needs `/system` rw and a hand-edited zip. Rejected as too risky. |
| **Boot hook that re-applies the UI after the app extracts** | Small, guarded and easy to remove. **Chosen.** |

How the chosen hook works:

1. **Stash.** The UI files, the sidecar and `heal.sh` live in `/data/local/nui/`, which is outside
   the vendor app's reach and survives reboots.
2. **Hook.** `/system/bin/initmifiservice.sh` (the vendor's own script, started by `/init` at boot)
   gets one guarded line appended at the end:
   ```sh
   [ -x /data/local/nui/heal.sh ] && busybox setsid /system/bin/sh /data/local/nui/heal.sh >/dev/null 2>&1 &
   ```
   The original is backed up as `/data/local/nui/initmifiservice.sh.orig`. The line is written in
   place (`cat >`), so the file keeps its owner, permissions and SELinux label.
3. **Heal.** [`nui-api/heal.sh`](../nui-api/heal.sh) starts the backend sidecar, then copies the new UI
   over the web root every 3 s for about 2 minutes. That outlasts the app's one-time extraction in
   the first seconds of boot. After the window it exits, and nothing re-extracts until the next boot.

Verified across a real reboot: the new UI and the sidecar both come up and SELinux logs no denials.

**To undo:** run [`../uninstall.sh`](../uninstall.sh). It does all of the following. By hand:
- **Quick disable:** `adb shell 'rm -rf /data/local/nui'` and reboot. The `[ -x ]` guard turns the
  hook into a no-op and the vendor app restores the stock UI by itself.
- **Fully pristine:** also remount `/system` rw and
  `cat /data/local/nui/initmifiservice.sh.orig > /system/bin/initmifiservice.sh` (do this *before*
  deleting the stash), then remount ro and reboot.
- **SMS pieces** (only if you enabled SMS, see below):
  `adb uninstall io.mififorge.smsrx` and `adb shell 'rm /data/local.prop'`, then reboot.

## 3. Why a sidecar backend

A new frontend alone can only call what the stock API offers. The vendor's Jetty `/ajax` endpoint
exposes a fixed set of `funcNo` calls (`1000–1029`, `2000–2004`): status, Wi-Fi, APN, clients,
reboot. It has **no SMS, no access control, no detailed signal data, and no way to add any**
without modifying and re-signing the vendor APK. It also runs as the `system` user, not root.

So the UX work ran into a wall: features that make a pocket hotspot pleasant to use (an SMS inbox,
blocking a client, real LTE signal, ad-blocking, data quotas) need root-level access to things like
`mmssms.db`, `iptables`, `hostapd` and `dumpsys`. The answer is a separate process, the **`nui-api`
sidecar**, that runs alongside the stock API instead of replacing it:

```text
Browser (http://192.168.100.1)
  ├── funcNo 1000–2004 ──▶ stock Jetty  :80   /ajax          (unchanged, uid=system)
  └── funcNo 3000+     ──▶ nui-api      192.168.100.1:8088   (busybox httpd CGI, uid=root)
```

- **No new runtime.** It is `busybox httpd` (already on the device) running a POSIX-shell CGI
  ([`nui-api/cgi-bin/api`](../nui-api/cgi-bin/api)), started by `heal.sh`.
- **Same wire format.** It returns the stock `{flag, error_info, results}` envelope, so
  [`newui/js/nui/api.js`](../newui/js/nui/api.js) just sends `funcNo >= 3000` to `:8088`. Requests are
  CORS "simple" (`text/plain` POST), so the browser makes no preflight.
- **Real auth.** `3000` checks your login against the stock API on loopback and issues a short-lived
  token bound to your IP. Every root action requires it, unlike the stock `/ajax`, which accepts
  unauthenticated requests.
- **LAN-only.** It binds to `192.168.100.1`, not `0.0.0.0`, and an `iptables` rule drops `:8088` on
  the cellular interfaces as a second layer.
- **Fails soft.** If the sidecar is down, the UI hides the add-on features and every stock feature
  keeps working.

Live today, verified on the device: auth (`3000`), Wi-Fi access control (`3001–3005`), SMS inbox,
mark-read, delete, unread count and send (`3401–3405`), and battery readings with history (`3501`).
Incoming SMS also needs a small receiver app; see [Enabling SMS](#4-sms-on-a-data-only-firmware).
The rest of the roadmap and its endpoint ranges are in
[`docs/ui-improve.md`](ui-improve.md), and the SMS contracts in
[`docs/sms-management.md`](sms-management.md).

## 4. SMS on a data-only firmware

The stock firmware is built as a data-only device, and that switches SMS off in three places. Out
of the box, every incoming SMS is confirmed to the carrier and then **thrown away**, and sends are
refused. What turns it on:

1. **`/data/local.prop`** (root, `644`) with `telephony.sms.receive=true` and `telephony.sms.send=true`.
   Debuggable (`userdebug`) builds load this file early in boot, before the phone process starts.
   Without it Android drops incoming SMS before any app sees them.
2. **The receiver app, `nui-smsrx`** ([`nui-api/sms-receiver/`](../nui-api/sms-receiver/)). On Android 4.4
   only the *default SMS app* writes incoming messages to the inbox. A data-only device can't have one
   (`getPhoneType()` is `NONE`, so the default-SMS-app machinery is off), and the vendor SMS app skips
   every message. `nui-smsrx` is a 5 KB app with a single `SMS_RECEIVED` receiver. It saves each
   message to its private folder, and the sidecar moves it into the inbox when the UI checks for
   messages. It has to be a real installed app: Android only delivers SMS broadcasts to app processes.
   ```sh
   nui-api/sms-receiver/build.sh                       # needs: sudo apt install -y aapt dalvik-exchange
   adb install -r nui-api/sms-receiver/build/nui-smsrx.apk
   # wake it once: Android 4.4 skips broadcasts to an app that has never run
   adb shell am broadcast -f 0x20 -n io.mififorge.smsrx/.SmsRx -a io.mififorge.smsrx.WAKE
   ```
3. **Sending** runs the helper as the `radio` user and names `com.android.phone` as the caller. Android
   refuses SMS from root (it has no package) and from callers with no package name. `nui-api` already
   does this.

[`sms-management.md`](sms-management.md) has the full investigation.

## 5. Wi-Fi access control (funcNo 3001–3005)

The Devices page can disconnect a client, block it, or switch the hotspot to an allow list. The
engine is [`nui-api/bin/acl.sh`](../nui-api/bin/acl.sh). State lives in `/data/local/nui/acl/`
(`mode`, `deny.list`, `allow.list`).

- **Enforcement is iptables, not hostapd.** Two chains, `nui_acl_in` and `nui_acl_fwd`, are hooked
  first in `INPUT` and `FORWARD` for traffic arriving on `br0`, and match on MAC address. hostapd's own
  deny/accept files are deliberately left alone. The vendor app regenerates `hostapd.conf`, and an ACL
  file hostapd can't read (wrong owner or SELinux label) can stop it from starting, which would take
  the Wi-Fi down.
- **Block list (default):** a blocked device is dropped in `INPUT` (no DHCP, DNS or admin page) and in
  `FORWARD` (no internet), then kicked with `hostapd_cli deauthenticate`. It can re-associate, but it
  can't get an address or go online.
- **Allow list:** `FORWARD` only passes listed devices and USB clients. Everything else can join the
  Wi-Fi but can't go online. `INPUT` stays open, so nobody can lock themselves out of the admin page.
- **Guards, enforced server-side:** the sidecar refuses to block or kick the device making the
  request (its MAC comes from the ARP table) or any USB client (the MACs on the bridge's `rndis0`
  port). It also refuses to switch to allow-list mode unless the requesting Wi-Fi device is already on
  the list. adb over USB is never affected.
- **Staying applied:** the background loop runs `acl.sh ensure` every minute. It re-applies the rules
  at boot, if `netd` drops the hooks, or when the USB client's MAC changes.
- **Verified on the MF800 with a real phone (2026-12-01):** blocking kicked it off the Wi-Fi within 2 s.
  It kept re-associating, and every packet hit the DROP rules in both chains. After unblocking, it
  was back online within 9 s. The self/USB guards, allow-list USB exemption and input checks were
  tested through the CGI.
- **Limits:** a blocked device still uses one of the hotspot's association slots until it gives up.
  MAC addresses can be spoofed, and phones that randomize their Wi-Fi MAC per network show up as a
  new device after a reset.

## 6. The pieces on the device

| Path | What |
|---|---|
| `/data/local/nui/` | Everything mifi-forge adds: the UI files, `heal.sh`, the sidecar (`api/cgi-bin/api`), `bin/` (helpers, the SMS send dex), `acl/` (access-control state), `run/` (tokens, logs, caches) |
| `/system/bin/initmifiservice.sh` | The vendor boot script, plus one guarded line that starts `heal.sh` (original saved as `/data/local/nui/initmifiservice.sh.orig`) |
| `/data/local.prop` | `telephony.sms.receive/send=true` (SMS only) |
| `io.mififorge.smsrx` | The SMS receiver app (SMS only) |
| `192.168.100.1:8088` | The sidecar (busybox httpd), LAN-only, with a DROP rule for the cellular side |

`heal.sh` runs at every boot. It resets permissions under `/data/local/nui` (root-owned, nothing
writable by apps), starts the sidecar, warms the SMS helper, and starts the background loop (SMS
import every 10 s; battery log and access-control check every 60 s). It then re-applies the UI for
two minutes. [`../uninstall.sh`](../uninstall.sh) removes every item in the table above. **Note:** as of 2026-12-01 it has
never been run end to end. Each step mirrors something done by hand, but the script itself is untested.
