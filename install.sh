#!/usr/bin/env bash
# mifi-forge installer: a responsive web UI plus a root sidecar (devices, SMS, battery) for
# MSM8916 "MF800"-family 4G MiFi hotspots on their stock Android 4.4 firmware. Nothing is flashed.
#
#   ./install.sh              install, or upgrade an existing install (safe to re-run)
#   ./install.sh --no-sms     skip the SMS pieces (send helper, receiver app, /data/local.prop)
#   ./install.sh --reboot     reboot at the end (needed once for SMS receiving to start)
#   ./install.sh --force      skip the device-model check (other firmware: you're on your own)
#   ./install.sh --no-repeater  skip the Wi-Fi repeater (an already installed one is kept, never removed)
#
# Needs: adb and curl on the host, the hotspot on USB. The Wi-Fi repeater (spec 001) also needs a JDK 17+
# (java, jarsigner, keytool), openssl and python3; without them it is skipped and the rest installs.
# Undo everything with ./uninstall.sh.
set -euo pipefail
cd "$(dirname "$0")"

REPO=moacyrricardo/mifi-forge
SMS=1; REBOOT=0; FORCE=0; REPEATER=1
for a in "$@"; do
  case "$a" in
    --no-sms) SMS=0 ;; --reboot) REBOOT=1 ;; --force) FORCE=1 ;; --no-repeater) REPEATER=0 ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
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

# --- 2b. Wi-Fi repeater: classify the device BEFORE changing anything on it (spec 001 §2) ---
#   fresh:   the installed com.mifiservice.hello is the /system copy at versionCode 1
#   upgrade: it is our update (a /data/app update at our versionCode >= 1000; an update of a /system app
#            must carry the system copy's signer, the AOSP platform test key, so that also proves the signer)
#   other:   anything else -> the repeater is skipped with a warning
NUI_VC_MIN=1000
pkg_path() { dev pm path com.mifiservice.hello | sed -n 's/^package://p' | head -1; }
pkg_vc() { dev dumpsys package com.mifiservice.hello | sed -n 's/.*versionCode=\([0-9]*\).*/\1/p' | head -1; }
R=/data/local/nui/bin/repeater.sh
REP_STATUS=""; REP_PKG=""; REP_SESSION=""; HOLD=""
CLASS=other; P0=$(pkg_path); V0=$(pkg_vc)
case "$P0" in
  /system/*) [ "$V0" = 1 ] && CLASS=fresh ;;
  /data/app/*) [ "${V0:-0}" -ge "$NUI_VC_MIN" ] 2>/dev/null && CLASS=upgrade ;;
esac
[ "$CLASS" = upgrade ] && ! dev "[ -f $R ] && echo y" | grep -q y && CLASS=other   # our app update without our scripts
say "Wi-Fi repeater: device is '$CLASS' (vendor app at ${P0:-?}, versionCode ${V0:-?})"
[ "$CLASS" = other ] && { warn "Unexpected vendor app (${P0:-?}, versionCode ${V0:-?}): skipping the Wi-Fi repeater."; REP_STATUS="skipped: unexpected vendor app"; }
[ "$REPEATER" = 0 ] && [ "$CLASS" != upgrade ] && REP_STATUS="skipped: --no-repeater"

# On an upgrade: hold the repeater (no transaction in flight; heal.sh's restart below won't resume it
# halfway), then stop it so the device is on the stock hotspot with the LAN back on 192.168.100.0/24.
# The saved mode, networks and nui_nocell stay.
if [ "$CLASS" = upgrade ]; then
  say "Holding the Wi-Fi repeater for the upgrade (waits for a running switch, up to 410 s)..."
  HOLD=$(dev "sh $R hold" | tail -1)
  case "$HOLD" in
    ""|busy) warn "The repeater stayed busy: leaving it untouched."; REP_STATUS="skipped: busy"; HOLD="" ;;
    *) dev "sh $R stop --token $HOLD" >/dev/null || true ;;
  esac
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

# --- 8. Wi-Fi repeater: preflight, recovery checkpoint, patched vendor app (spec 001 §2) ---
# Every preflight check must pass, or the repeater is skipped naming what's missing; the install still
# succeeds. An upgrade whose preflight skips keeps its installed (older) patched app: the flag/broadcast
# contract between repeater.sh and the app is stable across patch versions.
PATCH=nui-api/mifiservice-patch
# Before installing a NEW vendor app: the radio is exclusively the vendor's AND "stock verified" (UI answering).
handoff_ok() { [ "$(dev "sh $R handoff-check" | tail -1)" = ok ]; }
# stock_ok_wait <secs>: poll "stock verified" (netd's hostapd, wlan0 tethered, Jetty and the sidecar answering)
STOCK_WHY=""
stock_ok_wait() {
  local t=0
  while :; do
    STOCK_WHY=$(dev "sh $R stock-check" | tail -1)
    [ "$STOCK_WHY" = ok ] && return 0
    [ "$t" -ge "$1" ] && return 1
    sleep 5; t=$((t+5))
  done
}
preflight() {
  [ -z "$REP_STATUS" ] || return 1
  [ "$REPEATER" = 1 ] || { REP_STATUS="skipped: --no-repeater"; return 1; }
  "$PATCH/build.sh" --tools >/dev/null 2>"$TMPD/tools.err" || { REP_STATUS="skipped: $(tail -1 "$TMPD/tools.err" | sed 's/^mifiservice-patch: //')"; return 1; }
  for b in iw wpa_supplicant wpa_cli wpa_passphrase; do
    eval "BIN_$b=\$(fetch $b nui-api/wifi-tools/build/$b nui-api/wifi-tools/build.sh)" || { REP_STATUS="skipped: no $b binary (release download and local build both failed)"; return 1; }
  done
  adb pull /system/priv-app/MifiService.apk "$TMPD/stock.apk" >/dev/null 2>&1 || { REP_STATUS="skipped: couldn't pull the stock vendor app"; return 1; }
  "$PATCH/build.sh" --verify-stock "$TMPD/stock.apk" >/dev/null 2>"$TMPD/stock.err" || { REP_STATUS="skipped: $(tail -1 "$TMPD/stock.err" | sed 's/^mifiservice-patch: //')"; return 1; }
  "$PATCH/build.sh" --apk "$TMPD/stock.apk" --out "$TMPD/MifiService-nui.apk" >"$TMPD/build.log" 2>&1 \
    || { REP_STATUS="skipped: patch didn't apply ($(tail -1 "$TMPD/build.log"))"; return 1; }
  return 0
}
rollback() { # after the checkpoint: back to the last working vendor app, then verify the stock hotspot
  warn "Repeater install failed ($1). Rolling back the vendor app..."
  dev "sh $R stop${HOLD:+ --token $HOLD}" >/dev/null 2>&1 || true
  # Rollback precondition (spec 001 S10): the radio is exclusively the vendor's (no flag, empty journal, no
  # commit/recovery file, none of OUR radio processes: hostapd, wpa_supplicant, udhcpc on wlan1, the watchdog
  # loop). The UI answering is NOT required: the new vendor app may be exactly what broke Jetty. The rule
  # guard and the sidecar keep running.
  local why; why=$(dev "sh $R handoff-check --rollback" | tail -1)
  if [ "$why" != ok ]; then
    REP_PKG="left as is: the radio isn't exclusively the vendor's ($why; rollback not attempted; checkpoint in webui-backup/)"
    warn "The radio isn't exclusively the vendor's ($why): not touching the vendor app."; return 0
  fi
  if [ "$CLASS" = upgrade ] && [ -f "$CKPT_NUI" ]; then
    adb install -r "$CKPT_NUI" >/dev/null 2>&1 && REP_PKG="rolled back to the previous patched version" || REP_PKG="ROLLBACK FAILED (see webui-backup/)"
  else
    dev "pm uninstall com.mifiservice.hello" >/dev/null 2>&1 && REP_PKG="rolled back to the stock vendor app" || REP_PKG="ROLLBACK FAILED (see webui-backup/)"
  fi
  dev "am startservice -n com.mifiservice.hello/com.mifiservice.service.MifiService" >/dev/null 2>&1 || true
  dev "busybox setsid /system/bin/sh /data/local/nui/heal.sh </dev/null >/dev/null 2>&1 & sleep 5"
  # After restoring: "stock verified" (tether AND UI), or report the failure.
  if stock_ok_wait 60; then
    say "Stock hotspot verified after the rollback (tethered, UI answering)."
  else
    REP_PKG="$REP_PKG; stock hotspot NOT verified after the rollback ($STOCK_WHY): reboot the hotspot, see webui-backup/"
    warn "The stock hotspot isn't verified after the rollback ($STOCK_WHY). Reboot the hotspot; the checkpoint is in webui-backup/."
  fi
}
if [ "$CLASS" != other ]; then
  TMPD=$(mktemp -d); trap 'rm -f "$TMPD"/*.apk "$TMPD"/*.err "$TMPD"/*.log; rmdir "$TMPD" 2>/dev/null' EXIT
  if preflight; then
    # Recovery checkpoint on the PC: the stock APK (and, on an upgrade, the installed patched one).
    mkdir -p webui-backup/mifiservice-apk-stock webui-backup/mifiservice-apk-nui
    cp "$TMPD/stock.apk" webui-backup/mifiservice-apk-stock/MifiService.apk
    (cd webui-backup/mifiservice-apk-stock && sha256sum MifiService.apk > SHA256SUMS)
    CKPT_NUI=""
    if [ "$CLASS" = upgrade ]; then
      CKPT_NUI=webui-backup/mifiservice-apk-nui/MifiService-nui-v$V0.apk
      adb pull "$P0" "$CKPT_NUI" >/dev/null 2>&1 || CKPT_NUI=""
    fi
    say "Recovery checkpoint saved in webui-backup/ (stock APK${CKPT_NUI:+ and the installed patched APK})."
    for b in iw wpa_supplicant wpa_cli wpa_passphrase; do eval "adb push \"\$BIN_$b\" /data/local/nui/bin/$b" >/dev/null; done
    dev "chmod 755 /data/local/nui/bin/iw /data/local/nui/bin/wpa_supplicant /data/local/nui/bin/wpa_cli /data/local/nui/bin/wpa_passphrase"
    if ! handoff_ok; then
      REP_STATUS="skipped: device not in stock handoff"; warn "The device isn't in a verified stock handoff: leaving the vendor app untouched."
    elif ! adb install -r "$TMPD/MifiService-nui.apk" >/dev/null 2>&1; then
      rollback "pm install failed"; REP_STATUS="rolled back"
    else
      dev "am startservice -n com.mifiservice.hello/com.mifiservice.service.MifiService" >/dev/null 2>&1 || true
      # Any restart of the vendor service re-extracts the stock UI: run heal.sh again right after.
      dev "busybox setsid /system/bin/sh /data/local/nui/heal.sh </dev/null >/dev/null 2>&1 & sleep 5"
      P1=$(pkg_path); V1=$(pkg_vc)
      # The new vendor app must bring back "stock verified" (tether AND Jetty AND the sidecar), else roll back.
      if case "$P1" in /data/app/*) [ "${V1:-0}" -ge "$NUI_VC_MIN" ];; *) false;; esac && stock_ok_wait 60; then
        REP_PKG="patched vendor app installed (versionCode $V1)"; REP_STATUS="installed"
      else
        rollback "the patched app didn't come up (${P1:-?}, versionCode ${V1:-?}${STOCK_WHY:+, $STOCK_WHY})"; REP_STATUS="rolled back"
      fi
    fi
  else
    warn "Wi-Fi repeater ${REP_STATUS}."
    [ "$CLASS" = upgrade ] && REP_PKG="kept the installed patched app (versionCode $V0)"
  fi
fi
# Resume on every upgrade outcome: remove the hold, run all of reconcile (it ends in the resume path,
# driven by the saved mode), and report the session separately from the package.
if [ "$CLASS" = upgrade ] && [ -n "$HOLD" ]; then
  say "Resuming the Wi-Fi repeater (up to 345 s)..."
  dev "busybox setsid /system/bin/sh $R resume --token $HOLD </dev/null >/dev/null 2>&1 & sleep 2"
  REP_SESSION="resume still running (see Internet source in the UI)"
  t=0
  while [ $t -lt 345 ]; do
    ST=$(dev "sh $R status")
    sv() { printf '%s\n' "$ST" | sed -n "s/^$1=//p" | head -1; }
    if [ "$(sv hold)" = 0 ] && ! dev "busybox pgrep -f 'repeater[.]sh resume'" | grep -q .; then
      if [ "$(sv mode)" = 4g ]; then REP_SESSION="not needed (saved mode 4G only)"
      elif [ "$(sv active)" = wifi ]; then REP_SESSION="resumed"
      else REP_SESSION="resume failed: $(sv result | sed 's/^code=//; s/ at=.*//') (back-off keeps retrying)"; fi
      break
    fi
    sleep 5; t=$((t+5))
  done
fi
# A device left without the patched app (fresh install, skipped or rolled back) gets no repeater scripts:
# 3605 then reports repeater_installed=false, the UI hides the page, and no guard loop runs for nothing.
if [ "$CLASS" != upgrade ] && [ "$REP_STATUS" != installed ]; then
  dev 'N=/data/local/nui; for f in guard ensure reconcile; do P=$(cat $N/run/$f.pid 2>/dev/null); [ -n "$P" ] && busybox grep -q repeater /proc/$P/cmdline 2>/dev/null && kill $P; done
    busybox pkill -f "repeater[.]sh guard"; rm -f $N/bin/repeater.sh $N/bin/repeater-dhcp.sh $N/bin/repeater-supervise.sh; true' >/dev/null 2>&1 || true
fi
if [ "$CLASS" != other ] || [ -n "$REP_STATUS" ]; then
  say "Wi-Fi repeater: ${REP_STATUS:-installed}"
  [ -n "$REP_PKG" ] && say "  Package: $REP_PKG"
  [ -n "$REP_SESSION" ] && say "  Session: $REP_SESSION"
fi

if [ "$REBOOT" = 1 ]; then say "Rebooting..."; adb reboot
elif [ "$NEEDS_REBOOT" = 1 ]; then warn "Reboot once so SMS receiving takes effect: adb reboot (or ./install.sh --reboot)"; fi
say "Done. Sign in at http://192.168.100.1/ with the hotspot's admin password. Undo with ./uninstall.sh"
