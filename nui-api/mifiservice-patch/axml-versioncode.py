#!/usr/bin/env python3
"""Set android:versionCode in the binary AndroidManifest.xml of an APK (spec 001 §2, edit 5).

apktool 3.x decodes with -r (resources and manifest kept binary) and has no --force-manifest, so
the versionCode can't be raised through apktool.yml. This rewrites the one typed-int attribute in
the binary XML instead. Run it on the UNSIGNED apk, before jarsigner.

    axml-versioncode.py <apk> <versionCode>      rewrite in place; refuses unless exactly one
                                                 versionCode attribute (an int) is found on <manifest>
    axml-versioncode.py --read <apk>             print the current versionCode
    axml-versioncode.py --ours <apk> <versionCode>
                                                 exit 0 only if the APK is our patched vendor app: its
                                                 versionCode is exactly <versionCode> and a classes*.dex
                                                 carries the patch's broadcast (com.mififorge.REPEATER);
                                                 otherwise print why and exit 1

Standard library only.
"""
import struct
import sys
import zipfile
import os
import tempfile

RES_XML_TYPE = 0x0003
RES_STRING_POOL_TYPE = 0x0001
RES_XML_START_ELEMENT_TYPE = 0x0102
TYPE_INT_DEC = 0x10
TYPE_INT_HEX = 0x11
UTF8_FLAG = 1 << 8


def strings(buf, off):
    _t, hsize, _size, count, _styles, flags, sstart, _ = struct.unpack_from("<HHIIIIII", buf, off)
    utf8 = bool(flags & UTF8_FLAG)
    offs = struct.unpack_from("<%dI" % count, buf, off + hsize)
    base = off + sstart
    out = []
    for o in offs:
        p = base + o
        if utf8:
            n = buf[p]; p += 2 if n & 0x80 else 1          # utf-16 length (skipped)
            n = buf[p]
            if n & 0x80:
                n = ((n & 0x7F) << 8) | buf[p + 1]; p += 2
            else:
                p += 1
            out.append(buf[p:p + n].decode("utf-8", "replace"))
        else:
            n = struct.unpack_from("<H", buf, p)[0]; p += 2
            if n & 0x8000:
                n = ((n & 0x7FFF) << 16) | struct.unpack_from("<H", buf, p)[0]; p += 2
            out.append(buf[p:p + 2 * n].decode("utf-16-le", "replace"))
    return out


def find_version(buf):
    """Return (offset of the attribute's data word, current value)."""
    t, hsize, _size = struct.unpack_from("<HHI", buf, 0)
    if t != RES_XML_TYPE:
        raise SystemExit("axml-versioncode: not a binary XML manifest")
    off, pool, hits = hsize, None, []
    while off < len(buf):
        ct, chs, csz = struct.unpack_from("<HHI", buf, off)
        if ct == RES_STRING_POOL_TYPE and pool is None:
            pool = strings(buf, off)
        elif ct == RES_XML_START_ELEMENT_TYPE and pool is not None:
            # ResXMLTree_node (16) + attrExt: ns, name, attrStart(2), attrSize(2), attrCount(2), ...
            ext = off + chs
            _ns, name, astart, asize, acount = struct.unpack_from("<IIHHH", buf, ext)
            if pool[name] == "manifest":
                for i in range(acount):
                    a = ext + astart + i * asize
                    _ans, aname, _raw, _vsz, _r0, dtype, data = struct.unpack_from("<IIIHBBI", buf, a)
                    if 0 <= aname < len(pool) and pool[aname] == "versionCode":
                        if dtype not in (TYPE_INT_DEC, TYPE_INT_HEX):
                            raise SystemExit("axml-versioncode: versionCode is not an int (type 0x%x)" % dtype)
                        hits.append((a + 16, data))
                break
        off += csz
    if len(hits) != 1:
        raise SystemExit("axml-versioncode: expected exactly one versionCode on <manifest>, found %d" % len(hits))
    return hits[0]


PATCH_MARK = b"com.mififorge.REPEATER"   # patch-mifiservice.py's ACTION: only our patched app has it


def ours(apk, want):
    try:
        with zipfile.ZipFile(apk) as z:
            vc = find_version(z.read("AndroidManifest.xml"))[1]
            if vc != want:
                return "versionCode is %d, ours is %d" % (vc, want)
            if not any(PATCH_MARK in z.read(n) for n in z.namelist() if n.startswith("classes") and n.endswith(".dex")):
                return "no %s in its code (not our patch)" % PATCH_MARK.decode()
    except (zipfile.BadZipFile, KeyError, OSError, struct.error) as e:
        return "not a readable APK (%s)" % e
    except SystemExit as e:
        return str(e)
    return None


def main(argv):
    if len(argv) == 4 and argv[1] == "--ours":
        why = ours(argv[2], int(argv[3]))
        if why:
            print("axml-versioncode: " + why)
            return 1
        return 0
    if len(argv) == 3 and argv[1] == "--read":
        with zipfile.ZipFile(argv[2]) as z:
            print(find_version(z.read("AndroidManifest.xml"))[1])
        return 0
    if len(argv) != 3:
        raise SystemExit(__doc__)
    apk, vc = argv[1], int(argv[2])
    with zipfile.ZipFile(apk) as z:
        buf = bytearray(z.read("AndroidManifest.xml"))
        at, old = find_version(buf)
        if old >= vc:
            raise SystemExit("axml-versioncode: current versionCode %d is not below %d" % (old, vc))
        struct.pack_into("<I", buf, at, vc)
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(apk)), suffix=".apk")
        os.close(fd)
        with zipfile.ZipFile(tmp, "w") as out:
            for info in z.infolist():
                data = bytes(buf) if info.filename == "AndroidManifest.xml" else z.read(info.filename)
                out.writestr(info, data)   # keeps each entry's own compression (resources.arsc stays stored)
    os.replace(tmp, apk)
    print("axml-versioncode: versionCode %d -> %d" % (old, vc))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
