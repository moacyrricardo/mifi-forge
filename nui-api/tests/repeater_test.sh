#!/bin/sh
# Host tests for nui-api/bin/repeater.sh (spec 001 §3), against stubbed device tools.
#   busybox sh nui-api/tests/repeater_test.sh [test-name-substring]
# Needs only busybox (and coreutils/awk for the stubs). Nothing touches a device or the host network.
. "$(dirname "$0")/lib.sh"
ONLY=${1:-}

HOME_HX=$(hex HomeNet)
join() { # join <ssid> <password> <mode|->   -> prints the request answer
  printf '%s\n' "$2" | rep request join 0 "$3" "$1"
}
session_up() { [ -f "$NUI/run/repeater.on" ] && [ -n "$(running_procs wpa_supplicant)" ] && [ -d "$W/net/wlan1" ]; }
stock_up() { [ ! -f "$NUI/run/repeater.on" ] && [ -f "$W/tethered" ] && [ "$(cat "$W/con_mode" 2>/dev/null)" = 1 ]; }
connect_home() { # a committed Wi-Fi-with-4G-backup session on HomeNet
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(join HomeNet correct-horse wifi_backup)" switching "join answer"; wait_idle
}

t_success() {
  connect_home
  eq "$(st mode)" wifi_backup "committed mode"
  eq "$(st network)" "$HOME_HX" "committed network"
  ok session_up
  has "$NUI/run/repeater/result" "code=ok"
  ok [ ! -s "$NUI/run/repeater/journal" ]
  ok [ ! -f "$NUI/wifi/candidate.conf" ]
  ok [ ! -f "$NUI/run/repeater/mode.pending" ]
  has "$NUI/wifi/wpa_supplicant.conf" "ssid=$HOME_HX"
  ok chain_hooked filter nui_rep_in INPUT
  ok chain_hooked mangle nui_rep_in_m PREROUTING
  ok chain_hooked filter nui_rep_fwd FORWARD
  ok chain_hooked nat nui_rep_nat POSTROUTING
  no chain_hooked filter nui_nocell FORWARD
  # nui_rep_fwd goes AFTER nui_acl_fwd, so blocked devices stay blocked
  eq "$(grep -n 'nui_acl_fwd\|nui_rep_fwd' "$W/ipt/filter/FORWARD" | cut -d: -f2 | tr '\n' ' ')" "-i br0 -j nui_acl_fwd -j nui_rep_fwd " "FORWARD order"
  has "$W/iprules" "^90:.*from 192.168.1.50 lookup 100"
  has "$W/iprules" "^91:.*iif br0 lookup 100"
  has "$W/iprules" "^92:.*to 192.168.1.1 lookup 100"
  has "$W/routes100" "unreachable default metric 1000"
  has "$W/routes100" "default via 192.168.1.1 dev wlan1"
  # hotspot: WPA2-CCMP, hashed PSK, the upstream's channel, never the plain password
  has "$W/hostapd.conf.seen" "^rsn_pairwise=CCMP"
  has "$W/hostapd.conf.seen" "^wpa_psk=[0-9a-f]\{64\}$"
  has "$W/hostapd.conf.seen" "^channel=6$"
  has "$W/hostapd.conf.seen" "^bridge=br0$"
  # the config a phone could use on the MF800 (2026-12-26): plain ssid=, 802.11n + WMM, open auth, 10 stations
  has "$W/hostapd.conf.seen" "^ssid=MIFI-TEST$"
  hasnt "$W/hostapd.conf.seen" "^ssid2="
  has "$W/hostapd.conf.seen" "^ieee80211n=1$"
  has "$W/hostapd.conf.seen" "^wmm_enabled=1$"
  has "$W/hostapd.conf.seen" "^auth_algs=1$"
  has "$W/hostapd.conf.seen" "^max_num_sta=10$"
  # flag is world-readable (the vendor app, uid 1000, reads it); private state is not
  eq "$(stat -c %a "$NUI/run/repeater.on")" 644 "flag mode"
  eq "$(stat -c %a "$NUI/run/repeater")" 700 "state dir mode"
  eq "$(stat -c %a "$NUI/wifi/wpa_supplicant.conf")" 600 "saved networks mode"
  hasnt "$W/calls.log" "wpa_supplicant .* -d"
}

t_hotspot_ssid_unsafe_for_a_config_line_uses_hex() {
  # an SSID that can't sit on a config line as is (non-ASCII here, or edge spaces) keeps ssid2=<hex>
  sed -i "s/\"WIFIssid\":\"MIFI-TEST\"/\"WIFIssid\":\"$(printf 'Caf\303\251 ')\"/" "$W/mificonfig.json"
  connect_home
  has "$NUI/run/repeater/result" "code=ok"
  has "$W/hostapd.conf.seen" "^ssid2=436166c3a920$"
  hasnt "$W/hostapd.conf.seen" "^ssid="
}

t_fail_step7_from_stock() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(join HomeNet wrong-horse wifi_backup)" switching "join answer"; wait_idle
  has "$NUI/run/repeater/result" "code=wrong_password step=7 restored=stock recovery=verified"
  eq "$(st mode)" "" "mode unchanged (never committed)"
  ok [ ! -f "$NUI/wifi/candidate.conf" ]
  ok [ ! -f "$NUI/wifi/wpa_supplicant.conf" ]
  ok [ ! -f "$NUI/run/repeater/mode.pending" ]
  ok stock_up
  ok [ ! -f "$NUI/run/repeater/recovery" ]
  ok [ ! -s "$NUI/run/repeater/journal" ]
  no chain_hooked filter nui_rep_in INPUT
  no chain_hooked mangle nui_rep_in_m PREROUTING
  ok [ ! -s "$W/iprules" ]
}

t_active_to_active_restores_prev() {
  connect_home
  psk_before=$(grep 'psk=' "$NUI/wifi/wpa_supplicant.conf")
  eq "$(join HomeNet wrong-horse -)" switching "second join answer"; wait_idle
  has "$NUI/run/repeater/result" "code=wrong_password step=7 restored=prev recovery=verified"
  eq "$(grep 'psk=' "$NUI/wifi/wpa_supplicant.conf")" "$psk_before" "saved entry intact"
  eq "$(st mode)" wifi_backup "mode unchanged"
  eq "$(st network)" "$HOME_HX" "network unchanged"
  ok session_up
  ok [ ! -f "$NUI/run/repeater/prev" ]
  ok [ ! -f "$NUI/wifi/candidate.conf" ]
  ok chain_hooked filter nui_rep_in INPUT
  # active-to-active never reloads the driver or retypes interfaces (step 4' replaces 4-6)
  eq "$(grep -c '^insmod' "$W/calls.log")" 1 "insmod count"
}

t_step4p_gets_its_own_deadline() {
  # PR #4 review S8: step 4' looked up DL_4p (unset, so 5 s) instead of DL_4P (15 s). A teardown of
  # the old uplink that takes 7 s must not time out when switching networks while repeating.
  connect_home
  add_ap OtherNet other-pass "192.168.2.50 255.255.255.0 192.168.2.1 192.168.2.1"
  echo 7 > "$W/wpa_slow_stop"
  eq "$(join OtherNet other-pass -)" switching "switch answer"; wait_idle
  rm -f "$W/wpa_slow_stop"
  has "$NUI/run/repeater/result" "code=ok"
  eq "$(st network)" "$(hex OtherNet)" "switched"
}

t_crash_before_commit_rolls_back() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  REPEATER_CRASH_AT=commit_before; export REPEATER_CRASH_AT
  eq "$(join HomeNet correct-horse wifi_backup)" switching "join answer"; wait_idle
  unset REPEATER_CRASH_AT
  ok [ -s "$NUI/run/repeater/journal" ]
  ok [ ! -f "$NUI/run/repeater/commit" ]
  rep reconcile >/dev/null
  eq "$(st mode)" "" "mode stays old"
  eq "$(st network)" "" "network stays old"
  ok [ ! -f "$NUI/wifi/wpa_supplicant.conf" ]
  ok [ ! -f "$NUI/wifi/candidate.conf" ]
  has "$NUI/run/repeater/result" "code=interrupted"
  ok stock_up
}

t_crash_after_commit_rolls_forward() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  REPEATER_CRASH_AT=commit_after; export REPEATER_CRASH_AT
  eq "$(join HomeNet correct-horse wifi)" switching "join answer"; wait_idle
  unset REPEATER_CRASH_AT
  ok [ -f "$NUI/run/repeater/commit" ]
  eq "$(st mode)" "" "not yet rolled forward"
  rep reconcile >/dev/null
  eq "$(st mode)" wifi "mode rolled forward"
  eq "$(st network)" "$HOME_HX" "network rolled forward"
  has "$NUI/wifi/wpa_supplicant.conf" "ssid=$HOME_HX"
  ok [ ! -f "$NUI/run/repeater/commit" ]
  ok [ ! -f "$NUI/wifi/candidate.conf" ]
  ok [ ! -s "$NUI/run/repeater/journal" ]
  has "$NUI/run/repeater/result" "committed_after_interrupt"
  ok chain_hooked filter nui_nocell FORWARD
  ok session_up
}

t_crash_mid_rollforward_is_idempotent() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  REPEATER_CRASH_AT=roll2; export REPEATER_CRASH_AT
  eq "$(join HomeNet correct-horse wifi_backup)" switching "join answer"; wait_idle
  unset REPEATER_CRASH_AT
  ok [ -f "$NUI/run/repeater/commit" ]
  rep reconcile >/dev/null
  eq "$(st mode)" wifi_backup "mode"
  eq "$(grep -c "ssid=$HOME_HX" "$NUI/wifi/wpa_supplicant.conf")" 1 "merged exactly once"
  ok [ ! -f "$NUI/run/repeater/commit" ]
}

t_wifi_only_block_before_switching() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  touch "$W/am_block"    # park the background transaction at step 4 (the vendor broadcast)
  ans=$(join HomeNet correct-horse wifi)
  eq "$ans" switching "join answer"
  # at the moment "switching" was answered, the cellular block is in place and checked
  ok chain_hooked filter nui_nocell FORWARD
  ok chain_hooked filter nui_nocell_out OUTPUT
  has "$W/ipt/filter/nui_nocell_out" "-m owner --uid-owner"
  has "$NUI/run/rules.want" "^nocell chain filter nui_nocell FORWARD"
  # and it was inserted before the hotspot was touched
  n1=$(grep -n 'iptables -t filter -I FORWARD 1 -j nui_nocell' "$W/calls.log" | head -1 | cut -d: -f1)
  n2=$(grep -n '^am broadcast' "$W/calls.log" | head -1 | cut -d: -f1)
  ok [ -n "$n1" ]
  [ -z "$n2" ] || ok [ "$n1" -lt "$n2" ]
  rm -f "$W/am_block"; wait_idle
  eq "$(st mode)" wifi "committed"
  ok chain_hooked filter nui_nocell FORWARD
}

t_wifi_only_refused_without_xt_owner() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  touch "$W/no_owner"
  eq "$(join HomeNet correct-horse wifi)" "error:nocell_unavailable" "answer"
  wait_idle
  ok [ ! -f "$NUI/run/repeater/mode.pending" ]
  ok [ ! -f "$NUI/wifi/candidate.conf" ]
  ok stock_up
  hasnt "$W/calls.log" "^am broadcast"
}

t_failed_4g_to_wifi_only_removes_block() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(join HomeNet wrong-horse wifi)" switching "join answer"; wait_idle
  has "$NUI/run/repeater/result" "code=wrong_password"
  eq "$(st mode)" "" "still 4G only"
  no chain_hooked filter nui_nocell FORWARD
  no chain_hooked filter nui_nocell_out OUTPUT
  hasnt "$NUI/run/rules.want" "^nocell "
  ok stock_up
}

t_failed_switch_in_wifi_only_keeps_block() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(join HomeNet correct-horse wifi)" switching "join answer"; wait_idle
  eq "$(rep stop)" "" "stop prints nothing"
  ok stock_up
  ok chain_hooked filter nui_nocell FORWARD     # stop never removes nui_nocell ...
  eq "$(st mode)" wifi "... and never changes mode"
  add_ap Cafe cafe-horse1 "10.0.0.9 255.255.255.0 10.0.0.1 10.0.0.1"
  eq "$(join Cafe wrong-horse wifi)" switching "join answer"; wait_idle
  has "$NUI/run/repeater/result" "code=wrong_password"
  ok chain_hooked filter nui_nocell FORWARD
  eq "$(st mode)" wifi "mode"
}

t_guard_repairs_and_respects_want() {
  connect_home
  # netd (or anyone) drops both boundary copies at once
  grep -v 'nui_rep_in$' "$W/ipt/filter/INPUT" > "$W/x"; mv "$W/x" "$W/ipt/filter/INPUT"; rm "$W/ipt/filter/nui_rep_in"
  grep -v 'nui_rep_in_m$' "$W/ipt/mangle/PREROUTING" > "$W/x"; mv "$W/x" "$W/ipt/mangle/PREROUTING"; rm "$W/ipt/mangle/nui_rep_in_m"
  : > "$W/ipt/nat/nui_rep_nat"                     # a rule lost from a hooked chain
  sed -i '/^90:/d' "$W/iprules"
  rep guard --once
  ok chain_hooked filter nui_rep_in INPUT
  ok chain_hooked mangle nui_rep_in_m PREROUTING
  has "$W/ipt/filter/nui_rep_in" "^-i wlan1 -j DROP$"
  has "$W/ipt/nat/nui_rep_nat" "MASQUERADE"
  has "$W/iprules" "^90:"
  has "$NUI/run/repeater.log" "guard: re-added nui_rep_in (last seen"
  has "$NUI/run/guard.last" "repaired="
  # rules the boundary atomically: the hook is inserted only after the chain is complete
  n_rule=$(grep -n 'iptables -t filter -A nui_rep_in -i wlan1 -j DROP' "$W/calls.log" | tail -1 | cut -d: -f1)
  n_hook=$(grep -n 'iptables -t filter -I INPUT 1 -j nui_rep_in' "$W/calls.log" | tail -1 | cut -d: -f1)
  ok [ "$n_rule" -lt "$n_hook" ]
  # after stop the boundary and the session leave rules.want: the guard must not bring them back
  rep stop >/dev/null
  no chain_hooked filter nui_rep_in INPUT
  rep guard --once
  no chain_hooked filter nui_rep_in INPUT
  no chain_hooked filter nui_rep_fwd FORWARD
  ok [ ! -s "$W/iprules" ]
}

t_renewal_no_free_subnet_stops() {
  # upstream on the hotspot's own subnet: the LAN moves to 192.168.101 at step 9
  add_ap Clash clash-horse1 "192.168.100.77 255.255.255.0 192.168.100.254 192.168.100.254"
  eq "$(join Clash clash-horse1 wifi_backup)" switching "join answer"; wait_idle
  has "$NUI/run/repeater/result" "code=ok"
  eq "$(st lan)" 192.168.101 "LAN moved"
  eq "$(cat "$W/addr/br0")" 192.168.101.1/24 "br0 re-addressed"
  eq "$(tail -1 "$W/sidecar.log")" 192.168.101 "sidecar rebound"
  has "$W/mificonfig.json" '"DHCPrangeLow":"192.168.101.100"'
  has "$W/calls.log" "ndc tether start 192.168.101.100 192.168.101.200"
  # a renewal now hands out a /16 that covers every candidate /24
  echo "192.168.5.5 16 192.168.0.0/16 192.168.0.1 192.168.0.1" > "$NUI/run/repeater/lease.pending"
  rep ensure --once; wait_idle
  has "$NUI/run/repeater/result" "code=no_free_subnet"
  ok stock_up
  eq "$(st lan)" 192.168.100 "LAN back"
  eq "$(cat "$W/addr/br0")" 192.168.100.1/24 "br0 back"
  eq "$(tail -1 "$W/sidecar.log")" 192.168.100 "sidecar back on 192.168.100.1"
  eq "$(st mode)" wifi_backup "mode kept (back-off retries later)"
  ok [ -f "$NUI/run/repeater/backoff" ]
}

t_renewal_with_free_subnet_moves_lan() {
  connect_home
  echo "192.168.100.60 24 192.168.100.0/24 192.168.100.1 192.168.100.1" > "$NUI/run/repeater/lease.pending"
  rep ensure --once; wait_idle
  has "$NUI/run/repeater/result" "code=lan_moved_on_renewal"
  eq "$(st lan)" 192.168.101 "LAN moved"
  ok session_up
  has "$W/iprules" "from 192.168.100.60 lookup 100"
}

t_hold_refuses_manual_actions() {
  connect_home
  tok=$(rep hold)
  ok [ -n "$tok" ]
  eq "$(rep request mode 4g)" busy_upgrade "3604 under hold"
  eq "$(printf 'x\n' | rep request join 0 - Other)" busy_upgrade "3602 under hold"
  eq "$(rep request forget HomeNet)" busy_upgrade "3603 under hold"
  eq "$(rep stop)" busy_upgrade "stop without token"
  eq "$(rep start)" busy_upgrade "start without token"
  eq "$(rep resume --token nope)" busy_upgrade "resume with a wrong token"
  rep ensure --once
  ok session_up                                    # reconcile/ensure do nothing under a hold
  rep stop --token "$tok" >/dev/null
  ok stock_up
  eq "$(st mode)" wifi_backup "stop keeps the saved mode"
  ok [ -f "$NUI/run/repeater/hold" ]
  rep resume --token "$tok" >/dev/null
  ok [ ! -f "$NUI/run/repeater/hold" ]
  ok session_up                                    # resume = all of reconcile, ending in the resume path
  has "$NUI/run/repeater/result" "code=ok"
}

t_stale_hold_is_ignored() {
  connect_home
  echo "sometoken 0 test-boot-0" > "$NUI/run/repeater/hold"   # from an earlier boot
  eq "$(rep request mode wifi_backup)" done "no change needed, not busy_upgrade"
  has "$NUI/run/repeater.log" "upgrade hold ignored"
}

t_resume_from_saved_mode_without_flag() {
  connect_home
  rep stop >/dev/null                              # as after a reboot: stock hotspot, no flag
  ok stock_up
  ok [ ! -f "$NUI/run/repeater.on" ]
  rep reconcile >/dev/null
  ok session_up
  has "$NUI/run/repeater/result" "code=ok"
  eq "$(st mode)" wifi_backup "mode"
}

t_no_resume_in_4g_mode() {
  connect_home
  eq "$(rep request mode 4g)" switching "3604 answer"; wait_idle
  eq "$(st mode)" 4g "mode"
  ok stock_up
  rep reconcile >/dev/null
  ok stock_up
}

t_reconcile_removes_orphan_flag() {
  touch "$NUI/run/repeater.on"
  rep reconcile >/dev/null
  ok [ ! -f "$NUI/run/repeater.on" ]
}

t_reset_button_returns_to_stock() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(join HomeNet correct-horse wifi)" switching "join answer"; wait_idle
  rm "$W/mificonfig.json"
  rep ensure --once; wait_idle
  ok [ ! -f "$NUI/run/repeater.on" ]
  no chain_hooked filter nui_nocell FORWARD       # the one case where Wi-Fi only ends on cellular
  ok [ ! -f "$NUI/wifi/wpa_supplicant.conf" ]
  eq "$(st mode)" "" "saved mode deleted"
}

t_recovery_pending_then_verified() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  touch "$W/vendor_dead"                           # the stock hotspot does not come back in time
  eq "$(join HomeNet wrong-horse wifi_backup)" switching "join answer"; wait_idle
  has "$NUI/run/repeater/result" "recovery=pending"
  ok [ -f "$NUI/run/repeater/recovery" ]
  ok [ ! -f "$NUI/run/repeater.on" ]               # R2c is reserved: the flag is gone regardless
  eq "$(rep status | sed -n 's/^recovery=//p')" pending "3605 recovery"
  rm "$W/vendor_dead"
  rep reconcile >/dev/null
  ok [ ! -f "$NUI/run/repeater/recovery" ]
  has "$NUI/run/repeater/result" "recovery=verified"
}

t_recovery_fails_after_three_passes() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  touch "$W/vendor_dead"
  join HomeNet wrong-horse wifi_backup >/dev/null; wait_idle
  rep reconcile >/dev/null; rep reconcile >/dev/null
  ok [ -f "$NUI/run/repeater/recovery" ]
  rep reconcile >/dev/null
  ok [ ! -f "$NUI/run/repeater/recovery" ]
  has "$NUI/run/repeater/result" "recovery=failed"
}

t_hotspot_security_refused() {
  sed -i 's/"WIFIencrypt":4/"WIFIencrypt":0/' "$W/mificonfig.json"
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(join HomeNet correct-horse wifi_backup)" switching "join answer"; wait_idle
  has "$NUI/run/repeater/result" "code=hotspot_security_unsupported step=2"
  hasnt "$W/calls.log" "^am broadcast"
  ok stock_up
}

t_busy_while_switching() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  touch "$W/am_block"
  join HomeNet correct-horse wifi_backup >/dev/null
  DL_LOCK=1; export DL_LOCK
  eq "$(rep request mode 4g)" busy "second request while the radio lock is held"
  unset DL_LOCK
  rm -f "$W/am_block"; wait_idle
}

t_watchdog_backup_falls_back_after_three_ladders() {
  connect_home
  rm "$W/ping_ok"
  PROBE_MISSES=1 DL_LADDER1=1 DL_LADDER2=2; export PROBE_MISSES DL_LADDER1 DL_LADDER2
  rep ensure --once; rep ensure --once; rep ensure --once
  unset PROBE_MISSES DL_LADDER1 DL_LADDER2
  wait_idle
  has "$NUI/run/repeater/result" "code=fallback_4g"
  ok stock_up
  eq "$(st mode)" wifi_backup "mode kept"
  has "$NUI/run/watchdog.last" "event=fallback_4g"
}

t_watchdog_backup_falls_back_when_the_uplink_cannot_restart() {
  # PR #4 review S7: ladder step 2 restarts wpa_supplicant; if it can't start (crash, bad state), the
  # session used to count as "not running": the watchdog waited for the stock AP and never counted
  # ladders, so Wi-Fi with 4G backup never fell back to 4G. (With the router merely switched off,
  # wpa_supplicant stays alive scanning and the fallback already worked.)
  connect_home
  rm "$W/ping_ok"; touch "$W/wpa_start_fails"
  PROBE_MISSES=1 DL_LADDER1=1 DL_LADDER2=3 DL_7=2; export PROBE_MISSES DL_LADDER1 DL_LADDER2 DL_7
  rep ensure --once
  eq "$(rep status | sed -n 's/^active=//p')" none "uplink down: neither 'wifi' nor stock"
  rep ensure --once; rep ensure --once; rep ensure --once
  unset PROBE_MISSES DL_LADDER1 DL_LADDER2 DL_7
  wait_idle
  has "$NUI/run/repeater/result" "code=fallback_4g"
  ok stock_up
  has "$NUI/run/watchdog.last" "event=fallback_4g"
}

t_watchdog_wifi_only_never_falls_back() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(join HomeNet correct-horse wifi)" switching "join answer"; wait_idle
  rm "$W/ping_ok"
  PROBE_MISSES=1 DL_LADDER1=1 DL_LADDER2=2; export PROBE_MISSES DL_LADDER1 DL_LADDER2
  rep ensure --once; rep ensure --once; rep ensure --once; rep ensure --once
  unset PROBE_MISSES DL_LADDER1 DL_LADDER2
  wait_idle
  ok [ -f "$NUI/run/repeater.on" ]                 # still our hotspot (clients: no internet by design)
  ok chain_hooked filter nui_nocell FORWARD
  has "$W/routes100" "unreachable default"
  hasnt "$NUI/run/repeater/result" "fallback_4g"
}

t_forget_in_use_returns_to_4g() {
  connect_home
  eq "$(rep request forget HomeNet)" switching "3603 answer"; wait_idle
  eq "$(st mode)" 4g "mode"
  ok stock_up
  hasnt "$NUI/wifi/wpa_supplicant.conf" "ssid=$HOME_HX"
}

t_mkprofile_never_stores_plain_password() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  touch "$W/am_block"
  join HomeNet correct-horse wifi_backup >/dev/null
  has "$NUI/wifi/candidate.conf" "^	psk=[0-9a-f]\{64\}$"
  hasnt "$NUI/wifi/candidate.conf" "#psk"
  has "$NUI/wifi/candidate.conf" "^	ssid=$HOME_HX$"
  eq "$(stat -c %a "$NUI/wifi/candidate.conf")" 600 "candidate mode"
  rm -f "$W/am_block"; wait_idle
}

t_scan_parses_and_marks_security() {
  eq "$(rep scan)" unavailable "scan with the repeater off"
  connect_home
  cp "$T_ROOT/nui-api/tests/fixtures/iw-scan.txt" "$W/scan.txt"
  rep scan > "$W/scan.out"
  has "$W/scan.out" "^$(hex 'Home "Net"')	-62	2437	wpa2$"
  has "$W/scan.out" "^$(hex Five)	-70	5180	wpa3$"
  has "$W/scan.out" "^$(hex Corp)	-80	2412	enterprise$"
  has "$W/scan.out" "^$(hex Cafe)	-50	2462	open$"
  has "$NUI/run/scan.last" "$(hex Cafe)"
}

t_handoff_check() {
  eq "$(rep handoff-check)" ok "stock device"
  connect_home
  no rep handoff-check
  tok=$(rep hold); rep stop --token "$tok" >/dev/null
  eq "$(rep handoff-check)" ok "after the installer's stop"
  rm "$W/ui_ok"
  eq "$(rep handoff-check)" "stock hotspot not verified" "a tether with a dead UI is not verified"
}

t_reset_during_transaction_runs_reset_guard() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  touch "$W/am_block"
  eq "$(join HomeNet correct-horse wifi)" switching "join answer"
  rm "$W/mificonfig.json"; rm -f "$W/am_block"; wait_idle
  has "$NUI/run/repeater/result" "code=reset"
  no chain_hooked filter nui_nocell FORWARD
  ok [ ! -f "$NUI/run/repeater.on" ]
  ok [ ! -f "$NUI/wifi/candidate.conf" ]
}

t_ladder_refreshes_routes_and_dns() {
  connect_home
  rm "$W/ping_ok"
  add_ap HomeNet correct-horse "192.168.1.77 255.255.255.0 192.168.1.1 192.168.1.53"   # a new lease after the restart
  ( sleep 2; touch "$W/ping_ok" ) &
  PROBE_MISSES=1 DL_LADDER1=1; export PROBE_MISSES DL_LADDER1
  rep ensure --once
  unset PROBE_MISSES DL_LADDER1
  wait_idle
  has "$W/iprules" "^90:.*from 192.168.1.77 lookup 100"
  hasnt "$W/iprules" "from 192.168.1.50"
  has "$W/calls.log" "ndc tether dns set 192.168.1.53"
  has "$NUI/run/watchdog.last" "event=recovered"
}

t_log_rotates() {
  head -c 300000 /dev/zero | tr '\0' x > "$NUI/run/repeater.log"
  touch "$NUI/run/repeater.on"       # an orphan flag: reconcile logs its removal
  rep reconcile >/dev/null
  ok [ -f "$NUI/run/repeater.log.1" ]
  ok [ "$(stat -c %s "$NUI/run/repeater.log")" -lt 10000 ]
}

t_bad_input_rejected() {
  eq "$(printf 'short\n' | rep request join 0 wifi_backup HomeNet)" error:bad_network "password under 8 chars"
  eq "$(printf 'longenough\n' | rep request join 0 wifi_backup 012345678901234567890123456789012)" error:bad_network "SSID over 32 bytes"
  eq "$(rep request mode bogus)" error:bad_mode "bad mode"
  eq "$(rep request mode wifi)" error:no_network "Wi-Fi mode without a network"
}

t_failed_recovery_does_not_resume() {
  # S3: the terminal (recovery=failed) pass must not take the resume path, nor overwrite the failure.
  connect_home
  rm "$W/ui_ok"                                    # tethered, but the UI never answers: never "stock verified"
  rep stop >/dev/null
  ok [ -f "$NUI/run/repeater/recovery" ]
  rep reconcile >/dev/null; no session_up          # pending passes end without resuming
  rep reconcile >/dev/null; no session_up
  rep reconcile >/dev/null                         # third failed pass: recovery=failed
  no session_up
  ok [ ! -f "$NUI/run/repeater/recovery" ]
  has "$NUI/run/repeater/result" "recovery=failed"
  hasnt "$NUI/run/repeater/result" "resume_no_handoff"
  ok [ -f "$NUI/run/repeater/recovery.failed" ]
  eq "$(rep status | sed -n 's/^resume_blocked=//p')" recovery_failed "3605 resume_blocked"
  # the UI is back, but in this boot neither reconcile nor the watchdog resumes on their own
  touch "$W/ui_ok"
  rep reconcile >/dev/null; no session_up
  rep ensure --once; wait_idle; no session_up
  has "$NUI/run/repeater/result" "recovery=failed"
  # a reboot (new boot id) starts fresh: the saved mode resumes
  echo test-boot-2 > "$W/boot_id"
  rep reconcile >/dev/null
  ok session_up
  ok [ ! -f "$NUI/run/repeater/recovery.failed" ]
}

t_failed_recovery_user_action_allows_resume() {
  connect_home
  rm "$W/ui_ok"; rep stop >/dev/null
  rep reconcile >/dev/null; rep reconcile >/dev/null; rep reconcile >/dev/null
  ok [ -f "$NUI/run/repeater/recovery.failed" ]
  touch "$W/ui_ok"
  eq "$(rep request mode wifi_backup)" done "re-selecting the mode"
  ok [ ! -f "$NUI/run/repeater/recovery.failed" ]  # the user's request lifts the block ...
  rep reconcile >/dev/null
  ok session_up                                    # ... and the next pass resumes
}

t_pending_after_interrupted_transition_does_not_resume() {
  # S3: step 5 (interrupted transition) leaves recovery pending: no resume in that same pass
  connect_home
  rep stop >/dev/null; ok stock_up
  echo "step 4" > "$NUI/run/repeater/journal"      # as if a switch crashed after handing off the radio
  rm "$W/ui_ok"
  rep reconcile >/dev/null
  no session_up
  ok [ -f "$NUI/run/repeater/recovery" ]
  has "$NUI/run/repeater/result" "code=interrupted"
  has "$NUI/run/repeater/result" "recovery=pending"
  has "$NUI/run/repeater.log" "no resume in this pass"
  eq "$(rep status | sed -n 's/^resume_blocked=//p')" recovery_pending "3605 resume_blocked"
  rep ensure --once; no session_up                 # the watchdog leaves pending recovery to reconcile
  touch "$W/ui_ok"
  rep reconcile >/dev/null                         # verified: resume is allowed in that pass
  has "$NUI/run/repeater/result" "code=ok"
  ok session_up
}

t_r2c_unloads_driver_before_flag_even_if_rmmod_hangs() {
  connect_home
  touch "$W/rmmod_hang"
  B_R2C=4; export B_R2C                            # rmmod gets 1 s of the slice and uses all of it
  rep stop >/dev/null
  unset B_R2C
  ok [ ! -f "$NUI/run/repeater.on" ]
  has "$W/calls.log" "^rmmod wlan"
  # the driver is unloaded while the flag still holds the vendor guard back (observed on the MF800:
  # flag first lets the guard start the stock AP on our driver, and Android then sticks in ApEnabledState)
  has "$W/calls.log" "rmmod with the flag still present"
  ok stock_up                                      # the hung rmmod timed out, the flag went, the broadcast followed
}

t_stuck_stock_ap_is_restarted_through_netd() {
  # observed on the MF800: after our driver, Android stays in ApEnabledState with no hostapd; the
  # broadcast does nothing, so recovery restarts the AP through netd and re-bridges wlan0
  connect_home
  touch "$W/ap_stuck"
  rep stop >/dev/null
  has "$W/calls.log" "^ndc softap startap"
  has "$W/calls.log" "brctl addif br0 wlan0"
  ok stock_up
  eq "$(rep stock-check)" ok "stock verified after the netd restart"
}

t_step4_stops_an_orphaned_stock_ap_through_netd() {
  # after a netd restart Android no longer owns the stock hostapd, so on=true leaves it up
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  touch "$W/ap_orphan"
  eq "$(join HomeNet correct-horse wifi_backup)" switching "join answer"; wait_idle
  has "$W/calls.log" "^ndc softap stopap"
  ok [ "$(rep status | sed -n 's/^mode=//p')" = wifi_backup ]
}

t_guard_repair_timeout_fails_closed() {
  # S5: the repair itself times out: the FIRST incomplete pass fails closed (wlan1 down; #1-S5: within
  # the same ≤ 5 s bound as a repair), it reports, keeps retrying, and the first complete pass lifts it
  connect_home
  grep -v 'nui_rep_in$' "$W/ipt/filter/INPUT" > "$W/x"; mv "$W/x" "$W/ipt/filter/INPUT"
  grep -v 'nui_rep_in_m$' "$W/ipt/mangle/PREROUTING" > "$W/x"; mv "$W/x" "$W/ipt/mangle/PREROUTING"
  touch "$W/ipt_hang"
  RULES_TIMEOUT=1; export RULES_TIMEOUT
  no rep guard --once                              # incomplete pass 1: fail closed at once
  eq "$(cat "$NUI/run/guard.fails")" 1 "consecutive incomplete passes"
  ok [ -f "$W/net/wlan1/down" ]
  ok [ -f "$NUI/run/guard.failclosed" ]
  has "$NUI/run/guard.last" "event=failclosed"
  has "$NUI/run/repeater.log" "failing closed (wlan1 down=1"
  eq "$(rep status | sed -n 's/^guard_state=//p')" failclosed "3605 guard_state"
  hasnt "$W/iprules" "^89:"                        # 4G backup: no nui_nocell wanted, so no forwarding block
  no rep guard --once                              # still stuck: stays closed, keeps retrying
  ok [ -f "$W/net/wlan1/down" ]
  # while closed, no radio change and no ladder may bring wlan1 back
  eq "$(printf 'correct-horse\n' | rep request join 0 - HomeNet)" switching "join while closed"; wait_idle
  has "$NUI/run/repeater/result" "code=guard_failclosed step=1"
  ok [ -f "$W/net/wlan1/down" ]                    # nothing touched: the session waits, still closed
  ok [ -f "$NUI/run/repeater.on" ]
  rm "$W/ipt_hang"
  unset RULES_TIMEOUT
  rep guard --once                                 # first complete pass: repaired and lifted
  ok chain_hooked filter nui_rep_in INPUT
  ok chain_hooked mangle nui_rep_in_m PREROUTING
  ok [ ! -f "$NUI/run/guard.failclosed" ]
  ok [ ! -f "$NUI/run/guard.fails" ]
  has "$NUI/run/guard.last" "event=failclosed_lifted"
  ok [ ! -f "$W/net/wlan1/down" ]                  # wlan1 is back up (wpa_supplicant reconnects by itself)
  eq "$(rep status | sed -n 's/^guard_state=//p')" ok "3605 guard_state after the lift"
}

t_guard_failclosed_blocks_hotspot_forwarding_in_wifi_only() {
  # Wi-Fi only, stock hotspot (no session): nui_nocell can't be repaired -> forwarding from br0 stops
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(join HomeNet correct-horse wifi)" switching "join answer"; wait_idle
  rep stop >/dev/null; ok stock_up
  ok chain_hooked filter nui_nocell FORWARD
  grep -v 'nui_nocell$' "$W/ipt/filter/FORWARD" > "$W/x"; mv "$W/x" "$W/ipt/filter/FORWARD"
  touch "$W/ipt_hang"
  RULES_TIMEOUT=1 GUARD_FAILS=1; export RULES_TIMEOUT GUARD_FAILS
  no rep guard --once
  has "$W/iprules" "^89:.*iif br0 unreachable"
  has "$NUI/run/guard.failclosed" "br0_unreachable=1"
  rm "$W/ipt_hang"; unset RULES_TIMEOUT GUARD_FAILS
  rep guard --once
  ok chain_hooked filter nui_nocell FORWARD
  hasnt "$W/iprules" "^89:"
}

t_rollback_check_without_ui() {
  # S10: the new vendor app never starts Jetty. Installing needs "stock verified"; rolling back must not.
  "$S/_spawn" guard "sh repeater-guard-loop" > "$NUI/run/guard.pid"   # the rule guard keeps running ...
  "$S/_spawn" httpd "busybox httpd -p 192.168.100.1:8088" >/dev/null  # ... and so does the sidecar
  rm "$W/ui_ok"
  eq "$(rep handoff-check)" "stock hotspot not verified" "install precondition needs the UI"
  eq "$(rep handoff-check --rollback)" ok "rollback precondition doesn't"
  eq "$(rep stock-check)" "Jetty not answering on 192.168.100.1" "stock-check says what is missing"
  no rep stock-check >/dev/null
  touch "$W/ui_ok"
  eq "$(rep stock-check)" ok "stock verified after the restore"
}

t_rollback_check_refused_while_radio_is_ours() {
  connect_home
  eq "$(rep handoff-check --rollback)" "flag present" "a running session"
  tok=$(rep hold); rep stop --token "$tok" >/dev/null
  eq "$(rep handoff-check --rollback)" ok "after the installer's stop"
  "$S/_spawn" wpa_supplicant "wpa_supplicant -i wlan1" > "$NUI/run/repeater/wpa.pid"
  eq "$(rep handoff-check --rollback)" "our wpa_supplicant running" "our wpa_supplicant"
  kill_one=$(cat "$NUI/run/repeater/wpa.pid"); mv "$W/proc/$kill_one" "$W/dead/$kill_one"
  "$S/_spawn" udhcpc "udhcpc -i wlan1" > "$NUI/run/repeater/udhcpc.pid"
  eq "$(rep handoff-check --rollback)" "our udhcpc running" "our udhcpc"
  kill_one=$(cat "$NUI/run/repeater/udhcpc.pid"); mv "$W/proc/$kill_one" "$W/dead/$kill_one"
  "$S/_spawn" ensure "/system/bin/sh /data/local/nui/bin/repeater.sh ensure" > "$NUI/run/ensure.pid"
  ENSURE_WAIT=1; export ENSURE_WAIT
  eq "$(rep handoff-check --rollback)" "watchdog loop running" "the watchdog loop"
  unset ENSURE_WAIT
}

t_ap_unstick_leaves_a_working_stock_ap_alone() {
  # S1: the stock AP is up and tethered, only the UI is down: recovery must not kill netd's hostapd
  connect_home
  rm "$W/ui_ok"
  rep stop >/dev/null
  ok stock_up
  hasnt "$W/calls.log" "^ndc softap startap"
  sp=$(for p in $(running_procs hostapd); do grep -q nui-hostapd "$W/proc/$p/cmdline" || echo "$p"; done)
  ok [ -n "$sp" ]                                  # netd's hostapd is still the one running ...
  hasnt "$W/calls.log" "^kill $sp"                 # ... never killed
  ok [ -f "$NUI/run/repeater/recovery" ]           # the missing UI is still reported (recovery=pending)
}

t_stop_rollback_without_ui() {
  # S1: stop --rollback (install.sh, before restoring the vendor app) counts a tether without the UI as done
  connect_home
  rm "$W/ui_ok"
  rep stop --rollback >/dev/null
  ok stock_up
  ok [ ! -f "$NUI/run/repeater/recovery" ]
  has "$NUI/run/repeater/result" "code=stopped recovery=tethered"
  eq "$(rep handoff-check --rollback)" ok "rollback precondition"
}

supervise() { # one pass of heal.sh's supervision, with the guard and the watchdog loop already alive
  "$S/_spawn" guard "sh -c repeater-guard-loop" > "$NUI/run/guard.pid"
  "$S/_spawn" ensure "/system/bin/sh /data/local/nui/bin/repeater.sh ensure" > "$NUI/run/ensure.pid"
  "$REAL_BB" sh "$T_ROOT/nui-api/bin/repeater-supervise.sh" "$@"
}
t_supervisor_reconciles_a_dead_transaction() {
  # S3: a transaction killed after step 4 leaves a non-empty journal; ensure leaves that to reconcile,
  # which the supervisor used to start only at boot or for recovery/commit: hotspot down until a reboot
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  REPEATER_CRASH_AT=after5; export REPEATER_CRASH_AT
  eq "$(join HomeNet correct-horse wifi_backup)" switching "join answer"; wait_idle
  unset REPEATER_CRASH_AT
  ok [ -s "$NUI/run/repeater/journal" ]
  ok [ -f "$NUI/run/repeater.on" ]
  no stock_up
  rep ensure --once; no stock_up                   # the watchdog leaves it alone
  supervise                                        # a 60 s pass, not the boot one
  n=0; while [ ! -f "$NUI/run/reconcile.pid" ] && [ $n -lt 50 ]; do sleep 0.1; n=$((n+1)); done
  ok [ -f "$NUI/run/reconcile.pid" ]
  sleep 0.5; wait_idle
  ok stock_up
  ok [ ! -s "$NUI/run/repeater/journal" ]
  has "$NUI/run/repeater/result" "code=interrupted"
}

t_supervisor_leaves_a_live_transaction_alone() {
  echo "step 4" > "$NUI/run/repeater/journal"
  ( flock 9; sleep 3 ) 9>"$NUI/run/repeater.lock" &   # a live holder: a transaction in flight
  sleep 0.3
  supervise
  sleep 0.5
  ok [ ! -f "$NUI/run/reconcile.pid" ]
  ok [ -s "$NUI/run/repeater/journal" ]
  wait
}

t_join_while_a_commit_waits_is_refused() {
  # S4: after the commit point, a join for the same SSID with another password used to rewrite
  # candidate.conf, and reconcile then merged that one instead of the profile that was committed
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  REPEATER_CRASH_AT=commit_after; export REPEATER_CRASH_AT
  eq "$(join HomeNet correct-horse wifi_backup)" switching "join answer"; wait_idle
  unset REPEATER_CRASH_AT
  ok [ -f "$NUI/run/repeater/commit" ]
  has "$NUI/run/repeater/commit" "^candidate=$NUI/run/repeater/commit.conf$"
  want=$(grep 'psk=' "$NUI/run/repeater/commit.conf")
  eq "$(stat -c %a "$NUI/run/repeater/commit.conf")" 600 "snapshot mode"
  eq "$(join HomeNet other-horse1 wifi_backup)" busy "a join while the commit waits for reconcile"
  eq "$(grep 'psk=' "$NUI/wifi/candidate.conf")" "$want" "the refused join left the candidate alone"
  eq "$(rep request mode 4g)" busy "3604 while the commit waits"
  eq "$(rep request forget HomeNet)" busy "3603 while the commit waits"
  sed -i 's/psk=.*/psk=0000000000000000000000000000000000000000000000000000000000000000/' "$NUI/wifi/candidate.conf"
  rep reconcile >/dev/null                         # rolls forward from its own snapshot
  eq "$(grep 'psk=' "$NUI/wifi/wpa_supplicant.conf")" "$want" "the committed profile is the one saved"
  ok [ ! -f "$NUI/run/repeater/commit.conf" ]
  ok [ ! -f "$NUI/run/repeater/commit" ]
  eq "$(rep request mode wifi_backup)" done "requests are accepted again"
}

t_request_refused_while_journal_is_not_empty() {
  echo "step 4" > "$NUI/run/repeater/journal"      # a transaction died mid-way: reconcile's job first
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(join HomeNet correct-horse wifi_backup)" busy "3602 with a non-empty journal"
  ok [ ! -f "$NUI/wifi/candidate.conf" ]
  ok [ ! -f "$NUI/run/repeater/mode.pending" ]
}

drop_boundary_hooks() {
  grep -v 'nui_rep_in$' "$W/ipt/filter/INPUT" > "$W/x"; mv "$W/x" "$W/ipt/filter/INPUT"
  grep -v 'nui_rep_in_m$' "$W/ipt/mangle/PREROUTING" > "$W/x"; mv "$W/x" "$W/ipt/mangle/PREROUTING"
}
t_guard_failclose_needs_wlan1_really_down() {
  # S5: failing closed used to report wlan1_down=1 whether or not "ip link set wlan1 down" took
  connect_home
  drop_boundary_hooks; touch "$W/ipt_hang" "$W/iplink_fail"
  RULES_TIMEOUT=1 GUARD_FAILS=1; export RULES_TIMEOUT GUARD_FAILS
  no rep guard --once
  ok [ ! -f "$W/net/wlan1/down" ]
  has "$NUI/run/guard.failclosed" "wlan1_down=0 .*complete=0"
  eq "$(rep status | sed -n 's/^guard_state=//p')" degraded "3605 guard_state while wlan1 won't go down"
  has "$NUI/run/guard.last" "event=failclose_incomplete"
  has "$NUI/run/repeater.log" "wlan1 is still up (retrying)"
  rm "$W/iplink_fail"
  no rep guard --once                              # the next pass retries, and this time it takes
  ok [ -f "$W/net/wlan1/down" ]
  has "$NUI/run/guard.failclosed" "wlan1_down=1 .*complete=1"
  eq "$(rep status | sed -n 's/^guard_state=//p')" failclosed "3605 guard_state once wlan1 is down"
  rm "$W/ipt_hang"; unset RULES_TIMEOUT GUARD_FAILS
  rep guard --once
  ok [ ! -f "$NUI/run/guard.failclosed" ]
  ok [ ! -f "$W/net/wlan1/down" ]
}

t_guard_failclose_needs_rule_89() {
  add_ap HomeNet correct-horse "192.168.1.50 255.255.255.0 192.168.1.1 192.168.1.1"
  eq "$(join HomeNet correct-horse wifi)" switching "join answer"; wait_idle
  rep stop >/dev/null
  grep -v 'nui_nocell$' "$W/ipt/filter/FORWARD" > "$W/x"; mv "$W/x" "$W/ipt/filter/FORWARD"
  touch "$W/ipt_hang" "$W/iprule_fail"
  RULES_TIMEOUT=1 GUARD_FAILS=1; export RULES_TIMEOUT GUARD_FAILS
  no rep guard --once
  hasnt "$W/iprules" "^89:"
  has "$NUI/run/guard.failclosed" "br0_unreachable=0 complete=0"
  eq "$(rep status | sed -n 's/^guard_state=//p')" degraded "3605 guard_state without rule 89"
  rm "$W/iprule_fail"
  no rep guard --once
  has "$W/iprules" "^89:"
  eq "$(rep status | sed -n 's/^guard_state=//p')" failclosed "3605 guard_state with rule 89"
  unset RULES_TIMEOUT GUARD_FAILS
}

t_guard_route_and_rule_repairs_must_verify() {
  # S5: a re-added route or ip rule is reported "repaired" only once it verifies. But a repair that
  # can't verify is connectivity, not security: it must not fail the guard closed. On the MF800 that
  # took wlan1 down, which made the routes impossible to add, so the guard never lifted and the
  # watchdog fell back to 4G every few minutes (2027-01-01).
  connect_home
  grep -v '^default via' "$W/routes100" > "$W/x"; mv "$W/x" "$W/routes100"
  touch "$W/route_fail"
  rep guard --once                                 # pass still complete: routes are not security
  ok [ ! -f "$NUI/run/guard.fails" ]
  ok [ ! -f "$NUI/run/guard.failclosed" ]
  ok [ ! -f "$W/net/wlan1/down" ]                  # wlan1 stays up, so the route can come back
  hasnt "$NUI/run/repeater.log" "re-added table-100 route"
  has "$NUI/run/repeater.log" "re-adding table-100 route default via did not verify"
  rm "$W/route_fail"
  rep guard --once
  has "$W/routes100" "default via 192.168.1.1 dev wlan1"
  sed -i '/^90:/d' "$W/iprules"; touch "$W/iprule_fail"
  rep guard --once
  ok [ ! -f "$NUI/run/guard.failclosed" ]
  hasnt "$NUI/run/guard.last" "chain=iprule90"     # never reported as repaired
  has "$NUI/run/repeater.log" "re-adding ip rule 90 did not verify"
  rm "$W/iprule_fail"
  rep guard --once
  has "$W/iprules" "^90:"
  has "$NUI/run/repeater.log" "guard: re-added ip rule 90"
}

t_renewal_with_new_dns_only_rebuilds_dns() {
  # S6: a renewal that changes only the DNS servers used to keep dnsmasq, dns.cur and the "to" rules on
  # the old ones
  connect_home
  ip=192.168.1.50 subnet=255.255.255.0 router=192.168.1.1 dns=192.168.1.1 "$REAL_BB" sh "$REPEATER" dhcp-event renew
  ok [ ! -f "$NUI/run/repeater/lease.pending" ]    # an unchanged renewal is nothing to do
  ip=192.168.1.50 subnet=255.255.255.0 router=192.168.1.1 dns="192.168.1.53 9.9.9.9" "$REAL_BB" sh "$REPEATER" dhcp-event renew
  ok [ -f "$NUI/run/repeater/lease.pending" ]
  : > "$W/calls.log"
  rep ensure --once; wait_idle
  has "$NUI/run/repeater/result" "code=lease_renewed"
  has "$W/calls.log" "^ndc tether dns set 192.168.1.53 9.9.9.9$"
  has "$W/iprules" "^92:.*to 192.168.1.53 lookup 100"
  has "$W/iprules" "^93:.*to 9.9.9.9 lookup 100"
  hasnt "$W/iprules" "to 192.168.1.1 lookup"
  eq "$(st dns.cur)" "192.168.1.53 9.9.9.9" "dns.cur"
  hasnt "$W/calls.log" "addr flush dev wlan1"      # same address: wlan1 isn't re-addressed
  ok session_up
}

t_renewal_with_new_address_rebuilds_rule_90() {
  # On the MF800 the uplink address changed (.148 -> .165) and ip rule 90 kept "from <old address>":
  # rules were checked by pref only
  connect_home
  ip=192.168.1.77 subnet=255.255.255.0 router=192.168.1.1 dns=192.168.1.1 "$REAL_BB" sh "$REPEATER" dhcp-event renew
  ok [ -f "$NUI/run/repeater/lease.pending" ]
  rep ensure --once; wait_idle
  has "$NUI/run/repeater/result" "code=lease_renewed"
  has "$W/iprules" "^90:.*from 192.168.1.77 lookup 100"
  hasnt "$W/iprules" "from 192.168.1.50"
  eq "$(grep -c '^90:' "$W/iprules")" 1 "rules at pref 90"
  eq "$(cat "$W/addr/wlan1")" 192.168.1.77/24 "wlan1 re-addressed"
}

t_stale_ip_rule_selector_is_replaced() {
  connect_home
  # the guard: a rule at pref 90 with another address is not "present"
  sed -i 's/^90:.*/90:\tfrom 192.168.1.99 lookup 100/' "$W/iprules"
  rep guard --once
  has "$W/iprules" "^90:.*from 192.168.1.50 lookup 100"
  hasnt "$W/iprules" "192.168.1.99"
  eq "$(grep -c '^90:' "$W/iprules")" 1 "rules at pref 90"
  has "$NUI/run/repeater.log" "guard: re-added ip rule 90 (from 192.168.1.50 lookup 100)"
  # ip's own spelling ("from all" for rules without a source) counts as present: no repair loop
  sed -i 's/^91:.*/91:\tfrom all iif br0 lookup 100/; s/^92:.*/92:\tfrom all to 192.168.1.1 lookup 100/' "$W/iprules"
  : > "$NUI/run/repeater.log"
  rep guard --once
  hasnt "$NUI/run/repeater.log" "re-added ip rule"
  # "rules add" replaces a rule whose pref exists with another selector (a lease rewritten under it)
  echo "192.168.1.88 24 192.168.1.0/24 192.168.1.1 192.168.1.1" > "$NUI/run/repeater/lease"
  RULES_TIMEOUT=5 "$REAL_BB" sh "$REPEATER" __rules add session
  has "$W/iprules" "^90:.*from 192.168.1.88 lookup 100"
  eq "$(grep -c '^90:' "$W/iprules")" 1 "rules at pref 90 after rules add"
}

t_dhcp_rebind_with_the_same_lease_keeps_table_100() {
  # On the MF800 the guard re-added table 100's subnet and default routes every 2 h: udhcpc started
  # over (deconfig, then bound) with the same lease, and "bound" flushed and re-added wlan1's address,
  # which drops every route through wlan1
  connect_home
  cp "$W/routes100" "$W/routes100.before"; : > "$W/calls.log"
  ip=192.168.1.50 subnet=255.255.255.0 router=192.168.1.1 dns=192.168.1.1 "$REAL_BB" sh "$REPEATER" dhcp-event deconfig
  ip=192.168.1.50 subnet=255.255.255.0 router=192.168.1.1 dns=192.168.1.1 "$REAL_BB" sh "$REPEATER" dhcp-event bound
  ip=192.168.1.50 subnet=255.255.255.0 router=192.168.1.1 dns=192.168.1.1 "$REAL_BB" sh "$REPEATER" dhcp-event renew
  ok [ ! -f "$NUI/run/repeater/lease.pending" ]
  hasnt "$W/calls.log" "addr flush dev wlan1$"
  ok cmp -s "$W/routes100" "$W/routes100.before"
  eq "$(cat "$W/addr/wlan1")" 192.168.1.50/24 "wlan1 address"
  : > "$NUI/run/repeater.log"
  rep guard --once
  hasnt "$NUI/run/repeater.log" "guard: re-added table-100 route"
  # a lost address is put back without a flush
  rm "$W/addr/wlan1"
  ip=192.168.1.50 subnet=255.255.255.0 router=192.168.1.1 dns=192.168.1.1 "$REAL_BB" sh "$REPEATER" dhcp-event bound
  eq "$(cat "$W/addr/wlan1")" 192.168.1.50/24 "wlan1 address back"
  # "bound" with a different lease goes through the renewal transaction, like a changed renewal
  ip=192.168.1.66 subnet=255.255.255.0 router=192.168.1.1 dns=192.168.1.1 "$REAL_BB" sh "$REPEATER" dhcp-event bound
  ok [ -f "$NUI/run/repeater/lease.pending" ]
  eq "$(cat "$W/addr/wlan1")" 192.168.1.50/24 "not applied by the event"
  rep ensure --once; wait_idle
  has "$NUI/run/repeater/result" "code=lease_renewed"
  has "$W/iprules" "^90:.*from 192.168.1.66 lookup 100"
  has "$W/routes100" "^192.168.1.0/24 dev wlan1$"
  has "$W/routes100" "^default via 192.168.1.1 dev wlan1$"
  eq "$(cat "$W/addr/wlan1")" 192.168.1.66/24 "wlan1 re-addressed by the renewal"
}

t_verified_recovery_keeps_unfinished_cleanup() {
  # S8: r3 dropped its todo list once stock verified, so a failed LAN move back (R2b) was never retried
  add_ap Clash clash-horse1 "192.168.100.77 255.255.255.0 192.168.100.254 192.168.100.254"
  eq "$(join Clash clash-horse1 wifi_backup)" switching "join answer"; wait_idle
  eq "$(st lan)" 192.168.101 "LAN moved"
  touch "$W/addr_add_fail"                         # br0 won't take 192.168.100.1 back
  rep stop >/dev/null
  ok stock_up
  has "$NUI/run/repeater/recovery" "^recovery=cleanup$"
  has "$NUI/run/repeater/recovery" "^todo=.*r2b"
  eq "$(rep status | sed -n 's/^recovery=//p')" verified "3605 recovery"
  eq "$(rep status | sed -n 's/^cleanup=//p')" r2b "3605 cleanup"
  eq "$(rep status | sed -n 's/^resume_blocked=//p')" cleanup_pending "3605 resume_blocked"
  rep reconcile >/dev/null                         # still failing: kept, no resume
  ok [ -f "$NUI/run/repeater/recovery" ]
  no session_up
  rm "$W/addr_add_fail"
  rep reconcile >/dev/null                         # the next pass finishes the move back
  ok [ ! -f "$NUI/run/repeater/recovery" ]
  has "$NUI/run/repeater.log" "LAN moved 192.168.101 -> 192.168.100"
  hasnt "$NUI/run/repeater/result" "code=interrupted"   # its journal lines aren't an interrupted transition
}

t_r3_is_bounded_by_its_budget() {
  # S8: ap_unstick's ndc call and every poll used to run unbounded inside R3 and reconcile's verification
  connect_home
  touch "$W/ap_stuck" "$W/ndc_hang"
  t0=$(date +%s); rep stop >/dev/null; t1=$(date +%s)
  ok [ $((t1 - t0)) -lt 15 ]                       # B_R3=3 here; the hung ndc would take 30 s
  ok [ -f "$NUI/run/repeater/recovery" ]           # not verified in time: pending, for reconcile
  t0=$(date +%s); rep reconcile >/dev/null; t1=$(date +%s)
  ok [ $((t1 - t0)) -lt 20 ]
  rm "$W/ndc_hang"
}

for t in t_success t_hotspot_ssid_unsafe_for_a_config_line_uses_hex t_fail_step7_from_stock t_active_to_active_restores_prev t_step4p_gets_its_own_deadline t_crash_before_commit_rolls_back \
         t_crash_after_commit_rolls_forward t_crash_mid_rollforward_is_idempotent t_wifi_only_block_before_switching \
         t_wifi_only_refused_without_xt_owner t_failed_4g_to_wifi_only_removes_block t_failed_switch_in_wifi_only_keeps_block \
         t_guard_repairs_and_respects_want t_renewal_no_free_subnet_stops t_renewal_with_free_subnet_moves_lan \
         t_hold_refuses_manual_actions t_stale_hold_is_ignored t_resume_from_saved_mode_without_flag t_no_resume_in_4g_mode \
         t_reconcile_removes_orphan_flag t_reset_button_returns_to_stock t_recovery_pending_then_verified \
         t_recovery_fails_after_three_passes t_hotspot_security_refused t_busy_while_switching \
         t_watchdog_backup_falls_back_after_three_ladders t_watchdog_backup_falls_back_when_the_uplink_cannot_restart t_watchdog_wifi_only_never_falls_back t_forget_in_use_returns_to_4g \
         t_mkprofile_never_stores_plain_password t_scan_parses_and_marks_security t_handoff_check t_reset_during_transaction_runs_reset_guard \
         t_ladder_refreshes_routes_and_dns t_log_rotates t_bad_input_rejected \
         t_failed_recovery_does_not_resume t_failed_recovery_user_action_allows_resume \
         t_pending_after_interrupted_transition_does_not_resume t_r2c_unloads_driver_before_flag_even_if_rmmod_hangs \
         t_stuck_stock_ap_is_restarted_through_netd t_step4_stops_an_orphaned_stock_ap_through_netd t_guard_repair_timeout_fails_closed t_guard_failclosed_blocks_hotspot_forwarding_in_wifi_only \
         t_rollback_check_without_ui t_rollback_check_refused_while_radio_is_ours \
         t_ap_unstick_leaves_a_working_stock_ap_alone t_stop_rollback_without_ui \
         t_supervisor_reconciles_a_dead_transaction t_supervisor_leaves_a_live_transaction_alone \
         t_join_while_a_commit_waits_is_refused t_request_refused_while_journal_is_not_empty \
         t_guard_failclose_needs_wlan1_really_down t_guard_failclose_needs_rule_89 t_guard_route_and_rule_repairs_must_verify \
         t_renewal_with_new_dns_only_rebuilds_dns t_renewal_with_new_address_rebuilds_rule_90 t_stale_ip_rule_selector_is_replaced t_dhcp_rebind_with_the_same_lease_keeps_table_100 t_verified_recovery_keeps_unfinished_cleanup t_r3_is_bounded_by_its_budget; do
  case "$t" in *"$ONLY"*) t_run "${t#t_}" "$t" ;; esac
done
echo
echo "repeater.sh: $TPASS passed, $TFAIL failed  (fake device worlds kept in $T_RUNDIR)"
[ "$TFAIL" = 0 ]
