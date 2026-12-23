#!/system/bin/sh
# udhcpc event script for the Wi-Fi uplink (spec 001 §3 step 8). udhcpc runs it with the event as $1 and
# the lease in the environment. It only sets wlan1's address and records the lease; it never touches
# the main routing table. A renewed lease that changed is left in run/repeater/lease.pending.
exec /system/bin/sh /data/local/nui/bin/repeater.sh dhcp-event "$@"
