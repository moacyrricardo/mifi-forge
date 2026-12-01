#!/usr/bin/env bash
# mifi-forge installer: a responsive web UI plus a root sidecar (devices, SMS, battery) for
# MSM8916 "MF800"-family 4G MiFi hotspots on their stock Android 4.4 firmware. Nothing is flashed.
#
#   ./install.sh              install, or upgrade an existing install (safe to re-run)
#   ./install.sh --no-sms     skip the SMS pieces (send helper, receiver app, /data/local.prop)
#   ./install.sh --reboot     reboot at the end (needed once for SMS receiving to start)
#   ./install.sh --force      skip the device-model check (other firmware: you're on your own)
#
# Needs: adb and curl on the host, the hotspot on USB. Undo everything with ./uninstall.sh.
set -euo pipefail
cd "$(dirname "$0")"

REPO=moacyrricardo/mifi-forge
SMS=1; REBOOT=0; FORCE=0
for a in "$@"; do
  case "$a" in
    --no-sms) SMS=0 ;; --reboot) REBOOT=1 ;; --force) FORCE=1 ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "unknown option: $a (try --help)" >&2; exit 2 ;;
  esac
done
say()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }
dev()  { adb shell "$@" | tr -d '\r'; }
command -v adb >/dev/null || die "adb not found (Debian/Ubuntu: sudo apt install adb)"
command -v curl >/dev/null || die "curl not found"

# --- 1. adb: these units hide USB debugging behind the vendor's usbdebug.html switch (funcNo 2001) ---
if ! adb get-state >/dev/null 2>&1; then
  say "No adb device. Turning on the hotspot's USB debugging (the vendor's hidden usbdebug.html switch)..."
  curl -s -m 8 -X POST http://192.168.100.1/ajax -H 'Referer: http://192.168.100.1/usbdebug.html' \
    -d '{"funcNo":2001}' >/dev/null || die "Can't reach http://192.168.100.1. Connect the hotspot over USB (or join its Wi-Fi) and retry."
  say "Waiting up to 2 minutes for adb (the hotspot may restart)..."
  timeout 120 adb wait-for-device || die "adb never appeared. Check 'adb devices' and USB permissions, then retry."
fi
dev id | grep -q "^uid=0(" || die "adb is not root on this device; mifi-forge needs a root adbd (userdebug build)."

# --- 2. is this the device we know? ---
PLAT=$(dev getprop ro.board.platform); REL=$(dev getprop ro.build.version.release); MODEL=$(dev getprop ro.product.model)
J=/data/data/com.mifiservice.hello/files/jetty
say "Found: model=$MODEL platform=$PLAT android=$REL"
if [ "$FORCE" = 0 ]; then
  [ "$PLAT" = msm8916 ] || die "Expected platform msm8916, got '$PLAT'. Use --force at your own risk."
  case "$REL" in 4.4*) ;; *) die "Expected Android 4.4, got '$REL'. Use --force at your own risk." ;; esac
  dev "[ -d $J ] && [ -f /system/bin/initmifiservice.sh ]" || die "This isn't the com.mifiservice.hello firmware this targets. Use --force at your own risk."
fi

# --- 3. binaries for SMS: local build, else the GitHub release, else build here ---
fetch() { # fetch <name> <local build path> <build script>
  if [ -f "$2" ]; then echo "$2"; return; fi
  mkdir -p dist
  if [ ! -f "dist/$1" ]; then
    curl -fsSL -o "dist/$1" "https://github.com/$REPO/releases/latest/download/$1" 2>/dev/null \
      && curl -fsSL -o dist/SHA256SUMS "https://github.com/$REPO/releases/latest/download/SHA256SUMS" 2>/dev/null \
      && (cd dist && grep " $1\$" SHA256SUMS | sha256sum -c --quiet -) >&2 \
      || { rm -f "dist/$1"; warn "No release download for $1; trying to build it ($3)..."; "$3" >&2 || return 1; echo "$2"; return; }
  fi
  echo "dist/$1"
}
if [ "$SMS" = 1 ]; then
  DEX=$(fetch nui-sms.dex nui-api/sms-helper/build/nui-sms.dex nui-api/sms-helper/build.sh) \
    || { warn "Couldn't get the SMS send helper; continuing without SMS (--no-sms)."; SMS=0; }
fi
if [ "$SMS" = 1 ]; then
  APK=$(fetch nui-smsrx.apk nui-api/sms-receiver/build/nui-smsrx.apk nui-api/sms-receiver/build.sh) \
    || { warn "Couldn't get the SMS receiver app; continuing without SMS (--no-sms)."; SMS=0; }
fi

# --- 4. copy the UI and the sidecar into /data/local/nui (the stash heal.sh serves from) ---
say "Copying the UI and the sidecar..."
newui/tools/stamp-version.sh >/dev/null   # cache busting: Jetty sends no Cache-Control
T=/data/local/tmp/mifi-forge
dev "rm -rf $T; mkdir -p $T/css $T/js/nui $T/api/cgi-bin $T/bin"
for f in newui/index.html newui/main.html newui/css/nui.css newui/js/nui/*.js; do adb push "$f" "$T/${f#newui/}" >/dev/null; done
adb push nui-api/heal.sh "$T/heal.sh" >/dev/null
adb push nui-api/cgi-bin/api "$T/api/cgi-bin/api" >/dev/null
for f in nui-api/bin/*.sh; do adb push "$f" "$T/bin/" >/dev/null; done
[ "$SMS" = 1 ] && adb push "$DEX" "$T/bin/nui-sms.dex" >/dev/null
dev "S=/data/local/nui; mkdir -p \$S && busybox cp -r $T/* \$S/ && rm -rf $T && chmod 755 \$S/heal.sh \$S/api/cgi-bin/api \$S/bin/*.sh"

# --- 5. boot hook: one guarded line appended to the vendor's boot script (original kept) ---
if dev "busybox grep -q /data/local/nui/heal.sh /system/bin/initmifiservice.sh"; then
  say "Boot hook already installed."
else
  say "Adding the boot hook to /system/bin/initmifiservice.sh (original saved as /data/local/nui/initmifiservice.sh.orig)..."
  dev "[ -f /data/local/nui/initmifiservice.sh.orig ] || cp /system/bin/initmifiservice.sh /data/local/nui/initmifiservice.sh.orig"
  dev 'mount -o remount,rw /system && {
    echo "# mifi-forge: re-apply the new UI and start the nui-api sidecar at boot (remove /data/local/nui to disable)"
    echo "[ -x /data/local/nui/heal.sh ] && busybox setsid /system/bin/sh /data/local/nui/heal.sh >/dev/null 2>&1 &"
  } >> /system/bin/initmifiservice.sh; mount -o remount,ro /system'
  dev "busybox grep -q /data/local/nui/heal.sh /system/bin/initmifiservice.sh" || die "Adding the boot hook failed."
fi

# --- 6. SMS: framework switches + the receiver app ---
NEEDS_REBOOT=0
if [ "$SMS" = 1 ]; then
  say "Turning on SMS (/data/local.prop) and installing the receiver app..."
  for p in telephony.sms.receive telephony.sms.send; do
    dev "busybox grep -q '^$p=true' /data/local.prop 2>/dev/null" || { dev "echo $p=true >> /data/local.prop"; NEEDS_REBOOT=1; }
  done
  dev "chown root:root /data/local.prop; chmod 644 /data/local.prop"
  [ "$(dev getprop telephony.sms.receive)" = true ] || NEEDS_REBOOT=1
  adb install -r "$APK" >/dev/null || die "Installing $APK failed."
  # Android 4.4 skips broadcasts to an app that has never run: wake it once.
  dev "am broadcast -f 0x20 -n io.mififorge.smsrx/.SmsRx -a io.mififorge.smsrx.WAKE" >/dev/null
fi

# --- 7. start it now: restart the background loop so it runs the new scripts ---
say "Starting the sidecar and applying the UI..."
dev 'P=$(cat /data/local/nui/run/import-loop.pid 2>/dev/null); [ -n "$P" ] && busybox grep -q sms-import /proc/$P/cmdline 2>/dev/null && kill $P; true'
# Keep this adb shell alive a few seconds: if it exits at once, adbd kills heal.sh before setsid detaches it.
dev "busybox setsid /system/bin/sh /data/local/nui/heal.sh </dev/null >/dev/null 2>&1 & sleep 5"
if curl -s -m 5 http://192.168.100.1/ | grep -q 'js/nui/'; then say "New UI is live at http://192.168.100.1/"; else warn "The UI isn't showing yet; heal.sh keeps re-applying it for 2 minutes. Reload the page."; fi
dev "busybox netstat -ltn | busybox grep -q 192.168.100.1:8088" && say "Sidecar listening on 192.168.100.1:8088" || warn "Sidecar not listening yet."
dev 'P=$(cat /data/local/nui/run/import-loop.pid 2>/dev/null); busybox grep -q sms-import /proc/$P/cmdline 2>/dev/null' \
  && say "Background loop running (SMS import, battery log, access control)" || warn "Background loop not running; re-run ./install.sh"
[ "$(dev 'busybox find /data/local/nui -perm -o+w | busybox wc -l')" = 0 ] || warn "Some files under /data/local/nui are world-writable; re-run ./install.sh"

if [ "$REBOOT" = 1 ]; then say "Rebooting..."; adb reboot
elif [ "$NEEDS_REBOOT" = 1 ]; then warn "Reboot once so SMS receiving takes effect: adb reboot (or ./install.sh --reboot)"; fi
say "Done. Sign in at http://192.168.100.1/ with the hotspot's admin password. Undo with ./uninstall.sh"
