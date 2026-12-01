# MF800 4G MiFi — SMS Management Design & Live Stack Verification

> **Scope:** Implementation-ready design for full SMS management in [`newui/`](../newui/README.md) (inbox, threads, read/unread state, unread nav badge, multipart compose/reply, carrier shortcode helper, delete) building on [`findings/ui-improve.md`](ui-improve.md) §5B / Phase 2.7 (`funcNo 3401–3405` via the `nui-api` sidecar), backed by strictly **read-only** live verification on the MF800-V2.4 (Qualcomm MSM8916, Android 4.4.4 / API 19, `uid=0`, SELinux `Enforcing`, **no SIM inserted**).
>
> **Safety compliance:** Zero writes, flashes, or config changes were made to the device. `/dev/smdcntl*` was never opened (soft-hang hazard per [`NOTES.md`](../NOTES.md)).

---

## 1. Feasibility Verdict & Live Read-Only Evidence

### Verdict: **FEASIBLE (High Confidence — Ready to Build)**

Every subsystem required for SMS inbox reading, read/unread & delete mutations, and outbound multipart SMS transmission is present and running on the live MF800-V2.4 — with **zero dependency on `/dev/smdcntl*`**. Live read-only inspection also uncovered **four concrete device-specific behaviors** that refine [`findings/ui-improve.md`](ui-improve.md) §5B and prevent real implementation bugs:

1. **SQLite 3.7.11 rejects `-readonly`; use URI `file:...?mode=ro` instead.** `/system/xbin/sqlite3` is version `3.7.11` (2012-03-20), which predates the `-readonly` CLI flag (added in 3.22.0) and `-json` (3.33.0). However, it **is** compiled with `SQLITE_USE_URI`, so `"file:/data/data/com.android.providers.telephony/databases/mmssms.db?mode=ro"` opens `mmssms.db` strictly read-only without touching the database or its rollback journal.
2. **Mutations MUST go through `/system/bin/content`, never raw SQLite writes.** The live `mmssms.db` schema has `AFTER INSERT` and `AFTER UPDATE` triggers on `sms` to maintain `threads`, **but no `AFTER DELETE` trigger** to recalculate `threads.message_count`/`snippet` or prune empty threads. `TelephonyProvider`'s `SmsProvider.delete()` handles that in Java and dispatches `ContentResolver.notifyChange()`.
3. **Android 4.4's `SMSDispatcher` auto-persists sent messages for non-default callers — do NOT double-insert.** Disassembling live `/system/framework/telephony-common.jar` proves `SmsApplication.shouldWriteMessageForPackage()` returns `true` for our `app_process` helper (which is not `com.android.mms`), so `SMSDispatcher$SmsTracker.writeSentMessage()` automatically inserts the combined message into `content://sms/sent`. Manually inserting a row from `nui-sms.dex` would create duplicate sent entries.
4. **Radio logcat leaks outbound SMS text on this `userdebug` build.** Disassembly of live `IccSmsInterfaceManager.sendMultipartText()` shows it logs `"sendMultipartText: destAddr=..., part[i]=..."` via `Rlog`. Diagnostics endpoint `3502` must explicitly scrub these lines so OTPs and message bodies never leak into troubleshoot exports.

> **Pending SIM validation:** Because no SIM is currently inserted (`gsm.sim.state = ABSENT`, 0 rows in `mmssms.db`), live over-the-air TX/RX cannot be exercised yet. Everything up to the RIL boundary (`mmssms.db`, `TelephonyProvider`, `com.android.mms` `SMS_DELIVER`, `isms` Binder, `rild`, `app_process`, `AppOps`) is confirmed live; Section 6 defines the exact SIM-less verification and post-SIM acceptance tests.

---

### Quoted Live Device Evidence (All Read-Only, 2026-11-30)

#### 1.1 Environment, `mmssms.db` Files & Binaries
```text
$ adb shell 'id; getenforce; ls -laZ /data/data/com.android.providers.telephony/databases/'
uid=0(root) gid=0(root) context=u:r:shell:s0
Enforcing
-rw-rw---- radio    radio             u:object_r:radio_data_file:s0 cdmacalloption.db
-rw------- radio    radio             u:object_r:radio_data_file:s0 cdmacalloption.db-journal
-rw-rw---- radio    radio             u:object_r:radio_data_file:s0 mmssms.db
-rw------- radio    radio             u:object_r:radio_data_file:s0 mmssms.db-journal
-rw-rw---- radio    radio             u:object_r:radio_data_file:s0 telephony.db
-rw------- radio    radio             u:object_r:radio_data_file:s0 telephony.db-journal

$ adb shell 'ls -l /data/data/com.android.providers.telephony/databases/mmssms.db*'
-rw-rw---- radio    radio      106496 1970-01-01 21:00 mmssms.db
-rw------- radio    radio        8720 1970-01-01 21:00 mmssms.db-journal

$ adb shell 'ls -l /system/bin/app_process /system/bin/dalvikvm /system/xbin/sqlite3 /system/bin/content'
-rwxr-xr-x root     shell        9560 2023-08-22 23:56 app_process
-rwxr-xr-x root     shell        9504 2023-08-22 23:52 dalvikvm
-rwxr-xr-x root     shell       36852 2023-08-22 23:53 sqlite3
-rwxr-xr-x root     shell         207 2023-08-22 23:38 content

$ adb shell 'cat /system/bin/content'
# Script to start "content" on the device, which has a very rudimentary shell.
base=/system
export CLASSPATH=$base/framework/content.jar
exec app_process $base/bin com.android.commands.content.Content "$@"
```

#### 1.2 SQLite 3.7.11 `-readonly` Check & URI `mode=ro` Verification
```text
$ adb shell '/system/xbin/sqlite3 -version'
3.7.11 2012-03-20 11:35:50 00bb9c9ce4f465e6ac321ced2a9d0062dc364669

$ adb shell '/system/xbin/sqlite3 -readonly :memory: "SELECT 1;"'
/system/xbin/sqlite3: Error: unknown option: -readonly
Use -help for a list of options.

$ adb shell '/system/xbin/sqlite3 "file:/data/data/com.android.providers.telephony/databases/mmssms.db?mode=ro" "PRAGMA database_list; PRAGMA journal_mode;"'
0|main|/data/data/com.android.providers.telephony/databases/mmssms.db
delete

$ adb shell '/system/xbin/sqlite3 "file:/data/data/com.android.providers.telephony/databases/mmssms.db?mode=ro" ".tables"'
addr                 pdu                  threads
android_metadata     pending_msgs         words
attachments          rate                 words_content
canonical_addresses  raw                  words_segdir
drm                  sms                  words_segments
part                 sr_pending
```
After all read-only queries, `ls -l .../mmssms.db*` remained identical (`106496` B / `8720` B, `1970-01-01 21:00`, `radio:radio`).

#### 1.3 Confirmed `mmssms.db` Schema (`sms`, `threads`, `canonical_addresses`) & Triggers
```sql
-- .schema sms
CREATE TABLE sms (
  _id INTEGER PRIMARY KEY,
  thread_id INTEGER,
  address TEXT,
  person INTEGER,
  date INTEGER,
  date_sent INTEGER DEFAULT 0,
  protocol INTEGER,
  read INTEGER DEFAULT 0,
  status INTEGER DEFAULT -1,
  type INTEGER,
  reply_path_present INTEGER,
  subject TEXT,
  body TEXT,
  service_center TEXT,
  locked INTEGER DEFAULT 0,
  sub_id INTEGER DEFAULT 0,
  error_code INTEGER DEFAULT 0,
  seen INTEGER DEFAULT 0,
  pri INTEGER DEFAULT -1
);
CREATE INDEX typeThreadIdIndex ON sms (type, thread_id);

-- .schema threads
CREATE TABLE threads (
  _id INTEGER PRIMARY KEY AUTOINCREMENT,
  date INTEGER DEFAULT 0,
  message_count INTEGER DEFAULT 0,
  recipient_ids TEXT,
  snippet TEXT,
  snippet_cs INTEGER DEFAULT 0,
  read INTEGER DEFAULT 1,
  type INTEGER DEFAULT 0,
  error INTEGER DEFAULT 0,
  has_attachment INTEGER DEFAULT 0
);

-- .schema canonical_addresses
CREATE TABLE canonical_addresses (
  _id INTEGER PRIMARY KEY AUTOINCREMENT,
  address TEXT
);
```
Live triggers on `sms`:
- `sms_update_thread_on_insert` (`AFTER INSERT` — updates `threads.date`, `snippet`, `message_count`, `read`)
- `sms_update_thread_date_subject_on_update` (`AFTER UPDATE OF date, body, type`)
- `sms_update_thread_read_on_update` (`AFTER UPDATE OF read` — recomputes `threads.read`)
- `update_threads_error_on_update_sms` (`AFTER UPDATE OF type` — increments/decrements `threads.error` for `type=5`)
- `sms_words_update` / `sms_words_delete` (FTS table `words`)
- *(No `AFTER DELETE` trigger on `threads` — handled by `TelephonyProvider` Java code.)*

Current row counts (no SIM): `sms|0`, `threads|0`, `canonical_addresses|0`.

#### 1.4 `content query`, Binder `isms`, Packages, `AppOps` & `getprop`
```text
$ adb shell '/system/bin/content query --uri content://sms/'
No result found.

$ adb shell '/system/bin/content query --uri "content://mms-sms/conversations?simple=true"'
No result found.

$ adb shell 'service list | /system/bin/busybox grep -iE "isms|sms|phone|telephony"'
3	phone: [com.android.internal.telephony.ITelephony]
4	isms: [com.android.internal.telephony.ISms]
5	iphonesubinfo: [com.android.internal.telephony.IPhoneSubInfo]
6	simphonebook: [com.android.internal.telephony.IIccPhoneBook]
64	telephony.registry: [com.android.internal.telephony.ITelephonyRegistry]

$ adb shell 'service check isms'
Service isms: found

$ adb shell 'dumpsys appops | /system/bin/busybox grep -A 3 "Uid 0:"'
  Uid 0:
    Package root:
      READ_SMS: mode=0; time=+34s970ms ago; duration=0

$ adb shell 'settings get secure sms_default_application'
null

$ adb shell 'dumpsys package com.android.mms | /system/bin/busybox grep -E "SMS_DELIVER|enabled=|pkg=|userId="'
      android.provider.Telephony.SMS_DELIVER:
          Action: "android.provider.Telephony.SMS_DELIVER"
    userId=10006 gids=[3003, 1028, 1015]
    pkg=Package{41e94358 com.android.mms}
    User 0:  installed=true blocked=false stopped=false notLaunched=false enabled=0
```
Relevant radio/SMS properties (`getprop`) and running processes:
```text
[gsm.current.phone-type]: [1]
[gsm.sim.state]: [ABSENT]
[gsm.version.baseband]: [MD8610 1935 14W23]
[gsm.version.ril-impl]: [Qualcomm RIL 1.0]
[init.svc.ril-daemon]: [running]
[persist.radio.alk_msim]: [0]
[persist.radio.alk_sim_slot]: [1]
[persist.radio.calls.on.ims]: [0]
[persist.radio.jbims]: [0]
[persist.radio.mt_sms_ack]: [20]
[persist.radio.multisim.config]: [ssss]
[rild.libargs]: [-d /dev/smd0]
[rild.libpath]: [/system/vendor/lib/libril-qc-qmi-1.so]

radio     182   1     ... /system/bin/rild
radio     968   184   ... com.android.phone
system    1280  184   ... com.mifiservice.hello
```
Note: `rild` talks to the modem over `/dev/smd0` and QMI internally. All SMS operations go through Android Binder (`isms`, `SmsProvider`) and read-only SQLite — **never touching `/dev/smdcntl*`**. Also confirmed: `/sys/class/leds/sms/brightness` exists (currently `0`), and `com.android.mms` is enabled with `SMS_DELIVER` so KitKat's `SmsApplication.getDefaultSmsApplication()` automatically routes incoming SMS into `mmssms.db`.

#### 1.5 Verified `SmsManager`, `IccSmsInterfaceManager` & `SmsApplication` Bytecode (`/system/framework/telephony-common.jar`)
```text
Class descriptor  : 'Landroid/telephony/SmsManager;'
  getDefault ()Landroid/telephony/SmsManager;
  divideMessage (Ljava/lang/String;)Ljava/util/ArrayList;
  sendMultipartTextMessage (Ljava/lang/String;Ljava/lang/String;Ljava/util/ArrayList;Ljava/util/ArrayList;Ljava/util/ArrayList;)V
  sendTextMessage (Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Landroid/app/PendingIntent;Landroid/app/PendingIntent;)V
  RESULT_ERROR_GENERIC_FAILURE, RESULT_ERROR_RADIO_OFF, RESULT_ERROR_NULL_PDU,
  RESULT_ERROR_NO_SERVICE, RESULT_ERROR_LIMIT_EXCEEDED, RESULT_ERROR_FDN_CHECK_FAILURE

[034838] SmsManager.sendMultipartTextMessage -> ServiceManager.getService("isms")
  -> ISms$Stub.asInterface(...) -> ISms.sendMultipartText(ActivityThread.currentPackageName(), ...)

[0434a8] IccSmsInterfaceManager.sendMultipartText:
  enforceCallingPermission("android.permission.SEND_SMS", ...)
  log("sendMultipartText: destAddr=" + dest + ", srAddr=" + sc + ", part[" + i + "]=" + part)
  mAppOps.noteOp(20 /* OP_SEND_SMS */, Binder.getCallingUid(), callingPackage)

[05d28c] SmsApplication.shouldWriteMessageForPackage(packageName, context):
  if (packageName == null) return true;
  if (packageName.equals(defaultSmsPackage)) return false;
  if (packageName.equals("com.android.bluetooth")) return false;
  return true;  // -> SMSDispatcher$SmsTracker.writeSentMessage(mContext) runs automatically!
```

---

## 2. UI/UX Design for `newui/`

Follows every existing [`newui/`](../newui/README.md) convention: plain ES2017 IIFE modules (zero build step, zero CDN), `U.esc()` on all untrusted strings, `t()` EN/中文 dictionary in [`i18n.js`](../newui/js/nui/i18n.js), `U.icon()` inline SVG sprite in [`ui.js`](../newui/js/nui/ui.js), `U.modal` / `U.toast` / `U.copy` / `U.poll`, and `newui/css/nui.css` design tokens (light + dark themes).

### 2.1 Files to Add / Update in `newui/`
| File | Change |
|---|---|
| `newui/js/nui/page-sms.js` *(new)* | `#sms` page: thread list, thread conversation detail, inline reply, new-message composer, live GSM-7/UCS-2 multipart counter, carrier-shortcode chips, mark-read/unread, delete, empty/no-SIM states |
| `newui/main.html` | Add `<script src="js/nui/page-sms.js"></script>` after `page-system.js` |
| `newui/js/nui/ui.js` | Add 4 inline SVG sprite paths: `sms` (chat bubble), `send` (paper plane), `trash` (delete bin), `mail` (unread envelope) |
| `newui/js/nui/api.js` | Route `funcNo >= 3000` to `nui-api` sidecar (`:8088/cgi-bin/api`) with `sessionStorage.nui_token`, add `API.auth` (`3000`) and `API.sms` (`3401–3405`) namespace matching `API.acl` |
| `newui/js/nui/login.js` | After stock `1000` succeeds, best-effort call `API.auth.mint(u, p)` (`3000`) to obtain `nui_token` (never blocks login if sidecar is absent!) |
| `newui/js/nui/app.js` | Add `sms` route under `Connection`, add `NUI.smsUnread` badge state + 30 s `3405` background poller, render unread badge in sidebar, `More` sheet, `More` tab dot, and clickable header pill when `unread > 0` |
| `newui/css/nui.css` | Add `/* ---------- sms ---------- */` rules (master-detail split grid ≥ 901 px, stacked drill-down ≤ 900 px, bubbles, unread dot, shortcode chip bar, sticky reply box, mobile 320 px safe) |
| `newui/js/nui/i18n.js` | Add EN → 中文 translations for all new SMS strings |
| `newui/js/nui/mock.js` | Add `3000` + `3401–3405` mock handlers & realistic multi-thread fixtures (including XSS, CJK/emoji, multipart, and failed-message rows) |

### 2.2 Navigation Placement & Unread Badge (Responsive)

Existing [`app.js`](../newui/js/nui/app.js) already uses **5 bottom tabs** on mobile (`≤ 820px`): `Overview`, `Network`, `Wi-Fi`, `Devices`, `More`. Adding a 6th tab would shrink each tab to 53 px on a 320 px screen. Instead:

- **Desktop sidebar (`≥ 821px`):** Placed in `ROUTES` under `group: 'Connection'` right after `SIM card`:
  ```js
  { id: 'sms', icon: 'sms', label: 'Messages', group: 'Connection', addon: 'sms' }
  ```
  Shows `.badge` (brand accent) with `NUI.smsUnread` (`1`–`99+`; hidden when `0`).
- **Mobile bottom tab bar + `More` sheet (`≤ 820px`):**
  - `Messages` is the **first item** inside the `More` bottom sheet (`#sheetRoot`) with its full `.badge` count.
  - The `More` bottom-tab button shows a compact corner dot/pill whenever `NUI.smsUnread > 0` (via `badge('more')`), so unread SMS are visible from any page without crowding the 5-tab bar.
  - **One-tap header shortcut:** Whenever `NUI.smsUnread > 0`, `renderPills()` in `app.js` prepends a clickable `<a class="pill ok" href="#sms">` showing `U.icon('sms') + NUI.smsUnread` (always visible on both mobile and desktop — lets a phone user jump straight to an arriving 2FA OTP in a single tap).
- **Overview (`#home`) teaser:** No clutter when `unread === 0`; when `NUI.smsUnread > 0`, show a compact info alert or stat link (`"2 unread messages → Open Messages"`).
- **Badge polling & zero DOM churn:** `app.js` runs `U.poll(pollSmsBadge, 30000, { delay: 1500 })` calling `API.sms.unread()` (`3405`). `NUI.refreshBadges()` extends its diff key to `U.ss('nui_defpw') + '|' + NUI.clientCount + '|' + NUI.smsUnread + '|' + API.sms.available` so `renderChrome()` only runs when a value actually changes.

### 2.3 Responsive Layout Sketches

#### Desktop (`≥ 901px`, e.g. 1280 px) — Master-Detail Split Pane
```text
+------------------------------------------------------------------------------+
| 4G MiFi                       [💬 2] [|||| LTE] [Carrier] [● Online] [🔋75%] |
+------------------+-----------------------------------------------------------+
| Overview         | Messages                          Updated 4s ago  [↻] [+ New]
|                  |-----------------------------------------------------------+
| CONNECTION       | [ All (4) | Unread (2) ]    |  +15550199        [✓ Read][🗑]
|   Mobile network |-----------------------------|-----------------------------|
|   SIM card       | ● Carrier-Info         2m   |  Your 4G data balance is    |
| ▶ Messages   [2] |   Your 4G data balance is…  |  4.2 GB remaining until…    |
|                  |-----------------------------|                   14:20     |
| WI-FI            | ● 8888                 1h   |                           |
|   Wi-Fi network  |   Your verification code…   |        BAL                  |
|   Connected [5]  |-----------------------------|              14:19 · Sent ✓ |
|                  |   +15550199           Mon   |                             |
| SYSTEM           |   You: BAL                  |  [Failed] Could not deliver |
|   Device         |-----------------------------|              14:18 [Retry]  |
|   Admin pw   [!] |   [ Load more threads ]     |-----------------------------|
|   Help           |                             | Shortcodes: [BAL→888] [DATA]|
|                  |                             | [ Reply message...        ] |
|                  |                             | 12/160 · 1 SMS (GSM-7) [Send]
+------------------+-----------------------------+-----------------------------+
```

#### Mobile (`≤ 820px`, 375 px & 320 px) — Single-Pane Drill-Down
```text
List View (#sms)                          Thread View (#sms?t=7)
+-------------------------------+         +-------------------------------+
| 4G MiFi  [💬2][|||| LTE][🔋]  |         | 4G MiFi  [💬2][|||| LTE][🔋]  |
+-------------------------------+         +-------------------------------+
| Messages        [↻] [+ New]   |         | [← Back] Carrier-Info   [🗑]  |
| [ All (4) | Unread (2) ]      |         | (Sender cannot receive replies)|
|-------------------------------|         |-------------------------------|
| ● Carrier-Info            2m  |         | +---------------------------+ |
|   Your 4G data balance is...  |         | | Your 4G data balance is   | |
|-------------------------------|         | | 4.2 GB remaining...       | |
| ● 8888                    1h  |         | | 14:20      [Copy] [Mark]  | |
|   Your verification code: 482 |         | +---------------------------+ |
|-------------------------------|         |                               |
|   +15550199              Mon  |         | [Copy OTP / Copy text]        |
|   You: BAL                    |         |-------------------------------|
|-------------------------------|         | [ Reply (if numeric addr)...] |
| [ Load more ]                 |         | 0/160 · 1 SMS        [ Send ] |
+-------------------------------+         +-------------------------------+
| Overview|Net|Wi-Fi|Dev|More•  |         | Overview|Net|Wi-Fi|Dev|More•  |
+-------------------------------+         +-------------------------------+
```

### 2.4 Feature Behavior Details

1. **Inbox & Threading (`3401`):**
   - **Default view: Threaded** (one row per `thread_id`, sorted by `MAX(date) DESC`), with `[All]` / `[Unread]` filter tabs matching `.tabs` in `page-devices.js`. Each thread row displays: unread dot (`.sms-dot`) + bold sender when `unread_count > 0`, `address` (escaped), 2-line CSS-clamped `snippet`, relative/short timestamp, and a `⚠` chip if `has_error > 0`.
   - **Pagination:** Fetches `limit: 25, offset: 0`; appends older threads/messages via explicit **"Load more"** button (`has_more: true`). Never loads the entire DB in one request.
   - **Auto-poll pause while composing:** Like `page-devices.js:87`, background 15 s inbox refreshes update the thread list without clearing an open `.menu.show`, active modal, or non-empty reply/composer `<textarea>`.

2. **Per-Message Read/Unread & Copy (`3402`):**
   - Opening a thread with `unread_count > 0` automatically issues `API.sms.markRead('thread', thread_id, 1)` once rendered, then updates `NUI.smsUnread` immediately (no wait for the 30 s badge poll).
   - Each incoming message bubble has an action menu (`⋮` or compact icon row): **Copy text** (`U.copy(m.body)` — works on plain `http://192.168.100.1`), **Mark unread / Mark read** (`3402` `scope:"message"`), and **Delete** (`3403` `scope:"message"`).
   - Thread header includes **"Mark all read"** (if unread > 0) and **"Delete conversation"** (`3403` `scope:"thread"` behind `U.modal({ danger: true })`).

3. **Compose, Reply & Multipart (Long SMS) Support (`3404`):**
   - **Two entry points:** (a) **New message** button opens a modal (or right-pane compose card on desktop) with `To` (`inputmode="tel"`), shortcode quick-fill chips, and `Message` `<textarea>`; (b) **Inline reply bar** pinned at the bottom of an open numeric thread.
   - **Non-replyable alphanumeric senders:** Carrier alerts often arrive from alphanumeric IDs (e.g. `VIVO`, `Google`, `Carrier-Info`). If `!API.sms.isValidDest(thread.address)`, hide the reply form and display `"Replies aren't supported for this sender."`.
   - **Live GSM-7 vs UCS-2 (UTF-16) Segment Counter:**
     - Client JS checks every code point against the 3GPP TS 23.038 GSM-7 basic table (1 septet) and extension table `^{}\[~]|€` (2 septets).
     - If all chars fit GSM-7: single SMS = `160` septets; multipart = `153` septets/part (7-septet UDH header).
     - If **any** char is outside GSM-7 (Chinese/中文, accented chars like `ã`/`ç`, curly quotes, emoji): switches to **UCS-2 / UTF-16** — single SMS = `70` UTF-16 code units; multipart = `67` code units/part. (Note: astral emoji count as 2 UTF-16 code units / surrogate pair!)
     - Hard cap: **480 characters** (matches backend cap; max 4 GSM-7 parts or 8 UCS-2 parts).
     - Display: `42 / 160 · 1 SMS` (or `72 / 134 · 2 SMS (Unicode)` in amber when multipart or Unicode switches limit down).
   - **Explicit Send State Machine:**
     - On click **Send**, generate `req_id` (`crypto.getRandomValues` → 16-byte hex, fallback `Date.now().toString(36) + Math.random().toString(36).slice(2)`), disable Send button + show inline spinner (`"Sending…"`), append an optimistic bubble marked `Sending…`.
     - `status === "sent"` → toast `"Message sent"`, refresh thread from `3401`.
     - `status === "failed"` → show concrete error (`"No cellular service"`, `"Radio off"`, `"SIM not ready"`, `"Carrier rejected (code N)"`) and a **Retry** button (generates a *new* `req_id` because the prior attempt reached a terminal failure).
     - Transport timeout (`e.timeout`) → warn `"Send status uncertain — Hotspot timed out. Check thread before retrying."` and keep the **same `req_id`** on a `"Check / Retry safely"` button so the sidecar's 120 s dedup cache prevents duplicate sends!

4. **Carrier-Shortcode Quick-Send Helper:**
   - Pocket MiFi users primarily send SMS to carrier shortcodes (balance check, remaining GB, own phone number, top-up).
   - Provide a collapsible **"Carrier shortcodes"** chip bar in the New Message composer, backed by `localStorage` (`nui_sms_shortcodes`, JSON array of `{ label, to, body }`).
   - Ship 3 editable starter templates (e.g. `Balance`, `Data usage`, `My number` — placeholder numbers clearly marked `Edit for your carrier`, plus `+ Add` / `×` edit modal) because shortcodes vary by country/carrier.
   - **Safety rule:** Tapping a shortcode chip **only pre-fills `To` and `Message`** (and focuses Send) — it **never sends immediately on tap**, preventing accidental carrier charges or unintended SMS.

5. **Empty States & Graceful Degradation Matrix:**
   | State | Nav / Badge | `#sms` Page Rendering |
   |---|---|---|
   | **Sidecar absent** (`API.sms.available === false`, stock firmware / `:8088` unreachable) | `Messages` hidden from sidebar & `More` sheet; no badge | Direct `#sms` link shows `.alert.info`: *"SMS management needs the nui-api add-on, which isn't installed on this hotspot."* |
   | **Token missing / expired** (`auth_required: true`) | Badge hidden | Inline `.alert.warn` with *"Sign in again"* button (triggers re-auth via `1000` + `3000`) |
   | **SIM absent (`1015`: `Absent`) & 0 messages** | `Messages` visible, badge `0` | Clean `.empty` card with SIM icon: *"No SIM card detected — Insert a SIM to receive carrier messages and send SMS."* + link to `#sim`; **New message** disabled |
   | **SIM absent & archived messages > 0** | Visible, badge reflects unread archive | Top `.alert.warn`: *"No SIM card detected — showing saved messages only. Sending is disabled."* Full read/copy/delete still work; Compose/Reply disabled |
   | **SIM locked (`Pin Required` / `PUK Required` / `Network Locked`)** | Visible | Top `.alert.warn` reusing `U.simState()` copy; Compose/Reply disabled |
   | **SIM ready & 0 messages** | Visible, badge `0` | `.empty` card: *"No messages yet."* + enabled **New message** button |

6. **New i18n Keys (`newui/js/nui/i18n.js`):**
   - `'Messages': '短信'`, `'New message': '新建短信'`, `'Unread': '未读'`, `'All': '全部'`, `'To': '收件人'`, `'Message': '内容'`, `'Send': '发送'`, `'Sending…': '正在发送…'`, `'Message sent': '短信已发送'`, `'Send failed': '发送失败'`, `'Delete': '删除'`, `'Delete message?': '删除此短信？'`, `'Delete conversation?': '删除整个会话？'`, `'Mark read': '标为已读'`, `'Mark unread': '标为未读'`, `'Mark all read': '全部标为已读'`, `'Carrier shortcodes': '运营商快捷指令'`, `'No messages yet.': '暂无短信。'`, `'Insert a SIM to receive carrier messages and send SMS.': '请插入 SIM 卡以接收运营商短信和发送短信。'`, `'Replies aren\'t supported for this sender.': '此发件人不支持回复。'`, `'SMS management needs the nui-api add-on, which isn\'t installed on this hotspot.': '短信管理需要 nui-api 扩展，此热点尚未安装。'`, `'Unicode': 'Unicode'`, `'Load more': '加载更多'`.

---

## 3. Backend Architecture & Finalized `funcNo 3401–3405` Contracts

### 3.1 Sidecar Transport & Auth Integration (`nui-api`)

Per [`findings/ui-improve.md`](ui-improve.md) §3, all `funcNo >= 3000` requests are served by the root-owned `busybox httpd` CGI sidecar persisted under `/data/local/nui/api/` and launched at boot by `heal.sh`:

- **Bind address:** `192.168.100.1:8088` (LAN-only) + `iptables -I fw_INPUT 1 -i rmnet_data+ -p tcp --dport 8088 -j DROP`.
- **Client transport (`api.js`):**
  - `funcNo < 3000` → existing `POST /ajax` (Jetty `:80`, unchanged).
  - `funcNo >= 3000` → `POST http://${location.hostname}:8088/cgi-bin/api` with `Content-Type: text/plain; charset=UTF-8` (CORS simple request, zero `OPTIONS` preflight; omits `X-Requested-With` on cross-port calls so no preflight is triggered!).
  - CGI always emits `Access-Control-Allow-Origin: http://192.168.100.1` (and when running via `devserver.py` on loopback, `devserver.py` proxies `/cgi-bin/api` or `:8088` to the device).
  - Attaches `token: sessionStorage.getItem('nui_token')` to every `3001+` body.
  - Response envelope matches stock `/ajax` verbatim: `{"flag":"1"|"0","error_info":"none"|"...","results":[{...}]}`.
  - Transport failures on `:8088` mark `API.sms.available = false` (or `stale` if previously reached) **without** affecting stock `1000–1029` health or triggering demo-mode fallback.

### 3.2 Finalized Endpoint Contract Table (`funcNo 3401–3405`)

All endpoints require a valid `token` minted by `funcNo 3000` (see Section 5). Integer IDs must match `^[1-9][0-9]{0,9}$`.

| `funcNo` | Purpose | Request JSON (after `funcNo`, `token`) | Response `results[0]` (`flag: "1"`) | Exact Device Mechanism |
|---:|---|---|---|---|
| **3401** | List threads or messages (paginated) | `view`: `"threads"` (default) \| `"messages"`<br>`thread_id?`: int (when `view:"messages"`)<br>`filter?`: `"all"`\|`"unread"`\|`"inbox"`\|`"sent"`<br>`limit?`: int `1..100` (default `25`)<br>`offset?`: int `0..10000` (default `0`) | **If `view:"threads"`:**<br>`{view:"threads", threads:[{thread_id, address, snippet, date, message_count, unread_count, last_type, has_error}], total, limit, offset, has_more, unread_total}`<br>**If `view:"messages"`:**<br>`{view:"messages", thread_id, address, messages:[{id, thread_id, address, body, date, date_sent, read, type, status, error_code}], total, limit, offset, has_more, unread_total}` | `/system/xbin/sqlite3 -cmd ".timeout 3000" "file:/data/data/com.android.providers.telephony/databases/mmssms.db?mode=ro"` with `hex(CAST(... AS BLOB))` → `/system/bin/busybox awk` safe UTF-8 JSON serializer. Strictly read-only. |
| **3402** | Mark read / unread | `scope`: `"message"`\|`"thread"`\|`"all"`<br>`id?`: int (`sms._id` or `thread_id`; required unless `scope:"all"`)<br>`read`: `0`\|`1` (default `1`) | `{updated:true, scope, id, read, unread}` | Mutates via `/system/bin/content update` (keeps `TelephonyProvider` + `threads.read` trigger + observers consistent):<br>• `message`: `content update --uri content://sms/<id> --bind read:i:<0\|1> [--bind seen:i:1]`<br>• `thread`: `content update --uri content://sms/ --where "thread_id=<id> AND type=1" --bind read:i:<0\|1> [--bind seen:i:1]`<br>• `all`: `content update --uri content://sms/ --where "type=1 AND read=0" --bind read:i:1 --bind seen:i:1`<br>If post-update `unread == 0` and `/sys/class/leds/sms/brightness` exists, write `0`. |
| **3403** | Delete message or thread | `scope`: `"message"`\|`"thread"`<br>`id`: int (`sms._id` or `thread_id`) | `{deleted:true, scope, id, unread}` | Mutates via `/system/bin/content delete` (triggers `TelephonyProvider`'s `updateThread()` to recalculate `message_count`/`snippet` and prune empty threads):<br>• `message`: `content delete --uri content://sms/<id>`<br>• `thread`: `content delete --uri content://sms/conversations/<id>` |
| **3404** | Send SMS (single or multipart) | `to`: string (`^\+?[0-9*#]{3,20}$`)<br>`body`: string (`1..480` chars, UTF-8, no NUL)<br>`req_id`: string (`^[A-Za-z0-9_-]{8,64}$`) | `{req_id, status:"sent"\|"failed"\|"in_flight"\|"timeout", parts_total, parts_sent, result_code, error_code, error_name, dedup:bool, sms_id:int\|null}` | Pre-flight: `getprop gsm.sim.state == READY` + `service check isms`. Under `busybox flock` on `/data/local/nui/run/sms_send.lock`: check 120 s `req_id` dedup cache → pipe Base64(UTF-8 `body`) via **stdin** to `busybox timeout 35 env ANDROID_DATA=/data/local/nui/run/dalvik CLASSPATH=/data/local/nui/bin/nui-sms.dex /system/bin/app_process /system/bin NuiSmsSend "$to" "-" "$req_id"`. |
| **3405** | Unread badge & SMS readiness | *(none beyond `token`)* | `{unread:int, total_threads:int, sim_state:string, api_ver:"1.0"}` | Fast read-only SQLite scalar query (`SELECT COUNT(*) FROM sms WHERE type=1 AND read=0;` + `SELECT COUNT(*) FROM threads;`) + `getprop gsm.sim.state`. Zero message bodies read; <30 ms. |

### 3.3 Exact SQL Queries & Safe JSON Serialization (`3401` / `3405`)

Because `/system/xbin/sqlite3` is version `3.7.11` (no `-readonly`, no `-json`, no `char()`), every read query uses:
1. URI filename `"file:/data/data/com.android.providers.telephony/databases/mmssms.db?mode=ro"` (verified `SQLITE_OPEN_READONLY`)
2. `-cmd ".timeout 3000"` (handles brief lock contention while `TelephonyProvider` commits an incoming SMS)
3. `hex(CAST(coalesce(col,'') AS BLOB))` for every text column (`address`, `body`, `snippet`) so newlines, quotes, backslashes, pipes `|`, CJK, and emoji become single-line ASCII hex `[0-9A-F]*`, then decoded & JSON-escaped byte-by-byte in `/system/bin/busybox awk`.

**`3401` (`view: "threads"`, `filter: "all" | "unread"`):**
```sql
SELECT
  s.thread_id,
  hex(CAST(coalesce(ca.address, s.address, '') AS BLOB)),
  hex(CAST(coalesce(substr(s.body, 1, 160), '') AS BLOB)),
  s.date,
  agg.msg_count,
  agg.unread_count,
  s.type,
  agg.has_error
FROM (
  SELECT
    thread_id,
    MAX(_id) AS last_id,
    COUNT(*) AS msg_count,
    SUM(CASE WHEN type = 1 AND read = 0 THEN 1 ELSE 0 END) AS unread_count,
    MAX(CASE WHEN type = 5 THEN 1 ELSE 0 END) AS has_error
  FROM sms
  WHERE type IN (1, 2, 4, 5, 6)
  GROUP BY thread_id
) agg
JOIN sms s ON s._id = agg.last_id
LEFT JOIN threads th ON th._id = s.thread_id
LEFT JOIN canonical_addresses ca ON ca._id = CAST(th.recipient_ids AS INTEGER)
-- When filter == "unread": WHERE agg.unread_count > 0
ORDER BY s.date DESC, s._id DESC
LIMIT <limit_plus_1> OFFSET <offset>;
```
*Why aggregate directly from `sms` with `LEFT JOIN threads/canonical_addresses`?* It guarantees `unread_count` and `has_error` are exact per thread, excludes MMS-only or empty threads, and fetching `limit + 1` rows tells us `has_more` without a separate full scan.

**`3401` (`view: "messages"`, `thread_id = <tid>`):**
```sql
SELECT
  _id,
  thread_id,
  hex(CAST(coalesce(address, '') AS BLOB)),
  hex(CAST(coalesce(body, '') AS BLOB)),
  date,
  date_sent,
  read,
  type,
  status,
  error_code
FROM sms
WHERE thread_id = <tid> AND type IN (1, 2, 4, 5, 6)
ORDER BY date DESC, _id DESC
LIMIT <limit_plus_1> OFFSET <offset>;
```
*(Client reverses the newest-first page to render chronologically bottom-up, with "Load older messages" at the top of the conversation.)*

**Android `sms.type` constants (per `Telephony.TextBasedSmsColumns`):**
`1` = Inbox (received), `2` = Sent, `3` = Draft (excluded from inbox), `4` = Outbox, `5` = Failed, `6` = Queued.

### 3.4 Idempotency (`req_id` Dedup) & Concurrency for `3404`

Mobile browsers on a pocket MiFi frequently drop Wi-Fi or retry XHRs mid-send. Without deduplication, a retry sends duplicate carrier SMS (costing money and confusing carrier shortcodes).

- **Lock file:** `/data/local/nui/run/sms_send.lock` (acquired via `/system/bin/busybox flock -w 5`).
- **Dedup cache:** `/data/local/nui/run/sms_dedup.tsv` (mode `0600`, RAM/tmpfs or `/data/local/nui/run/`, pruned on every `3404` call to drop rows older than **120 s**).
- **Columns stored:** `req_id <TAB> epoch_ts <TAB> state <TAB> parts_total <TAB> parts_sent <TAB> result_code <TAB> error_code <TAB> sms_id` — **never stores destination number or message body!**
- **Flow:**
  1. Acquire lock → prune entries with `now - epoch_ts > 120`.
  2. If `req_id` exists:
     - `state == "in_flight"` (and `< 45 s` old): release lock, return `flag:"1"`, `{req_id, status:"in_flight", dedup:true}`.
     - `state == "sent"` or `"failed"`: release lock, return cached payload with `dedup:true` (do **not** invoke `app_process`).
  3. Otherwise write `req_id <TAB> now <TAB> in_flight ...` atomically, release lock during the up-to-35 s radio transmit (or hold a separate single-tx lock so two different sends serialize cleanly without overwhelming RIL).
  4. On `app_process` completion: re-acquire lock, update row to `sent` / `failed` / `timeout` with exact `parts_total`, `parts_sent`, `result_code`, `error_code`, and (if `sent`) latest matching `sms._id` from `mmssms.db` (`SELECT MAX(_id) FROM sms WHERE type=2;`). Return JSON response.

### 3.5 Input Validation Rules (Enforced Server-Side in `cgi-bin/api`)

- **Body size cap:** Reject any HTTP POST body > `8192` bytes before parsing.
- **`to` (destination):** `^\+?[0-9*#]{3,20}$` — permits E.164 (`+5511999990000`), national numbers, and carrier shortcodes (`888`, `*144#`, `40404`); rejects whitespace, letters, quotes, shell metacharacters, and overly short/long strings.
- **`body`:** Decoded UTF-8 length `1..480` Unicode characters (byte cap `<= 1920` bytes), reject NUL (`\x00`).
- **`req_id`:** `^[A-Za-z0-9_-]{8,64}$`.
- **`id` / `thread_id`:** `^[1-9][0-9]{0,9}$`.
- **`limit` / `offset`:** `limit` clamped to `1..100`, `offset` clamped to `0..10000` (`^[0-9]{1,5}$`).
- **`view` / `filter` / `scope` / `read`:** Strict `case` allowlists only; reject unknown values with `flag:"0"`.

---

## 4. Send Helper Design (`nui-sms.dex` via `app_process`)

### 4.1 Why `app_process` + `SmsManager` (Not `service call isms` or AT Commands)

1. **No `/dev/smdcntl*` or AT contention:** `/dev/smd11` is owned by `modem_at` ([`NOTES.md`](../NOTES.md)), and `/dev/smdcntl*` soft-hangs the modem. `SmsManager` calls the live `isms` Binder service (`com.android.phone` → `rild` → `/dev/smd0`) cleanly.
2. **No fragile Binder transaction IDs:** Raw `service call isms <code>` breaks across Qualcomm/AOSP builds, cannot handle multipart UDH segmentation, and cannot receive `PendingIntent` status callbacks.
3. **Automatic GSM-7 / UCS-2 multipart splitting & DB persistence:** Verified in live `telephony-common.jar` (§1.5): `SmsManager.getDefault().divideMessage(body)` handles GSM-7 (160/153) vs UCS-2 UTF-16 (70/67), `sendMultipartTextMessage()` dispatches via `isms`, and `SMSDispatcher` automatically writes the combined sent row to `mmssms.db`.

### 4.2 Exact Java Implementation Blueprint (`NuiSmsSend.java`)

```java
// Build target: Java 7 bytecode -> Dalvik DEX format 035 (Android 4.4 / API 19)
// Invocation:
//   printf '%s' "$B64_BODY" | ANDROID_DATA=/data/local/nui/run/dalvik \
//     CLASSPATH=/data/local/nui/bin/nui-sms.dex \
//     /system/bin/app_process /system/bin NuiSmsSend "$DEST" "-" "$REQ_ID"
//
// Dry-run / self-test (safe without SIM; never calls sendMultipartTextMessage):
//   printf '%s' "$B64_BODY" | ... NuiSmsSend --dry-run "$DEST" "-" "$REQ_ID"

import android.app.Activity;
import android.app.ActivityThread;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Handler;
import android.os.Looper;
import android.telephony.SmsManager;
import android.util.Base64;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.Charset;
import java.util.ArrayList;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

public final class NuiSmsSend {
    private static final int TIMEOUT_MS = 30000;

    public static void main(String[] args) {
        try {
            boolean dryRun = false;
            int idx = 0;
            if (args.length > 0 && "--dry-run".equals(args[0])) { dryRun = true; idx = 1; }
            if (args.length - idx < 3) failJson("BAD_ARGS", 0, 0, -99, 0);

            String dest = args[idx];
            String bodyArg = args[idx + 1];
            String reqId = args[idx + 2];

            if (!dest.matches("^\\+?[0-9*#]{3,20}$") || !reqId.matches("^[A-Za-z0-9_-]{8,64}$")) {
                failJson("INVALID_INPUT", 0, 0, -98, 0);
            }

            // Read Base64 UTF-8 body from stdin ("-") so SMS text never appears in /proc/<pid>/cmdline
            String b64 = "-".equals(bodyArg) ? readStdinTrimmed(4096) : bodyArg;
            byte[] raw = Base64.decode(b64, Base64.DEFAULT);
            String body = new String(raw, Charset.forName("UTF-8"));
            if (body.length() == 0 || body.length() > 480 || body.indexOf('\0') >= 0) {
                failJson("INVALID_BODY", 0, 0, -97, 0);
            }

            SmsManager sms = SmsManager.getDefault();
            ArrayList<String> parts = sms.divideMessage(body);
            int total = parts.size();

            if (dryRun) {
                System.out.println("{\"status\":\"dry_run\",\"parts_total\":" + total +
                    ",\"parts_sent\":0,\"result_code\":0,\"error_code\":0,\"error_name\":\"NONE\"}");
                System.exit(0);
            }

            // Bootstrap Looper + system Context for dynamic PendingIntent BroadcastReceiver
            Looper.prepareMainLooper();
            Context ctx = ActivityThread.systemMain().getSystemContext();
            final String action = "com.nui.sms.SENT." + reqId;
            final AtomicInteger received = new AtomicInteger(0);
            final AtomicInteger okCount = new AtomicInteger(0);
            final AtomicInteger firstErrResult = new AtomicInteger(Activity.RESULT_OK);
            final AtomicInteger firstErrCode = new AtomicInteger(0);
            final AtomicBoolean finished = new AtomicBoolean(false);
            final Handler handler = new Handler(Looper.myLooper());

            final BroadcastReceiver rx = new BroadcastReceiver() {
                @Override
                public void onReceive(Context c, Intent intent) {
                    int rc = getResultCode();
                    int ec = intent.getIntExtra("errorCode", 0);
                    if (rc == Activity.RESULT_OK) {
                        okCount.incrementAndGet();
                    } else if (firstErrResult.get() == Activity.RESULT_OK) {
                        firstErrResult.set(rc);
                        firstErrCode.set(ec);
                    }
                    if (received.incrementAndGet() >= total && finished.compareAndSet(false, true)) {
                        try { ctx.unregisterReceiver(this); } catch (Throwable ignored) {}
                        boolean allOk = (okCount.get() == total);
                        emitAndExit(allOk ? "sent" : "failed", total, okCount.get(),
                            allOk ? Activity.RESULT_OK : firstErrResult.get(), firstErrCode.get());
                    }
                }
            };
            ctx.registerReceiver(rx, new IntentFilter(action));

            ArrayList<PendingIntent> sentIntents = new ArrayList<PendingIntent>(total);
            for (int i = 0; i < total; i++) {
                Intent it = new Intent(action);
                it.putExtra("part", i);
                sentIntents.add(PendingIntent.getBroadcast(
                    ctx, i, it, PendingIntent.FLAG_ONE_SHOT | PendingIntent.FLAG_UPDATE_CURRENT));
            }

            handler.postDelayed(new Runnable() {
                @Override public void run() {
                    if (finished.compareAndSet(false, true)) {
                        try { ctx.unregisterReceiver(rx); } catch (Throwable ignored) {}
                        emitAndExit("timeout", total, okCount.get(), -2, 0);
                    }
                }
            }, TIMEOUT_MS);

            // scAddress = null -> default carrier SMSC
            sms.sendMultipartTextMessage(dest, null, parts, sentIntents, null);
            Looper.loop();
        } catch (Throwable t) {
            failJson("EXCEPTION_" + t.getClass().getSimpleName(), 0, 0, -99, 0);
        }
    }

    private static String errName(int rc) {
        switch (rc) {
            case Activity.RESULT_OK: return "OK";
            case SmsManager.RESULT_ERROR_GENERIC_FAILURE: return "GENERIC_FAILURE";
            case SmsManager.RESULT_ERROR_RADIO_OFF: return "RADIO_OFF";
            case SmsManager.RESULT_ERROR_NULL_PDU: return "NULL_PDU";
            case SmsManager.RESULT_ERROR_NO_SERVICE: return "NO_SERVICE";
            case 5: return "LIMIT_EXCEEDED";
            case 6: return "FDN_CHECK_FAILURE";
            case -2: return "TIMEOUT";
            default: return "ERROR_" + rc;
        }
    }

    private static void emitAndExit(String status, int total, int sent, int rc, int ec) {
        System.out.println("{\"status\":\"" + status + "\",\"parts_total\":" + total +
            ",\"parts_sent\":" + sent + ",\"result_code\":" + rc +
            ",\"error_code\":" + ec + ",\"error_name\":\"" + errName(rc) + "\"}");
        System.exit("sent".equals(status) ? 0 : 1);
    }

    private static void failJson(String name, int total, int sent, int rc, int ec) {
        System.out.println("{\"status\":\"failed\",\"parts_total\":" + total +
            ",\"parts_sent\":" + sent + ",\"result_code\":" + rc +
            ",\"error_code\":" + ec + ",\"error_name\":\"" + name + "\"}");
        System.exit(1);
    }

    private static String readStdinTrimmed(int maxBytes) throws Exception {
        InputStream in = System.in;
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[512];
        int n;
        while ((n = in.read(buf)) > 0) {
            if (out.size() + n > maxBytes) throw new IllegalArgumentException("stdin too large");
            out.write(buf, 0, n);
        }
        return new String(out.toByteArray(), Charset.forName("US-ASCII")).trim();
    }
}
```

### 4.3 Build Pipeline, Stash Location & Dalvik Cache Hygiene

- **Host build:** run [`nui-api/sms-helper/build.sh`](../nui-api/sms-helper/build.sh). It needs only a JDK and
  `dx` (`sudo apt install -y dalvik-exchange`; Ubuntu doesn't package `d8`).
  1. `javac --release 8` compiles `NuiSmsSend.java`. The shipped helper reaches `SmsManager` and
     `Base64` through reflection, so no `android.jar` or hidden-API stubs are needed (this replaces the
     `android-19.jar` + `ActivityThread` stub design sketched in §4.1).
  2. `dx --dex --min-sdk-version=19` packages it as `build/nui-sms.dex` (about 2.7 KB). The class has no
     lambdas, so `dx` accepts Java 8 bytecode.
  3. The script checks the header is `dex\n035\0`. Android 4.4 Dalvik rejects DEX `037+`.
  4. Optional on-device check: `/system/xbin/dexdump /data/local/nui/bin/nui-sms.dex`.
- **On-device stash:**
  - Binary: `/data/local/nui/bin/nui-sms.dex` (`chown root:root`, `chmod 644`, `chcon u:object_r:system_file:s0`).
  - **Isolated Dalvik cache (`ANDROID_DATA`):** Setting `ANDROID_DATA=/data/local/nui/run/dalvik` (after `mkdir -p /data/local/nui/run/dalvik/dalvik-cache`) causes Dalvik to cache the optimized `.odex` inside `/data/local/nui/run/` rather than `/data/dalvik-cache/`. Deleting `/data/local/nui` leaves **zero residual `.odex` files** on `/data`.
  - **100% reversible:** Removing `/data/local/nui` and rebooting removes the sidecar, DEX helper, and cache completely.

### 4.4 Key Risks & Mitigations

| Risk | Mechanism | Mitigation |
|---|---|---|
| **SIM absent / PIN / PUK / No service** | `isms` returns `RESULT_ERROR_RADIO_OFF` (2) or `RESULT_ERROR_NO_SERVICE` (4) | Pre-flight `getprop gsm.sim.state == READY` in `3404` + UI disables Compose when `1015` != `Ready`; surface `error_name` clearly |
| **Duplicate sends on flaky Wi-Fi / timeout** | Client retries `3404` after Wi-Fi blip while first TX already went out | 120 s `req_id` dedup cache under `busybox flock` + UI keeps same `req_id` on timeout retry |
| **Encoding / billing surprise (GSM-7 vs UTF-16)** | A single CJK char, emoji, or smart quote cuts limit from 160→70 (153→67 multipart) | Client-side GSM-7/UCS-2 segment indicator + 480-char hard cap enforced on both UI and `3404`/`NuiSmsSend` |
| **Partial multipart failure** | Part 1 sends, part 2 fails mid-transmission | Track `PendingIntent` per part; return exact `parts_sent` / `parts_total` + first non-OK `result_code`/`error_code` |
| **Duplicate `mmssms.db` sent rows** | Manual `content insert` colliding with KitKat `SMSDispatcher.writeSentMessage()` | Do NOT manually insert in `NuiSmsSend`; verify row count == 1 during first live-SIM test |
| **Dalvik cold-start RAM/CPU pressure** | `app_process` uses ~12–18 MB transient RAM & ~1 s startup on 377 MB unit | Only invoke `app_process` on explicit user-triggered `3404` sends (and `content` on `3402`/`3403`), serialized by `flock` + `timeout 35`; never on polling (`3401`/`3405` use native `sqlite3`, <30 ms) |
| **SELinux `Enforcing` (`u:r:init:s0`)** | Sidecar launched by `heal.sh` runs in `u:r:init:s0`, different from ADB's `u:r:shell:s0` | Verify `nui-sms.dex` (`system_file`), `dalvik-cache` dir, `sqlite3` read on `radio_data_file`, `content`, and `isms` Binder all produce **zero** `avc: denied` entries in `dmesg` when executed from `nui-api` |

---

## 5. Security & Safety Controls

SMS carries high-value secrets (bank alerts, carrier PINs, 2FA/OTP codes). Every layer applies defense-in-depth:

1. **Authenticated, LAN-only Sidecar (`funcNo 3000`):**
   - `nui-api` binds exclusively to `192.168.100.1:8088` and installs `iptables -I fw_INPUT 1 -i rmnet_data+ -p tcp --dport 8088 -j DROP` so the SMS API is unreachable from cellular WAN.
   - `3000` validates credentials against loopback Jetty (`http://127.0.0.1/ajax`, `funcNo 1000`), mints a 128-bit `/dev/urandom` hex token bound to `$REMOTE_ADDR` with 12 h TTL in `/data/local/nui/run/tokens` (`chmod 600`).
   - All `3401–3405` calls reject missing/expired/wrong-IP tokens with `{flag:"0", error_info:"Unauthorized", auth_required:true}`.
   - CORS `Access-Control-Allow-Origin` is pinned to `http://192.168.100.1` (never `*`), blocking cross-site web pages on a user's laptop from reading OTPs or sending premium SMS!
2. **Zero SMS Leakage in Logs, Process List & Diagnostics:**
   - `nui-api` never logs `body`, `snippet`, or `to` to stderr/syslog/files; `sms_dedup.tsv` records only `req_id` and status codes.
   - `3404` passes the Base64 message body to `NuiSmsSend` over **stdin** (`"-"`) instead of argv, keeping message text out of `/proc/<pid>/cmdline` and `ps`.
   - **Live-discovered logcat redaction:** Because live `IccSmsInterfaceManager.sendMultipartText()` logs `destAddr=...` and `part[i]=...` to radio logcat on this `userdebug` build (§1.5), `funcNo 3502` (diagnostics/log viewer) must:
     - Capture only `-b main -b system` (omit `-b radio` by default), **and**
     - Apply `busybox sed` redaction patterns stripping `sendMultipartText.*`, `sendText.*`, `destAddr=[^, ]+`, `part\[[0-9]+\]=.*`, and `body=.*`.
3. **XSS & Untrusted-Content Escaping in `newui/`:**
   - Incoming SMS `address` and `body` are **fully untrusted attacker-controlled input** (anyone can text the SIM's number with `<img src=x onerror=...>`, `"><script>`, or crafted sender IDs).
   - Every `address`, `snippet`, `body`, and `error_name` rendered into HTML **must** go through `U.esc()` (or be assigned via `.textContent`), matching [`newui/js/nui/ui.js`](../newui/js/nui/ui.js).
   - Render message bodies with CSS `white-space: pre-wrap; overflow-wrap: anywhere;` — **do not** auto-convert URLs into clickable `<a href>` tags (eliminates `javascript:` URI injection and phishing click hazards; users can tap **Copy** if needed).
   - Never interpolate `address` or `body` into `onclick="..."` attributes; attach handlers via `data-id` (validated integer) and JS event listeners.
4. **SQL & Shell Injection Prevention:**
   - Strictly validate all numeric IDs, offsets, limits, `to`, and `req_id` against tight POSIX regexes before constructing any command or SQL statement; zero `eval`; double-quote every shell variable; use explicit `/system/bin/busybox` applets.
5. **Graceful Degradation at Every Layer:**
   - Sidecar down → `3405` fails cleanly without affecting `1001–1029`; SMS nav hidden.
   - `mmssms.db` temporarily locked → SQLite `.timeout 3000` retries; if still busy, returns `{flag:"0", error_info:"SMS database busy"}` and UI keeps last rendered list.
   - `content` mutation fails → UI shows toast error and re-fetches truth from `3401` (no stuck optimistic state).
   - SIM absent/locked → Read/delete of archived SMS still works; Compose/Reply disabled both client-side and server-side (`SIM_NOT_READY`).

---

## 6. Test Plan

### Phase A — Validation Without a SIM (Safe Today)

1. **Frontend Mock Scenarios (`newui/js/nui/mock.js`):**
   - Extend `base()` with realistic SMS fixtures:
     - Thread 1 (unread, numeric `8888`): 2FA OTP message (`"Your code is 482910. Do not share."`).
     - Thread 2 (unread, alphanumeric `Carrier-Info`): Chinese + emoji Unicode balance alert (`"流量提醒：本月剩余 4.2 GB 📊"`).
     - Thread 3 (read, `+15550199`): sent + failed + received conversation including a 2-part (>160 char) message.
     - Thread 4 (read, `<b>XSS</b>`): adversarial XSS payload `"<img src=x onerror=\"window.__xss=1\"><script>window.__xss=2</script>\"'&"`.
   - Scenario coverage:
     - `normal`: SIM ready, 2 unread, 4 threads, `3401–3405` active.
     - `nosim`: SIM absent, 0 threads → tests "Insert a SIM" empty state & disabled composer.
     - `pin`: SIM PIN-locked, archived threads readable, composer disabled.
     - `reject`: `3402`/`3403`/`3404` return `flag:"0"` → tests error toasts & state rollback.
     - `noacl`: `3000`/`3401–3405` return `EMPTY` → tests SMS nav hidden + direct `#sms` info banner.
     - `stale`: outage handling after 15 s.

2. **Headless Chromium Smoke Suite (`newui/tools/smoke.mjs`):**
   - Add automated assertions covering:
     1. Unread badge shows `2` in sidebar (`1280px`), header pill (`375px`), and `More` sheet (`375px`).
     2. Opening Thread 1 fires `3402`, clears its unread dot, and decrements badge `2 → 1`.
     3. Opening Thread 4 asserts `window.__xss === undefined` and `document.querySelectorAll('#view img, #view script').length === 0`, while raw literal `<img` text is visible.
     4. Mark-unread toggles badge `1 → 2`; "Mark all read" clears badge to hidden.
     5. Delete single message + delete conversation (confirm modal) remove rows cleanly.
     6. Compose flow: invalid destination rejected; GSM-7 counter shows `160` limit → typing `"你好"` or `"😀"` immediately flips counter to Unicode `70`/`67` multipart mode; tapping a carrier shortcode chip pre-fills fields **without** triggering `3404`; sending succeeds and appends to thread.
     7. `nosim` scenario renders "No SIM card detected" empty state with Compose disabled; `noacl` scenario hides `Messages` nav.
     8. Zero JS console/page errors and zero horizontal overflow (`scrollWidth <= innerWidth`) at `320px`, `375px`, and `1280px` in light, dark, and 中文 modes + capture screenshots to `tools/.shots/`.

3. **SQLite 3.7.11 + `busybox awk` Fixture Test (Off-Device / Temp DB Only):**
   - Create a disposable SQLite DB with the exact live `sms`/`threads`/`canonical_addresses` schema (§1.3) populated with 60 synthetic messages (quotes, backslashes, `|`, CRLF/LF newlines, tabs, CJK, 4-byte emoji, empty body, `NULL` address).
   - Run the exact `3401`/`3405` shell handler script against `file:<fixture.db>?mode=ro` using `sqlite3` + `busybox awk`, and parse every output with `python3 -m json.tool` to guarantee 100% valid JSON and exact round-trip UTF-8 fidelity.
   - Run a unit test of `3404`'s `req_id` dedup cache (concurrent `flock` + replay within 120 s + expiry after 120 s) and regex rejection suite (shell metachars `;|&$\`()`, SQL quotes, >480 chars, NUL bytes).

4. **On-Device Non-RF Smoke (When Deploying Sidecar, Still No SIM):**
   - Verify unauthenticated `3405` returns `Unauthorized` (`auth_required:true`); authenticated `3405` returns `{unread:0, total_threads:0, sim_state:"ABSENT"}`.
   - Verify `3401` returns `{threads:[], total:0, has_more:false, unread_total:0}` and `ls -l .../mmssms.db*` timestamps/owner (`radio:radio`) remain untouched.
   - Verify `3404` rejects cleanly with `SIM_NOT_READY` (never invokes `sendMultipartTextMessage`).
   - Run `NuiSmsSend --dry-run` via `app_process` with ASCII (180 chars → `parts_total: 2`) and Chinese/emoji (80 chars → `parts_total: 2`) inputs to confirm Dalvik DEX `035` loading, `ANDROID_DATA` cache isolation, and `SmsManager.divideMessage()` work cleanly on-device.
   - Inspect `dmesg | /system/bin/busybox grep -i avc` after invoking `3401`, `3405`, and `--dry-run` from `nui-api` (`u:r:init:s0`) — assert **zero** SELinux denials.

### Phase B — Live Verification Once a SIM Is Inserted

1. **SIM Readiness:** Confirm `getprop gsm.sim.state` = `READY`, `funcNo 1015` = `Ready`, and `#sms` enables **New message**.
2. **Inbound Reception (Single GSM-7, Unicode/Emoji, Multipart >160 chars):** Send all three from a separate phone to the MiFi's SIM number:
   - Confirm `com.android.mms` persists each into `mmssms.db` (multipart reassembled into 1 row).
   - Confirm `3405` unread badge updates within 30 s and header pill appears on mobile.
   - Open each thread in `newui` → confirm full UTF-8/emoji rendering, automatic `3402` mark-read (`read=1, seen=1`), badge decrement, and `threads.read` consistency.
3. **Outbound Single, Multipart & Unicode Send (`3404`):**
   - Send a 1-part GSM-7 SMS, a 2-part (>160 char) GSM-7 SMS, and a Unicode/Chinese SMS to a known test phone.
   - Confirm `NuiSmsSend` returns `status:"sent"`, `parts_sent == parts_total`, `result_code:-1` (`RESULT_OK`).
   - Confirm the receiving phone gets intact messages **and** query `mmssms.db` to confirm **exactly 1 row per message** in `sms` with `type=2` (verifying `SMSDispatcher` auto-persistence with no duplicate row).
4. **Idempotency Replay:** Re-POST the exact same `3404` JSON (`req_id`) within 120 s → confirm `{dedup:true, status:"sent"}` and confirm the test phone receives only **1** SMS.
5. **Carrier Shortcode Workflow:** Configure a real carrier balance shortcode in the helper bar → tap chip (verify pre-fill only, no auto-send) → send → confirm carrier reply arrives in `#sms`.
6. **Delete & Thread Integrity (`3403`):** Delete one message (`scope:"message"`) and verify `threads.message_count` and `snippet` update properly via `content delete`; delete an entire conversation (`scope:"thread"`) and verify the `threads` row is pruned.
7. **Failure Handling & Log Redaction Audit:**
   - Trigger a send failure (e.g. invalid/barred short number or airplane/no-service) → confirm `status:"failed"` with clean `error_name` and zero hung CGI workers.
   - Send a test SMS containing a unique canary string (e.g. `NUI-CANARY-99182`), then call `funcNo 3502` diagnostics → confirm `NUI-CANARY-99182` does **not** appear anywhere in `3502` output or `/data/local/nui/`.

---

## 7. Sources & References

### Project Evidence
- [`briefs/sms-management.md`](../briefs/sms-management.md) — Task specification and read-only constraints.
- [`findings/ui-improve.md`](ui-improve.md) (§3 `nui-api` sidecar, §5B SMS design, Phase 2.7) — Base architecture built upon and finalized here.
- [`findings/ui-features.md`](ui-features.md) — Stock `/ajax` `funcNo` catalog confirming no stock SMS UI exists (`ms.html` is USB mode switch; `smsHandler.js` only decodes hex).
- [`findings/reboot-revert.md`](reboot-revert.md) — Persistent `/data/local/nui/` stash and `heal.sh` boot hook.
- [`findings/device.md`](device.md) · [`NOTES.md`](../NOTES.md) · [`SESSION-SUMMARY.md`](../SESSION-SUMMARY.md) — Hardware/OS baseline (`MSM8916`, Android 4.4.4, `uid=0`, `/dev/smdcntl*` hang warning).
- [`newui/README.md`](../newui/README.md) · [`newui/js/nui/api.js`](../newui/js/nui/api.js) · [`newui/js/nui/app.js`](../newui/js/nui/app.js) · [`newui/js/nui/ui.js`](../newui/js/nui/ui.js) · [`newui/js/nui/page-devices.js`](../newui/js/nui/page-devices.js) · [`newui/js/nui/i18n.js`](../newui/js/nui/i18n.js) · [`newui/js/nui/mock.js`](../newui/js/nui/mock.js) · [`newui/css/nui.css`](../newui/css/nui.css) · [`newui/tools/smoke.mjs`](../newui/tools/smoke.mjs).

### External Technical Documentation
- **Android `SmsManager` API (sendMultipartTextMessage, divideMessage, RESULT_ERROR_*):** https://developer.android.com/reference/android/telephony/SmsManager
- **Android `Telephony` & `Telephony.TextBasedSmsColumns` (`MESSAGE_TYPE_*`, `content://sms`):** https://developer.android.com/reference/android/provider/Telephony and https://developer.android.com/reference/android/provider/Telephony.TextBasedSmsColumns
- **Android 4.4 KitKat Default SMS App & Provider Behavior:** https://android-developers.googleblog.com/2013/10/getting-your-sms-apps-ready-for-kitkat.html
- **SQLite URI Filenames (`file:...?mode=ro`, introduced in SQLite 3.7.7):** https://sqlite.org/uri.html
- **3GPP TS 23.038 (GSM 7-bit default alphabet & UCS-2 SMS segmentation):** https://portal.3gpp.org/desktopmodules/Specifications/SpecificationDetails.aspx?specificationId=717

---

## BUILD LOG — backend Phase 1 shipped & verified (2026-11-30)
The `nui-api` sidecar + SMS read/manage endpoints are built, deployed, and tested against the live device.
- **Sidecar:** `busybox httpd` on `192.168.100.1:8088` (LAN-only), CGI at `/data/local/nui/api/cgi-bin/api`.
  Repo copy: `nui-api/cgi-bin/api`. Persisted via `heal.sh` (repo copy `nui-api/heal.sh`) → survives reboot.
- **Endpoints verified** against seeded fixtures (then DB restored to 0 rows):
  - `3000` auth — verifies vs stock Jetty on loopback, mints an IP-bound token (TTL 12h). ✓
  - `3401` inbox — sqlite3 query, JSON built in awk (handles UTF-8/emoji, quotes, newlines). ✓
  - `3402` mark-read, `3403` delete — via `content` (fallback sqlite). ✓
  - `3405` unread count. ✓
  - bad/missing token → `{"flag":"0","error_info":"Unauthorized"}`. ✓
- **Device quirks handled:** `mksh` has no `printf`/`grep` builtins → all applets called as `busybox <x>`;
  SQLite is **3.7.11** (no `char()`) → control-byte separators built in-shell; `pkill -f httpd` self-matches
  the launcher → killed separately; httpd must be `setsid`-detached to survive the launcher exiting.
- ~~STILL TODO~~ (since done): frontend wiring (`page-sms.js`, `api.js` routing, nav entry) is deployed,
  and the sidecar was checked in init context after a reboot with no AVC denials.

## BUILD LOG — `3404` send helper built and dry-run verified (2026-11-30)
- **Build:** `nui-api/sms-helper/build.sh` → `nui-sms.dex` (2.7 KB, DEX 035), using `dx` from
  `dalvik-exchange`. Installed at `/data/local/nui/bin/nui-sms.dex` (`root:root`, `644`).
- **`dry_run`:** `3404` accepts `"dry_run":1`. It runs the full path (token check, destination check,
  helper load, `SmsManager.divideMessage`) without sending, and returns
  `{"sent":false,"dry_run":true,"parts":N}`. A real send returns `{"sent":true,"parts":N}`.
- **Private Dalvik cache:** `3404` runs the helper with `ANDROID_DATA=/data/local/nui/run/dalvik`, so the
  optimized dex stays under `/data/local/nui` and `rm -rf /data/local/nui` leaves nothing in
  `/data/dalvik-cache`. Without it, a stray `data@local@nui@bin@nui-sms.dex` was left behind there.
  - **Cost:** Dalvik also optimizes the framework jars into the private cache: **25 MB** on `/data`
    (678 MB free) and a **13 s** cold start, close to the UI's 15 s sidecar timeout. Warm runs take ~1 s.
  - **Mitigation:** `heal.sh` warms the cache at boot with a background `--dry-run`. Checked from a cold
    cache: ready in ~15 s, 21 files, nothing written to the shared cache.
- **Verified on device (no SIM):** dry run with a valid token → `parts:1`; destination `rm -rf` →
  `bad destination`; bad token → `Unauthorized`. A temporary test token was used and removed.
- **v1 differs from the §3.2 contract.** The UI sends `dest`/`text` (not `to`/`body`). Not yet built:
  the `flock` + 120 s `req_id` dedup, `busybox timeout 35`, the SIM-ready pre-flight, and passing the body
  over stdin (today it goes in argv, so it shows briefly in `ps`). These matter once a SIM is in.
- **Still to do:** a real send with a SIM (Phase B), and a reboot to confirm the boot warm-up.

## BUILD LOG — SIM inserted: receive and send working (2026-11-30)
With a Vivo SIM (724/10, LTE) the first real tests exposed three blockers. None showed up without a SIM.
- **Incoming SMS was discarded.** Radio log: `Received short message on device which doesn't support
  receiving SMS. Ignored.` followed by `SMS_ACKNOWLEDGE true`, so the carrier considers it delivered and
  it is lost. The framework's `config_sms_capable` is false on this build. **Fix:** `/data/local.prop`
  (root, `644`) with `telephony.sms.receive=true` and `telephony.sms.send=true`. It loads at boot because
  `ro.debuggable=1`. Verified with `getprop` after a reboot.
- **Accepted but still not saved.** With receiving on, the message reached `content://raw`, was broadcast,
  and was deleted again: on 4.4 only the default SMS app writes the inbox, and
  `sms_default_application` was `null`. Setting it with `settings put` did **not** help; see the next
  build log.
- **Send was refused twice** (and 3404 wrongly reported `sent:true` the first time):
  1. As root: `SMSDispatcher: Can't get calling app package name: refusing to send SMS`. Uid 0 owns no
     package. **Fix:** 3404 runs the helper with `/system/xbin/su 1001` (radio, owner of `com.android.phone`).
  2. As radio through `SmsManager`: `SecurityException: null from uid 1001 not allowed to perform SEND_SMS`.
     `SmsManager` passes the caller's package, which is null under `app_process`. **Fix:** the helper calls
     `isms.sendMultipartText(callingPkg, ...)` directly with `com.android.phone` (`NUI_SMS_PKG` overrides).
  - Result: `SEND_SMS { mMessageRef = 164, mErrorCode = -1 }` and a type-2 (sent) row in `mmssms.db`.
- **Dalvik cache ownership:** the helper now runs as radio, so `run/dalvik/dalvik-cache` is owned by
  `1001` and `heal.sh` warms it as radio. A stale root-owned `nui-sms.dex` odex made radio abort
  (`Aborted`) until it was removed.
- **Open:**
  - 3404 still reports `sent:true` when the SMS service *accepts* the message, not when the network
    confirms it. It should read the result back from `mmssms.db` (type 2 sent / type 5 failed).
  - `/data/local/nui` and its subfolders are world-writable (`777`). `heal.sh` runs as root at boot, so
    this should be tightened to `755`.
  - Revert now also needs `rm /data/local.prop` and `settings delete secure sms_default_application`
    (in the README).

## BUILD LOG — incoming SMS: the receiver app (2026-11-30)
Receiving needed a real installed app. The two dead ends are recorded so nobody repeats them.
- **No default SMS app is possible on this firmware.** `SmsApplication.getApplication()` and
  `setDefaultApplication()` both start with `if (TelephonyManager.getPhoneType() == PHONE_TYPE_NONE) return`.
  `getPhoneType()` is `NONE` because the build is not voice-capable (`config_voice_capable=false`, in
  `framework-res.apk`, which no property overrides). So `Telephony.Sms.getDefaultSmsPackage()` is always
  `null`, even with `sms_default_application=com.android.mms` set and the app valid (a probe confirmed
  all four required components). The vendor Mms app checks `MmsConfig.isSmsEnabled()`, which compares
  that lookup with its own package, and skips every message. That setting is therefore not needed. It
  is still set on the test unit but has no effect.
- **Dead end: a root `app_process` receiver (`nui-smsd`).** It registered for `SMS_RECEIVED` through
  `IActivityManager.registerReceiver(null, null, …)`, but `BroadcastQueue.deliverToRegisteredReceiverLocked`
  skips any receiver whose `ReceiverList.app` is null (logged as `Skipping deliver … : process crashing`).
  Only processes the activity manager started itself can receive broadcasts.
- **What works: `nui-smsrx`** (`nui-api/sms-receiver/`, package `io.mififorge.smsrx`, about 5 KB). It
  has a manifest receiver for `SMS_RECEIVED` (`RECEIVE_SMS`, sender must hold `BROADCAST_SMS`). It
  writes one line per message to `files/inbox/<ms>-<n>.msg`: `date \t date_sent \t b64(address) \t b64(body)`,
  through a `.tmp` file and a rename. It never logs message text.
  - Built on the host with `aapt`, `javac` against the Debian `android-23` `android.jar`, `dx`, and a
    v1 `jarsigner` signature (SHA-256). The key is generated into `build/` on first build.
  - After `adb install` it must be woken once (`am broadcast -f 0x20 -n io.mififorge.smsrx/.SmsRx`)
    because 4.4 excludes stopped packages from broadcasts.
- **Import:** `3401`/`3405` call `import_rx` after the token check. Under `flock`, each `.msg` goes to
  `content insert --uri content://sms/inbox` (root is allowed to write: `WRITE_SMS` mode 0 for root),
  then the file is deleted. Malformed files are renamed `.bad`. The provider assigns the thread.
- **Verified with a real SMS from Vivo:** saved by the app (`parts=1 chars=4`), imported on the next
  `3405` as inbox row 4 (type 1, unread, same thread as earlier sends), and `3405` reported `unread:1`.
- **Messages lost during the investigation:** four incoming test messages were acknowledged to the
  carrier and discarded before this worked.

## BUILD LOG — follow-ups closed (2026-11-30)
- **Send confirmation:** 3404 waits up to 10 s for the framework's sent row and returns its `id`.
  Otherwise it fails with `pending:true` ("not confirmed yet, check before resending"). Verified with a
  real send (`SEND_SMS … mErrorCode -1`, row 5). The first version built epoch ms with `*1000`, which
  overflows mksh's 32-bit arithmetic (`1796093695*1000 = 797365272`) and matched an old row.
- **Background import:** `bin/sms-import.sh` (outside the httpd docroot) is run by heal.sh every 10 s and
  by 3401/3405. Verified: an SMS was imported with no browser open.
- **Sessions:** tokens expire on uptime and are bound to `/proc/sys/kernel/random/boot_id`, so clock jumps
  no longer kill them and a reboot ends them. The UI shows "Sign in again to use Messages".
- **Hardening:** `/data/local/nui` is reset at boot to root-owned `755`/`644` (tokens `600`, only the
  Dalvik cache owned by radio), with umask `022`/`077`. The `:8088` cellular DROP rule now uses
  `/system/bin/iptables`; the old `busybox iptables` call never worked because this busybox lacks the applet.
- ~~Still open~~ (closed in the next log): body over stdin, `req_id` dedup, SIM-ready check.

## BUILD LOG — send path hardened (2026-12-01)
The last gaps between 3404 and the §3.2 contract are closed:
- **SIM check:** a real send needs `getprop gsm.sim.state` = `READY`. Otherwise it fails with
  `"No SIM card ready (<state>)"` and `"sim":"<state>"`. Dry runs skip the check, so the boot warm-up
  works without a SIM.
- **One send at a time + dedup:** the send runs under `run/send.lock`. The UI sends a numeric `req_id`
  (one per destination + text, kept across retries). After the SMS service accepts the message, 3404
  records `req_id epoch since_ms parts` in `run/sms_dedup` (kept 120 s) *before* waiting for
  confirmation, so a retry that arrives meanwhile re-checks the database instead of resending.
  Verified: a send plus a retry with the same `req_id` returned the same `id` (the retry with
  `dedup:true`), and the radio log shows exactly one `SEND_SMS`.
- **Text over stdin:** the helper takes `-` in place of the base64 text and reads it from stdin, so
  message text never appears in `ps` or `/proc/<pid>/cmdline`. Verified with a two-line text
  containing quotes (`chars=27`).
- **Device quirks met:** busybox `flock` has no `-w`, so the code uses `busybox timeout 45 busybox flock 8`.
  mksh marks fds opened by `exec 8>file` close-on-exec, so `flock` never sees them ("Bad file
  descriptor"); the lock uses a `( … ) 8>file` subshell redirection instead. See `NOTES.md`.
- **Still differs from §3.2 (by design, not a gap):** the wire fields are `dest`/`text`, not `to`/`body`,
  and replies are `{sent, parts, id[, dedup]}` / `{pending:true}`, not the richer status object.
