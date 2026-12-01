#!/system/bin/sh
# Runs ON the MF800, as root. Restores the stock index.html/main.html saved by
# install-on-device.sh, with the ownership/mode Jetty needs (1000:1000, 0600), atomically.
# The new css/nui.css and js/nui/ are left in place; nothing links to them once rolled back.
# Env overrides (for testing off-device): J, CHOWN.
set -e
J=${J:-/data/data/com.mifiservice.hello/files/jetty}
CHOWN=${CHOWN:-chown}

for f in index.html main.html; do
  [ -f "$J/$f.stock" ] || { echo "missing $J/$f.stock: restore from webui-backup/ instead" >&2; exit 1; }
done
for f in main.html index.html; do
  cp "$J/$f.stock" "$J/$f.new"
  $CHOWN 1000:1000 "$J/$f.new"
  chmod 600 "$J/$f.new"
  mv "$J/$f.new" "$J/$f"
  echo "restored $f"
done
echo "stock UI restored"
