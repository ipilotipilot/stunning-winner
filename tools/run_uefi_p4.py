"""Start the MyOS UEFI image in QEMU using fresh private OVMF variables."""
import argparse
import os
from pathlib import Path
import shutil
import stat
import subprocess as sp
import tempfile
from run import find_qemu


def regular(path, label):
    path = Path(path)
    if path.is_symlink() or not stat.S_ISREG(path.stat().st_mode):
        raise SystemExit(f"{label} must be a regular file, not a drive or link: {path}")
    return path.resolve(strict=True)


def drive(path, options):
    return ["-drive", f"file={str(path).replace(',', ',,')},{options}"]


def launch(image, code, variables, memory, display, snapshot):
    image = regular(image, "MyOS disk image")
    code = regular(code, "OVMF CODE")
    variables = regular(variables, "OVMF VARS template")
    if len({image, code, variables}) != 3:
        raise SystemExit("Supply three different files.")
    if code.stat().st_size != 3653632 or variables.stat().st_size != 540672:
        raise SystemExit("Use a matching split x86-64 OVMF 4M CODE/VARS pair.")
    with image.open("rb") as stream:
        mbr, gpt = stream.read(512), stream.read(512)
    if mbr[5:11] != b"MYOS04" or mbr[450] != 0xEE or gpt[:8] != b"EFI PART":
        raise SystemExit("This is not the MyOS UEFI disk. The BIOS image uses tools/run.py instead.")
    with tempfile.TemporaryDirectory(prefix="myos-uefi-") as tmp:
        writable = Path(tmp)/"variables.fd"
        shutil.copyfile(variables, writable)
        command = [find_qemu(), "-machine", "pc", "-accel", "tcg", "-m", str(memory),
                   "-vga", "std", "-nic", "none", "-display", display,
                   "-serial", "stdio", "-monitor", "none"]
        command += drive(code, "if=pflash,format=raw,readonly=on")
        command += drive(writable, "if=pflash,format=raw")
        command += drive(image, "if=ide,index=0,format=raw" + (",snapshot=on" if snapshot else ""))
        sp.run(command, check=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("image", type=Path)
    p.add_argument("--code", type=Path, default=os.environ.get("OVMF_CODE"))
    p.add_argument("--vars", type=Path, default=os.environ.get("OVMF_VARS"))
    p.add_argument("--memory", type=int, default=128)
    p.add_argument("--display", choices=("sdl", "gtk", "none"), default="sdl")
    p.add_argument("--snapshot", action="store_true", help="Discard guest disk writes at exit.")
    a = p.parse_args()
    if not a.code or not a.vars:
        p.error("Pass --code OVMF_CODE_4M.fd --vars OVMF_VARS_4M.fd (non-SecureBoot).")
    if not 64 <= a.memory <= 8192:
        p.error("Select 64–8192 MiB of guest RAM.")
    launch(a.image, a.code, a.vars, a.memory, a.display, a.snapshot)
