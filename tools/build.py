"""Build the AMD64 flat kernel and both BIOS loader stages."""
import argparse
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
from myfs import format_image, inspect_image

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
IMAGE = BUILD / "myos.img"
DISK_SIZE = 2 * 1024 * 1024
DATA_OFFSET = 160 * 512
KERNEL_OFFSET = 2880 * 512
STAGES = ("dev1", "dev2", "dev3", "dev4", "dev5", "rc1", "stable")


def assemble(source, dest, *definitions):
    nasm = shutil.which("nasm")
    if not nasm:
        raise SystemExit("Install NASM and add it to PATH.")
    subprocess.run([nasm, "-f", "bin", "-Werror=number-overflow", *definitions, source,
                    "-o", str(dest.resolve())], cwd=ROOT, check=True)


def checksum(data):
    return sum(word for word, in struct.iter_unpack("<H", data)) & 0xFFFF


def build(stage="stable", out=BUILD, defines=()):
    out = Path(out)
    out.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=out) as directory:
        work = Path(directory)
        assemble("kernel/kernel.asm", work / "kernel.bin", f"-DSTAGE={STAGES.index(stage)+1}", *defines)
        kernel = (work / "kernel.bin").read_bytes()
        if not 0 < len(kernel) <= 256 * 1024:
            raise SystemExit("Kernel exceeds checked BIOS load area.")
        sectors = (len(kernel) + 511) // 512
        padded = kernel.ljust(sectors * 512, b"\0")
        assemble("boot/stage2.asm", work / "stage2.bin", *defines, f"-DKERNEL_SIZE={len(kernel)}",
                 f"-DKERNEL_SECTORS={sectors}", f"-DKERNEL_SUM={checksum(padded)}")
        loader = (work / "stage2.bin").read_bytes()
        assemble("boot/boot.asm", work / "boot.bin", f"-DSTAGE_SUM={checksum(loader)}")
        boot = (work / "boot.bin").read_bytes()
        if len(boot) != 512 or boot[-2:] != b"\x55\xaa" or len(loader) != 24*512:
            raise SystemExit("Incorrect loader size or signature")
        image = format_image((boot + loader).ljust(KERNEL_OFFSET, b"\0") +
                             padded.ljust(DISK_SIZE - KERNEL_OFFSET, b"\0"))
        inspect_image(image)
        (work / IMAGE.name).write_bytes(image)
        for name in ("boot.bin", "stage2.bin", "kernel.bin", IMAGE.name):
            os.replace(work / name, out / name)
        print(f"{stage}: kernel {len(kernel)} bytes ({sectors} sectors), IDE {len(image)} bytes")
    return out / IMAGE.name


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", choices=STAGES, default="stable")
    parser.add_argument("--system-only", action="store_true", help="skip the separate SDK distribution disk")
    options=parser.parse_args()
    build(options.stage)
    if not options.system_only and STAGES.index(options.stage)>=4:
        from images import build_seed
        build_seed()
