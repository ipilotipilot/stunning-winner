"""Build and boot the guest installer; never accept an existing output or raw host drive."""
import argparse
import os
from pathlib import Path
import stat
import struct
import subprocess
import tempfile
from build import IMAGE
from myfs import inspect_image, publish_new
from run import find_qemu

SECTORS = 4096
BYTES = SECTORS * 512
MAGIC = b"MYOS-SETUP-03".ljust(16, b"\0")
SERIAL = "MYOS-P3-INSTALL"


def fnv(payload):
    value = 0x811c9dc5
    for byte in payload:
        value = (value ^ byte) * 0x01000193 & 0xffffffff
    return value


def checked_bytes(path, length):
    path = Path(path)
    if path.is_symlink() or not stat.S_ISREG(path.stat().st_mode) or path.stat().st_size != length:
        raise ValueError(f"Expected a regular {length}-byte file: {path}")
    with path.open("rb") as f:
        meta = os.fstat(f.fileno())
        if not stat.S_ISREG(meta.st_mode) or meta.st_size != length:
            raise ValueError("Invalid input")
        data = f.read(length + 1)
    if len(data) != length:
        raise ValueError("Input changed during read")
    return data


def make_media(source, output):
    payload = checked_bytes(source, BYTES)
    if payload[5:11] != b"MYOS04" or payload[510:512] != b'\x55\xaa':
        raise ValueError("Not a legacy MyOS system image")
    inspect_image(payload)
    footer = (MAGIC + struct.pack("<I", fnv(payload))).ljust(512, b"\0")
    output = Path(output)
    if os.path.lexists(output):
        raise FileExistsError(output)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        staged = Path(tmp)/"media.img"
        staged.write_bytes(payload + footer + payload)
        publish_new(staged, output)
    return output


def get_media(media):
    encoded = checked_bytes(media, BYTES * 2 + 512)
    payload = encoded[BYTES + 512:]
    if encoded[:BYTES] != payload or encoded[BYTES:BYTES+16] != MAGIC:
        raise ValueError("Unknown or modified installer media")
    if struct.unpack_from("<I", encoded, BYTES+16)[0] != fnv(payload):
        raise ValueError("Damaged installer media")
    inspect_image(payload)
    return encoded, payload


def target_args(path, serial=SERIAL):
    pathval = str(Path(path).resolve()).replace(",", ",,")
    return ["-drive", f"file={pathval},format=raw,if=none,id=p3_install_target",
            "-device", f"ide-hd,drive=p3_install_target,bus=ide.1,unit=0,serial={serial}"]


def install(media, output):
    output = Path(output)
    if os.path.lexists(output):
        raise FileExistsError(f"Target exists; refused: {output}")
    encoded, payload = get_media(media)
    # QEMU only sees our two newly created temporary regular images, regardless
    # of the name of the requested destination. Publish only verified results.
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        tmp = Path(tmp).resolve()
        source, target = tmp/"setup.img", tmp/"target.img"
        source.write_bytes(encoded)
        with target.open("xb") as f:
            f.truncate(BYTES)
        subprocess.run([find_qemu(), "-machine","pc","-accel","tcg","-cpu","qemu64",
                        "-m","32","-vga","std","-nic","none","-boot","order=c",
                        "-drive","file=setup.img,format=raw,if=ide,index=0,snapshot=on",
                        *target_args(target),"-display","sdl,gl=off",
                        "-serial","file:guest.log"], cwd=tmp, check=True)
        if target.read_bytes() != payload:
            raise SystemExit("Install not completed or verification failed. No output published.")
        publish_new(target, output)
    return output


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    sp = p.add_subparsers(dest="action",required=True)
    b = sp.add_parser("media", help="Package a known-good 2 MiB BIOS system image.")
    b.add_argument("output",type=Path); b.add_argument("--source",type=Path,default=IMAGE)
    i = sp.add_parser("install",help="Run the real graphical installer in QEMU; close QEMU after verification.")
    i.add_argument("media",type=Path);i.add_argument("output",type=Path)
    a = p.parse_args()
    print(make_media(a.source,a.output) if a.action=="media" else install(a.media,a.output))
