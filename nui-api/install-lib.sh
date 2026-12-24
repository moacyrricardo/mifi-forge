# Wi-Fi repeater pieces of install.sh (spec 001 §2), sourced by install.sh (bash). Kept in their own file
# so nui-api/tests/install_test.sh can run them against the stubbed device of tests/lib.sh, with `dev`
# and `adb` replaced by test functions. Nothing here runs on load.
#
# Uses install.sh's: dev, adb, say, warn, and the globals R (repeater.sh on the device), CLASS, HOLD,
# CKPT_NUI, V0, REP_STATUS, REP_PKG, PATCH (nui-api/mifiservice-patch) and TMPD.
STOCK_POLL=${STOCK_POLL:-5}
CKPT_DIR=${CKPT_DIR:-webui-backup/mifiservice-apk-nui}

# ---- recovery checkpoint of the installed patched app (S2)
# Every verified copy is kept under its own SHA-256 (MifiService-nui-<sha256>.apk, listed in SHA256SUMS),
# so an upgrade never overwrites the last good copy; LAST_GOOD names the last one seen working (stock
# verified with it installed).
# ckpt_save <local apk>: verify it is our patched app (non-empty, versionCode, patch marker, AOSP platform
# signer: build.sh --verify-ours), store it, set CKPT_NUI. On failure CKPT_WHY says why and CKPT_NUI is "".
CKPT_WHY=""
ckpt_save() {
  CKPT_NUI=""; CKPT_WHY=""
  local sha f
  [ -s "$1" ] || { CKPT_WHY="the copy is missing or empty"; return 1; }
  "$PATCH/build.sh" --verify-ours "$1" >/dev/null 2>"$TMPD/ours.err" \
    || { CKPT_WHY="$(tail -1 "$TMPD/ours.err" | sed 's/^mifiservice-patch: //')"; return 1; }
  sha=$(sha256sum "$1" | cut -c1-64); f="$CKPT_DIR/MifiService-nui-$sha.apk"
  mkdir -p "$CKPT_DIR"
  [ -f "$f" ] || { cp "$1" "$f.part" && mv "$f.part" "$f"; } || { CKPT_WHY="couldn't write $f"; return 1; }
  [ "$(sha256sum "$f" | cut -c1-64)" = "$sha" ] || { CKPT_WHY="the saved copy $f doesn't match"; return 1; }
  grep -q "  ${f##*/}\$" "$CKPT_DIR/SHA256SUMS" 2>/dev/null || echo "$sha  ${f##*/}" >> "$CKPT_DIR/SHA256SUMS"
  CKPT_NUI=$f
}
# checkpoint_installed <device path>: pull the installed patched app and ckpt_save it
checkpoint_installed() {
  CKPT_NUI=""; CKPT_WHY=""
  rm -f "$TMPD/installed.apk"
  adb pull "$1" "$TMPD/installed.apk" >/dev/null 2>&1 || { CKPT_WHY="adb pull $1 failed"; return 1; }
  ckpt_save "$TMPD/installed.apk"
}
# ckpt_mark_good <checkpoint file>: record it as the last verified-working patched app
ckpt_mark_good() { [ -f "$1" ] && echo "${1##*/}" > "$CKPT_DIR/LAST_GOOD"; }

pkg_path() { dev pm path com.mifiservice.hello | sed -n 's/^package://p' | head -1; }
pkg_vc() { dev dumpsys package com.mifiservice.hello | sed -n 's/.*versionCode=\([0-9]*\).*/\1/p' | head -1; }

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
    sleep "$STOCK_POLL"; t=$((t+STOCK_POLL))
  done
}

# rollback <why>: after the checkpoint, back to the last working vendor app, then verify the stock hotspot.
# Sets REP_STATUS and REP_PKG to what really happened ("rolled back", "rollback not attempted",
# "rollback failed"); always returns 0 (install.sh runs under set -e).
rollback() {
  warn "Repeater install failed ($1). Rolling back the vendor app..."
  # The repeater is stopped first (spec 001 §2). On an upgrade that already happened under the hold, before
  # the base install: it isn't run again (a second stop would need the UI that the new vendor app may have
  # broken, and leave a recovery file that blocks the rollback, S1). On a fresh install `stop --rollback`
  # counts a tether without the UI as done and writes no recovery file for it.
  if [ -z "$HOLD" ]; then dev "sh $R stop --rollback" >/dev/null 2>&1 || true; fi
  # Rollback precondition (spec 001 S10): the radio is exclusively the vendor's (no flag, empty journal, no
  # commit file, no recovery file with unfinished radio actions, none of OUR radio processes: hostapd,
  # wpa_supplicant, udhcpc on wlan1, the watchdog loop). The UI answering is NOT required: the new vendor
  # app may be exactly what broke Jetty. The rule guard and the sidecar keep running.
  local why; why=$(dev "sh $R handoff-check --rollback" | tail -1)
  if [ "$why" != ok ]; then
    REP_STATUS="rollback not attempted"
    REP_PKG="left as is: the radio isn't exclusively the vendor's ($why; checkpoint in webui-backup/)"
    warn "The radio isn't exclusively the vendor's ($why): not touching the vendor app."; return 0
  fi
  local p v
  if [ "$CLASS" = upgrade ] && [ -n "$CKPT_NUI" ] && [ -f "$CKPT_NUI" ]; then
    if adb install -r "$CKPT_NUI" >/dev/null 2>&1; then
      p=$(pkg_path); v=$(pkg_vc)
      case "$p" in /data/app/*) [ "$v" = "$V0" ] ;; *) false ;; esac \
        && REP_PKG="rolled back to the previous patched version (versionCode $v)" \
        || REP_PKG="ROLLBACK FAILED: the vendor app is at ${p:-?}, versionCode ${v:-?} after restoring $CKPT_NUI"
    else REP_PKG="ROLLBACK FAILED: adb install of $CKPT_NUI failed"; fi
  else
    dev "pm uninstall com.mifiservice.hello" >/dev/null 2>&1 || true
    p=$(pkg_path)
    case "$p" in /system/*) REP_PKG="rolled back to the stock vendor app" ;;
      *) REP_PKG="ROLLBACK FAILED: the vendor app is still at ${p:-?} after pm uninstall" ;; esac
  fi
  case "$REP_PKG" in ROLLBACK*) REP_STATUS="rollback failed"; warn "$REP_PKG (checkpoint in webui-backup/)" ;; *) REP_STATUS="rolled back" ;; esac
  dev "am startservice -n com.mifiservice.hello/com.mifiservice.service.MifiService" >/dev/null 2>&1 || true
  dev "busybox setsid /system/bin/sh /data/local/nui/heal.sh </dev/null >/dev/null 2>&1 & sleep 5"
  # After restoring: "stock verified" (tether AND UI), or report the failure.
  if stock_ok_wait "${ROLLBACK_WAIT:-60}"; then
    say "Stock hotspot verified after the rollback (tethered, UI answering)."
  else
    REP_PKG="$REP_PKG; stock hotspot NOT verified after the rollback ($STOCK_WHY): reboot the hotspot, see webui-backup/"
    warn "The stock hotspot isn't verified after the rollback ($STOCK_WHY). Reboot the hotspot; the checkpoint is in webui-backup/."
  fi
  return 0
}
