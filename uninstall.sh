#!/usr/bin/env bash
# mifi-forge uninstaller: puts the hotspot back to stock.
#
#   ./uninstall.sh        asks before changing anything, then reboots
#   ./uninstall.sh -y     no questions
#
# NOT YET TESTED END TO END (2026-12-01): each step mirrors one tested by hand, but the script as a
# whole has never been run on a device. Watch its output. Manual restore: docs/architecture.md section 2.
#
# Removes: the Wi-Fi repeater (stops it first, then its firewall rules, our vendor-app update and its
# hostapd config), the sidecar and background loop, the access-control and sidecar firewall rules, the
# boot hook (restores the original /system/bin/initmifiservice.sh), the SMS receiver app, the SMS lines
# in /data/local.prop, and /data/local/nui. The reboot brings the stock web UI back: the vendor app
# re-extracts it on every boot. After the reboot it checks that the device is stock again.
# SMS already imported into the inbox stay there. There is no repeater-only removal (spec 001 D3·A).
set -euo pipefail
cd "$(dirname "$0")"
YES=0; [ "${1:-}" = -y ] && YES=1
say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }
dev()  { adb shell "$@" | tr -d '\r'; }
. nui-api/install-lib.sh   # pkg_is_ours: which vendor-app update is ours
TMPD=$(mktemp -d); trap 'rm -f "${TMPD:?}"/*.apk; rmdir "$TMPD" 2>/dev/null' EXIT
command -v adb >/dev/null || die "adb not found"
adb get-state >/dev/null 2>&1 || die "No adb device. Connect the hotspot over USB."
dev id | grep -q "^uid=0(" || die "adb is not root on this device."
if [ "$YES" = 0 ]; then
  read -r -p "Remove mifi-forge from this hotspot and reboot it? [y/N] " a; case "$a" in y|Y) ;; *) exit 0 ;; esac
fi

# --- Wi-Fi repeater (spec 001 §7), while the device is still reachable ---
R=/data/local/nui/bin/repeater.sh
if dev "[ -f $R ] && echo y" | grep -q y; then
  say "Stopping the Wi-Fi repeater (back to the stock hotspot and the original LAN)..."
  dev "sh $R stop" || true
fi
say "Stopping the rule guard, then removing the repeater's firewall rules..."
# The guard first, so it can't re-add anything; then every chain, in case stop couldn't run.
dev 'N=/data/local/nui; for f in guard ensure reconcile; do P=$(cat $N/run/$f.pid 2>/dev/null); [ -n "$P" ] && busybox grep -q repeater /proc/$P/cmdline 2>/dev/null && kill $P; done
  busybox pkill -f "repeater[.]sh (guard|ensure|reconcile)"; true'
dev 'I=/system/bin/iptables
  unhook() { while $I -t $1 -D $2 -j $3 2>/dev/null; do :; done; $I -t $1 -F $3 2>/dev/null; $I -t $1 -X $3 2>/dev/null; }
  unhook filter INPUT nui_rep_in; unhook mangle PREROUTING nui_rep_in_m
  unhook filter FORWARD nui_nocell; unhook filter OUTPUT nui_nocell_out
  unhook filter FORWARD nui_rep_fwd; unhook nat POSTROUTING nui_rep_nat
  for p in 90 91 92 93 94 95 96 97 98 99; do while ip rule del pref $p 2>/dev/null; do :; done; done
  ip route flush table 100 2>/dev/null; true'
# Our vendor-app update only (spec 001 §7): a /data/app update at exactly our versionCode that matches the
# hash recorded at install or carries our patch (pkg_is_ours). Anything else is left alone, with a warning.
PKG=$(pkg_path); VC=$(pkg_vc)
case "$PKG" in
  /data/app/*)
    if pkg_is_ours "$PKG" "$VC"; then say "Removing our vendor-app update (versionCode $VC)..."; dev "pm uninstall com.mifiservice.hello" || true
    else printf '\033[1;33m!!\033[0m %s\n' "The vendor app has an update we can't confirm is ours (versionCode ${VC:-?}: $OURS_WHY): leaving it alone." >&2; fi ;;
esac
dev "rm -f /data/misc/wifi/nui-hostapd.conf; rm -rf /data/misc/wifi/nui-hostapd; true"

say "Stopping the background loop and the sidecar..."
dev 'P=$(cat /data/local/nui/run/import-loop.pid 2>/dev/null); [ -n "$P" ] && busybox grep -q sms-import /proc/$P/cmdline 2>/dev/null && kill $P; true'
# (separate commands: a pattern on the same command line would match this shell too)
for P in $(dev "busybox pgrep -f 'httpd -f -p 192[.]168[.]1[0-9]*[.]1:8088'"); do dev "kill $P" || true; done

say "Removing firewall rules..."
dev 'I=/system/bin/iptables
  while $I -D INPUT -i br0 -j nui_acl_in 2>/dev/null; do :; done
  while $I -D FORWARD -i br0 -j nui_acl_fwd 2>/dev/null; do :; done
  for c in nui_acl_in nui_acl_fwd; do $I -F $c 2>/dev/null; $I -X $c 2>/dev/null; done
  while $I -D INPUT -i rmnet_data+ -p tcp --dport 8088 -j DROP 2>/dev/null; do :; done; true'

say "Restoring the original boot script..."
if dev "[ -f /data/local/nui/initmifiservice.sh.orig ]"; then
  dev 'mount -o remount,rw /system && cat /data/local/nui/initmifiservice.sh.orig > /system/bin/initmifiservice.sh; mount -o remount,ro /system'
elif dev "busybox grep -q /data/local/nui/heal.sh /system/bin/initmifiservice.sh"; then
  dev 'mount -o remount,rw /system && busybox sed -i "/data\/local\/nui/d; /mifi-forge/d; /newui persistence hook/d; /re-extracts stock assets on boot/d" /system/bin/initmifiservice.sh; mount -o remount,ro /system'
fi
dev "busybox grep -q /data/local/nui/heal.sh /system/bin/initmifiservice.sh" && die "The boot hook is still there; fix /system/bin/initmifiservice.sh by hand."

say "Removing the SMS pieces..."
adb uninstall io.mififorge.smsrx >/dev/null 2>&1 || true
dev 'F=/data/local.prop; [ -f $F ] && { busybox sed -i "/^telephony\.sms\.\(receive\|send\)=true$/d" $F; [ -s $F ] || rm $F; }; true'

say "Deleting /data/local/nui..."
dev "rm -rf /data/local/nui"

say "Rebooting to bring back the stock UI..."
adb reboot
# --- verify stock after the reboot (spec 001 §7): report each check ---
say "Waiting up to 3 minutes for the hotspot to come back..."
ok=1
if timeout 180 adb wait-for-device 2>/dev/null; then
  sleep 30
  P=$(dev pm path com.mifiservice.hello | sed -n 's/^package://p' | head -1)
  case "$P" in /system/*) say "  ok  vendor app is the /system copy ($P)" ;; *) ok=0; printf '\033[1;33m!!\033[0m %s\n' "  vendor app is at ${P:-?}, not /system" >&2 ;; esac
  if dev "ndc tether interface list" | grep -qw wlan0; then say "  ok  wlan0 is tethered by the vendor hotspot"; else ok=0; printf '\033[1;33m!!\033[0m %s\n' "  wlan0 is not tethered" >&2; fi
else
  ok=0; printf '\033[1;33m!!\033[0m %s\n' "  adb didn't come back; check the device by hand" >&2
fi
if curl -s -m 5 http://192.168.100.1/ >/dev/null; then say "  ok  the stock UI answers on http://192.168.100.1/"
else ok=0; printf '\033[1;33m!!\033[0m %s\n' "  http://192.168.100.1/ doesn't answer (join the hotspot or use USB, then retry)" >&2; fi
[ "$ok" = 1 ] && say "Done. The hotspot is back to stock." || say "Done, with the warnings above."
