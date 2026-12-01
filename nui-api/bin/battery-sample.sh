#!/system/bin/sh
# Appends one battery reading to run/battery.log; heal.sh's background loop calls it every 60 s.
# Line: epoch_s uptime_s percent current_uA voltage_uV temp_decidegC status usb_online
#   current_uA > 0 = discharging, < 0 = charging (qpnp-linear-charger convention on the MF800).
# The UI's projections need average current over time; one instantaneous reading is too noisy.
# Keeps about 24 h (1440 lines).
BB=/system/bin/busybox
umask 022
B=/sys/class/power_supply/battery
L=/data/local/nui/run/battery.log
[ -r "$B/capacity" ] || exit 0
r() { "$BB" cat "$1" 2>/dev/null || echo 0; }
ST=$(r "$B/status" | "$BB" tr ' ' '_')
echo "$("$BB" date +%s) $("$BB" awk '{print int($1)}' /proc/uptime) $(r "$B/capacity") $(r "$B/current_now") $(r "$B/voltage_now") $(r "$B/temp") ${ST:-Unknown} $(r /sys/class/power_supply/usb/online)" >> "$L"
N=$("$BB" wc -l < "$L")
[ "$N" -gt 1600 ] && "$BB" tail -n 1440 "$L" > "$L.tmp" && "$BB" mv "$L.tmp" "$L"
exit 0
