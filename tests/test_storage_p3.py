"""QEMU tests for the shipped image. Pass a directory with supplied fixtures.

Existing fixture bytes are read only. Extra media, including all modified
negative cases, live under a fresh temporary directory. Tests use the guest
Terminal user:/ path on ATA secondary master, never host disks.
"""
import argparse
import hashlib
from pathlib import Path
import shutil
import struct
import tempfile

from vm import VM, IMAGE, BUILD
from volumes_p3 import NOTE, partition
from userdisk import arguments, create


def guest(path, cmds):
    before=hashlib.sha256(path.read_bytes()).digest()
    with VM(IMAGE, extra=arguments(path)) as vm:
        vm.ready(); vm.key("f3")
        for command, expected in cmds:
            vm.command(command)
            for s in expected:
                vm.expect(s)
    assert hashlib.sha256(path.read_bytes()).digest()==before


def patch(path, pos, blob):
    with path.open("r+b") as f:
        f.seek(pos);f.write(blob)


def run(images):
    ext=images/"ext4.img";nt=images/"ntfs.img"
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        d=Path(folder)
        guest(ext,[("blkid",["TYPE=ext4 access=read-only"]),("lsblk",["raw, start=0, sectors=16384"]),
                   ("ls user:/",["Applications/","System/"]),("ls user:/System",["Boot/","Drivers/"]),
                   ("ls user:/Applications",["ActivityMonitor.app/","Terminal.app/"]),
                   ("cat user:/System/Boot/manifest.txt",[NOTE.decode().strip()]),
                   ("cat user:/etc/empty user:/etc/long.txt",["start of multiblock text","end of multiblock text"]),
                   ("stat user:/etc/elf.sig",["inode=","bytes=16","uid=","gid=","mode=0644"]),
                   ("file user:/etc/elf.sig",["ELF signature (not executed)."]),
                   ("cat user:/etc/../System/Boot/manifest.txt",["ext4: unavailable path"]),
                   ("cat user:/etc/missing",["ext4: unavailable path"]),("fsck",["MyFS3: OK"])])
        print("PASS native ext4 real hierarchy, multi-block and empty reads, bounded path resolution, extension-independent identification; MyFS3 intact",flush=True)
        for kind in ("mbr","gpt"):
            image=d/(kind+".img")
            partition(ext,image,kind)
            guest(image,[("lsblk",[kind.upper()+" p1, start=2048, sectors=16384"]),
                         ("cat user:/System/Boot/manifest.txt",[NOTE.decode().strip()])])
            print("PASS "+kind.upper()+" partition-relative extent reads",flush=True)
        guest(nt,[("blkid",["TYPE=NTFS access=boot-sector-probe-only"]),
                  ("ls user:/",["NTFS boot sector recognized; file access not enabled."]),
                  ("cat user:/README.txt",["NTFS boot sector recognized; file access not enabled."])])
        print("PASS real NTFS media recognized; list and file reads explicitly refused",flush=True)
        fat=d/"fat.img"; fat_d=d/"fat-mbr.img"; create(fat,{"hello.txt":b"partition fat contents\n"})
        partition(fat,fat_d,"mbr")
        guest(fat_d,[("blkid",["TYPE=FAT32 access=read-only"]),("cat user:/hello.txt",["partition fat contents"])])
        print("PASS partition-relative FAT32 read",flush=True)
        for tag, base, pos, replacement in [
          ("mbr-outside",d/"mbr.img",458,struct.pack("<I",0xffffffff)),
          ("primary-header-crc",d/"gpt.img",512+16,b"\x51\x76\x09\xd0"),
          ("backup-array-crc",d/"gpt.img",(d/"gpt.img").stat().st_size-33*512+48,b"\x66"),
          ("ext4-dirty",ext,1024+58,b"\x00\x00"),
          ("ext4-unsupported",ext,1024+96,struct.pack("<I",0x46)),
          ("ext4-outside",ext,1024+4,struct.pack("<I",0xffffffff)),
        ]:
            target=d/(tag+".img")
            shutil.copyfile(base,target);patch(target,pos,replacement)
            guest(target,[("blkid",["no supported volume"]),("fsck",["MyFS3: OK"])])
            print("PASS refuse "+tag+", system FS healthy",flush=True)


if __name__=="__main__":
    a=argparse.ArgumentParser();a.add_argument("images",type=Path);run(a.parse_args().images)
