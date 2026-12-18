"""Generate two interoperable filesystem samples. Never accepts a disk target.

Uses private regular files in a previously nonexistent output directory. External
e2fsprogs and ntfs-3g utilities operate only on those files. No device, loop
setup, privilege change, mount, or access to existing disks is required.
"""
from pathlib import Path
import argparse
import os
import shutil
import stat
import struct
import subprocess as sp
import tempfile
import uuid
import zlib

SIZE = 8 * 1024 * 1024
NOTE = b"MyOS volume fixture: Preview 3\n"
LONG = b"start of multiblock text\n" + b"directory data\n" * 280 + b"end of multiblock text\n"
TREE = ("System/Boot", "System/Kernel", "System/Drivers", "System/Frameworks",
        "System/Services", "Applications/Terminal.app", "Applications/Files.app",
        "Applications/Settings.app", "Applications/TextEditor.app",
        "Applications/ActivityMonitor.app", "Applications/AssemblyStudio.app",
        "Library/Fonts", "Library/Preferences", "Library/Compatibility", "Library/Packages",
        "Users", "Volumes", "bin", "dev", "etc", "var", "tmp")


def run(*args, output=True):
    return sp.run(list(map(str, args)), check=True, stdout=sp.PIPE,
                  stderr=sp.PIPE).stdout if output else None


def sized(path, bytes_):
    with path.open("xb") as f:
        f.truncate(bytes_)
    assert stat.S_ISREG(path.lstat().st_mode)


def ext4(path, tree, *, block=1024, profile="none,extent,filetype", size=SIZE):
    sized(path, size)
    run("mke2fs", "-q", "-t", "ext4", "-b", block, "-I", 256, "-L",
        "MYOS_EXT4", "-O", profile, "-d", tree, path)
    run("e2fsck", "-fn", path)


def fixtures(out):
    out = Path(out)
    out.mkdir(exist_ok=False)
    with tempfile.TemporaryDirectory(dir=out) as td:
        tree = Path(td)/"tree"
        tree.mkdir()
        for d in TREE:
            (tree/d).mkdir(parents=True, exist_ok=True)
        for d in TREE:
            if d.endswith(".app"):
                (tree/d/"Info.txt").write_text("Application directory fixture; not executable.\n")
        for p, data in [("System/Boot/manifest.txt", NOTE), ("etc/long.txt", LONG),
                        ("etc/empty", b""), ("etc/sample.bin", b"DATAheader\0"),
                        ("etc/elf.sig", b"\x7fELF\0header only")]:
            (tree/p).write_bytes(data)
            (tree/p).chmod(0o644)
        ext4(out/"ext4.img", tree)
        assert run("debugfs","-R","cat /System/Boot/manifest.txt",out/"ext4.img") == NOTE
        assert run("debugfs","-R","cat /etc/long.txt",out/"ext4.img") == LONG
        ntfs = out/"ntfs.img"
        sized(ntfs,SIZE)
        run("mkntfs","-F","-Q","-s",512,"-c",4096,"-L","MYOS_NTFS",ntfs)
        run("ntfscp",ntfs,tree/"System/Boot/manifest.txt","/README.txt")
        assert run("ntfscat",ntfs,"/README.txt") == NOTE
        # Probe verifies NTFS eligibility read-only; it does not mount anything.
        run("ntfs-3g.probe","--readonly",ntfs)
    return out


def partition(src, dst, kind):
    """Make a bounded sample partition wrapper. Never replaces existing files."""
    data = src.read_bytes()
    assert len(data) % 512 == 0 and len(data) <= (64 << 20)
    n = len(data)//512
    start = 2048
    total = start+n+34
    mbr = bytearray(512)
    typ = (0x07 if data[3:11] == b"NTFS    " else
           0x0c if data[82:90] == b"FAT32   " else 0x83)
    mbr[450] = 0xee if kind == "gpt" else typ
    struct.pack_into("<II",mbr,454,1 if kind=="gpt" else start,
                     total-1 if kind=="gpt" else n)
    mbr[510:] = b"\x55\xaa"
    with dst.open("xb") as f:
        f.truncate(total*512)
        f.write(mbr)
        f.seek(start*512)
        f.write(data)
        if kind != "gpt":
            if kind!="mbr": raise ValueError(kind)
            return
        table = bytearray(128*128)
        table[:16] = uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4" if typ==0x83
                                else "ebd0a0a2-b9e5-4433-87c0-68b6b72699c7").bytes_le
        table[16:32] = uuid.UUID("d0c0f677-66f2-4f82-a4ef-1fe896bd39c9").bytes_le
        struct.pack_into("<QQ",table,32,start,start+n-1)
        table[56:64] = "MyOS".encode("utf-16le")
        for here, other, arr in ((1,total-1,2),(total-1,1,total-33)):
            head = bytearray(512)
            struct.pack_into("<8sIIIIQQQQ16sQIII",head,0,b"EFI PART",1<<16,92,0,0,
                             here,other,34,total-34,uuid.UUID("f8fc3caa-6ca0-4077-b923-718430fa9a91").bytes_le,
                             arr,128,128,zlib.crc32(table))
            struct.pack_into("<I",head,16,zlib.crc32(head[:92]))
            f.seek(here*512); f.write(head)
            f.seek(arr*512); f.write(table)


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("new_directory",type=Path)
    args=parser.parse_args()
    print(fixtures(args.new_directory))
