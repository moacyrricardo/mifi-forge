#!/system/bin/sh
# Wi-Fi repeater (Wi-Fi uplink) for the MF800, spec 001 §3. Runs as root.
#
#   repeater.sh start [--token T]          join the committed network (transaction, see below)
#   repeater.sh stop [--token T] [--rollback]  back to the stock hotspot (mode and nui_nocell are kept);
#                                          --rollback (install.sh, before restoring the vendor app): a tether
#                                          without the UI counts as done, and no recovery file is written for it
#   repeater.sh ensure [--once]            watchdog: 5 s probe loop, recovery ladder, renewal, back-off
#   repeater.sh status                     key=value lines for the sidecar (funcNo 3605)
#   repeater.sh reconcile                  repair any interrupted state (boot, crash, reset button)
#   repeater.sh resume --token T           end an upgrade hold, then run all of reconcile (resume path)
#   repeater.sh hold                       take the radio lock (up to 410 s), write an upgrade hold, print its token
#   repeater.sh guard [--once]             rule guard: keep every chain in run/rules.want present (every 2 s)
#   repeater.sh request join <hidden> <mode|-> <ssid>   (password on stdin)   sidecar 3602
#   repeater.sh request mode <4g|wifi|wifi_backup>                            sidecar 3604
#   repeater.sh request forget <ssid>                                         sidecar 3603
#   repeater.sh block-sync                 make nui_nocell match the committed mode (heal.sh's first pass)
#   repeater.sh handoff-check [--rollback] exit 0 only when the radio is exclusively the vendor's and (without
#                                          --rollback) stock is verified (install.sh, before a package change)
#   repeater.sh stock-check                "ok", or which part of "stock verified" is missing
#   repeater.sh scan                       nearby networks (3601): "ssidhex<TAB>dBm<TAB>MHz<TAB>security" per line,
#                                          or "unavailable" while the repeater is off (the stock AP-mode driver can't scan)
#
# `request` prints exactly one word: switching | done | busy | busy_upgrade | error:<code>, and on
# "switching" continues in the background holding the radio lock (inherited fd 9). The continuation is
# double-forked so that neither the CGI nor this shell waits for it.
#
# Every device tool is reached through a variable (IPTABLES, IP, IW, ...) and every busybox applet
# through "$BB", so tests/repeater_test.sh can run this script on a PC against stubs. Secrets: no
# password, PSK or wpa_passphrase output is ever logged or echoed; wpa_supplicant/hostapd run
# without -d. SSIDs travel as hex.
set -f
umask 077

NUI=${NUI:-/data/local/nui}
BB=${BB:-/system/bin/busybox}
SH_CMD=${SH_CMD:-/system/bin/sh}
SELF=${SELF:-$NUI/bin/repeater.sh}
RUN=$NUI/run
ST=$RUN/repeater
WIFI=$NUI/wifi
FLAG=$RUN/repeater.on
LOCK=$RUN/repeater.lock
RLOCK=$RUN/rules.lock
WANT=$RUN/rules.want
GFC=$RUN/guard.failclosed
LOG=${REPEATER_LOG:-$RUN/repeater.log}
SAVED=$WIFI/wpa_supplicant.conf
CAND=$WIFI/candidate.conf
MIFICONFIG=${MIFICONFIG:-/data/mificonfig.json}
WIFIDIR=${WIFIDIR:-/data/misc/wifi}
MODULES=${MODULES:-/proc/modules}
CON_MODE=${CON_MODE:-/sys/module/wlan/parameters/con_mode}
SYSNET=${SYSNET:-/sys/class/net}
PROCFS=${PROCFS:-/proc}
UPTIME=${UPTIME:-/proc/uptime}
BOOTID=${BOOTID:-/proc/sys/kernel/random/boot_id}
ARP=${ARP:-/proc/net/arp}
WLAN_KO=${WLAN_KO:-/system/lib/modules/wlan.ko}
DHCP_SCRIPT=${DHCP_SCRIPT:-$NUI/bin/repeater-dhcp.sh}
SIDECAR=${SIDECAR:-$NUI/bin/sidecar-bind.sh}
PROBE_HOST=${PROBE_HOST:-connectivitycheck.gstatic.com}
DNSMASQ_UID_DEFAULT=${DNSMASQ_UID_DEFAULT:-9999}   # "nobody" in dumps/ps.txt; detected live when possible

IPTABLES=${IPTABLES:-/system/bin/iptables}
IP=${IP:-/system/bin/ip}
NDC=${NDC:-/system/bin/ndc}
AM=${AM:-/system/bin/am}
INSMOD=${INSMOD:-/system/bin/insmod}
RMMOD=${RMMOD:-/system/bin/rmmod}
HOSTAPD=${HOSTAPD:-/system/bin/hostapd}
HOSTAPD_CLI=${HOSTAPD_CLI:-/system/bin/hostapd_cli}
DUMPSYS=${DUMPSYS:-/system/bin/dumpsys}
IW=${IW:-$NUI/bin/iw}
WPA_SUPPLICANT=${WPA_SUPPLICANT:-$NUI/bin/wpa_supplicant}
WPA_CLI=${WPA_CLI:-$NUI/bin/wpa_cli}
WPA_PASSPHRASE=${WPA_PASSPHRASE:-$NUI/bin/wpa_passphrase}
WPA_CTRL=$RUN/wpa

# Deadlines (s). Overridable for tests only; the spec values are the defaults.
POLL=${POLL:-1}
DL_LOCK=${DL_LOCK:-10}
DL_2=${DL_2:-5}; DL_3=${DL_3:-5}; DL_4=${DL_4:-20}; DL_5=${DL_5:-15}; DL_6=${DL_6:-10}; DL_4P=${DL_4P:-15}
DL_7=${DL_7:-30}; DL_8=${DL_8:-20}; DL_9=${DL_9:-30}; DL_10=${DL_10:-20}; DL_11=${DL_11:-10}; DL_12=${DL_12:-15}
B_FWD_STOCK=${B_FWD_STOCK:-185}; B_FWD_OWN=${B_FWD_OWN:-155}
B_R1=${B_R1:-155}; B_R1_TEAR=${B_R1_TEAR:-30}
B_R2A=${B_R2A:-15}; B_R2B=${B_R2B:-30}; B_R2C=${B_R2C:-15}; B_R3=${B_R3:-30}
V_ONCE=${V_ONCE:-8}                # one bounded "stock verified" check (two wget -T 3, plus ndc and ip)
RULES_TIMEOUT=${RULES_TIMEOUT:-1}
GUARD_PERIOD=${GUARD_PERIOD:-2}
GUARD_FAILS=${GUARD_FAILS:-1}      # incomplete guard passes in a row before failing closed: the first one (≤ 5 s bound)
HOLD_WAIT=${HOLD_WAIT:-410}
HOLD_MAX=${HOLD_MAX:-1800}
HANDOFF_WAIT=${HANDOFF_WAIT:-60}
ENSURE_WAIT=${ENSURE_WAIT:-10}     # handoff-check: how long the watchdog loop gets to exit (it does under a hold)
PROBE_EVERY=${PROBE_EVERY:-5}
PROBE_MISSES=${PROBE_MISSES:-6}
DL_LADDER1=${DL_LADDER1:-30}; DL_LADDER2=${DL_LADDER2:-60}
BACKOFF=${BACKOFF:-"120 300 600 1800"}
LAN_DEFAULT=192.168.100

# ---------------------------------------------------------------- helpers
bb() { "$BB" "$@"; }
# Android 4.4's /system/bin/sh (mksh) has no printf builtin and /system/bin has no printf either
# (observed on the device, 2026-12-24): route every printf through busybox.
printf() { "$BB" printf "$@"; }
now() { bb awk '{print int($1)}' "$UPTIME"; }
LOG_MAX=${LOG_MAX:-262144}
log() {
  [ -d "$RUN" ] || return 0
  [ "$(bb stat -c %s "$LOG" 2>/dev/null || echo 0)" -gt "$LOG_MAX" ] && bb mv -f "$LOG" "$LOG.1" 2>/dev/null
  printf '%s repeater[%s]: %s\n' "$(bb date '+%F %T')" "$$" "$*" >> "$LOG" 2>/dev/null
}
rd() { bb cat "$1" 2>/dev/null; }
# wr <file> <content...>: root-only, atomic (temporary file, then rename)
wr() { f=$1; shift; printf '%s\n' "$@" > "$f.tmp" && bb chmod 600 "$f.tmp" && bb mv -f "$f.tmp" "$f"; }
del() { bb rm -f "$@"; }
crash_point() { [ "${REPEATER_CRASH_AT:-}" = "$1" ] && { log "test crash at $1"; exit 137; }; return 0; }
setup_dirs() {
  bb mkdir -p "$ST" "$WIFI" "$WPA_CTRL"
  bb chmod 755 "$NUI" "$RUN" 2>/dev/null; bb chmod 700 "$ST" "$WIFI" "$WPA_CTRL" 2>/dev/null
}
mode() { m=$(rd "$ST/mode"); case "$m" in wifi|wifi_backup) echo "$m" ;; *) echo 4g ;; esac; }
lan() { l=$(rd "$ST/lan"); case "$l" in 192.168.1[0-9][0-9]) echo "$l" ;; *) echo "$LAN_DEFAULT" ;; esac; }
proc_alive() { [ -n "$1" ] && [ -d "$PROCFS/$1" ]; }
pid_of_file() { p=$(rd "$1"); proc_alive "$p" && echo "$p"; }
killpidfile() { p=$(pid_of_file "$1") && bb kill "${2:-TERM}" "$p" 2>/dev/null; del "$1"; return 0; }
cmdline() { bb tr '\0' ' ' < "$PROCFS/$1/cmdline" 2>/dev/null; }
# result <code> [k=v ...]: the outcome of the last transition (read by 3605, kept across reconnects)
result() { wr "$ST/result" "code=$* at=$(bb date +%s)"; log "result: $*"; }
fail_code() { wr "$ST/fail" "$1"; log "step failed: $1"; return 1; }
hexof() { printf '%s' "$1" | bb od -An -tx1 | bb tr -d ' \n'; }

# hold: valid when present, from this boot, and younger than HOLD_MAX
hold_token() {
  [ -f "$ST/hold" ] || return 1
  set -- $(rd "$ST/hold")
  if [ "$3" != "$(rd "$BOOTID")" ] || [ $(( $(now) - ${2:-0} )) -gt "$HOLD_MAX" ] || [ $(( $(now) - ${2:-0} )) -lt 0 ]; then
    log "upgrade hold ignored (older than $HOLD_MAX s or from an earlier boot)"; return 1
  fi
  echo "$1"
}
# held_against <token>: true (and prints busy_upgrade) when a valid hold exists and the token isn't its own
held_against() { t=$(hold_token) || return 1; [ -n "$1" ] && [ "$1" = "$t" ] && return 1; return 0; }

# ---------------------------------------------------------------- live radio state
stock_driver() { bb grep -q '^wlan ' "$MODULES" 2>/dev/null && [ "$(rd "$CON_MODE")" = 1 ]; }
client_driver() { bb grep -q '^wlan ' "$MODULES" 2>/dev/null && [ "$(rd "$CON_MODE")" = 0 ]; }
# The driver sets con_mode to 1 as soon as wlan0 is retyped to AP (step 6, observed on the MF800), so
# con_mode can't tell a running session from the stock AP. wlan1 can: the stock AP-mode driver refuses
# a second interface, so the driver loaded plus wlan1 present means our layout.
our_radio() { driver_loaded && has_if wlan1; }
driver_loaded() { bb grep -q '^wlan ' "$MODULES" 2>/dev/null; }
has_if() { [ -d "$SYSNET/$1" ]; }
netd_hostapd() { for p in $(bb pidof hostapd 2>/dev/null); do cmdline "$p" | bb grep -q nui-hostapd || return 0; done; return 1; }
# Our hostapd drops to the wifi user (UID 1010), so it can't write a pid file into our root-only
# run/repeater/ (observed on the MF800: the pid file never appeared, so ap_up never passed and
# recovery never killed it, leaving an orphan that held wlan0). It is found by its config path instead.
our_hostapd_pids() { for p in $(bb pidof hostapd 2>/dev/null); do cmdline "$p" | bb grep -q nui-hostapd.conf && echo "$p"; done; }
our_hostapd() { [ -n "$(our_hostapd_pids)" ]; }
our_wpa() { pid_of_file "$ST/wpa.pid" >/dev/null; }
# On the MF800 netd tethers the bridge br0, with wlan0 (and rndis0 for USB) enslaved to it; wlan0
# itself never appears in the tether list (observed on the device, 2026-12-24).
tethered() { "$NDC" tether interface list 2>/dev/null | bb grep -qw br0 && "$IP" link show wlan0 2>/dev/null | bb grep -q "master br0"; }
http_ok() { bb wget -q -T 3 -O /dev/null "$1" 2>/dev/null; }
ui_ok() { http_ok "http://$(lan).1/" && http_ok "http://$(lan).1:8088/cgi-bin/api"; }
# "Stock verified" (§3): netd's hostapd, wlan0 tethered, Jetty AND the sidecar answering. Same everywhere.
stock_verified() { netd_hostapd && tethered && ui_ok; }
stock_handoff() { netd_hostapd && stock_driver && tethered && [ ! -f "$FLAG" ] && [ ! -s "$ST/journal" ]; }
session_running() { [ -f "$FLAG" ] && our_wpa && our_hostapd && our_radio; }
# Our hotspot and radio are up but the uplink process is gone, e.g. a ladder restart failed because the
# upstream router is off: the uplink is down, not "not running" (that branch waited for the stock AP and
# never counted ladders, so Wi-Fi with 4G backup never fell back to 4G).
session_partial() { [ -f "$FLAG" ] && our_hostapd && our_radio && ! our_wpa && [ ! -s "$ST/journal" ]; }
own_state() { session_running && [ ! -s "$ST/journal" ]; }
ours_present() { our_wpa || our_hostapd || has_if wlan1 || pid_of_file "$ST/udhcpc.pid" >/dev/null || bb grep -q '^session ' "$WANT" 2>/dev/null; }

jadd() { printf '%s\n' "$*" >> "$ST/journal"; bb chmod 600 "$ST/journal"; }
jhas() { bb grep -qx "$*" "$ST/journal" 2>/dev/null; }
jget() { bb sed -n "s/^$1=//p" "$ST/journal" 2>/dev/null | bb tail -1; }

# ---------------------------------------------------------------- IPv4 arithmetic (awk: no 32-bit shell overflow)
# net_of <ip> <prefix> -> network address;  overlap <a/len> <b/len> -> true when the ranges intersect
ipcalc_awk='function n(s,  a){split(s,a,".");return ((a[1]*256+a[2])*256+a[3])*256+a[4]}
function d(x){return int(x/16777216)"."int(x/65536)%256"."int(x/256)%256"."x%256}
function pw(k,  r){r=1;while(k-->0)r*=2;return r}
function lo(s,  p,l){split(s,p,"/");l=(p[2]==""?32:p[2]);return n(p[1])-n(p[1])%pw(32-l)}
function hi(s,  p,l){split(s,p,"/");l=(p[2]==""?32:p[2]);return lo(s)+pw(32-l)-1}'
net_of() { bb awk -v s="$1/$2" "$ipcalc_awk"' BEGIN{print d(lo(s))}'; }
overlap() { bb awk -v a="$1" -v b="$2" "$ipcalc_awk"' BEGIN{exit !(lo(a)<=hi(b) && lo(b)<=hi(a))}'; }
mask2len() { bb awk -v m="$1" 'BEGIN{split(m,a,".");l=0;for(i=1;i<=4;i++){x=a[i]+0;while(x>0){l+=x%2;x=int(x/2)}};print l}'; }

# ---------------------------------------------------------------- firewall: rules.want + rules.lock
# rules.want lines:  <group> chain <table> <chain> <parent> <pos|after:CHAIN>
#                    <group> rule <table> <chain> <iptables rule spec...>
#                    <group> iprule <pref> <ip rule selector...>
#                    <group> route <ip route spec...>          (table 100)
# Groups: boundary (nui_rep_in + nui_rep_in_m), nocell (nui_nocell + nui_nocell_out), session.
# Every change runs as ONE critical section under rules.lock with a single 1 s timeout, so no holder
# keeps rules.lock longer than 1 s. Removals take the group out of rules.want before deleting it.
dnsmasq_uid() {
  for p in $(bb pidof dnsmasq 2>/dev/null); do u=$(bb awk '/^Uid:/{print $2}' "$PROCFS/$p/status" 2>/dev/null); [ -n "$u" ] && { echo "$u"; return; }; done
  echo "$DNSMASQ_UID_DEFAULT"
}
group_lines() { # group_lines <group>: the wanted rules for a group, from the current state
  case "$1" in
    boundary)
      echo "boundary chain filter nui_rep_in INPUT 1"
      echo "boundary rule filter nui_rep_in -i wlan1 -m state --state ESTABLISHED,RELATED -j ACCEPT"
      echo "boundary rule filter nui_rep_in -i wlan1 -p udp --sport 67 --dport 68 -j ACCEPT"
      echo "boundary rule filter nui_rep_in -i wlan1 -j DROP"
      # Deliberate DROP in mangle (the second, independent copy of the upstream boundary; spec
      # R2·D2). It also stops new connections from wlan1 to hotspot clients before routing.
      # Do NOT "clean this up".
      echo "boundary chain mangle nui_rep_in_m PREROUTING 1"
      echo "boundary rule mangle nui_rep_in_m -i wlan1 -p udp --sport 67 --dport 68 -j ACCEPT"
      echo "boundary rule mangle nui_rep_in_m -i wlan1 -m state --state NEW -j DROP" ;;
    nocell)
      u=$(dnsmasq_uid)
      echo "nocell chain filter nui_nocell FORWARD 1"
      echo "nocell rule filter nui_nocell -i br0 -o rmnet+ -j DROP"
      echo "nocell rule filter nui_nocell -i br0 -o rmnet_data+ -j DROP"
      echo "nocell chain filter nui_nocell_out OUTPUT 1"
      echo "nocell rule filter nui_nocell_out -o rmnet+ -m owner --uid-owner $u -j DROP"
      echo "nocell rule filter nui_nocell_out -o rmnet_data+ -m owner --uid-owner $u -j DROP" ;;
    session)
      set -- $(rd "$ST/lease")   # ip prefix subnet router dns...
      ip=$1; sub=$3; gw=$4; shift 4
      echo "session chain filter nui_rep_fwd FORWARD after:nui_acl_fwd"
      echo "session rule filter nui_rep_fwd -i br0 -o wlan1 -j ACCEPT"
      echo "session rule filter nui_rep_fwd -i wlan1 -o br0 -m state --state ESTABLISHED,RELATED -j ACCEPT"
      echo "session chain nat nui_rep_nat POSTROUTING 1"
      echo "session rule nat nui_rep_nat -o wlan1 -j MASQUERADE"
      echo "session route $sub dev wlan1"
      echo "session route default via $gw dev wlan1"
      echo "session route unreachable default metric 1000"
      echo "session iprule 90 from $ip lookup 100"
      echo "session iprule 91 iif br0 lookup 100"
      n=92; for d in "$@"; do echo "session iprule $n to $d lookup 100"; n=$((n+1)); done ;;
  esac
}
ipt() { t=$1; shift; "$IPTABLES" -t "$t" "$@" 2>/dev/null; }
hook_pos() { # hook_pos <table> <parent> <pos|after:CHAIN>
  case "$3" in
    after:*) c=${3#after:}
      n=$("$IPTABLES" -t "$1" -S "$2" 2>/dev/null | bb awk -v c="$c" '/^-A /{i++; if ($0 ~ ("-j " c "$")) p=i} END{print (p?p+1:1)}')
      echo "${n:-1}" ;;
    *) echo "$3" ;;
  esac
}
chain_ok() { # chain_ok <table> <chain>: hook + every wanted rule present
  ok=0
  hl=$(bb awk -v t="$1" -v c="$2" '$2=="chain" && $3==t && $4==c {print $5; exit}' "$WANT")
  [ -n "$hl" ] || return 0
  ipt "$1" -C "$hl" -j "$2" || return 1
  bb awk -v t="$1" -v c="$2" '$2=="rule" && $3==t && $4==c {s=""; for(i=5;i<=NF;i++) s=s" "$i; print s}' "$WANT" > "$RUN/.chk.$$"
  while read -r r; do ipt "$1" -C "$2" $r || { del "$RUN/.chk.$$"; return 1; }; done < "$RUN/.chk.$$"
  del "$RUN/.chk.$$"
}
chain_build() { # chain_build <table> <chain>: create, fill, hook LAST (a half-built chain is never hooked in)
  set -- "$1" "$2" $(bb awk -v t="$1" -v c="$2" '$2=="chain" && $3==t && $4==c {print $5, $6; exit}' "$WANT")
  chain_unhook "$1" "$2" "$3"
  ipt "$1" -N "$2"; ipt "$1" -F "$2"
  bb awk -v t="$1" -v c="$2" '$2=="rule" && $3==t && $4==c {s=""; for(i=5;i<=NF;i++) s=s" "$i; print s}' "$WANT" > "$RUN/.bld.$$"
  while read -r r; do ipt "$1" -A "$2" $r; done < "$RUN/.bld.$$"
  del "$RUN/.bld.$$"
  ipt "$1" -I "$3" "$(hook_pos "$1" "$3" "$4")" -j "$2"
}
chain_unhook() { [ -n "$3" ] || return 0; while ipt "$1" -D "$3" -j "$2"; do :; done; }
chain_remove() { chain_unhook "$1" "$2" "$3"; ipt "$1" -F "$2"; ipt "$1" -X "$2"; }
# iprule_ok <pref> [selector...]: a rule at <pref> and, when a selector is given, with exactly that
# selector. Checking the pref alone kept "90: from <old address>" after a new lease changed the uplink
# address (observed on the MF800, 2026-12-26: .148 -> .165). ip prints "from all" for rules without a
# source ("91: from all iif br0 lookup 100"), and tabs: both are normalised before comparing.
iprule_ok() {
  _rp=$1; shift
  "$IP" rule show 2>/dev/null | bb awk -v p="$_rp:" -v s="$*" '$1==p {
    $1=""; l=$0; gsub(/[ \t]+/, " ", l); sub(/^ /, "", l); sub(/ $/, "", l); sub(/^from all /, "", l)
    if (s == "" || l == s || index(l, s " ") == 1) f=1 } END{exit !f}'
}
# iprule_set <pref> <selector...>: make the rule at <pref> exactly this one (any other rule at that pref,
# e.g. one with a stale address, is deleted first)
iprule_set() {
  iprule_ok "$@" && return 0
  _rp=$1; shift
  while "$IP" rule del pref "$_rp" 2>/dev/null; do :; done
  "$IP" rule add "$@" pref "$_rp" 2>/dev/null
}
# ip prints "unreachable default  metric 1000" with two spaces: compare with runs of spaces squeezed
route_ok() { "$IP" route show table 100 2>/dev/null | bb tr -s ' ' | bb grep -qF "$(echo "$*" | bb awk '{print $1, $2, $3}')"; }

# Critical section body (runs as its own process under "timeout 1", with rules.lock held by the parent).
rules_cs_body() {
  op=$1; g=$2
  [ -f "$WANT" ] || : > "$WANT"
  case "$op" in
    add)
      bb grep -v "^$g " "$WANT" > "$WANT.tmp"; group_lines "$g" >> "$WANT.tmp"; bb chmod 600 "$WANT.tmp"; bb mv -f "$WANT.tmp" "$WANT"
      bb awk -v g="$g" '$1==g && $2=="chain" {print $3, $4}' "$WANT" | while read -r t c; do chain_ok "$t" "$c" || chain_build "$t" "$c"; done
      bb awk -v g="$g" '$1==g && $2=="iprule" {print}' "$WANT" | while read -r _ _ pref sel; do iprule_set "$pref" $sel; done
      bb awk -v g="$g" '$1==g && $2=="route" {print}' "$WANT" | while read -r _ _ spec; do "$IP" route replace $spec table 100 2>/dev/null; done ;;
    del)
      bb grep "^$g " "$WANT" > "$RUN/.old.$$"
      bb grep -v "^$g " "$WANT" > "$WANT.tmp"; bb chmod 600 "$WANT.tmp"; bb mv -f "$WANT.tmp" "$WANT"   # out of rules.want FIRST
      bb awk '$2=="chain" {print $3, $4, $5}' "$RUN/.old.$$" | while read -r t c p; do chain_remove "$t" "$c" "$p"; done
      bb awk '$2=="iprule" {print $3}' "$RUN/.old.$$" | while read -r pref; do while "$IP" rule del pref "$pref" 2>/dev/null; do :; done; done
      bb awk '$2=="route" {s=""; for(i=3;i<=NF;i++) s=s" "$i; print s}' "$RUN/.old.$$" | while read -r spec; do "$IP" route del $spec table 100 2>/dev/null; done
      del "$RUN/.old.$$" ;;
    check)   # one rule-guard pass
      t0=$(bb date +%s)
      bb awk '$2=="chain" {print $1, $3, $4}' "$WANT" | while read -r g t c; do
        if chain_ok "$t" "$c"; then printf '%s %s\n' "$c" "$t0" >> "$RUN/.seen.$$"
        else
          last=$(bb awk -v c="$c" '$1==c {print $2}' "$RUN/guard.seen" 2>/dev/null)
          chain_build "$t" "$c"
          # Only the security groups (upstream boundary, cellular block) can make the guard fail closed.
          # Session chains (forwarding, NAT) are connectivity: the watchdog's job, not a security failure.
          chain_ok "$t" "$c" || { case "$g" in boundary|nocell) : > "$RUN/.gbad.$$" ;; esac; log "guard: rebuilding $c did not verify"; continue; }
          log "guard: re-added $c (last seen ${last:-never}, repaired $(bb date +%s))"
          wr "$RUN/guard.last" "chain=$c last_seen=${last:-0} repaired=$(bb date +%s)"
          printf '%s %s\n' "$c" "$(bb date +%s)" >> "$RUN/.seen.$$"
        fi
      done
      # ip rules and table-100 routes: a repair is logged only once it verifies (S5). A repair that
      # can't verify is connectivity, not security, so it never counts toward failing closed: on the
      # MF800 a brief uplink hiccup removed the routes, the re-add couldn't verify, the guard failed
      # closed and took wlan1 down, which made the routes impossible to add, so it never lifted and
      # the watchdog fell back to 4G every few minutes (observed 2027-01-01).
      bb awk '$2=="iprule" {print}' "$WANT" | while read -r _ _ pref sel; do
        iprule_ok "$pref" $sel && continue
        iprule_set "$pref" $sel
        if iprule_ok "$pref" $sel; then
          log "guard: re-added ip rule $pref ($sel)"; wr "$RUN/guard.last" "chain=iprule$pref last_seen=0 repaired=$(bb date +%s)"
        else log "guard: re-adding ip rule $pref did not verify (connectivity; the watchdog handles it)"; fi
      done
      bb awk '$2=="route" {print}' "$WANT" | while read -r _ _ spec; do
        route_ok $spec && continue
        "$IP" route replace $spec table 100 2>/dev/null
        if route_ok $spec; then log "guard: re-added table-100 route: $(echo $spec | bb awk '{print $1, $2}')"
        else log "guard: re-adding table-100 route $(echo $spec | bb awk '{print $1, $2}') did not verify (connectivity; the watchdog handles it)"; fi
      done
      [ -f "$RUN/.seen.$$" ] && { bb chmod 600 "$RUN/.seen.$$"; bb mv -f "$RUN/.seen.$$" "$RUN/guard.seen"; }
      [ -f "$RUN/.gbad.$$" ] && { del "$RUN/.gbad.$$"; return 1; } ;;   # a repair that didn't verify: pass incomplete
  esac
  return 0
}
# rules <add|del|check> [group]: take rules.lock (bounded wait), then one critical section under one timeout.
rules() {
  ( bb timeout "${RLW:-2}" "$BB" flock 8 || { log "rules.lock busy ($1 $2)"; exit 75; }
    bb timeout "$RULES_TIMEOUT" $SH_CMD "$SELF" __rules "$@" 8>&- 9>&-
  ) 8>"$RLOCK"
}
wlan1_up() { "$IP" link show wlan1 2>/dev/null | bb grep -q '[<,]UP[,>]'; }
# Failed closed for real: guard.failclosed exists and every action it needed verified (complete=0 means
# an action didn't take and is retried; a file without the field predates it and counts as complete).
fc_complete() { [ -f "$GFC" ] && ! bb grep -q 'complete=0' "$GFC"; }
# guard_pass: one rule-guard pass, and what happens when the repair itself can't complete (S5).
# A pass is incomplete when rules.lock isn't free within 1 s, the critical section hits its 1 s
# timeout, or a repair doesn't verify. Every pass retries (every GUARD_PERIOD s). After GUARD_FAILS (1:
# the first) incomplete pass the guard FAILS CLOSED without iptables or rules.lock (both may be what
# is stuck): wlan1 goes down while the boundary is wanted (nothing from upstream reaches any listener),
# and while nui_nocell is wanted an ip rule (pref 89, iif br0 unreachable) stops forwarding from the
# hotspot (the device's own addresses, the UI, DHCP and DNS stay local). Reported in guard.last and
# 3605 (guard_state). Each action is verified (wlan1 no longer UP, rule 89 present) before it counts:
# until both are, guard.failclosed says complete=0, guard_state stays "degraded" and every pass retries
# them. Both are lifted by the first complete pass.
guard_pass() {
  RLW=1 rules check; rc=$?
  if [ $rc = 0 ]; then
    del "$RUN/guard.fails"
    if [ -f "$GFC" ]; then
      bb grep -q 'br0_unreachable=1' "$GFC" && while "$IP" rule del pref 89 2>/dev/null; do :; done
      bb grep -q 'wlan1_down=1' "$GFC" && has_if wlan1 && "$IP" link set wlan1 up 2>/dev/null
      del "$GFC"; log "guard: a complete pass again: fail-closed lifted"
      wr "$RUN/guard.last" "event=failclosed_lifted at=$(bb date +%s)"
    fi
    return 0
  fi
  n=$(( $(rd "$RUN/guard.fails" || echo 0) + 1 )); wr "$RUN/guard.fails" "$n"
  [ "$n" = 1 ] && log "guard: pass incomplete (rc=$rc): retrying every $GUARD_PERIOD s"
  if [ "$n" -ge "$GUARD_FAILS" ] && ! fc_complete; then
    w=0; c=0; done_=1
    since=$(bb sed -n 's/^since=\([0-9]*\).*/\1/p' "$GFC" 2>/dev/null); [ -n "$since" ] || since=$(bb date +%s)
    if bb grep -q '^boundary ' "$WANT" 2>/dev/null && has_if wlan1; then
      "$IP" link set wlan1 down 2>/dev/null
      if wlan1_up; then done_=0; log "guard: failing closed: wlan1 is still up (retrying)"; else w=1; fi
    fi
    if bb grep -q '^nocell ' "$WANT" 2>/dev/null; then
      iprule_ok 89 || "$IP" rule add iif br0 unreachable pref 89 2>/dev/null
      if iprule_ok 89; then c=1; else done_=0; log "guard: failing closed: ip rule 89 did not verify (retrying)"; fi
    fi
    wr "$GFC" "since=$since wlan1_down=$w br0_unreachable=$c complete=$done_"
    if [ "$done_" = 1 ]; then
      log "guard: pass incomplete ($n in a row): failing closed (wlan1 down=$w, hotspot forwarding blocked=$c)"
      wr "$RUN/guard.last" "event=failclosed fails=$n wlan1_down=$w br0_unreachable=$c at=$(bb date +%s)"
    else
      wr "$RUN/guard.last" "event=failclose_incomplete fails=$n wlan1_down=$w br0_unreachable=$c at=$(bb date +%s)"
    fi
  fi
  return 1
}
group_ok() { # every chain, ip rule and route of a group present (iptables -C), as in the guard
  bb awk -v g="$1" '$1==g && $2=="chain" {print $3, $4}' "$WANT" > "$RUN/.gok.$$"
  while read -r t c; do chain_ok "$t" "$c" || { del "$RUN/.gok.$$"; return 1; }; done < "$RUN/.gok.$$"
  del "$RUN/.gok.$$"
  bb grep -q "^$1 chain" "$WANT"
}
block_for_mode() { # nui_nocell follows the committed (or given) mode
  if [ "${1:-$(mode)}" = wifi ]; then group_ok nocell || rules add nocell; else rules del nocell; fi
}

# ---------------------------------------------------------------- profiles (wpa_supplicant format, SSID as hex)
# No p2p_disabled: our wpa_supplicant is built without CONFIG_P2P, which makes that line a parse error
# that rejects the whole file (observed on the device, 2026-12-24).
conf_header() { printf 'ctrl_interface=%s\nupdate_config=0\n' "$WPA_CTRL"; }
# mkprofile <out> <hidden 0|1> <ssid>   (password on stdin; empty = open network)
mkprofile() {
  out=$1; hid=$2; ssid=$3
  n=$(printf '%s' "$ssid" | bb wc -c); [ "$n" -ge 1 ] && [ "$n" -le 32 ] || return 2
  IFS= read -r pw || true
  hx=$(hexof "$ssid")
  { conf_header; printf 'network={\n\tssid=%s\n' "$hx"
    [ "$hid" = 1 ] && printf '\tscan_ssid=1\n'
    if [ -z "$pw" ]; then printf '\tkey_mgmt=NONE\n'
    else
      n=$(printf '%s' "$pw" | bb wc -c); [ "$n" -ge 8 ] && [ "$n" -le 63 ] || return 3
      # Only the psk= line: wpa_passphrase also prints the plain password as a comment.
      psk=$(printf '%s\n' "$pw" | "$WPA_PASSPHRASE" "$ssid" 2>/dev/null | bb sed -n 's/^[[:space:]]*psk=\([0-9a-f]\{64\}\)$/\1/p')
      [ -n "$psk" ] || return 4
      printf '\tkey_mgmt=WPA-PSK\n\tpsk=%s\n' "$psk"
    fi
    printf '}\n'; } > "$out.tmp" || return 4
  bb chmod 600 "$out.tmp"; bb mv -f "$out.tmp" "$out"
}
profile_ssid() { bb sed -n 's/^[[:space:]]*ssid=\([0-9a-f]*\)$/\1/p' "$1" 2>/dev/null | bb head -1; }
# network_block <file> <ssidhex>: one network={...} block from a saved file
network_block() { bb awk -v s="$2" '/^network=\{/{b=$0"\n";inb=1;m=0;next} inb{b=b $0"\n"; if($0 ~ "^[ \t]*ssid=" s "$") m=1; if($0=="}"){inb=0; if(m) printf "%s", b}}' "$1" 2>/dev/null; }
without_network() { bb awk -v s="$2" '/^network=\{/{b=$0"\n";inb=1;m=0;next} inb{b=b $0"\n"; if($0 ~ "^[ \t]*ssid=" s "$") m=1; if($0=="}"){inb=0; if(!m) printf "%s", b}; next} {print}' "$1" 2>/dev/null; }
join_conf_for() { # join_conf_for <ssidhex> <out>: a single-network conf from the saved networks
  { conf_header; network_block "$SAVED" "$1"; } > "$2.tmp"; bb chmod 600 "$2.tmp"; bb mv -f "$2.tmp" "$2"
  bb grep -q '^network=' "$2"
}
merge_candidate() { # merge_candidate <profile>: replace the saved entry for its SSID with it
  c=$1; s=$(profile_ssid "$c"); [ -n "$s" ] || return 0
  { conf_header; [ -f "$SAVED" ] && without_network "$SAVED" "$s" | bb sed '/^ctrl_interface=/d;/^p2p_disabled=/d;/^update_config=/d'
    bb sed -n '/^network={/,/^}/p' "$c"; } > "$SAVED.tmp"
  bb chmod 600 "$SAVED.tmp"; bb mv -f "$SAVED.tmp" "$SAVED"
}

# ---------------------------------------------------------------- hotspot settings (vendor) and our hostapd
jsonv() { bb sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\{0,1\}\([^\",}]*\)\"\{0,1\}.*/\1/p" "$MIFICONFIG" 2>/dev/null | bb head -1; }
hotspot_supported() { [ "$(jsonv WIFIencrypt)" = 4 ]; }   # WPA2-CCMP only; never opened or downgraded
write_hostapd_conf() {
  ch=$(rd "$ST/channel"); ssid=$(jsonv WIFIssid); hid=0; [ "$(jsonv WIFIssidhidden)" = true ] && hid=1
  psk=$(jsonv WIFIpassword | "$WPA_PASSPHRASE" "$ssid" 2>/dev/null | bb sed -n 's/^[[:space:]]*psk=\([0-9a-f]\{64\}\)$/\1/p')
  [ -n "$ssid" ] && [ -n "$psk" ] && [ -n "$ch" ] || return 1
  f="$WIFIDIR/nui-hostapd.conf"
  # Plain ssid= is what phones were proven to use on the MF800 (2026-12-26); ssid2=<hex> only for an
  # SSID that can't sit on a config line as is (non-printable or non-ASCII bytes, edge spaces).
  sl="ssid=$ssid"
  { [ -n "$(printf '%s' "$ssid" | bb tr -d ' -~')" ] || case "$ssid" in " "*|*" ") true ;; *) false ;; esac; } && sl="ssid2=$(hexof "$ssid")"
  # 802.11n + WMM, open-system auth and a station limit: without them the hotspot came up but a phone
  # couldn't use it; with them it joined and browsed (observed on the MF800, 2026-12-26).
  { printf 'interface=wlan0\ndriver=nl80211\nctrl_interface=%s/nui-hostapd\n%s\nhw_mode=g\nchannel=%s\n' "$WIFIDIR" "$sl" "$ch"
    printf 'ieee80211n=1\nwmm_enabled=1\nauth_algs=1\nmax_num_sta=10\n'
    printf 'bridge=br0\nignore_broadcast_ssid=%s\nwpa=2\nwpa_key_mgmt=WPA-PSK\nrsn_pairwise=CCMP\nwpa_psk=%s\n' "$hid" "$psk"; } > "$f.tmp" || return 1
  # SELinux keeps hostapd out of /data/local: the config lives in /data/misc/wifi, system:wifi 660.
  bb chown 1000:1010 "$f.tmp" 2>/dev/null; bb chmod 660 "$f.tmp"; bb mv -f "$f.tmp" "$f"
}
# hostapd -B only daemonizes after the interface is set up, and it creates its control socket while
# doing so: our live hostapd plus that socket means the AP is up. The MF800's stock hostapd_cli never
# reported state=ENABLED for it (observed 2026-12-24), so "status" is only a fallback.
# The MF800's vendor hostapd ignores ctrl_interface ("ctrl_iface not configured!", observed
# 2026-12-24), so there is no socket and hostapd_cli can't ask it. It logs "Setup of interface done"
# after putting wlan0 into br0 in AP mode, so that bridge membership (with wlan0 in AP mode) is the
# signal; a control socket or hostapd_cli status, where they exist, also count.
hostapd_enabled() {
  { "$IP" link show wlan0 2>/dev/null | bb grep -q "master br0" && "$IW" dev wlan0 info 2>/dev/null | bb grep -q "type AP"; } ||
  [ -S "$WIFIDIR/nui-hostapd/wlan0" ] || "$HOSTAPD_CLI" -p "$WIFIDIR/nui-hostapd" -i wlan0 status 2>/dev/null | bb grep -q '^state=ENABLED'
}
# A killed hostapd leaves its control socket behind, and the next hostapd then refuses to start
# ("ctrl_iface exists and seems to be in use", observed on the MF800): remove it on stop, and a stale
# one (no hostapd of ours running) before every start.
stop_our_hostapd() { for p in $(our_hostapd_pids); do bb kill "$p" 2>/dev/null; done; wait_for 3 sh_no_our_hostapd; del "$WIFIDIR/nui-hostapd.conf" "$WIFIDIR/nui-hostapd/wlan0"; }

# ---------------------------------------------------------------- LAN move (§3 "LAN move")
br0_lan() { "$IP" -4 addr show dev br0 2>/dev/null | bb sed -n 's/.*inet \([0-9]*\.[0-9]*\.[0-9]*\)\.1\/24.*/\1/p' | bb head -1; }
free_lan() { # first 192.168.101..110 /24 overlapping neither the upstream subnet nor any route
  sub=$1; i=101
  while [ $i -le 110 ]; do
    c=192.168.$i.0/24
    if ! overlap "$c" "$sub"; then
      busy=0
      for r in $("$IP" route show 2>/dev/null | bb awk '$1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?$/ {print $1}'); do overlap "$c" "$r" && { busy=1; break; }; done
      [ $busy = 0 ] && { echo 192.168.$i; return 0; }
    fi
    i=$((i+1))
  done
  return 1
}
rebind_sidecar() { $SH_CMD "$SIDECAR" </dev/null >/dev/null 2>&1 8>&- 9>&-; }
set_vendor_range() { # keep mificonfig.json's DHCP range truthful (in place: the file stays the vendor's)
  [ -f "$MIFICONFIG" ] || return 0
  bb sed -e "s/\(\"DHCPrangeLow\"[[:space:]]*:[[:space:]]*\"\)[0-9.]*\"/\1$1.100\"/" \
         -e "s/\(\"DHCPrangeHigh\"[[:space:]]*:[[:space:]]*\"\)[0-9.]*\"/\1$1.200\"/" "$MIFICONFIG" > "$ST/.mc.tmp" \
    && bb cat "$ST/.mc.tmp" > "$MIFICONFIG"; del "$ST/.mc.tmp"
}
lan_move() { # lan_move <to>: steps 2-6, journalled; "lan" is written only once br0 really has <to>.1
  to=$1; from=$(lan)
  [ "$to" = "$from" ] && [ "$(br0_lan)" = "$to" ] && return 0
  jadd "lan_from=$from"; jadd "lan_to=$to"
  "$IP" -4 addr flush dev br0 2>/dev/null; "$IP" addr add "$to.1/24" dev br0 2>/dev/null
  "$NDC" tether stop >/dev/null 2>&1; "$NDC" tether start "$to.100" "$to.200" >/dev/null 2>&1
  [ "$(br0_lan)" = "$to" ] || { fail_code lan_move_failed; return 1; }
  wr "$ST/lan" "$to"
  rebind_sidecar
  set_vendor_range "$to"
  [ -s "$ST/dns.cur" ] && "$NDC" tether dns set $(rd "$ST/dns.cur") >/dev/null 2>&1
  log "LAN moved $from -> $to"
}
lan_sync() { # "Interrupted move": br0's real address is the ground truth for lan, the sidecar and 3605
  b=$(br0_lan); [ -n "$b" ] || return 0
  if [ "$b" != "$(lan)" ]; then
    log "lan file said $(lan), br0 has $b: following br0"; wr "$ST/lan" "$b"; rebind_sidecar
  fi
  [ "$b" = "$LAN_DEFAULT" ] && [ "$(jsonv DHCPrangeLow)" != "$LAN_DEFAULT.100" ] && [ -n "$(jsonv DHCPrangeLow)" ] && set_vendor_range "$LAN_DEFAULT"
  return 0
}

# ---------------------------------------------------------------- transaction steps (each runs as its own process under timeout)
wait_for() { # wait_for <seconds> <command...>
  w=$1; shift; t=$(( $(now) + w ))
  while :; do "$@" && return 0; [ "$(now)" -ge "$t" ] && return 1; bb sleep "$POLL"; done
}
no_stock_radio() { ! netd_hostapd && ! driver_loaded; }
no_netd_hostapd() { ! netd_hostapd; }
sh_no_our_hostapd() { ! our_hostapd; }
wpa_state() { "$WPA_CLI" -p "$WPA_CTRL" -s "$WPA_CTRL" -i wlan1 status 2>/dev/null | bb sed -n "s/^$1=//p"; }
wpa_done() {
  bb grep -q 'WRONG_KEY\|4-Way Handshake failed' "$RUN/wpa.log" 2>/dev/null && { echo wrong_password > "$ST/fail"; return 0; }
  [ "$(wpa_state wpa_state)" = COMPLETED ]
}
have_lease() { [ -s "$ST/lease" ]; }
ap_up() { our_hostapd && hostapd_enabled; }
step() {
  del "$ST/fail"
  case "$1" in
    2) [ -f "$TXN_CONF" ] && bb grep -q '^network=' "$TXN_CONF" || fail_code no_profile || return 1
       hotspot_supported || fail_code hotspot_security_unsupported || return 1
       if [ "$REQ_MODE" = wifi ]; then group_ok nocell || fail_code nocell_missing || return 1; fi ;;
    3) rules add boundary && group_ok boundary || fail_code boundary_failed ;;
    4) bb touch "$FLAG" && bb chmod 644 "$FLAG"
       "$AM" broadcast -a com.mififorge.REPEATER --ez on true >/dev/null 2>&1
       # After a recovery that had to restart the stock AP through netd (ap_unstick), Android no longer
       # owns that hostapd and setWifiApEnabled(false) leaves it running (observed on the MF800). So after
       # half the deadline, stop it through netd and unload the driver ourselves.
       wait_for $((DL_4 / 2)) no_stock_radio || {
         log "step 4: stock AP still up after the broadcast: stopping it through netd (ndc softap stopap)"
         "$NDC" softap stopap >/dev/null 2>&1; wait_for 3 no_netd_hostapd; "$RMMOD" wlan >/dev/null 2>&1
         wait_for $((DL_4 - DL_4 / 2)) no_stock_radio; } || fail_code vendor_did_not_release ;;
    4p) # active-to-active: stop only the old uplink and its routing; driver, wlan0 (__ap), wlan1 and the chains stay
       stop_our_hostapd; rules del session; restore_dns
       "$WPA_CLI" -p "$WPA_CTRL" -s "$WPA_CTRL" -i wlan1 terminate >/dev/null 2>&1; killpidfile "$ST/wpa.pid"
       killpidfile "$ST/udhcpc.pid" USR2; del "$ST/lease" "$ST/lease.pending"; "$IP" -4 addr flush dev wlan1 2>/dev/null; return 0 ;;
    5) "$INSMOD" "$WLAN_KO" >/dev/null 2>&1; wait_for 5 client_driver || fail_code driver_not_client_mode ;;
    6) # AP conversion only on an existing, managed wlan0 with con_mode=0. p2p0 is NEVER retyped (kernel crash).
       client_driver && has_if wlan0 && "$IW" dev wlan0 info 2>/dev/null | bb grep -q 'type managed' || fail_code wlan0_not_managed || return 1
       "$IW" dev wlan0 set type __ap >/dev/null 2>&1 || fail_code iw_set_ap_failed || return 1
       "$IW" dev wlan0 interface add wlan1 type __p2pcl >/dev/null 2>&1 && has_if wlan1 || fail_code wlan1_add_failed ;;
    7) : > "$RUN/wpa.log"; bb chmod 600 "$RUN/wpa.log"
       "$WPA_SUPPLICANT" -B -t -f "$RUN/wpa.log" -P "$ST/wpa.pid" -i wlan1 -D nl80211 -c "$TXN_CONF" >/dev/null 2>&1 || fail_code wpa_start_failed || return 1
       wait_for "$DL_7" wpa_done || fail_code network_not_found || return 1
       [ -f "$ST/fail" ] && return 1
       f=$(wpa_state freq); [ -n "$f" ] || f=2437
       if [ "$f" = 2484 ]; then ch=14; else ch=$(( (f - 2407) / 5 )); fi
       wr "$ST/channel" "$ch" ;;
    8) del "$ST/lease" "$ST/lease.pending"
       bb udhcpc -i wlan1 -s "$DHCP_SCRIPT" -p "$ST/udhcpc.pid" -b -t 5 -T 3 >/dev/null 2>&1
       wait_for "$DL_8" have_lease || fail_code no_dhcp_lease ;;
    9) set -- $(rd "$ST/lease")
       if overlap "$(lan).0/24" "$3"; then
         to=$(free_lan "$3") || { fail_code no_free_subnet; return 1; }
         lan_move "$to" || return 1
       fi ;;
    10) write_hostapd_conf || fail_code hostapd_conf_failed || return 1
        our_hostapd || del "$WIFIDIR/nui-hostapd/wlan0"
        "$HOSTAPD" -B "$WIFIDIR/nui-hostapd.conf" >/dev/null 2>&1 || fail_code hostapd_failed || return 1
        wait_for $((DL_10 - 3)) ap_up || fail_code hostapd_not_enabled ;;   # inside the step's own DL_10 timeout
    11) set -- $(rd "$ST/lease"); shift 4
        rules add session && group_ok session || fail_code routing_failed || return 1
        [ -f "$ST/dns.saved" ] || "$NDC" tether dns list 2>/dev/null | bb awk '$1==112 {print $3}' | bb tr '\n' ' ' > "$ST/dns.saved"
        wr "$ST/dns.cur" "$*"
        [ $# -gt 0 ] && "$NDC" tether dns set "$@" >/dev/null 2>&1; return 0 ;;
    12) set -- $(rd "$ST/lease")
        bb ping -c 1 -W 2 -I wlan1 "$4" >/dev/null 2>&1 || fail_code upstream_router_silent || return 1
        bb nslookup "$PROBE_HOST" "$(lan).1" >/dev/null 2>&1 || fail_code dns_failed ;;
  esac
}
restore_dns() { [ -f "$ST/dns.saved" ] && { s=$(rd "$ST/dns.saved"); [ -n "$s" ] && "$NDC" tether dns set $s >/dev/null 2>&1; }; del "$ST/dns.saved" "$ST/dns.cur"; return 0; }

# run_step <n>: journal it, then run it under min(step deadline, remaining forward budget)
run_step() {
  [ -f "$MIFICONFIG" ] || { echo reset > "$ST/fail"; return 1; }
  [ -f "$GFC" ] && { echo guard_failclosed > "$ST/fail"; return 1; }   # the guard can't keep the rules: no radio changes
  k=$(echo "$1" | bb tr a-z A-Z); eval "d=\${DL_$k:-5}"   # step "4p" -> DL_4P (the key was case-sensitive: 5 s instead of 15)
  left=$(( FWD_END - $(now) )); [ "$left" -lt "$d" ] && d=$left
  [ "$d" -gt 0 ] || { echo forward_deadline > "$ST/fail"; return 1; }
  jadd "step $1"
  bb timeout "$d" $SH_CMD "$SELF" __step "$1" 8>&- 9>&-; rc=$?
  [ $rc = 0 ] && return 0
  [ -s "$ST/fail" ] || echo "timeout" > "$ST/fail"
  return 1
}

# ---------------------------------------------------------------- recovery (R1, R2a/b/c, R3)
stage() {
  case "$1" in
    R1tear) rules del session; restore_dns; stop_our_hostapd
            killpidfile "$ST/udhcpc.pid" USR2; del "$ST/lease"; "$IP" -4 addr flush dev wlan1 2>/dev/null
            "$WPA_CLI" -p "$WPA_CTRL" -s "$WPA_CTRL" -i wlan1 terminate >/dev/null 2>&1; killpidfile "$ST/wpa.pid" ;;
    R1) bb timeout "$B_R1_TEAR" $SH_CMD "$SELF" __stage R1tear 8>&- 9>&-
        bb awk '/^--- profile/{p=1;next} p' "$ST/prev" > "$ST/prev.conf"; bb chmod 600 "$ST/prev.conf"
        export TXN_CONF="$ST/prev.conf" REQ_MODE=$(bb sed -n 's/^mode=//p' "$ST/prev")
        plan=$(bb sed -n 's/^lan=//p' "$ST/prev")
        FWD_END=$(( $(now) + B_R1 )); export FWD_END
        for s in 7 8; do run_step "$s" || exit 1; done
        if [ "$(lan)" != "$plan" ]; then lan_move "$plan" || exit 1; fi
        for s in 10 11 12; do run_step "$s" || exit 1; done ;;
    R2a) stop_our_hostapd; rules del session; restore_dns
         killpidfile "$ST/udhcpc.pid" USR2; del "$ST/lease" "$ST/lease.pending"
         "$WPA_CLI" -p "$WPA_CTRL" -s "$WPA_CTRL" -i wlan1 terminate >/dev/null 2>&1; killpidfile "$ST/wpa.pid"
         has_if wlan1 && "$IP" -4 addr flush dev wlan1 2>/dev/null; return 0 ;;
    R2b) [ "$(lan)" = "$LAN_DEFAULT" ] && [ "$(br0_lan)" = "$LAN_DEFAULT" ] && return 0
         lan_move "$LAN_DEFAULT" ;;
    rmmod) # Ours if wlan1 exists or the flag is still up (R2c unloads before dropping the flag). Not
           # "! stock_driver": con_mode is 1 in our session too, so that test skipped the unload on the
           # MF800, and Android's own driver load then failed ("Failed to load driver for softap").
           o=0; { has_if wlan1 || [ -f "$FLAG" ]; } && o=1
           has_if wlan1 && "$IW" dev wlan1 del >/dev/null 2>&1
           [ $o = 1 ] && driver_loaded && { "$RMMOD" wlan >/dev/null 2>&1 || return 1; }; return 0 ;;
    bcast) "$AM" broadcast -a com.mififorge.REPEATER --ez on false >/dev/null 2>&1; return 0 ;;
  esac
}
run_stage() { bb timeout "$1" $SH_CMD "$SELF" __stage "$2" 8>&- 9>&-; }
# r2 [todo...]: the stock fallback. R2c is reserved: rmmod runs under its own hard timeout, THEN the
# flag delete (a file delete, outside any timeout), then the broadcast. The flag must not go before
# rmmod: on the MF800, deleting it lets the vendor guard start the stock hotspot on top of our
# client-mode driver, rmmod then pulls the driver from under it, and Android stays in ApEnabledState
# with no hostapd and never retries (observed 2026-12-24). The rmmod timeout still leaves the flag
# delete inside the slice, so the radio always ends up the vendor's.
r2() {
  todo=""
  run_stage "$B_R2A" R2a || todo="$todo r2a"
  run_stage "$B_R2B" R2b || todo="$todo r2b"
  run_stage $((B_R2C - 3)) rmmod || todo="$todo rmmod"   # R2c: bounded, so the flag delete below always runs
  del "$FLAG"
  run_stage 3 bcast
  has_if wlan1 || rules del boundary            # only once wlan1 is gone does the boundary come down
  echo "$todo"
}
# ap_unstick: on the MF800, after our driver was loaded and unloaded, Android can stay in
# ApEnabledState with no hostapd and never retry (observed 2026-12-24), so neither the broadcast nor
# the vendor guard brings the stock AP back. If netd's hostapd is missing, restart it through netd and
# put wlan0 back into the tethered bridge, which is what Android's tethering would have done.
# It acts only on a missing or stuck AP (no netd hostapd, or wlan0 not tethered), never because the UI
# alone is down: a working stock AP whose Jetty or sidecar fails is left alone (killing its hostapd
# would take the hotspot down for nothing; spec 001 S1).
stock_tether() { netd_hostapd && tethered; }
ap_unstick() {
  stock_tether && return 0
  log "stock AP not back after the broadcast: restarting it through netd (ndc softap startap)"
  # failed stock starts leave hostapd processes behind that would look like a running stock AP
  for p in $(bb pidof hostapd 2>/dev/null); do cmdline "$p" | bb grep -q nui-hostapd || bb kill "$p" 2>/dev/null; done
  driver_loaded || bb timeout 5 "$INSMOD" "$WLAN_KO" >/dev/null 2>&1
  bb timeout 5 "$NDC" softap startap >/dev/null 2>&1
  wait_for 5 netd_hostapd
  bb brctl addif br0 wlan0 >/dev/null 2>&1
  return 0
}
# chk <secs> <function...>: run a check (or the R3 wait) as its own process under one hard timeout, so
# no wget, ndc, insmod or poll inside it can run past the budget (S8)
chk() { t=$1; shift; bb timeout "$t" $SH_CMD "$SELF" __check "$@" 8>&- 9>&-; }
# r3_wait: R3's wait for "stock verified", ap_unstick included; always run through chk "$B_R3"
r3_wait() { wait_for $((B_R3 / 2)) stock_verified || { ap_unstick; wait_for $((B_R3 - B_R3 / 2)) stock_verified; }; }
# cleanup_file <todo> <attempts>: stock is verified but recovery actions are left (S8): the recovery file
# stays, as recovery=cleanup, until reconcile has finished them; 3605 reports recovery=verified, cleanup=<todo>
cleanup_file() { wr "$ST/recovery" "recovery=cleanup" "attempts=${2:-0}" "todo=$1"; log "stock verified; recovery actions still to finish:$1"; }
# r3 <errcode> <todo>: wait for "stock verified"; else leave recovery=pending for reconcile. In
# reconcile's terminal pass (NO_RECOVERY_FILE=1) no new recovery file is written and the outcome is
# "failed", so a later write can never turn a failed recovery back into "pending". The whole wait is
# bounded by B_R3. Unfinished actions are never dropped: verified with a todo left keeps the file.
# With STOP_ROLLBACK=1 (stop --rollback, install.sh before restoring the vendor app) a tether without the
# UI is done ("tethered": the vendor app being replaced may be exactly what broke Jetty), and a recovery
# file is written only for unfinished radio actions, never because the UI isn't answering (S1).
r3() {
  if chk "$B_R3" r3_wait; then
    if [ -n "$(echo $2)" ] && [ "${NO_RECOVERY_FILE:-0}" != 1 ]; then cleanup_file "$2"; else del "$ST/recovery"; fi
    echo verified
  elif [ "${STOP_ROLLBACK:-0}" = 1 ]; then
    if [ -n "$2" ]; then wr "$ST/recovery" "recovery=pending" "attempts=0" "todo=$2"; echo pending
    elif chk "$V_ONCE" stock_tether; then echo tethered
    else echo unverified; fi
  elif [ "${NO_RECOVERY_FILE:-0}" = 1 ]; then
    echo failed
  else
    wr "$ST/recovery" "recovery=pending" "attempts=0" "todo=$2"
    echo pending
  fi
}
txn_cleanup() { del "$ST/mode.pending" "$CAND" "$ST/prev" "$ST/prev.conf" "$ST/join.conf" "$ST/fail"; : > "$ST/journal"; }
# recover <err> <step>
recover() {
  err=$1; st=$2
  log "recovering from $err at step $st (from $TXN_FROM)"
  if [ "$TXN_FROM" = own ] && [ -f "$ST/prev" ] && our_radio; then
    if bb timeout "$B_R1" $SH_CMD "$SELF" __stage R1 8>&- 9>&-; then
      txn_cleanup; block_for_mode "$(mode)"
      result "$err" "step=$st" restored=prev recovery=verified
      return 0
    fi
    log "R1 (restore the previous session) failed"
  fi
  if jhas "step 4" || jhas "step 4p" || [ "$TXN_FROM" = own ]; then   # from our own state the radio is ours
    todo=$(r2)
  else
    # The radio was never touched (failed at steps 2-3): only the rules come back; the stock hotspot
    # is left alone (no broadcast, which would restart it).
    todo=""; rules del boundary
  fi
  block_for_mode "$(mode)"                      # back to the previous mode's block state
  rec=$(r3 "$err" "$todo")
  txn_cleanup
  result "$err" "step=$st" restored=stock "recovery=$rec"
  return 1
}

# ---------------------------------------------------------------- commit (step 13): one durable decision
# The commit record carries its own copy of the candidate (run/repeater/commit.conf, written before the
# commit point), and the roll-forward merges that copy, never whatever candidate.conf holds by then (S4).
# (A commit file written before that change names candidate.conf itself; it still rolls forward.)
commit_roll() {
  [ -f "$ST/commit" ] || return 0
  cm=$(bb sed -n 's/^mode=//p' "$ST/commit"); cn=$(bb sed -n 's/^network=//p' "$ST/commit"); cc=$(bb sed -n 's/^candidate=//p' "$ST/commit")
  [ -n "$cc" ] && [ -f "$cc" ] && merge_candidate "$cc"; crash_point roll1
  wr "$ST/mode" "$cm"; [ -n "$cn" ] && wr "$ST/network" "$cn"; crash_point roll2
  block_for_mode "$cm"; crash_point roll3
  del "$ST/mode.pending" "$ST/prev" "$ST/prev.conf" "$ST/join.conf" "$CAND" "$ST/commit.conf"; crash_point roll4
  : > "$ST/journal"; del "$ST/commit" "$ST/backoff" "$ST/recovery.failed"
}
commit() {
  crash_point commit_before
  cc=""
  if [ -f "$CAND" ]; then
    { bb cp "$CAND" "$ST/commit.conf.tmp" && bb chmod 600 "$ST/commit.conf.tmp" && bb mv -f "$ST/commit.conf.tmp" "$ST/commit.conf"; } ||
      { log "commit: couldn't snapshot the candidate"; recover commit_failed 13; return 1; }
    cc="$ST/commit.conf"
  fi
  wr "$ST/commit" "mode=$REQ_MODE" "network=$TXN_NET" "candidate=$cc"
  crash_point commit_after
  commit_roll
  result ok
  log "committed: mode=$REQ_MODE"
}

# ---------------------------------------------------------------- the start transaction (lock held)
txn() { # env: REQ_MODE, TXN_CONF, TXN_NET
  T0=$(now)
  [ -s "$ST/journal" ] || [ -f "$ST/commit" ] || [ -f "$ST/recovery" ] && reconcile_first
  if [ -f "$GFC" ]; then   # the rule guard has failed closed: no switch until it completes a pass (S5)
    log "start: refused, the rule guard has failed closed"; result guard_failclosed step=1; txn_cleanup
    block_for_mode "$(mode)"; return 1
  fi
  if stock_handoff; then TXN_FROM=stock; FWD=$B_FWD_STOCK
  elif own_state; then TXN_FROM=own; FWD=$B_FWD_OWN
  else
    log "start: not in an accepted starting state"; result bad_state step=1; txn_cleanup
    block_for_mode "$(mode)"; return 1
  fi
  FWD_END=$(( T0 + FWD )); export TXN_FROM FWD_END REQ_MODE TXN_CONF TXN_NET
  if [ "$TXN_FROM" = own ]; then
    on=$(rd "$ST/network")
    { echo "mode=$(mode)"; echo "lan=$(lan)"; echo "network=$on"; echo "--- profile"; conf_header; network_block "$SAVED" "$on"; } > "$ST/prev.tmp"
    bb chmod 600 "$ST/prev.tmp"; bb mv -f "$ST/prev.tmp" "$ST/prev"
    steps="2 3 4p 7 8 9 10 11 12"
  else
    steps="2 3 4 5 6 7 8 9 10 11 12"
  fi
  for s in $steps; do
    if ! run_step "$s"; then
      e=$(rd "$ST/fail"); recover "$e" "$s"
      [ "$e" = reset ] && reset_guard      # the reset button: recover first, then hand everything back
      return 1
    fi
    crash_point "after$s"
  done
  commit
}

stop_body() {
  [ -s "$ST/journal" ] && jadd "stop"
  todo=$(r2)
  rec=$(r3 stopped "$todo")
  : > "$ST/journal"
  # In reconcile's terminal (recovery=failed) pass the failure stays the reported result.
  if [ "${FAILED_PASS:-0}" = 1 ]; then log "stop after recovery=failed: $rec"; return 0; fi
  result "${STOP_RESULT:-stopped}" "recovery=$rec"
}

reset_guard() {
  log "reset: /data/mificonfig.json is gone (reset button): back to stock, saved Wi-Fi deleted"
  NO_RECOVERY_FILE=1 STOP_RESULT=reset stop_body
  rules del nocell; rules del session; rules del boundary
  del "$ST/mode" "$ST/network" "$ST/mode.pending" "$ST/backoff" "$SAVED" "$CAND" "$ST/prev" "$ST/commit" "$ST/recovery" "$ST/recovery.failed"
  result reset
}

# ---------------------------------------------------------------- reconcile (lock held)
# Recovery and resume are kept apart (S3): a pass that leaves recovery pending, or that ends it as
# failed, ENDS without the resume path. Resume is allowed again only once recovery is verified (in
# that same pass, from a verified stock hotspot), or after recovery=failed, only after a user action
# (3602/3603/3604, start/stop/resume) or a reboot: run/repeater/recovery.failed holds the boot id.
reconcile_body() {
  END_PASS=0; FAILED_PASS=0
  [ -f "$MIFICONFIG" ] || { reset_guard; return 0; }
  hold_token >/dev/null && { log "reconcile: upgrade hold present, nothing to do"; return 0; }
  lan_sync
  if [ -f "$ST/commit" ]; then commit_roll; result ok committed_after_interrupt; fi
  if [ -f "$ST/recovery" ]; then
    todo=$(bb sed -n 's/^todo=//p' "$ST/recovery"); att=$(bb sed -n 's/^attempts=//p' "$ST/recovery")
    left=""; jwas=0; [ -s "$ST/journal" ] || jwas=1
    for a in $todo; do                            # unload our driver before the flag goes, as in R2c
      case "$a" in r2a) run_stage "$B_R2A" R2a || left="$left r2a" ;; r2b) run_stage "$B_R2B" R2b || left="$left r2b" ;; rmmod) run_stage "$B_R2C" rmmod || left="$left rmmod" ;; esac
    done
    # the LAN move back journals lan_from/lan_to; that is not an interrupted transition for step 5
    [ "$jwas" = 1 ] && : > "$ST/journal"
    del "$FLAG"
    # verification bounded as in R3: one check, else the broadcast and one R3 wait (S8)
    if chk "$V_ONCE" stock_verified || { run_stage 3 bcast; chk "$B_R3" r3_wait; }; then
      bb sed -i 's/recovery=pending/recovery=verified/' "$ST/result" 2>/dev/null
      if [ -z "$left" ]; then
        del "$ST/recovery"; rules del boundary; log "recovery verified"
      else                                        # verified, but actions are left: keep them (S8), no resume yet
        cleanup_file "$left" "$att"; END_PASS=1
      fi
    else
      att=$(( ${att:-0} + 1 ))
      if [ "$att" -ge 3 ]; then
        del "$ST/recovery"; bb sed -i 's/recovery=pending/recovery=failed/' "$ST/result" 2>/dev/null
        wr "$ST/recovery.failed" "$(rd "$BOOTID")"
        log "recovery failed after 3 passes: handing the radio back to the vendor app; no resume until a user action or reboot"
        NO_RECOVERY_FILE=1; FAILED_PASS=1; END_PASS=1
      else
        wr "$ST/recovery" "recovery=pending" "attempts=$att" "todo=$left"
        log "reconcile: recovery still pending (pass $att of 3): pass ends, no resume"; return 0
      fi
    fi
  fi
  if [ -s "$ST/journal" ]; then
    log "reconcile: interrupted transition"
    TXN_FROM=stock; [ -f "$ST/prev" ] && our_radio && TXN_FROM=own; export TXN_FROM
    recover interrupted reconcile
    : > "$ST/journal"
    [ -f "$ST/recovery" ] && { END_PASS=1; log "reconcile: recovery pending after the interrupted transition: no resume in this pass"; }
  fi
  if [ -f "$FLAG" ] && ! session_running && ! our_wpa && ! our_hostapd; then
    log "reconcile: flag without a session: removing it"; del "$FLAG"
  fi
  if [ ! -f "$FLAG" ] && ours_present; then
    log "reconcile: our pieces without the flag: stop"; stop_body
  fi
  [ "${NO_RECOVERY_FILE:-0}" = 1 ] && [ ! -f "$FLAG" ] && run_stage 3 bcast
  block_for_mode "$(mode)"
  [ "$1" = nores ] && return 0
  [ "$END_PASS" = 1 ] && return 0
  resume_path
}
# reconcile_first: a transaction's own reconcile (no resume); its terminal-pass settings don't leak
reconcile_first() { reconcile_body nores; NO_RECOVERY_FILE=0; FAILED_PASS=0; END_PASS=0; }
# resume_blocked: true while recovery is pending, or after recovery=failed in this boot
resume_blocked() {
  [ -f "$ST/recovery" ] && return 0
  [ -f "$ST/recovery.failed" ] || return 1
  [ "$(rd "$ST/recovery.failed")" = "$(rd "$BOOTID")" ] && return 0
  del "$ST/recovery.failed"; return 1               # from an earlier boot: a reboot starts fresh
}
user_action() { del "$ST/recovery.failed"; }       # an explicit user request may resume again
resume_path() {
  m=$(mode); n=$(rd "$ST/network")
  case "$m" in wifi|wifi_backup) ;; *) return 0 ;; esac
  session_running && return 0
  [ -s "$ST/journal" ] && return 0
  hold_token >/dev/null && return 0
  if resume_blocked; then log "resume: not now (recovery pending, or failed in this boot: waiting for a user action or reboot)"; return 0; fi
  [ -n "$n" ] && join_conf_for "$n" "$ST/join.conf" || { result no_saved_network; return 1; }
  if ! wait_for "$HANDOFF_WAIT" stock_handoff; then result resume_no_handoff; backoff_next; return 1; fi
  REQ_MODE=$m TXN_CONF="$ST/join.conf" TXN_NET=$n txn || { backoff_next; return 1; }
  del "$ST/backoff"
}
backoff_next() {
  a=$(bb sed -n 's/^attempt=//p' "$ST/backoff" 2>/dev/null); a=$(( ${a:-0} + 1 ))
  set -- $BACKOFF; i=1; w=$1
  for x in "$@"; do [ $i -le $a ] && w=$x; i=$((i+1)); done
  wr "$ST/backoff" "attempt=$a" "next=$(( $(now) + w ))"
  log "back-off: retry $a in $w s"
}

# ---------------------------------------------------------------- lock plumbing
# with_lock <wait|-n> <function...>: runs under the radio lock; exit 75 = busy
with_lock() {
  w=$1; shift
  ( if [ "$w" = -n ]; then bb flock -n 9 || exit 75; else bb timeout "$w" "$BB" flock 9 || exit 75; fi
    "$@" ) 9>"$LOCK"
}

# ---------------------------------------------------------------- request (sidecar acceptance)
request_body() { # runs under the lock: steps 2-4 of acceptance, then the background continuation
  kind=$1; shift
  if held_against ""; then echo busy_upgrade; return 0; fi
  # An interrupted transition (a commit still rolling forward, or a non-empty journal) is reconcile's to
  # finish first (the supervisor starts it): a new request now could rewrite the candidate or the mode
  # under it (S4). Nothing is touched; the UI retries "busy".
  if [ -f "$ST/commit" ] || [ -s "$ST/journal" ]; then
    log "request $kind: refused (busy) until reconcile finishes an interrupted transition"; echo busy; return 0
  fi
  case "$kind" in
    join)
      hid=$1; rm_=$2; ssid=$3
      [ "$rm_" = - ] && { rm_=$(mode); [ "$rm_" = 4g ] && rm_=wifi_backup; }
      case "$rm_" in wifi|wifi_backup) ;; *) echo error:bad_mode; return 0 ;; esac
      mkprofile "$CAND" "$hid" "$ssid" <&3 || { del "$CAND"; echo error:bad_network; return 0; }
      user_action
      wr "$ST/mode.pending" "$rm_"
      if [ "$rm_" = wifi ]; then rules add nocell; group_ok nocell || { del "$CAND" "$ST/mode.pending"; block_for_mode; echo error:nocell_unavailable; return 0; }; fi
      echo switching
      ( "$BB" setsid $SH_CMD "$SELF" __bg start "$rm_" "$CAND" "$(profile_ssid "$CAND")" </dev/null >/dev/null 2>&1 3<&- & ) ;;
    mode)
      rm_=$1; cur=$(mode)
      case "$rm_" in 4g|wifi|wifi_backup) ;; *) echo error:bad_mode; return 0 ;; esac
      user_action                                  # re-selecting the mode after recovery=failed allows resume again
      [ "$rm_" = "$cur" ] && ! [ -f "$ST/mode.pending" ] && { echo done; return 0; }
      n=$(rd "$ST/network")
      if [ "$rm_" != 4g ] && [ -z "$n" ]; then echo error:no_network; return 0; fi
      wr "$ST/mode.pending" "$rm_"
      if [ "$rm_" = wifi ]; then rules add nocell; group_ok nocell || { del "$ST/mode.pending"; block_for_mode; echo error:nocell_unavailable; return 0; }; fi
      echo switching
      ( "$BB" setsid $SH_CMD "$SELF" __bg mode "$rm_" </dev/null >/dev/null 2>&1 3<&- & ) ;;
    forget)
      user_action; hx=$(hexof "$1"); n=$(rd "$ST/network")
      if [ "$hx" = "$n" ] && { [ "$(mode)" != 4g ] || session_running; }; then
        wr "$ST/mode.pending" 4g; echo switching
        ( "$BB" setsid $SH_CMD "$SELF" __bg forget "$hx" </dev/null >/dev/null 2>&1 3<&- & )
      else
        [ -f "$SAVED" ] && { without_network "$SAVED" "$hx" > "$SAVED.tmp"; bb chmod 600 "$SAVED.tmp"; bb mv -f "$SAVED.tmp" "$SAVED"; }
        [ "$hx" = "$n" ] && del "$ST/network"
        log "forgot a saved network"; echo done
      fi ;;
  esac
}
bg_body() { # background continuation; the radio lock is the inherited fd 9
  kind=$1; shift
  case "$kind" in
    start) REQ_MODE=$1 TXN_CONF=$2 TXN_NET=$3 txn ;;
    mode)
      rm_=$1
      [ -s "$ST/journal" ] || [ -f "$ST/commit" ] || [ -f "$ST/recovery" ] && reconcile_first
      if [ "$rm_" = 4g ]; then
        session_running || ours_present && STOP_RESULT=ok stop_body
        rules del nocell; wr "$ST/mode" 4g; del "$ST/mode.pending" "$ST/backoff"; result ok mode=4g
      elif session_running || [ "$(mode)" != 4g ]; then
        # Wi-Fi only <-> Wi-Fi with 4G backup: only the block changes (it was added at acceptance for wifi)
        [ "$rm_" = wifi ] || rules del nocell
        wr "$ST/mode" "$rm_"; del "$ST/mode.pending"; result ok "mode=$rm_"
      else
        n=$(rd "$ST/network")
        join_conf_for "$n" "$ST/join.conf" && REQ_MODE=$rm_ TXN_CONF="$ST/join.conf" TXN_NET=$n txn
      fi ;;
    forget)
      STOP_RESULT=ok stop_body; rules del nocell
      [ -f "$SAVED" ] && { without_network "$SAVED" "$1" > "$SAVED.tmp"; bb chmod 600 "$SAVED.tmp"; bb mv -f "$SAVED.tmp" "$SAVED"; }
      wr "$ST/mode" 4g; del "$ST/network" "$ST/mode.pending" "$ST/backoff"; result ok forgot ;;
  esac
}

# ---------------------------------------------------------------- ensure (watchdog)
probe_ok() { set -- $(rd "$ST/lease"); [ -n "$4" ] && bb ping -c 1 -W 2 -I wlan1 "$4" >/dev/null 2>&1; }
ladder() { # one recovery ladder; 0 = uplink back
  [ -f "$GFC" ] && { log "watchdog: the rule guard has failed closed: not bringing the uplink back"; return 1; }
  if our_wpa; then
    log "watchdog: uplink lost, ladder step 1 (reassociate + renew)"
    "$WPA_CLI" -p "$WPA_CTRL" -s "$WPA_CTRL" -i wlan1 reassociate >/dev/null 2>&1
    p=$(pid_of_file "$ST/udhcpc.pid") && bb kill -USR1 "$p" 2>/dev/null
    wait_for "$DL_LADDER1" probe_ok && return 0
  fi
  log "watchdog: ladder step 2 (restart the uplink, hotspot stays up)"
  oldch=$(rd "$ST/channel")
  "$WPA_CLI" -p "$WPA_CTRL" -s "$WPA_CTRL" -i wlan1 terminate >/dev/null 2>&1; killpidfile "$ST/wpa.pid"; killpidfile "$ST/udhcpc.pid" USR2
  bb timeout "$DL_LADDER2" $SH_CMD "$SELF" __ladder2 8>&- 9>&- || return 1
  if [ "$(rd "$ST/channel")" != "$oldch" ]; then
    log "watchdog: upstream moved to channel $(rd "$ST/channel"): restarting our hostapd"
    stop_our_hostapd; bb timeout "$DL_10" $SH_CMD "$SELF" __step 10 8>&- 9>&- || return 1
  fi
  # Refresh routing from the new lease (rebuilt, so rules for old DNS servers go too) and DNS.
  rules del session; rules add session
  set -- $(rd "$ST/lease"); shift 4
  [ $# -gt 0 ] && { wr "$ST/dns.cur" "$*"; "$NDC" tether dns set "$@" >/dev/null 2>&1; }
  probe_ok
}
ladder2_body() {
  n=$(rd "$ST/network"); join_conf_for "$n" "$ST/join.conf" || exit 1
  export TXN_CONF="$ST/join.conf"
  step 7 && step 8 || exit 1
  wait_for 10 probe_ok
}
ensure_tick() { # one pass; returns 1 when the loop should end
  held_against "" >/dev/null && return 1
  if [ ! -f "$MIFICONFIG" ]; then with_lock "$DL_LOCK" reset_guard; return 1; fi
  [ -f "$ST/commit" ] || [ -f "$ST/recovery" ] || [ -s "$ST/journal" ] && return 1   # reconcile's job
  m=$(mode); [ "$m" = 4g ] && return 1
  if [ -f "$ST/lease.pending" ] && session_running; then
    with_lock -n renewal_txn; return 0
  fi
  if session_running || session_partial; then
    if session_running; then                       # a partial session skips the probe: the uplink is down
      with_lock -n probe_ok; rc=$?
      [ $rc = 0 ] && { del "$ST/misses"; return 0; }
      [ $rc = 75 ] && return 0
      mi=$(( $(rd "$ST/misses" || echo 0) + 1 )); wr "$ST/misses" "$mi"
      [ "$mi" -lt "$PROBE_MISSES" ] && return 0
    fi
    del "$ST/misses"
    with_lock -n ladder; rc=$?
    if [ $rc = 0 ]; then
      del "$ST/ladders"; wr "$RUN/watchdog.last" "event=recovered at=$(bb date +%s)"; log "watchdog: uplink recovered"; return 0
    fi
    [ $rc = 75 ] && return 0
    l=$(( $(rd "$ST/ladders" || echo 0) + 1 )); wr "$ST/ladders" "$l"
    wr "$RUN/watchdog.last" "event=ladder_failed count=$l at=$(bb date +%s)"
    if [ "$m" = wifi_backup ] && [ "$l" -ge 3 ]; then
      log "watchdog: 3 ladders failed, falling back to 4G"; del "$ST/ladders"
      STOP_RESULT=fallback_4g with_lock "$DL_LOCK" stop_body; backoff_next
      wr "$RUN/watchdog.last" "event=fallback_4g at=$(bb date +%s)"
    fi
    return 0
  fi
  # not running, mode wants Wi-Fi: back-off retries (Wi-Fi only never falls back to cellular)
  nx=$(bb sed -n 's/^next=//p' "$ST/backoff" 2>/dev/null)
  [ -n "$nx" ] && [ "$(now)" -lt "$nx" ] && return 0
  if [ -f "$RUN/scan.last" ] && [ $(( $(now) - $(bb stat -c %Y "$RUN/scan.last" 2>/dev/null || echo 0) )) -lt 600 ] 2>/dev/null; then
    bb grep -q "^$(rd "$ST/network")	" "$RUN/scan.last" || { log "back-off: network not in the last scan"; backoff_next; return 0; }
  fi
  resume_blocked && return 0                       # no log spam every 5 s; resume_path logs it once per pass
  with_lock -n resume_path
  return 0
}
renewal_txn() { # lease.pending: move the LAN if the new lease overlaps it, apply it, rebuild table 100 and DNS
  old=$(set -- $(rd "$ST/lease"); echo "$1/$2")
  set -- $(rd "$ST/lease.pending")
  jadd "renewal"
  T0=$(now)
  if overlap "$(lan).0/24" "$3"; then
    to=$(free_lan "$3") || { del "$ST/lease.pending"; : > "$ST/journal"; STOP_RESULT=no_free_subnet stop_body; backoff_next; return 0; }
    bb timeout 30 $SH_CMD "$SELF" __lanmove "$to" 8>&- 9>&- || { del "$ST/lease.pending"; : > "$ST/journal"; STOP_RESULT=renewal_failed stop_body; backoff_next; return 0; }
    res=lan_moved_on_renewal
  else res=lease_renewed; fi
  # the address is re-applied only when it changed (a DNS-only renewal keeps wlan1 as it is)
  [ "$old" = "$1/$2" ] || { "$IP" -4 addr flush dev wlan1 2>/dev/null; "$IP" addr add "$1/$2" dev wlan1 2>/dev/null; }
  bb mv -f "$ST/lease.pending" "$ST/lease"
  rules del session; rules add session
  shift 4; [ $# -gt 0 ] && { wr "$ST/dns.cur" "$*"; "$NDC" tether dns set "$@" >/dev/null 2>&1; }
  : > "$ST/journal"
  result "$res"
}

# ---------------------------------------------------------------- dhcp events (udhcpc -s, via repeater-dhcp.sh)
dhcp_event() {
  case "$1" in
    bound|renew)
      len=$(mask2len "${subnet:-255.255.255.0}"); net=$(net_of "$ip" "$len")
      line="$ip $len $net/$len ${router%% *} $dns"
      # While a session holds a lease, "bound" is not only the first lease: when a renewal goes
      # unanswered the lease runs out and udhcpc starts over (deconfig, then bound). Re-applying wlan1's
      # address then removed its only IPv4 address for a moment, and the kernel drops every route
      # through wlan1 with it, table 100's included (the guard re-added them within 2 s, every 2 h on
      # the MF800, 2026-12-26), and a new address was applied without the renewal transaction, so
      # rule 90 kept the old one. Both events are handled alike now.
      if [ -s "$ST/lease" ]; then
        if [ "$(rd "$ST/lease")" = "$line" ]; then
          # unchanged: wlan1 keeps its address (and so its routes); only a missing one is added back
          "$IP" -4 addr show dev wlan1 2>/dev/null | bb grep -q "inet $ip/$len " || "$IP" addr add "$ip/$len" dev wlan1 2>/dev/null
          return 0
        fi
        # Changed lease (address, subnet, router OR the DNS servers): never apply it here. If it overlaps
        # the LAN, wlan1 and br0 would overlap; either way the renewal transaction (ensure) applies it and
        # rebuilds table 100, its pref-92+ "to <dns>" rules and dnsmasq's upstreams (S6: a DNS-only
        # change used to rewrite the lease here and leave all three on the old servers).
        wr "$ST/lease.pending" "$line"; log "dhcp: $1: lease changed, left for the renewal transaction"; return 0
      fi
      log "dhcp: $1: first lease on wlan1"
      "$IP" -4 addr flush dev wlan1 2>/dev/null; "$IP" addr add "$ip/$len" dev wlan1 2>/dev/null
      wr "$ST/lease" "$line" ;;
    deconfig) [ -s "$ST/lease" ] || "$IP" -4 addr flush dev wlan1 2>/dev/null ;;
  esac
  return 0
}

# ---------------------------------------------------------------- scan (3601)
# iw's scan output -> one line per BSS: ssidhex dBm freq security (open|wpa|wpa2|wpa3|enterprise)
scan_body() {
  session_running || { echo unavailable; return 0; }
  "$IW" dev wlan1 scan 2>/dev/null | bb awk '
    function hx(s,  i,o,c){o="";for(i=1;i<=length(s);i++){c=substr(s,i,1);o=o sprintf("%02x",ord[c])};return o}
    function out(){ if(bss && ssid!=""){ sec="open"; if(rsn){ sec=(sae && !psk)?"wpa3":(x1?"enterprise":"wpa2") } else if(wpa){ sec=x1?"enterprise":"wpa" }
                     printf "%s\t%d\t%d\t%s\n", hx(ssid), sig, freq, sec } }
    BEGIN{ for(i=0;i<256;i++) ord[sprintf("%c",i)]=i }
    /^BSS /{ out(); bss=1; ssid=""; sig=-100; freq=0; rsn=wpa=psk=sae=x1=0; next }
    /^\tfreq:/{ freq=$2+0 } /^\tsignal:/{ sig=$2+0 } /^\tSSID: /{ ssid=substr($0, index($0,"SSID: ")+6) }
    /^\tRSN:/{ rsn=1 } /^\tWPA:/{ wpa=1 }
    /Authentication suites:/{ if($0~/PSK/) psk=1; if($0~/SAE/) sae=1; if($0~/802\.1X/) x1=1 }
    END{ out() }' > "$RUN/scan.tmp"
  bb chmod 600 "$RUN/scan.tmp"; bb mv -f "$RUN/scan.tmp" "$RUN/scan.last"
  bb cat "$RUN/scan.last"
}

# ---------------------------------------------------------------- status (3605)
status_body() {
  echo "mode=$(mode)"
  echo "mode_pending=$(rd "$ST/mode.pending")"
  if session_running; then echo "active=wifi"; elif session_partial || [ "$(mode)" = wifi ]; then echo "active=none"; else echo "active=4g"; fi
  echo "network=$(rd "$ST/network")"
  if session_running; then
    set -- $(rd "$ST/lease")
    echo "up_ip=$1"; echo "up_gateway=$4"; echo "up_channel=$(rd "$ST/channel")"
    echo "up_ssid=$(hexof "$(wpa_state ssid | bb head -1)")"
    echo "up_signal=$("$WPA_CLI" -p "$WPA_CTRL" -s "$WPA_CTRL" -i wlan1 signal_poll 2>/dev/null | bb sed -n 's/^RSSI=//p')"
    echo "hotspot_channel=$(rd "$ST/channel")"
  else
    echo "hotspot_channel=$(jsonv WIFIchannel)"
  fi
  echo "lan_address=$(lan).1"
  echo "result=$(rd "$ST/result")"
  rv=$(bb sed -n 's/^recovery=//p' "$ST/recovery" 2>/dev/null)
  if [ "$rv" = cleanup ]; then echo "recovery=verified"
  elif [ -f "$ST/recovery" ]; then echo "recovery=pending"
  else echo "recovery=$(rd "$ST/result" | bb sed -n 's/.*recovery=\([a-z]*\).*/\1/p')"; fi
  echo "cleanup=$([ "$rv" = cleanup ] && echo $(bb sed -n 's/^todo=//p' "$ST/recovery"))"
  if hold_token >/dev/null 2>&1; then echo "hold=1"; else echo "hold=0"; fi
  if [ "$rv" = cleanup ]; then echo "resume_blocked=cleanup_pending"
  elif [ -f "$ST/recovery" ]; then echo "resume_blocked=recovery_pending"
  elif resume_blocked; then echo "resume_blocked=recovery_failed"; else echo "resume_blocked="; fi
  if fc_complete; then echo "guard_state=failclosed"; elif [ -s "$RUN/guard.fails" ] || [ -f "$GFC" ]; then echo "guard_state=degraded"; else echo "guard_state=ok"; fi
  echo "guard_last=$(rd "$RUN/guard.last")"
  echo "watchdog_last=$(rd "$RUN/watchdog.last")"
  echo "clients=$(bb awk '$6=="br0" && $3=="0x2"' "$ARP" 2>/dev/null | bb wc -l)"
  echo "backoff_next=$(bb sed -n 's/^next=//p' "$ST/backoff" 2>/dev/null)"
}

# install.sh's pre-package checks, under the radio lock (S10).
#   handoff-check              before installing a NEW vendor app: radio exclusively the vendor's + stock verified
#   handoff-check --rollback   before restoring the backup: radio exclusively the vendor's; the UI answering is
#                              NOT required (the replacement may be exactly what broke Jetty)
# "Exclusively the vendor's": no flag, empty journal, no recovery/commit file, and none of OUR radio
# processes: our hostapd, wpa_supplicant, udhcpc on wlan1 (and no wlan1), the watchdog/probe loop
# (ensure). The rule guard and the sidecar httpd are NOT radio processes and keep running.
ensure_alive() { p=$(pid_of_file "$RUN/ensure.pid") && cmdline "$p" | bb grep -q 'repeater.sh ensure'; }
ensure_gone() { ! ensure_alive; }
# With --rollback, a recovery file that lists no unfinished radio action while netd's hostapd is up and
# wlan0 tethered only says that the UI isn't answering: it doesn't block the rollback (S1), which may be
# exactly what brings Jetty back. Unfinished actions, a missing tether or a commit still do.
recovery_ui_only() { [ -z "$(bb sed -n 's/^todo=//p' "$ST/recovery" | bb tr -d ' ')" ] && stock_tether; }
radio_exclusive() {
  [ ! -f "$FLAG" ] || { echo "flag present"; return 1; }
  [ ! -s "$ST/journal" ] || { echo "journal not empty"; return 1; }
  [ ! -f "$ST/commit" ] || { echo "commit pending"; return 1; }
  if [ -f "$ST/recovery" ] && ! { [ "$1" = --rollback ] && recovery_ui_only; }; then echo "recovery pending"; return 1; fi
  our_hostapd && { echo "our hostapd running"; return 1; }
  our_wpa && { echo "our wpa_supplicant running"; return 1; }
  pid_of_file "$ST/udhcpc.pid" >/dev/null && { echo "our udhcpc running"; return 1; }
  has_if wlan1 && { echo "wlan1 present"; return 1; }
  wait_for "$ENSURE_WAIT" ensure_gone || { echo "watchdog loop running"; return 1; }
  return 0
}
stock_report() { # "stock verified", saying which part is missing
  netd_hostapd || { echo "no hostapd from netd"; return 1; }
  tethered || { echo "wlan0 not tethered"; return 1; }
  http_ok "http://$(lan).1/" || { echo "Jetty not answering on $(lan).1"; return 1; }
  http_ok "http://$(lan).1:8088/cgi-bin/api" || { echo "sidecar not answering on $(lan).1:8088"; return 1; }
  echo ok
}
handoff_body() {
  radio_exclusive "$1" || return 1
  if [ "$1" = --rollback ]; then echo ok; return 0; fi
  stock_verified || { echo "stock hotspot not verified"; return 1; }
  echo ok
}
sh_start_wrap() { # start <mode> <network>: the committed network, from the saved profiles
  user_action
  [ -n "$2" ] && join_conf_for "$2" "$ST/join.conf" || { result no_saved_network; return 1; }
  REQ_MODE=$1 TXN_CONF="$ST/join.conf" TXN_NET=$2 txn
}
sh_stop_wrap() { user_action; stop_body; }
sh_stop_rollback() { user_action; STOP_ROLLBACK=1 stop_body; }
sh_resume_wrap() { # resume --token T: remove the hold, then ALL of reconcile (which ends in the resume path)
  t=$(hold_token 2>/dev/null); [ -n "$t" ] && [ "$t" != "$1" ] && { echo busy_upgrade; return 76; }
  del "$ST/hold"; log "upgrade hold removed: resuming"
  user_action                                       # the user re-ran the installer
  reconcile_body
}

# ---------------------------------------------------------------- dispatch
tok=""; rollback=0
args_tok() { while [ $# -gt 0 ]; do [ "$1" = --token ] && tok=$2 && shift; [ "$1" = --rollback ] && rollback=1; shift; done; }
setup_dirs
cmd=$1; [ $# -gt 0 ] && shift
case "$cmd" in
  __step) step "$@"; exit $? ;;
  __stage) stage "$@"; exit $? ;;
  __rules) rules_cs_body "$@"; exit $? ;;
  __ladder2) ladder2_body; exit $? ;;
  __lanmove) lan_move "$1"; exit $? ;;
  __check) "$@"; exit $? ;;
  __bg) bg_body "$@"; exit $? ;;
  dhcp-event) dhcp_event "$@"; exit 0 ;;
  guard)
    if [ "$1" = --once ]; then guard_pass; exit $?; fi
    while :; do guard_pass; bb sleep "$GUARD_PERIOD"; done ;;
  block-sync) block_for_mode "$(mode)"; exit 0 ;;
  status) status_body; exit 0 ;;
  scan) with_lock "$DL_LOCK" scan_body || echo busy; exit 0 ;;
  handoff-check) with_lock "$DL_LOCK" handoff_body "$1"; rc=$?; [ $rc = 75 ] && echo busy; exit $rc ;;
  stock-check) stock_report; exit $? ;;
  request)
    k=$1; shift
    held_against "" && { echo busy_upgrade; exit 0; }
    exec 3<&0
    with_lock "$DL_LOCK" request_body "$k" "$@" || { [ $? = 75 ] && echo busy; }
    exit 0 ;;
  start|stop|resume)
    args_tok "$@"
    if held_against "$tok"; then echo busy_upgrade; exit 76; fi
    case "$cmd" in
      start) n=$(rd "$ST/network"); m=$(mode); [ "$m" = 4g ] && m=wifi_backup
             with_lock "$DL_LOCK" sh_start_wrap "$m" "$n" ;;
      stop) if [ "$rollback" = 1 ]; then with_lock "$DL_LOCK" sh_stop_rollback; else with_lock "$DL_LOCK" sh_stop_wrap; fi ;;
      resume) with_lock "$HOLD_WAIT" sh_resume_wrap "$tok" ;;
    esac
    rc=$?; [ $rc = 75 ] && echo busy; exit $rc ;;
  hold)
    t=$(bb dd if=/dev/urandom bs=12 count=1 2>/dev/null | bb md5sum | bb cut -c1-24)
    with_lock "$HOLD_WAIT" wr "$ST/hold" "$t $(now) $(rd "$BOOTID")" || { echo busy; exit 75; }
    log "upgrade hold taken"; echo "$t"; exit 0 ;;
  reconcile) with_lock "$DL_LOCK" reconcile_body; rc=$?; [ $rc = 75 ] && echo busy; exit $rc ;;
  ensure)
    if [ "$1" = --once ]; then ensure_tick; exit 0; fi
    while ensure_tick; do bb sleep "$PROBE_EVERY"; done; exit 0 ;;
  *) bb sed -n '2,24p' "$SELF" >&2; exit 2 ;;
esac
