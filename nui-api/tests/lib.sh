# Test harness for nui-api/bin/repeater.sh on a PC (sourced by repeater_test.sh; runs under busybox sh).
#
# A "world" directory stands in for the device: modules, con_mode, interfaces, processes, iptables
# chains, ip rules/routes, br0's address, tethering and the vendor app's reaction to the broadcast.
# Every device tool repeater.sh uses is a stub here, and "$BB" is a dispatcher that sends the
# applets with side effects (pidof, kill, wget, ping, nslookup, udhcpc, netstat, pgrep, httpd) to
# stubs and everything else (timeout, flock, sed, awk, ...) to the real busybox. Nothing touches the
# host network, real processes, or any device.
REAL_BB=${REAL_BB:-$(command -v busybox)}
T_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
REPEATER="$T_ROOT/nui-api/bin/repeater.sh"
TPASS=0; TFAIL=0; TCUR=""; TERRS=""

new_world() {
  W=$(mktemp -d "$T_RUNDIR/nui-world.XXXXXX")
  S="$W/stubs"; mkdir -p "$S" "$W/nui/bin" "$W/nui/run/repeater" "$W/nui/api/cgi-bin" "$W/net/br0" "$W/proc" "$W/procs" \
    "$W/dead" "$W/ipt/filter" "$W/ipt/mangle" "$W/ipt/nat" "$W/addr" "$W/aps" "$W/wpa" "$W/misc-wifi"
  echo 50000 > "$W/pidseq"; : > "$W/calls.log"
  for c in INPUT FORWARD OUTPUT; do : > "$W/ipt/filter/$c"; done
  : > "$W/ipt/mangle/PREROUTING"; : > "$W/ipt/nat/POSTROUTING"
  echo '-i br0 -j nui_acl_fwd' > "$W/ipt/filter/FORWARD"; : > "$W/ipt/filter/nui_acl_fwd"
  : > "$W/routes100"; : > "$W/iprules"
  printf '10.143.22.0/24 dev rmnet_data0\n192.168.100.0/24 dev br0\n' > "$W/routes_main"
  echo "test-boot-1" > "$W/boot_id"
  printf 'IP address HW type Flags HW address Mask Device\n192.168.100.101 0x1 0x2 aa:bb:cc:00:00:01 * br0\n' > "$W/arp"
  cat > "$W/mificonfig.json" <<'J'
{"WIFIssid":"MIFI-TEST","WIFIpassword":"hotspot-fake-pw","WIFIencrypt":4,"WIFIssidhidden":false,"WIFIchannel":11,"DHCPrangeLow":"192.168.100.100","DHCPrangeHigh":"192.168.100.200"}
J
  write_stubs
  export W NUI="$W/nui" BB="$S/bb" SH_CMD="$REAL_BB sh" SELF="$REPEATER" MIFICONFIG="$W/mificonfig.json" \
    WIFIDIR="$W/misc-wifi" MODULES="$W/modules" CON_MODE="$W/con_mode" SYSNET="$W/net" PROCFS="$W/proc" \
    BOOTID="$W/boot_id" ARP="$W/arp" DHCP_SCRIPT="$S/dhcp-script" SIDECAR="$S/sidecar" \
    IPTABLES="$S/iptables" IP="$S/ip" NDC="$S/ndc" AM="$S/am" INSMOD="$S/insmod" RMMOD="$S/rmmod" \
    HOSTAPD="$S/hostapd" HOSTAPD_CLI="$S/hostapd_cli" DUMPSYS="$S/dumpsys" IW="$S/iw" \
    WPA_SUPPLICANT="$S/wpa_supplicant" WPA_CLI="$S/wpa_cli" WPA_PASSPHRASE="$S/wpa_passphrase" \
    RULES_TIMEOUT=5 POLL=0.1 HANDOFF_WAIT=3 B_R3=3 DL_7=3 DL_8=3 DL_4=3 BACKOFF="120 300 600 1800" REAL_BB
  unset REPEATER_CRASH_AT
  world_stock
}
# Worlds are left in place (no recursive deletes from tests): one run = one directory under $TMPDIR.
T_RUNDIR=$(mktemp -d "${TMPDIR:-/tmp}/nui-tests.XXXXXX")
end_world() { W=""; }

# The stock vendor hotspot: AP-mode driver, netd's hostapd on wlan0, tethered, UI answering.
world_stock() {
  echo "wlan 1 0" > "$W/modules"; echo 1 > "$W/con_mode"
  mkdir -p "$W/net/wlan0"; echo AP > "$W/net/wlan0/type"
  echo "192.168.100.1/24" > "$W/addr/br0"
  touch "$W/tethered" "$W/ui_ok" "$W/ping_ok" "$W/dns_ok"
  "$S/_spawn" hostapd "/system/bin/hostapd /data/misc/wifi/hostapd.conf" >/dev/null
}
# add_ap <ssid> <password> <lease: ip mask router dns> [freq]
add_ap() {
  hx=$(printf '%s' "$1" | od -An -tx1 | tr -d ' \n'); mkdir -p "$W/aps/$hx"
  printf '%s:%s' "$1" "$2" | sha256sum | cut -c1-64 > "$W/aps/$hx/psk"
  echo "$3" > "$W/aps/$hx/lease"; echo "${4:-2437}" > "$W/aps/$hx/freq"
}
hex() { printf '%s' "$1" | od -An -tx1 | tr -d ' \n'; }

rep() { "$REAL_BB" sh "$REPEATER" "$@"; }
# wait_idle [secs]: until the radio lock is free (the background continuation has finished)
wait_idle() {
  n=0; lim=$(( ${1:-60} * 10 ))
  while [ $n -lt $lim ]; do
    ( flock -n 9 ) 9>"$NUI/run/repeater.lock" && return 0
    "$REAL_BB" sleep 0.1; n=$((n+1))
  done
  return 1
}
st() { cat "$NUI/run/repeater/$1" 2>/dev/null; }
chain_hooked() { [ -f "$W/ipt/$1/$2" ] && grep -q -- "-j $2\$" "$W/ipt/$1/$3"; }
running_procs() { for p in $(cat "$W/procs/$1" 2>/dev/null); do [ -d "$W/proc/$p" ] && echo "$p"; done; }

# ---- assertions
t_fail() { TFAIL=$((TFAIL+1)); TERRS="$TERRS
  $TCUR: $*"; echo "    FAIL: $*"; }
ok() { "$@" || { t_fail "expected success: $*"; return 1; }; }
no() { "$@" && { t_fail "expected failure: $*"; return 1; }; return 0; }
eq() { [ "$1" = "$2" ] || { t_fail "$3: got '$1', want '$2'"; return 1; }; }
has() { grep -q -- "$2" "$1" 2>/dev/null || { t_fail "$(basename "$1") lacks '$2'"; return 1; }; }
hasnt() { grep -q -- "$2" "$1" 2>/dev/null && { t_fail "$(basename "$1") contains '$2'"; return 1; }; return 0; }
t_run() { # t_run <name> <function>
  TCUR=$1; before=$TFAIL
  new_world
  "$2"
  # global invariants for every test
  [ -f "$W/violations" ] && t_fail "touched p2p0: $(cat "$W/violations")"
  if grep -rq "correct-horse\|wrong-horse\|hotspot-fake-pw" "$NUI" "$W/misc-wifi" 2>/dev/null; then
    t_fail "a plain password reached a file: $(grep -rl 'correct-horse\|wrong-horse\|hotspot-fake-pw' "$NUI" "$W/misc-wifi")"
  fi
  if [ "$TFAIL" = "$before" ]; then TPASS=$((TPASS+1)); echo "  ok   $1"; else echo "  FAIL $1"; fi
  end_world
}

write_stubs() {
  # ---- process table
  cat > "$S/_spawn" <<'X'
#!/bin/sh
p=$(cat "$W/pidseq"); echo $((p+1)) > "$W/pidseq"
mkdir -p "$W/proc/$p"; printf '%s' "$2" > "$W/proc/$p/cmdline"; printf 'Uid:\t9999\t9999\n' > "$W/proc/$p/status"
echo "$p" >> "$W/procs/$1"; echo "$p"
X
  printf '#!/bin/sh\nfor i in "$@"; do rm -f "$W/net/$i/type"; rmdir "$W/net/$i" 2>/dev/null; done; exit 0\n' > "$S/_ifdel"
  cat > "$S/bb-kill" <<'X'
#!/bin/sh
echo "kill $*" >> "$W/calls.log"
for a in "$@"; do case "$a" in -*|USR1|USR2|TERM|KILL) [ "$a" = USR1 ] && exit 0; continue ;; esac; [ -d "$W/proc/$a" ] && mv "$W/proc/$a" "$W/dead/$a"; done; exit 0
X
  cat > "$S/bb-pidof" <<'X'
#!/bin/sh
r=1; for p in $(cat "$W/procs/$1" 2>/dev/null); do [ -d "$W/proc/$p" ] && { printf '%s ' "$p"; r=0; }; done; [ $r = 0 ] && echo; exit $r
X
  printf '#!/bin/sh\n[ -f "$W/ui_ok" ]\n' > "$S/bb-wget"
  printf '#!/bin/sh\necho "ping $*" >> "$W/calls.log"; [ -f "$W/ping_ok" ]\n' > "$S/bb-ping"
  printf '#!/bin/sh\n[ -f "$W/dns_ok" ]\n' > "$S/bb-nslookup"
  printf '#!/bin/sh\nexit 0\n' > "$S/bb-netstat"; cp "$S/bb-netstat" "$S/bb-pgrep"; cp "$S/bb-netstat" "$S/bb-httpd"
  cat > "$S/bb-udhcpc" <<'X'
#!/bin/sh
echo "udhcpc $*" >> "$W/calls.log"
pf=""; while [ $# -gt 0 ]; do [ "$1" = -p ] && pf=$2; shift; done
p=$("$W/stubs/_spawn" udhcpc "udhcpc -i wlan1"); [ -n "$pf" ] && echo "$p" > "$pf"
s=$(cat "$W/wpa/ssid" 2>/dev/null); [ -f "$W/aps/$s/lease" ] || exit 0
set -- $(cat "$W/aps/$s/lease")
ip=$1 subnet=$2 router=$3 dns=$4 $SH_CMD "$SELF" dhcp-event bound; exit 0
X
  cat > "$S/bb" <<'X'
#!/bin/sh
case "$1" in
  pidof|wget|ping|nslookup|udhcpc|kill|netstat|pgrep|httpd) a=$1; shift; exec "$W/stubs/bb-$a" "$@" ;;
  flock) shift; exec flock "$@" ;;
  brctl) echo "brctl $*" >> "$W/calls.log"; [ "$2 $3 $4" = "addif br0 wlan0" ] && [ -n "$("$W/stubs/bb-pidof" hostapd)" ] && touch "$W/tethered"; exit 0 ;;   # Debian/Ubuntu busybox has no flock applet; util-linux takes the same "flock [-n] FD"
esac
exec "$REAL_BB" "$@"
X
  # ---- iptables: chains are files of rule lines ($W/ipt/<table>/<chain>)
  cat > "$S/iptables" <<'X'
#!/bin/sh
echo "iptables $*" >> "$W/calls.log"
[ -f "$W/ipt_hang" ] && sleep 3     # a stuck iptables: the guard's critical section hits its timeout
t=filter; [ "$1" = -t ] && { t=$2; shift 2; }
op=$1; c=$2; shift 2; d="$W/ipt/$t"; f="$d/$c"
case "$op" in
  -N) [ -f "$f" ] && exit 1; : > "$f" ;;
  -X) [ -f "$f" ] || exit 1; [ -s "$f" ] && exit 1; grep -lq -- "-j $c\$" "$d"/* 2>/dev/null && exit 1; rm "$f" ;;
  -F) [ -f "$f" ] || exit 1; : > "$f" ;;
  -A) [ -f "$f" ] || exit 1; case "$*" in *"-m owner"*) [ -f "$W/no_owner" ] && exit 1 ;; esac; echo "$*" >> "$f" ;;
  -I) [ -f "$f" ] || exit 1; pos=1; case "$1" in [0-9]*) pos=$1; shift ;; esac
      awk -v p="$pos" -v r="$*" 'NR==p{print r; done=1} {print} END{if(!done) print r}' "$f" > "$f.n"; mv "$f.n" "$f" ;;
  -D) [ -f "$f" ] || exit 1; grep -qxF -- "$*" "$f" || exit 1
      awk -v r="$*" '!g && $0==r {g=1; next} {print}' "$f" > "$f.n"; mv "$f.n" "$f" ;;
  -C) [ -f "$f" ] && grep -qxF -- "$*" "$f" ;;
  -S) [ -f "$f" ] || exit 1; sed "s/^/-A $c /" "$f" ;;
  *) exit 2 ;;
esac
X
  # ---- ip: addresses, table-100 routes, rules
  cat > "$S/ip" <<'X'
#!/bin/sh
echo "ip $*" >> "$W/calls.log"
[ "$1" = -4 ] && shift
case "$1 $2" in
  "addr show") [ -f "$W/addr/$4" ] && echo "    inet $(cat "$W/addr/$4") scope global $4"; exit 0 ;;
  "addr flush") rm -f "$W/addr/$4"   # as the kernel does: the last IPv4 address gone takes every route through the device
                grep -v " dev $4\$" "$W/routes100" > "$W/r.n"; mv "$W/r.n" "$W/routes100"; exit 0 ;;
  "addr add") [ -f "$W/addr_add_fail" ] && [ "$5" = br0 ] && exit 2; echo "$3" > "$W/addr/$5"; exit 0 ;;
  "link show") [ -d "$W/net/$3" ] || exit 1   # as on the MF800: wlan0 is enslaved to br0 while tethered
               m=""; [ "$3" = wlan0 ] && [ -f "$W/tethered" ] && m=" master br0"
               if [ -f "$W/net/$3/down" ]; then echo "33: $3: <BROADCAST,MULTICAST> mtu 1500 qdisc mq$m state DOWN"
               else echo "33: $3: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc mq$m state UP"; fi; exit 0 ;;
  "link set") [ -d "$W/net/$3" ] || exit 1; [ -f "$W/iplink_fail" ] && exit 2   # a link change that doesn't take
              if [ "$4" = down ]; then touch "$W/net/$3/down"; else rm -f "$W/net/$3/down"; fi; exit 0 ;;
esac
case "$1" in
  route)
    op=$2; shift 2; spec=$(echo "$*" | sed 's/ table 100$//')
    case "$op" in
      show) [ "$1" = table ] && cat "$W/routes100" || cat "$W/routes_main" ;;
      add|replace) [ -f "$W/route_fail" ] && exit 2   # a route the kernel refuses
                   k=$(echo "$spec" | awk '{print $1, $2}'); grep -vF "$k" "$W/routes100" > "$W/r.n"; echo "$spec" >> "$W/r.n"; mv "$W/r.n" "$W/routes100" ;;
      del) grep -qxF "$spec" "$W/routes100" || exit 1; grep -vxF "$spec" "$W/routes100" > "$W/r.n"; mv "$W/r.n" "$W/routes100" ;;
    esac ;;
  rule)
    case "$2" in
      show) cat "$W/iprules" ;;
      add) [ -f "$W/iprule_fail" ] && exit 2; shift 2; pref=""; sel=""; while [ $# -gt 0 ]; do if [ "$1" = pref ]; then pref=$2; shift; else sel="$sel $1"; fi; shift; done
           printf '%s:\t%s\n' "$pref" "$sel" >> "$W/iprules" ;;
      del) grep -q "^$4:" "$W/iprules" || exit 1; awk -v p="$4:" '!g && $1==p {g=1; next} {print}' "$W/iprules" > "$W/i.n"; mv "$W/i.n" "$W/iprules" ;;
    esac ;;
esac
exit 0
X
  # ---- radio: iw, insmod, rmmod, the vendor app (am), netd (ndc), hostapd
  cat > "$S/iw" <<'X'
#!/bin/sh
echo "iw $*" >> "$W/calls.log"
case " $* " in *" p2p0 "*) echo "iw $*" >> "$W/violations"; exit 1 ;; esac
case "$*" in
  "dev wlan0 info") [ -d "$W/net/wlan0" ] && echo "	type $(cat "$W/net/wlan0/type")" ;;
  "dev wlan0 set type __ap") echo AP > "$W/net/wlan0/type"; echo 1 > "$W/con_mode" ;;   # as on the MF800: retyping wlan0 to AP flips con_mode
  "dev wlan0 interface add wlan1 type __p2pcl") [ "$(cat "$W/net/wlan0/type")" = AP ] || exit 1; mkdir -p "$W/net/wlan1" ;;
  "dev wlan1 del") rmdir "$W/net/wlan1" 2>/dev/null ;;
  "dev wlan1 scan") cat "$W/scan.txt" 2>/dev/null ;;
esac
exit 0
X
  cat > "$S/insmod" <<'X'
#!/bin/sh
echo "insmod $*" >> "$W/calls.log"
echo "wlan 1 0" > "$W/modules"; echo 0 > "$W/con_mode"; mkdir -p "$W/net/wlan0" "$W/net/p2p0"; echo managed > "$W/net/wlan0/type"
X
  cat > "$S/rmmod" <<'X'
#!/bin/sh
echo "rmmod $*" >> "$W/calls.log"
[ -f "$NUI/run/repeater.on" ] && echo "rmmod with the flag still present" >> "$W/calls.log"
[ -f "$W/rmmod_hang" ] && sleep 60
: > "$W/modules"; rm -f "$W/con_mode"; "$W/stubs/_ifdel" wlan0 wlan1 p2p0
X
  cat > "$S/am" <<'X'
#!/bin/sh
echo "am $*" >> "$W/calls.log"
while [ -f "$W/am_block" ]; do sleep 0.1; done
case "$*" in
  *"--ez on true"*)   # the patched vendor app stands aside: hotspot down through Android, driver unloaded
    [ -f "$W/ap_orphan" ] && exit 0   # as on the MF800 after a netd restart: Android no longer owns that hostapd
    for p in $(cat "$W/procs/hostapd" 2>/dev/null); do [ -d "$W/proc/$p" ] && ! grep -q nui-hostapd "$W/proc/$p/cmdline" 2>/dev/null && mv "$W/proc/$p" "$W/dead/$p"; done
    : > "$W/modules"; rm -f "$W/con_mode" "$W/tethered"; "$W/stubs/_ifdel" wlan0 p2p0 ;;
  *"--ez on false"*)  # HandleBindCommand: the stock hotspot comes back
    [ -f "$W/vendor_dead" ] && exit 0
    if [ -f "$W/ap_stuck" ]; then  # as on the MF800: Android loads the driver but hostapd never starts
      echo "wlan 1 0" > "$W/modules"; echo 1 > "$W/con_mode"; mkdir -p "$W/net/wlan0"; echo AP > "$W/net/wlan0/type"; exit 0
    fi
    echo "wlan 1 0" > "$W/modules"; echo 1 > "$W/con_mode"; mkdir -p "$W/net/wlan0"; echo AP > "$W/net/wlan0/type"
    "$W/stubs/bb-pidof" hostapd >/dev/null || "$W/stubs/_spawn" hostapd "/system/bin/hostapd /data/misc/wifi/hostapd.conf" >/dev/null
    touch "$W/tethered" ;;
esac
X
  cat > "$S/ndc" <<'X'
#!/bin/sh
echo "ndc $*" >> "$W/calls.log"
case "$*" in
  "tether interface list") [ -f "$W/tethered" ] && echo "111 0 br0"; echo "200 0 Interface list completed" ;;
  "tether dns list") echo "112 0 10.11.12.13"; echo "200 0 Dns list completed" ;;
  "softap stopap") for p in $(cat "$W/procs/hostapd" 2>/dev/null); do [ -d "$W/proc/$p" ] && ! grep -q nui-hostapd "$W/proc/$p/cmdline" 2>/dev/null && mv "$W/proc/$p" "$W/dead/$p"; done
                   rm -f "$W/tethered"; echo "214 0 Ok" ;;
  "softap startap") [ -f "$W/ndc_hang" ] && sleep 30                                      # a netd that never answers
                    [ -f "$W/vendor_dead" ] && { echo "400 0 Softap failed"; exit 0; }   # the whole stock path is broken
                    "$W/stubs/bb-pidof" hostapd >/dev/null || "$W/stubs/_spawn" hostapd "/system/bin/hostapd /data/misc/wifi/hostapd.conf" >/dev/null
                    echo "214 0 Ok" ;;
esac
exit 0
X
  cat > "$S/hostapd" <<'X'
#!/bin/sh
echo "hostapd $*" >> "$W/calls.log"
pf=""; conf=""; while [ $# -gt 0 ]; do case "$1" in -P) pf=$2; shift ;; -*) ;; *) conf=$1 ;; esac; shift; done
cp "$conf" "$W/hostapd.conf.seen"
p=$("$W/stubs/_spawn" hostapd "/system/bin/hostapd -B $conf"); [ -n "$pf" ] && echo "$p" > "$pf"; exit 0
X
  cat > "$S/hostapd_cli" <<'X'
#!/bin/sh
for p in $(cat "$W/procs/hostapd" 2>/dev/null); do [ -d "$W/proc/$p" ] && grep -q nui-hostapd "$W/proc/$p/cmdline" && { echo state=ENABLED; exit 0; }; done; exit 1
X
  # ---- uplink: wpa_supplicant, wpa_cli, wpa_passphrase (fake psk = sha256("ssid:password"))
  cat > "$S/wpa_supplicant" <<'X'
#!/bin/sh
echo "wpa_supplicant $*" >> "$W/calls.log"
pf=""; conf=""; lf=""
while [ $# -gt 0 ]; do case "$1" in -P) pf=$2; shift ;; -c) conf=$2; shift ;; -f) lf=$2; shift ;; esac; shift; done
[ -f "$W/wpa_start_fails" ] && exit 1   # the uplink process can't start (crash, bad state)
p=$("$W/stubs/_spawn" wpa_supplicant "wpa_supplicant -i wlan1"); echo "$p" > "$pf"
s=$(sed -n 's/^[[:space:]]*ssid=//p' "$conf" | head -1); k=$(sed -n 's/^[[:space:]]*psk=//p' "$conf" | head -1)
echo "$s" > "$W/wpa/ssid"; echo SCANNING > "$W/wpa/state"
[ -d "$W/aps/$s" ] || exit 0
cp "$W/aps/$s/freq" "$W/wpa/freq"
if [ "$k" = "$(cat "$W/aps/$s/psk")" ]; then echo COMPLETED > "$W/wpa/state"
else echo "CTRL-EVENT-SSID-TEMP-DISABLED id=0 auth_failures=1 duration=10 reason=WRONG_KEY" >> "$lf"; fi
X
  cat > "$S/wpa_cli" <<'X'
#!/bin/sh
echo "wpa_cli $*" >> "$W/calls.log"
eval "c=\${$#}"
alive=""; for p in $(cat "$W/procs/wpa_supplicant" 2>/dev/null); do [ -d "$W/proc/$p" ] && alive=$p; done
case "$c" in
  status) [ -n "$alive" ] || exit 1; echo "wpa_state=$(cat "$W/wpa/state")"; echo "freq=$(cat "$W/wpa/freq" 2>/dev/null)"
          echo "ssid=$(cat "$W/wpa/ssid" | sed 's/../\\x&/g' | xargs -0 printf '%b')" ;;
  terminate) [ -f "$W/wpa_slow_stop" ] && sleep "$(cat "$W/wpa_slow_stop")"   # a slow teardown (step 4')
             [ -n "$alive" ] && mv "$W/proc/$alive" "$W/dead/$alive" ;;
  signal_poll) echo "RSSI=-62" ;;
esac
exit 0
X
  cat > "$S/wpa_passphrase" <<'X'
#!/bin/sh
IFS= read -r pw
printf 'network={\n\tssid="%s"\n\t#psk="%s"\n\tpsk=%s\n}\n' "$1" "$pw" "$(printf '%s:%s' "$1" "$pw" | sha256sum | cut -c1-64)"
X
  printf '#!/bin/sh\ncat "$NUI/run/repeater/lan" 2>/dev/null >> "$W/sidecar.log" || echo default >> "$W/sidecar.log"\n' > "$S/sidecar"
  printf '#!/bin/sh\nexec $SH_CMD "$SELF" dhcp-event "$@"\n' > "$S/dhcp-script"
  printf '#!/bin/sh\nexit 0\n' > "$S/dumpsys"
  chmod 755 "$S"/*
}
