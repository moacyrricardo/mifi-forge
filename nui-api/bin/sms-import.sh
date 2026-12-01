#!/system/bin/sh
# Moves SMS saved by the nui-smsrx receiver app into the SMS inbox (content://sms/inbox). Runs as root.
#
# Why: this data-only firmware has no default SMS app, so nothing writes incoming SMS to the inbox.
# nui-smsrx saves each message as files/inbox/<ms>-<n>.msg, one line:
#   date_ms \t date_sent_ms \t base64(address) \t base64(body)
# Called by the sidecar on 3401/3405 and by heal.sh every 10 s. flock keeps runs from overlapping.
# Lives in /data/local/nui/bin, outside the httpd docroot (/data/local/nui/api).
BB=/system/bin/busybox
umask 077
RXD=/data/data/io.mififorge.smsrx/files/inbox
RUN=/data/local/nui/run
ls "$RXD"/*.msg >/dev/null 2>&1 || exit 0
"$BB" mkdir -p "$RUN"
(
  "$BB" flock -n 9 || exit 0
  for f in "$RXD"/*.msg; do
    [ -f "$f" ] || continue
    L=$("$BB" cat "$f")
    D=$("$BB" printf '%s' "$L" | "$BB" cut -f1); DS=$("$BB" printf '%s' "$L" | "$BB" cut -f2)
    "$BB" printf '%s%s' "$D" "$DS" | "$BB" grep -qE '^[0-9]+$' || { "$BB" mv "$f" "$f.bad"; continue; }
    A=$("$BB" printf '%s' "$L" | "$BB" cut -f3 | "$BB" base64 -d 2>/dev/null)
    B=$("$BB" printf '%s' "$L" | "$BB" cut -f4 | "$BB" base64 -d 2>/dev/null)
    /system/bin/content insert --uri content://sms/inbox --bind "address:s:$A" --bind "body:s:$B" \
      --bind "date:l:$D" --bind "date_sent:l:$DS" --bind read:i:0 --bind seen:i:0 >/dev/null 2>&1 \
      && "$BB" rm -f "$f"
  done
) 9>"$RUN/import.lock"
exit 0
