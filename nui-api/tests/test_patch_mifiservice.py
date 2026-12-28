#!/usr/bin/env python3
"""Tests for nui-api/mifiservice-patch/patch-mifiservice.py against a tiny SYNTHETIC smali tree.

The fixture is written here from scratch: it only reproduces the anchor shapes the patcher looks for,
never vendor code. The real APK is never used.   Run: python3 nui-api/tests/test_patch_mifiservice.py
"""
import os
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
PATCH = os.path.join(HERE, "..", "mifiservice-patch", "patch-mifiservice.py")
AXML = os.path.join(HERE, "..", "mifiservice-patch", "axml-versioncode.py")
BUILD = os.path.join(HERE, "..", "mifiservice-patch", "build.sh")

WAC = """.class public Lcom/mifiservice/device/WifiApController;
.super Ljava/lang/Object;

.method public static getInstance()Lcom/mifiservice/device/WifiApController;
    .locals 1
    const/4 v0, 0x0
    return-object v0
.end method

.method public setWifiApEnabled(Landroid/net/wifi/WifiConfiguration;Z)I
    .locals 9
    if-eqz p2, :cond_5
    goto :goto_1
    :cond_5
    iget-object v3, p0, Lcom/mifiservice/device/WifiApController;->mWifiManager:Landroid/net/wifi/WifiManager;

    invoke-virtual {v3, v7}, Landroid/net/wifi/WifiManager;->setWifiEnabled(Z)Z

    :cond_6
    :goto_1
    const/4 v0, 0x0
    return v0
.end method
"""
RAR = """.class Lcom/mifiservice/service/MifiService$RefreshAlarmReceiver;
.super Landroid/content/BroadcastReceiver;

.method public onReceive(Landroid/content/Context;Landroid/content/Intent;)V
    .locals 7
    :cond_0
    invoke-static {}, Lcom/mifiservice/device/LedController;->getInstance()Lcom/mifiservice/device/LedController;

    move-result-object v1

    iget v1, v1, Lcom/mifiservice/device/LedController;->idle_count:I

    const/16 v2, 0xbb8
    if-ge v1, v2, :cond_4
    :cond_2
    nop
    :cond_4
    return-void
.end method
"""
SVC = """.class public Lcom/mifiservice/service/MifiService;
.super Landroid/app/Service;

.method public onCreate()V
    .locals 8
    new-instance v7, Landroid/content/IntentFilter;
    invoke-direct {v7}, Landroid/content/IntentFilter;-><init>()V
    const-string v0, "com.android.Remote.SET.WIFI"

    invoke-virtual {v7, v0}, Landroid/content/IntentFilter;->addAction(Ljava/lang/String;)V

    return-void
.end method
"""
RRX = """.class Lcom/mifiservice/service/MifiService$RemoteReceiver;
.super Landroid/content/BroadcastReceiver;

.method public onReceive(Landroid/content/Context;Landroid/content/Intent;)V
    .locals 11
    invoke-virtual {p2}, Landroid/content/Intent;->getAction()Ljava/lang/String;
    move-result-object v0
    const-string v7, "com.android.Remote.SET.WIFI"
    invoke-virtual {v0, v7}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z
    return-void
.end method
"""
LED = """.class public Lcom/mifiservice/device/LedController;
.super Ljava/lang/Object;

.field WIFI_LED_DEV:Ljava/lang/String;

.field final LIGHT_ON:[B

.method private handle_power(III)V
    .locals 8

    .prologue
    const/4 v3, 0x0

    .line 155
    const/4 v0, 0x1
    if-eq p2, v0, :cond_1
    return-void
    :cond_1
    return-void
.end method

.method private setBrightness(Ljava/lang/String;[B)V
    .locals 0
    return-void
.end method

.method public handle_wifi(I)V
    .locals 1

    .prologue
    .line 141
    const/4 v0, 0x0
    return-void
.end method

.method public setMode(III)V
    .locals 8

    .prologue
    const/4 v3, 0x3

    .line 342
    if-eqz p2, :cond_0
    return-void
    :cond_0
    return-void
.end method
"""
YML = "version: 3.0.3\napkFileName: MifiService.apk\n"


LEDP = "smali/com/mifiservice/device/LedController.smali"


def make_tree(root, **over):
    files = {
        "smali/com/mifiservice/device/WifiApController.smali": WAC,
        "smali/com/mifiservice/service/MifiService$RefreshAlarmReceiver.smali": RAR,
        "smali/com/mifiservice/service/MifiService.smali": SVC,
        "smali/com/mifiservice/service/MifiService$RemoteReceiver.smali": RRX,
        "smali/com/mifiservice/device/LedController.smali": LED,
        "apktool.yml": YML,
    }
    files.update(over)
    for rel, text in files.items():
        p = os.path.join(root, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w") as f:
            f.write(text)


def run(*args):
    return subprocess.run([sys.executable, PATCH] + list(args), capture_output=True, text=True)


def read(root, rel):
    with open(os.path.join(root, rel)) as f:
        return f.read()


class PatchTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = self.tmp.name

    def tearDown(self):
        self.tmp.cleanup()

    def test_applies_all_five_edits(self):
        make_tree(self.root)
        r = run(self.root)
        self.assertEqual(r.returncode, 0, r.stderr)
        wac = read(self.root, "smali/com/mifiservice/device/WifiApController.smali")
        self.assertIn(".method public static nuiRepeaterOn()Z", wac)
        self.assertIn('"/data/local/nui/run/repeater.on"', wac)
        # edit 3: the flag check sits between :cond_5 and setWifiEnabled, jumping past it
        i5, ic, iw = wac.index(":cond_5\n"), wac.index("if-nez v3, :cond_6"), wac.index("setWifiEnabled(Z)Z")
        self.assertTrue(i5 < ic < iw)
        rar = read(self.root, "smali/com/mifiservice/service/MifiService$RefreshAlarmReceiver.smali")
        self.assertLess(rar.index("if-nez v1, :cond_2"), rar.index("idle_count"))
        svc = read(self.root, "smali/com/mifiservice/service/MifiService.smali")
        self.assertIn('const-string v0, "com.mififorge.REPEATER"', svc)
        rrx = read(self.root, "smali/com/mifiservice/service/MifiService$RemoteReceiver.smali")
        self.assertLess(rrx.index("com.mififorge.REPEATER"), rrx.index("com.android.Remote.SET.WIFI"))
        self.assertIn("HandleUnBindCommand()V", rrx)
        self.assertIn("HandleBindCommand(Ljava/lang/String;Ljava/lang/String;)V", rrx)
        self.assertIn('"on"', rrx)
        yml = read(self.root, "apktool.yml")
        self.assertIn("versionInfo:\n  versionCode: 1001", yml)

    def test_led_controller_edits(self):
        make_tree(self.root)
        r = run(self.root)
        self.assertEqual(r.returncode, 0, r.stderr)
        led = read(self.root, LEDP)
        call = "invoke-static {}, Lcom/mifiservice/device/WifiApController;->nuiRepeaterOn()Z"
        self.assertEqual(led.count(call), 3)

        def body(header):
            i = led.index(header)
            return led[i:led.index(".end method", i)]
        # 6a: setMode, before anything else: led 0 with the flag -> color 1 (on)
        m = body(".method public setMode(III)V")
        self.assertTrue(m.index(".line 342") < m.index("if-nez p1, :nui_led") < m.index(call)
                        < m.index("const/4 p2, 0x1") < m.index("    :nui_led\n") < m.index("if-eqz p2, :cond_0"))
        # 6b: handle_power: the flag is activity (wifi = 1) before the idle check
        m = body(".method private handle_power(III)V")
        self.assertTrue(m.index(".line 155") < m.index(call) < m.index("if-eqz v0, :nui_idle")
                        < m.index("const/4 p2, 0x1") < m.index("    :nui_idle\n") < m.index("if-eq p2, v0, :cond_1"))
        # 6c: handle_wifi: with the flag no vendor AP start/stop; a restore relights the Wi-Fi LED
        m = body(".method public handle_wifi(I)V")
        self.assertTrue(m.index(call) < m.index("if-eqz p1, :nui_wifi_ret") < m.index("->WIFI_LED_DEV:")
                        < m.index("->LIGHT_ON:[B") < m.index("->setBrightness(Ljava/lang/String;[B)V")
                        < m.index("    :nui_wifi_ret\n    return-void") < m.index("    :nui_wifi\n") < m.index("const/4 v0, 0x0"))

    def test_led_anchor_missing_refuses_and_writes_nothing(self):
        for old, new, what in (("    .line 342\n", "    .line 343\n", "edit 6a"),
                               ("    .line 155\n", "    .line 156\n", "edit 6b"),
                               ("    .line 141\n", "    .line 140\n", "edit 6c"),
                               ("handle_wifi(I)V\n    .locals 1", "handle_wifi(I)V\n    .locals 2", "edit 6c"),
                               (".field final LIGHT_ON:[B", ".field final LIGHT_ON2:[B", "edit 6")):
            with tempfile.TemporaryDirectory() as root:
                make_tree(root, **{LEDP: LED.replace(old, new)})
                for args in ((root,), (root, "--check")):
                    r = run(*args)
                    self.assertEqual(r.returncode, 2, (old, args))
                    self.assertIn(what, r.stderr)
                self.assertNotIn("nuiRepeaterOn", read(root, LEDP))
                self.assertNotIn("nuiRepeaterOn", read(root, "smali/com/mifiservice/device/WifiApController.smali"))

    def test_led_anchor_outside_its_method_refuses(self):
        moved = LED.replace("    const/4 v3, 0x3\n\n    .line 342\n", "").replace(
            "    const/4 v3, 0x0\n\n    .line 155\n", "    const/4 v3, 0x3\n\n    .line 342\n    const/4 v3, 0x0\n\n    .line 155\n")
        make_tree(self.root, **{LEDP: moved})
        r = run(self.root, "--check")
        self.assertEqual(r.returncode, 2)
        self.assertIn("not inside .method public setMode", r.stderr)

    def test_already_patched_led_controller_refuses(self):
        make_tree(self.root, **{LEDP: LED.replace("    .line 141\n", "    .line 141\n    invoke-static {}, "
                                                  "Lcom/mifiservice/device/WifiApController;->nuiRepeaterOn()Z\n")})
        r = run(self.root, "--check")
        self.assertEqual(r.returncode, 2)
        self.assertIn("LedController.smali: already patched", r.stderr)

    def test_check_mode_writes_nothing(self):
        make_tree(self.root)
        r = run(self.root, "--check")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertNotIn("nuiRepeaterOn", read(self.root, "smali/com/mifiservice/device/WifiApController.smali"))
        self.assertNotIn("nuiRepeaterOn", read(self.root, LEDP))

    def test_missing_anchor_refuses_and_writes_nothing(self):
        make_tree(self.root, **{"smali/com/mifiservice/service/MifiService$RefreshAlarmReceiver.smali":
                                RAR.replace("idle_count", "idle_counter")})
        r = run(self.root)
        self.assertEqual(r.returncode, 2)
        self.assertIn("edit 2", r.stderr)
        # all-or-nothing: no other file was touched either
        self.assertNotIn("nuiRepeaterOn", read(self.root, "smali/com/mifiservice/device/WifiApController.smali"))

    def test_duplicate_anchor_refuses(self):
        make_tree(self.root, **{"smali/com/mifiservice/service/MifiService.smali":
                                SVC.replace("    return-void", "    const-string v0, \"com.android.Remote.SET.WIFI\"\n\n"
                                            "    invoke-virtual {v7, v0}, Landroid/content/IntentFilter;->addAction(Ljava/lang/String;)V\n\n    return-void")})
        r = run(self.root)
        self.assertEqual(r.returncode, 2)
        self.assertIn("occurs 2 times", r.stderr)

    def test_too_few_locals_refuses(self):
        make_tree(self.root, **{"smali/com/mifiservice/service/MifiService$RemoteReceiver.smali":
                                RRX.replace(".locals 11", ".locals 8")})
        r = run(self.root)
        self.assertEqual(r.returncode, 2)
        self.assertIn(".locals 11", r.stderr)

    def test_already_patched_tree_refuses(self):
        make_tree(self.root)
        self.assertEqual(run(self.root).returncode, 0)
        r = run(self.root)
        self.assertEqual(r.returncode, 2)
        self.assertIn("already patched", r.stderr)

    def test_existing_version_info_is_raised(self):
        make_tree(self.root, **{"apktool.yml": YML + "versionInfo:\n  versionCode: '1'\n  versionName: '1.0'\n"})
        self.assertEqual(run(self.root, "--version-code", "1002").returncode, 0)
        self.assertIn("  versionCode: 1002", read(self.root, "apktool.yml"))

    def test_text_manifest_version_code_is_raised(self):
        make_tree(self.root, **{"AndroidManifest.xml":
                                '<?xml version="1.0"?>\n<manifest android:versionCode="1" package="com.mifiservice.hello"/>\n'})
        self.assertEqual(run(self.root).returncode, 0)
        self.assertIn('android:versionCode="1001"', read(self.root, "AndroidManifest.xml"))

    def test_version_code_must_exceed_stock(self):
        make_tree(self.root)
        self.assertEqual(run(self.root, "--version-code", "1").returncode, 2)


def binary_manifest(version_code):
    """A minimal binary AndroidManifest.xml: a UTF-8 string pool and <manifest versionCode=N>."""
    names = [b"manifest", b"versionCode"]
    data = b"".join(bytes([len(n), len(n)]) + n + b"\0" for n in names)
    data += b"\0" * (-len(data) % 4)
    hsize = 28
    sstart = hsize + 4 * len(names)
    offs, o = [], 0
    for n in names:
        offs.append(o); o += len(n) + 3
    pool = struct.pack("<HHIIIIII", 0x0001, hsize, sstart + len(data), len(names), 0, 1 << 8, sstart, 0)
    pool += struct.pack("<%dI" % len(names), *offs) + data
    attr = struct.pack("<IIIHBBI", 0xFFFFFFFF, 1, 0xFFFFFFFF, 8, 0, 0x10, version_code)
    ext = struct.pack("<IIHHHHHH", 0xFFFFFFFF, 0, 20, 20, 1, 0, 0, 0)
    elem = struct.pack("<HHIII", 0x0102, 16, 16 + len(ext) + len(attr), 1, 0xFFFFFFFF) + ext + attr
    body = pool + elem
    return struct.pack("<HHI", 0x0003, 8, 8 + len(body)) + body


def make_apk(path, version_code=1001, dex=b"dex\n035\0...com.mififorge.REPEATER..."):
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("AndroidManifest.xml", binary_manifest(version_code))
        z.writestr("classes.dex", dex)


class TestOurApk(unittest.TestCase):
    """axml-versioncode.py --ours and build.sh --verify-ours (spec 001 S2/S9: what counts as our app)."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.apk = os.path.join(self.tmp.name, "a.apk")

    def tearDown(self):
        self.tmp.cleanup()

    def ours(self):
        return subprocess.run([sys.executable, AXML, "--ours", self.apk, "1001"], capture_output=True, text=True)

    def verify(self):
        return subprocess.run(["sh", BUILD, "--verify-ours", self.apk, "--no-signer"], capture_output=True, text=True)

    def test_read_synthetic_manifest(self):
        make_apk(self.apk, 1001)
        r = subprocess.run([sys.executable, AXML, "--read", self.apk], capture_output=True, text=True)
        self.assertEqual(r.stdout.strip(), "1001")

    def test_our_patched_app(self):
        make_apk(self.apk)
        self.assertEqual(self.ours().returncode, 0)
        self.assertEqual(self.verify().returncode, 0)

    def test_other_version_code_is_not_ours(self):
        make_apk(self.apk, 1002)
        r = self.ours()
        self.assertEqual(r.returncode, 1)
        self.assertIn("versionCode is 1002", r.stdout)
        self.assertEqual(self.verify().returncode, 4)

    def test_vendor_update_without_the_patch_is_not_ours(self):
        make_apk(self.apk, 1001, dex=b"dex\n035\0vendor code only")
        self.assertIn("not our patch", self.ours().stdout)
        self.assertEqual(self.verify().returncode, 4)

    def test_empty_or_broken_file_is_not_ours(self):
        open(self.apk, "w").close()
        self.assertEqual(self.verify().returncode, 4)
        with open(self.apk, "w") as f:
            f.write("not a zip")
        self.assertEqual(self.ours().returncode, 1)
        self.assertEqual(self.verify().returncode, 4)

    def test_build_prints_our_version_code(self):
        r = subprocess.run(["sh", BUILD, "--print-version-code"], capture_output=True, text=True)
        self.assertEqual(r.stdout.strip(), "1001")


if __name__ == "__main__":
    unittest.main(verbosity=2)
