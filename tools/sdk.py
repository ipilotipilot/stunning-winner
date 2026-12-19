"""Build the independent sample programs for MyOS using NASM."""
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PROGRAMS = {
    "hello.elf":"hello.asm", "tinylinux":"tinylinux.asm",
    "hello.exe":"hello_pe.asm", "hello.macho":"hello_macho.asm", "args.elf":"args.asm",
    "parallel.elf":"parallel.asm", "sync.elf":"sync.asm",
    "io.elf":"io.asm", "family.elf":"family.asm", "child.elf":"child.asm",
    "timer.elf":"timer.asm", "rollback.elf":"rollback.asm",
    "calc.exe":"calculator_pe.asm", "mymath.dll":"mymath.asm",
    "linux-sum":"linux_sum.asm", "darwin-sum":"darwin_sum.asm",
}


def make_sdk(out):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    nasm = shutil.which("nasm")
    if not nasm:
        raise SystemExit("Install NASM and add it to PATH.")
    for dest, name in PROGRAMS.items():
        subprocess.run([nasm, "-f", "bin", "-Werror=number-overflow", "sdk/"+name,
                        "-o", str((out/dest).resolve())], cwd=ROOT, check=True)
    shutil.copyfile(ROOT/"sdk/sample.asm", out/"sample.asm")
    return out


if __name__=="__main__":
    print(make_sdk(ROOT/"build/sdk"))
