# -*- coding: utf-8 -*-
"""Sets the large address flag on a 32-bit exe. DarkBASIC Pro clears it on every build.
usage: set_largeaddressaware.py <file.exe>"""
import ctypes
import ctypes.wintypes as W
import os
import shutil
import struct
import sys

IMAGE_FILE_RELOCS_STRIPPED     = 0x0001
IMAGE_FILE_EXECUTABLE_IMAGE    = 0x0002
IMAGE_FILE_LINE_NUMS_STRIPPED  = 0x0004
IMAGE_FILE_LOCAL_SYMS_STRIPPED = 0x0008
IMAGE_FILE_LARGE_ADDRESS_AWARE = 0x0020
IMAGE_FILE_32BIT_MACHINE       = 0x0100
IMAGE_FILE_DLL                 = 0x2000

FLAG_NAMES = [
    (IMAGE_FILE_RELOCS_STRIPPED,     "relocs stripped"),
    (IMAGE_FILE_EXECUTABLE_IMAGE,    "executable"),
    (IMAGE_FILE_LINE_NUMS_STRIPPED,  "line numbers stripped"),
    (IMAGE_FILE_LOCAL_SYMS_STRIPPED, "symbols stripped"),
    (IMAGE_FILE_LARGE_ADDRESS_AWARE, "LARGE_ADDRESS_AWARE"),
    (IMAGE_FILE_32BIT_MACHINE,       "32-bit machine"),
    (IMAGE_FILE_DLL,                 "DLL"),
]

MACHINE = {0x014c: "i386", 0x8664: "x86-64", 0x01c4: "ARM", 0xaa64: "ARM64"}


def describe(ch):
    return ", ".join(n for f, n in FLAG_NAMES if ch & f) or "(none)"


def recompute_checksum(path):
    """imagehlp!MapFileAndCheckSumA rewrites the OptionalHeader checksum."""
    try:
        imagehlp = ctypes.WinDLL("imagehlp")
    except OSError:
        return None
    header_sum = W.DWORD()
    check_sum = W.DWORD()
    imagehlp.MapFileAndCheckSumA.argtypes = [ctypes.c_char_p,
                                             ctypes.POINTER(W.DWORD),
                                             ctypes.POINTER(W.DWORD)]
    rc = imagehlp.MapFileAndCheckSumA(path.encode("mbcs"),
                                      ctypes.byref(header_sum),
                                      ctypes.byref(check_sum))
    if rc != 0:                       # CHECKSUM_SUCCESS == 0
        return None
    return header_sum.value, check_sum.value


def patch(path):
    print(path)
    with open(path, "rb") as f:
        data = bytearray(f.read())

    if data[0:2] != b"MZ":
        print("   not a PE image (no MZ) - skipped")
        return False
    e_lfanew = struct.unpack_from("<I", data, 0x3C)[0]
    if data[e_lfanew:e_lfanew + 4] != b"PE\0\0":
        print("   no PE signature at e_lfanew - skipped")
        return False

    coff = e_lfanew + 4
    machine = struct.unpack_from("<H", data, coff)[0]
    ch_off = coff + 18
    ch = struct.unpack_from("<H", data, ch_off)[0]

    opt = coff + 20
    magic = struct.unpack_from("<H", data, opt)[0]
    is_pe32 = (magic == 0x10b)
    old_sum = struct.unpack_from("<I", data, opt + 64)[0]

    print("   machine         %s (0x%04x)" % (MACHINE.get(machine, "?"), machine))
    print("   optional header %s" % ("PE32" if is_pe32 else "PE32+"))
    print("   characteristics 0x%04x  %s" % (ch, describe(ch)))

    if not is_pe32:
        print("   PE32+ image - 64-bit binaries are large-address-aware by "
              "definition; nothing to do")
        return False
    if ch & IMAGE_FILE_LARGE_ADDRESS_AWARE:
        print("   already LARGE_ADDRESS_AWARE - nothing to do")
        return False

    bak = path + ".pre-laa.bak"
    if not os.path.exists(bak):
        shutil.copy2(path, bak)
        print("   backup          %s" % os.path.basename(bak))

    new_ch = ch | IMAGE_FILE_LARGE_ADDRESS_AWARE
    struct.pack_into("<H", data, ch_off, new_ch)
    with open(path, "wb") as f:
        f.write(data)
    print("   characteristics 0x%04x  %s   <- set" % (new_ch, describe(new_ch)))

    if old_sum != 0:
        r = recompute_checksum(path)
        if r:
            hdr, calc = r
            if hdr != calc:
                with open(path, "r+b") as f:
                    f.seek(opt + 64)
                    f.write(struct.pack("<I", calc))
                print("   checksum        0x%08x -> 0x%08x  (recomputed)" % (old_sum, calc))
            else:
                print("   checksum        0x%08x  (already correct)" % calc)
        else:
            print("   checksum        could not recompute - left at 0x%08x" % old_sum)
    else:
        print("   checksum        0 (not used for an application image)")

    # read it back rather than trusting the write
    with open(path, "rb") as f:
        f.seek(ch_off)
        verify = struct.unpack("<H", f.read(2))[0]
    ok = bool(verify & IMAGE_FILE_LARGE_ADDRESS_AWARE)
    print("   verified        %s" % ("YES" if ok else "NO - PATCH FAILED"))
    return ok


if __name__ == "__main__":
    targets = sys.argv[1:]
    if not targets:
        here = os.path.dirname(os.path.abspath(__file__))
        targets = [os.path.abspath(os.path.join(here, "..", "CHIMERA_gui.exe"))]
    changed = 0
    for t in targets:
        if not os.path.exists(t):
            print("%s\n   missing - skipped" % t)
            continue
        if patch(t):
            changed += 1
    print("\n%d image(s) changed" % changed)
