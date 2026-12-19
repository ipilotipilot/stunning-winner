"""Start MyOS. Keep user data across builds, including interrupted rebuilds."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from build import BUILD, DATA_OFFSET, KERNEL_OFFSET, DISK_SIZE, IMAGE, build
from myfs import migrate, publish_new
from userdisk import arguments as user_args, create as create_user_disk
from images import data_args, prepare_data


def find_qemu():
    for name in ("qemu-system-x86_64",):
        if program := shutil.which(name):
            return program
        for directory in (Path(os.getenv("ProgramFiles", "C:/Program Files")) / "qemu",
                          Path(os.getenv("LOCALAPPDATA", ".")) / "MyOS-Tools/qemu",
                          Path.home() / "AppData/Local/MyOS-Tools/qemu"):
            candidate = directory / (name + ".exe")
            if candidate.exists():
                return str(candidate)
    raise SystemExit("Install QEMU (x86) and add it to PATH.")


def prepare_disk(disk):
    if not IMAGE.exists():
        build()
    system = IMAGE.read_bytes()
    if len(system) != DISK_SIZE or system[5:11] != b"MYOS04":
        raise SystemExit("Incorrect build/myos.img. Rebuild MyOS first.")
    if not disk.exists():
        with disk.open("xb") as output:
            output.write(system)
        return
    old = disk.read_bytes()
    if (len(old), old[5:11]) not in ((KERNEL_OFFSET, b"MYOS02"), (KERNEL_OFFSET, b"MYOS03"), (DISK_SIZE, b"MYOS04")):
        raise SystemExit(f"Unrecognized disk: {disk}. Keep a backup and rename it.")
    if old[:DATA_OFFSET] == system[:DATA_OFFSET] and old[KERNEL_OFFSET:] == system[KERNEL_OFFSET:]:
        return
    with tempfile.TemporaryDirectory(dir=disk.parent) as temp:
        updated = Path(temp) / "checked.img"
        if len(old) == KERNEL_OFFSET:
            version = old[10:11].decode()
            backup = disk.with_suffix(f".v0{version}.img")
            if not backup.exists():
                snapshot = Path(temp) / "backup.img"
                snapshot.write_bytes(old)
                publish_new(snapshot, backup)
            if backup.read_bytes() != old:
                raise SystemExit(f"Different V0.{version} backup exists at {backup}. Choose another name.")
            migrate(backup, updated, system)
            print(f"Verified MyFS3 migration. Original disk preserved in {backup}")
        else:
            updated.write_bytes(system[:DATA_OFFSET] + old[DATA_OFFSET:KERNEL_OFFSET] + system[KERNEL_OFFSET:])
        if disk.read_bytes() != old:
            raise SystemExit("Disk changed during update. Close QEMU before retrying.")
        os.replace(updated, disk)


def machine(disk, memory=8, cpu="qemu64"):
    legacy = disk.stat().st_size == KERNEL_OFFSET
    interface, order = ("floppy", "a") if legacy else ("ide", "c")
    return [find_qemu(), "-machine", "pc", "-accel", "tcg", "-cpu", cpu, "-m", str(memory),
            "-vga", "std", "-nic", "none", "-boot", f"order={order}", "-rtc", "base=localtime",
            "-drive", f"file={disk.name},format=raw,if={interface},index=0"]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Start MyOS in QEMU using the persistent IDE image")
    parser.add_argument("--memory", type=int, default=32, metavar="MiB", help="guest RAM in MiB (default 32)")
    parser.add_argument("--smp", type=int, default=4, choices=range(1,17), metavar="N")
    parser.add_argument("--data-disk", type=Path, default=BUILD / "data.img",
                        help="writable MyVolume on primary slave, initialized once")
    parser.add_argument("--no-data", action="store_true", help="leave primary slave disconnected")
    parser.add_argument("--user-disk", type=Path, default=BUILD / "user-fat32.img",
                        help="read-only secondary FAT32 disk; create demo only if missing")
    options = parser.parse_args()
    if not 4 <= options.memory <= 8192:
        parser.error("Choose between 4 and 8192 MiB of guest RAM")
    drive = BUILD / "disk.img"
    prepare_disk(drive)
    user = options.user_disk.resolve()
    if not user.exists():
        create_user_disk(user)
    storage=[] if options.no_data else data_args(prepare_data(options.data_disk))
    subprocess.run(machine(drive, options.memory) + ["-smp",str(options.smp)] + storage + user_args(user) + ["-display", "sdl,gl=off", "-serial", "file:serial.log"],
                   cwd=BUILD, check=True)
