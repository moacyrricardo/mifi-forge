#!/usr/bin/env python3
"""Tests for nui-api/mifiservice-patch/patch-mifiservice.py against a tiny SYNTHETIC smali tree.

The fixture is written here from scratch: it only reproduces the anchor shapes the patcher looks for,
never vendor code. The real APK is never used.   Run: python3 nui-api/tests/test_patch_mifiservice.py
"""
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
PATCH = os.path.join(HERE, "..", "mifiservice-patch", "patch-mifiservice.py")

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
YML = "version: 3.0.3\napkFileName: MifiService.apk\n"


def make_tree(root, **over):
    files = {
        "smali/com/mifiservice/device/WifiApController.smali": WAC,
        "smali/com/mifiservice/service/MifiService$RefreshAlarmReceiver.smali": RAR,
        "smali/com/mifiservice/service/MifiService.smali": SVC,
        "smali/com/mifiservice/service/MifiService$RemoteReceiver.smali": RRX,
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

    def test_check_mode_writes_nothing(self):
        make_tree(self.root)
        r = run(self.root, "--check")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertNotIn("nuiRepeaterOn", read(self.root, "smali/com/mifiservice/device/WifiApController.smali"))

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


if __name__ == "__main__":
    unittest.main(verbosity=2)
