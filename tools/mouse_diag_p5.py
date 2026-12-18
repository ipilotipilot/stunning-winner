"""Opt-in PS/2 diagnostic: never touch the standard build or user's OS disk."""
import argparse
from collections import Counter
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tempfile

from build import BUILD, build
from run import find_qemu, machine

DIAG = BUILD / "mouse-diag-p5" / "myos.img"
LINE = re.compile(r'^M5 ([CAFIRPEOT!QUDGVSZL]) ([\dA-F]{8}) ([\dA-F]{8}) ([\dA-F]{8})$')
def events(log):
    for line in log.splitlines():
        if match := LINE.fullmatch(line):
            yield (match[1], *(int(match[i], 16) for i in (2, 3, 4)))

def summarize(log):
    rows = list(events(log))
    if not rows:
        raise ValueError("No complete M5 records. Check diagnostic image, COM1 and boot.")
    counts = Counter(k for k, *_ in rows)
    print("Record counts:", " ".join(f"{k}:{v}" for k, v in sorted(counts.items())))
    for k, tick, a, b in rows:
        if k == 'I': print(f"Mouse ID {a:02x}")
        elif k == 'F': print(f"i8042 config={a:02x}, ports={b>>8:02x}, packet length={b&255}")
        elif k == 'L': print(f"WARNING: trace ring lost {a} records; input drops at report time: {b}")
        elif k == 'Z': print(f"Recording budget {a} reached; trace losses {b}. Reboot to start fresh.")
    def signed(x):
        return None if x == 0x80000000 else x if x < 0x80000000 else x - 0x100000000
    motions = [(signed(a), signed(b)) for k, _, a, b in rows if k == 'D']
    print("Decoded guest motion (first 20):", motions[:20], "(None = overflow)")
    if motions:
        print("Records with nonzero X / Y / both:",
              *(sum(f(x,y) for x,y in motions) for f in
                (lambda x,y: bool(x),lambda x,y: bool(y),lambda x,y: bool(x and y))))
    print("No conclusion about the host device without a matching physical test.")

def capture(image, display, folder):
    image = image.resolve()
    # Disk goes in a private temporary directory. Only filtered trace/metadata
    # survive; a complete UART log can include text printed by the Terminal.
    if not image.is_file():
        raise SystemExit(f"Diagnostic image not found: {image}. Run the build command first.")
    folder = folder.resolve()
    folder.mkdir(parents=True, exist_ok=True)
    out = Path(tempfile.mkdtemp(prefix="myos-mouse-", dir=folder))
    with tempfile.TemporaryDirectory() as d:
        work = Path(d)
        disk = work / "test.img"
        shutil.copyfile(image, disk)
        qemu = find_qemu()
        version = subprocess.check_output([qemu, "--version"], text=True).splitlines()[0]
        cmd = machine(disk, memory=32) + ["-display", display + ",gl=off",
                "-monitor", "none", "-serial", "file:uart.log"]
        (out/"environment.txt").write_text(f"Host: {platform.platform()}\n{version}\n"
            f"Frontend: {display}; relative PS/2, no USB tablet; TCG, 32 MiB\n", encoding="utf-8")
        print(f"Results: {out}", flush=True)
        result = subprocess.run(cmd, cwd=work)
        raw = work / "uart.log"
        all_lines = raw.read_text(encoding="utf-8", errors="replace").splitlines() if raw.exists() else []
        lines = [s for s in all_lines if LINE.fullmatch(s)]
        (out/"mouse-trace.txt").write_text("\n".join(lines)+"\n", encoding="ascii")
        if result.returncode:
            raise SystemExit(f"QEMU exit code {result.returncode}; kept any available M5 records.")
        summarize("\n".join(lines))

if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    sub = p.add_subparsers(dest="action",required=True)
    sub.add_parser("build",help="build the separate diagnostic BIOS image, with NASM")
    run = sub.add_parser("run",help="start a fresh diagnostic image in QEMU")
    run.add_argument("--image",type=Path,default=DIAG)
    run.add_argument("--display",choices=("sdl","gtk"),default="sdl")
    run.add_argument("--out",type=Path,default=Path.cwd()/"mouse-tests")
    info = sub.add_parser("summary")
    info.add_argument("log",type=Path)
    args = p.parse_args()
    if args.action == "build":
        print(build("stable", DIAG.parent, ("-DMOUSE_TRACE_P5",)))
    elif args.action == "run":
        capture(args.image,args.display,args.out)
    else:
        summarize(args.log.read_text(encoding="utf-8",errors="replace"))
