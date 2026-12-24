#!/usr/bin/env python3
"""Patch a decoded MifiService tree (apktool d -r --force-manifest) so the vendor app stands aside
while the Wi-Fi repeater owns the radio (spec 001 §2).

    patch-mifiservice.py <tree> [--version-code N]   apply every edit, in place
    patch-mifiservice.py <tree> --check              only verify that every anchor matches; no writes

Every edit asserts that its anchor occurs exactly once; otherwise nothing at all is written and the
script exits 2 naming the anchor. The edits:
  1. WifiApController.nuiRepeaterOn(): true while /data/local/nui/run/repeater.on exists
     (the flag is root-owned and world-readable; the app runs as uid 1000).
  2. RefreshAlarmReceiver skips the hotspot guard and the idle auto-off while the flag exists
     (the Jetty start check after them still runs).
  3. setWifiApEnabled(false) skips setWifiEnabled(true) while the flag exists.
  4. A broadcast com.mififorge.REPEATER, boolean extra "on": true -> HandleUnBindCommand(),
     false -> HandleBindCommand(saved ssid, saved password).
  5. versionCode raised above the stock 1, so PackageManager keeps the update across reboots.

The flag path and the broadcast (name + extra) are a stable contract with repeater.sh: changing them
needs a new broadcast name and a preflight check in install.sh.
"""
import os
import re
import sys

FLAG = "/data/local/nui/run/repeater.on"
ACTION = "com.mififorge.REPEATER"
MARK = "nuiRepeaterOn"
DEFAULT_VERSION_CODE = 1001   # our updates: > 1 (stock); install.sh treats >= 1000 as "ours"

WAC = "smali/com/mifiservice/device/WifiApController.smali"
RAR = "smali/com/mifiservice/service/MifiService$RefreshAlarmReceiver.smali"
SVC = "smali/com/mifiservice/service/MifiService.smali"
RRX = "smali/com/mifiservice/service/MifiService$RemoteReceiver.smali"

CHECK = ("    invoke-static {{}}, Lcom/mifiservice/device/WifiApController;->nuiRepeaterOn()Z\n\n"
         "    move-result {r}\n\n"
         "    if-nez {r}, {label}\n\n")

NUI_METHOD = (
    ".method public static nuiRepeaterOn()Z\n"
    "    .locals 2\n\n"
    "    new-instance v0, Ljava/io/File;\n\n"
    "    const-string v1, \"" + FLAG + "\"\n\n"
    "    invoke-direct {v0, v1}, Ljava/io/File;-><init>(Ljava/lang/String;)V\n\n"
    "    invoke-virtual {v0}, Ljava/io/File;->exists()Z\n\n"
    "    move-result v0\n\n"
    "    return v0\n"
    ".end method\n\n")

# (file, anchor, replacement-builder, description). Anchors are matched verbatim.
ANCHOR_SET_AP = ".method public setWifiApEnabled(Landroid/net/wifi/WifiConfiguration;Z)I\n"
ANCHOR_IDLE = ("    :cond_0\n"
               "    invoke-static {}, Lcom/mifiservice/device/LedController;->getInstance()Lcom/mifiservice/device/LedController;\n\n"
               "    move-result-object v1\n\n"
               "    iget v1, v1, Lcom/mifiservice/device/LedController;->idle_count:I\n")
ANCHOR_WIFI_ON = ("    :cond_5\n"
                  "    iget-object v3, p0, Lcom/mifiservice/device/WifiApController;->mWifiManager:Landroid/net/wifi/WifiManager;\n\n"
                  "    invoke-virtual {v3, v7}, Landroid/net/wifi/WifiManager;->setWifiEnabled(Z)Z\n")
ANCHOR_FILTER = ("    const-string v0, \"com.android.Remote.SET.WIFI\"\n\n"
                 "    invoke-virtual {v7, v0}, Landroid/content/IntentFilter;->addAction(Ljava/lang/String;)V\n")
ANCHOR_RECV = "    const-string v7, \"com.android.Remote.SET.WIFI\"\n"
ANCHOR_RECV_METHOD = ".method public onReceive(Landroid/content/Context;Landroid/content/Intent;)V\n    .locals 11\n"

RECV_BLOCK = (
    "    const-string v7, \"" + ACTION + "\"\n\n"
    "    invoke-virtual {v0, v7}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z\n\n"
    "    move-result v7\n\n"
    "    if-eqz v7, :nui_skip\n\n"
    "    const-string v7, \"on\"\n\n"
    "    const/4 v8, 0x0\n\n"
    "    invoke-virtual {p2, v7, v8}, Landroid/content/Intent;->getBooleanExtra(Ljava/lang/String;Z)Z\n\n"
    "    move-result v7\n\n"
    "    iget-object v8, p0, Lcom/mifiservice/service/MifiService$RemoteReceiver;->this$0:Lcom/mifiservice/service/MifiService;\n\n"
    "    if-eqz v7, :nui_off\n\n"
    "    invoke-virtual {v8}, Lcom/mifiservice/service/MifiService;->HandleUnBindCommand()V\n\n"
    "    return-void\n\n"
    "    :nui_off\n"
    "    invoke-static {}, Lcom/mifiservice/config/MifiConfiguration;->getInstance()Lcom/mifiservice/config/MifiConfiguration;\n\n"
    "    move-result-object v9\n\n"
    "    iget-object v10, v9, Lcom/mifiservice/config/MifiConfiguration;->WIFIssid:Ljava/lang/String;\n\n"
    "    iget-object v9, v9, Lcom/mifiservice/config/MifiConfiguration;->WIFIpassword:Ljava/lang/String;\n\n"
    "    invoke-virtual {v8, v10, v9}, Lcom/mifiservice/service/MifiService;->HandleBindCommand(Ljava/lang/String;Ljava/lang/String;)V\n\n"
    "    return-void\n\n"
    "    :nui_skip\n")


class AnchorError(Exception):
    pass


def once(text, anchor, where):
    n = text.count(anchor)
    if n != 1:
        raise AnchorError("%s: anchor %r occurs %d times (want exactly 1)" % (where, anchor.strip().splitlines()[0], n))
    return text.index(anchor)


def need_label(text, label, where):
    if len(re.findall(r"^    %s$" % re.escape(label), text, re.M)) != 1:
        raise AnchorError("%s: jump target %s is not defined exactly once" % (where, label))


def plan(tree, version_code):
    """Compute every new file content without writing anything. Raises AnchorError."""
    files = {}

    def read(rel):
        if rel not in files:
            p = os.path.join(tree, rel)
            if not os.path.isfile(p):
                raise AnchorError("%s: file missing" % rel)
            with open(p, encoding="utf-8") as f:
                files[rel] = f.read()
        return files[rel]

    for rel in (WAC, RAR, SVC, RRX):
        if MARK in read(rel) or ACTION in read(rel):
            raise AnchorError("%s: already patched (found %s); start from a fresh apktool tree" % (rel, MARK))

    # 1 + 3: WifiApController
    t = read(WAC)
    i = once(t, ANCHOR_SET_AP, WAC + " (edit 1)")
    t = t[:i] + NUI_METHOD + t[i:]
    i = once(t, ANCHOR_WIFI_ON, WAC + " (edit 3)")
    need_label(t, ":cond_6", WAC + " (edit 3)")
    cut = i + len("    :cond_5\n")
    t = t[:cut] + CHECK.format(r="v3", label=":cond_6") + t[cut:]
    files[WAC] = t

    # 2: RefreshAlarmReceiver (hotspot guard + idle auto-off)
    t = read(RAR)
    i = once(t, ANCHOR_IDLE, RAR + " (edit 2)")
    need_label(t, ":cond_2", RAR + " (edit 2)")
    cut = i + len("    :cond_0\n")
    t = t[:cut] + CHECK.format(r="v1", label=":cond_2") + t[cut:]
    files[RAR] = t

    # 4a: register the broadcast next to the vendor's own remote action
    t = read(SVC)
    i = once(t, ANCHOR_FILTER, SVC + " (edit 4)")
    cut = i + len(ANCHOR_FILTER)
    t = t[:cut] + ("\n    const-string v0, \"" + ACTION + "\"\n\n"
                   "    invoke-virtual {v7, v0}, Landroid/content/IntentFilter;->addAction(Ljava/lang/String;)V\n") + t[cut:]
    files[SVC] = t

    # 4b: handle it in RemoteReceiver.onReceive (uses v7..v10: needs .locals 11)
    t = read(RRX)
    once(t, ANCHOR_RECV_METHOD, RRX + " (edit 4, .locals 11)")
    i = once(t, ANCHOR_RECV, RRX + " (edit 4)")
    t = t[:i] + RECV_BLOCK + "\n" + t[i:]
    files[RRX] = t

    # 5: versionCode (apktool.yml versionInfo; also a text manifest if --force-manifest decoded one)
    t = read("apktool.yml")
    if re.search(r"^versionInfo:", t, re.M):
        m = re.search(r"^  versionCode: *'?(\d+)'?$", t, re.M)
        if not m:
            raise AnchorError("apktool.yml (edit 5): versionInfo without versionCode")
        if int(m.group(1)) >= version_code:
            raise AnchorError("apktool.yml (edit 5): versionCode %s is not below %d" % (m.group(1), version_code))
        t = t[:m.start()] + "  versionCode: %d" % version_code + t[m.end():]
    else:
        t = t.rstrip("\n") + "\nversionInfo:\n  versionCode: %d\n  versionName: 1.0-nui\n" % version_code
    files["apktool.yml"] = t
    man = os.path.join(tree, "AndroidManifest.xml")
    if os.path.isfile(man):
        with open(man, "rb") as f:
            raw = f.read()
        if raw.lstrip().startswith(b"<"):
            m = raw.decode("utf-8")
            n = len(re.findall(r'android:versionCode="\d+"', m))
            if n > 1:
                raise AnchorError("AndroidManifest.xml (edit 5): %d versionCode attributes" % n)
            if n == 1:
                files["AndroidManifest.xml"] = re.sub(r'android:versionCode="\d+"',
                                                      'android:versionCode="%d"' % version_code, m)
    return files


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print(__doc__.strip())
        return 0 if len(argv) >= 2 else 2
    tree = argv[1]
    check = "--check" in argv
    vc = DEFAULT_VERSION_CODE
    if "--version-code" in argv:
        vc = int(argv[argv.index("--version-code") + 1])
    if vc <= 1:
        print("patch-mifiservice: --version-code must be above the stock 1", file=sys.stderr)
        return 2
    try:
        files = plan(tree, vc)
    except AnchorError as e:
        print("patch-mifiservice: refusing: %s" % e, file=sys.stderr)
        return 2
    if check:
        print("patch-mifiservice: all anchors match")
        return 0
    for rel, text in files.items():
        p = os.path.join(tree, rel)
        tmp = p + ".nui-tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, p)
    print("patch-mifiservice: patched %d files, versionCode %d" % (len(files), vc))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
