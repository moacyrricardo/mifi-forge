#!/usr/bin/env bash
# mifi-forge uninstaller: puts the hotspot back to stock.
#
#   ./uninstall.sh        asks before changing anything, then reboots
#   ./uninstall.sh -y     no questions
#
# NOT YET TESTED END TO END (2026-12-01): each step mirrors one tested by hand, but the script as a
# whole has never been run on a device. Watch its output. Manual restore: docs/architecture.md section 2.
#
# Removes: the sidecar and background loop, the access-control and sidecar firewall rules, the boot
# hook (restores the original /system/bin/initmifiservice.sh), the SMS receiver app, the SMS lines in
# /data/local.prop, and /data/local/nui. The reboot brings the stock web UI back: the vendor app
# re-extracts it on every boot. SMS already imported into the inbox stay there.
set -euo pipefail
YES=0; [ "${1:-}" = -y ] && YES=1
say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }
dev()  { adb shell "$@" | tr -d '\r'; }
command -v adb >/dev/null || die "adb not found"
adb get-state >/dev/null 2>&1 || die "No adb device. Connect the hotspot over USB."
dev id | grep -q "^uid=0(" || die "adb is not root on this device."
if [ "$YES" = 0 ]; then
  read -r -p "Remove mifi-forge from this hotspot and reboot it? [y/N] " a; case "$a" in y|Y) ;; *) exit 0 ;; esac
fi

say "Stopping the background loop and the sidecar..."
dev 'P=$(cat /data/local/nui/run/import-loop.pid 2>/dev/null); [ -n "$P" ] && busybox grep -q sms-import /proc/$P/cmdline 2>/dev/null && kill $P; true'
# (separate commands: a pattern on the same command line would match this shell too)
for P in $(dev "busybox pgrep -f 'httpd -f -p 192.168.100.1:8088'"); do dev "kill $P" || true; done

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
say "Done. The hotspot is back to stock after this reboot."
