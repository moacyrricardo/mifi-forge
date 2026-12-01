# Why newui reverted to stock on reboot (2026-11-30, read-only investigation)

**Cause: the vendor app re-extracts its bundled web UI from the APK into the docroot on every boot,
overwriting any same-named file we deployed.** Our net-new files survive but are orphaned.

## Evidence (all read-only)
- The UI is served by the Android app **`com.mifiservice.hello`** (PID 1278, user `system`). The docroot
  `/data/data/com.mifiservice.hello/files/jetty/` is that app's private `files/` dir.
- `initmifiservice.sh` does NOT restore the UI (only USB/TTL/bridge/modem_at) — boot script ruled out.
- The APK **`/system/priv-app/MifiService.apk`** bundles the entire web UI under **`assets/jetty/`**
  (`index.html`, `main.html`, every stock html/js/css/img + the PDFs). This is the source of truth.
- After the reboot, docroot timestamps prove the re-extract:
  - **Every stock-named file** (`index.html`, `main.html`, `status.*`, `wifiSetting.*`, … ) has mtime
    **21:53 = boot time** → rewritten from the APK on startup. `index.html` is back to 4800 bytes (stock;
    newui's was 1773) with `<title>4G Modem</title>` + `js/index.js`.
  - **Our net-new files survived** at **20:08 = deploy time**: `css/nui.css` (20028 B) and all 11
    `js/nui/*.js` — because they don't exist in the APK, nothing overwrote them, and the app does not
    delete unknown extras.
  - Our `.stock` backups (`index.html.stock`, `main.html.stock`) are intact at 20:08.

## Mechanism
On app start (each boot), `com.mifiservice.hello` copies `assets/jetty/*` from the APK → `files/jetty/`,
**overwriting same-named files**. Our `index.html`/`main.html` use stock names, so they were reverted to
stock → the stock UI loads. `nui.css` + `js/nui/` remained but are unreferenced (dead) once index.html is stock.

## Implication for a PERSISTENT deploy (NOT done — investigation only)
To make newui survive reboots, one of:
1. **Repackage `MifiService.apk`** with newui swapped into `assets/jetty/` and reinstall (system priv-app;
   signing/remount considerations). Cleanest; backup the original APK first (already pulled to `dumps/apk/`).
2. **Boot hook / self-healing copy** — re-apply newui AFTER the app extracts (timing-sensitive; the app
   extracts when it starts, likely after `initmifiservice.sh`). A short delayed/watch copy is more robust.
3. **In-place APK file swap** in `/system/priv-app/` (keeps existing signature if not re-zipped with a new
   key; Android doesn't re-verify installed system-app signatures at boot) — risky, needs /system rw.

## Reassurance
This makes the file-copy deploy inherently non-persistent, i.e. **a reboot is an automatic, clean rollback
to stock.** Nothing is stuck. The stock APK is backed up at `dumps/apk/MifiService.apk` (12.7 MB).

## RESOLVED — persistence hook applied (2026-11-30, with user's go-ahead)
Chosen approach: **boot hook** (lower risk / reversible than APK repackage). Verified across a real reboot.

**Device changes made:**
1. Stash `/data/local/nui/` — newui files (index.html, main.html, css/nui.css, js/nui/*), `heal.sh`, and
   `initmifiservice.sh.orig` (backup of the original boot script).
2. `/system/bin/initmifiservice.sh` — appended a guarded, detached launch line at the very end:
   `[ -x /data/local/nui/heal.sh ] && busybox setsid /system/bin/sh /data/local/nui/heal.sh >/dev/null 2>&1 &`
   (original perms/owner/context preserved via in-place `cat >`; original md5 `11f0184e5dd31ec82288344294f11be9`,
   also saved in `dumps/initmifiservice.sh`).

**How it works:** `heal.sh` loops ~120s re-copying newui over the docroot every 3s, so it overwrites the
vendor app's one-time boot extraction of stock assets (which happens in the first few seconds). After the
window it stops; nothing re-extracts, so newui stays.

**Verification:** after `adb reboot`, ADB back in 18s; web came up as newui ("4G MiFi", js/nui served),
docroot index.html = 1773 B (newui). PASS.

**To DISABLE / reverse (fully):**
- Quick disable: `adb shell 'rm -rf /data/local/nui'` — the `[ -x ]` guard then makes the hook a no-op;
  next reboot serves stock.
- Full restore of the boot script: remount /system rw and `cat /data/local/nui/initmifiservice.sh.orig >
  /system/bin/initmifiservice.sh` (or from `dumps/initmifiservice.sh`), remount ro.
- A reboot after removing the stash reverts the live UI to stock on its own.
