#!/system/bin/sh
# udhcpc event script for the Wi-Fi uplink (spec 001 §3 step 8). udhcpc runs it with the event as $1 and
# the lease in the environment. It only sets wlan1's address and records the lease; it never touches
# the main routing table. A changed lease while one is held (a renewal, or udhcpc starting over after
# the lease ran out) is left in run/repeater/lease.pending; an unchanged one leaves wlan1 alone.
exec /system/bin/sh /data/local/nui/bin/repeater.sh dhcp-event "$@"
