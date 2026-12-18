"""Measure two bootable release images on the same host, using temporary disks."""
import argparse
import hashlib
import json
from pathlib import Path
from statistics import median
import subprocess
import time

from vm import VM
from test_myos import check_stack, cpu_seconds, window_memory
from run import find_qemu


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def measure(image, count, duration):
    runs = []
    for _ in range(count):
        with VM(image, memory=8) as vm:
            boot = vm.ready()
            time.sleep(0.7)
            begin_cpu = cpu_seconds(vm.process)
            begin_time = time.monotonic()
            time.sleep(duration)
            elapsed = time.monotonic() - begin_time
            end_cpu = cpu_seconds(vm.process)
            assert vm.output().count("Desktop ready") == 1
            before = time.monotonic()
            # VM.key waits 35 ms for the injected key to rise. This is a
            # comparable serial-marker upper bound, not a fully painted frame.
            vm.key("f4")
            vm.expect("About MyOS")
            about = time.monotonic() - before
            vm.key("f9")
            stats = window_memory(vm)
            check_stack(vm, stats)
            runs.append({
                "boot_to_desktop_seconds": round(boot, 4),
                "about_serial_marker_upper_bound_seconds": round(about, 4),
                "idle_qemu_one_core_percent": (
                    round(100 * (end_cpu - begin_cpu) / elapsed, 3)
                    if begin_cpu is not None and end_cpu is not None else None
                ),
                "managed_nonfree_pages": stats["managed_pages"] - stats["free_pages"],
                "heap_used_bytes": stats["heap_used"],
                "kernel_reserved_bytes": stats["kernel_reserved_bytes"],
            })
    metrics = {k: median(r[k] for r in runs) if runs[0][k] is not None else None for k in runs[0]}
    with VM(image, memory=4) as low:
        low.ready()
        low.key("f4")
        low.expect("About MyOS")
    return {"runs": runs, "medians": metrics, "boot_and_about_at_4_mib": True}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("preview4", type=Path)
    parser.add_argument("preview5", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--runs", default=3, type=int, choices=range(1, 21))
    parser.add_argument("--idle-seconds", type=float, default=3)
    args = parser.parse_args()
    if not 0.1 <= args.idle_seconds <= 60:
        parser.error("--idle-seconds must be in [0.1, 60]")
    files = (args.preview4, args.preview5)
    before = [sha(one) for one in files]
    report = {
        "qemu": subprocess.check_output([find_qemu(), "--version"], text=True).splitlines()[0],
        "selected_ram_mib": 8, "default_idle_sample_seconds": args.idle_seconds,
        "clock": "host time, TCG, serial markers, private disposable disk",
    }
    for name, image, digest in zip(("preview4", "preview5"), files, before):
        data = measure(image, args.runs, args.idle_seconds)
        report[name] = dict(data, image_sha256=digest, system_image_bytes=image.stat().st_size)
    if [sha(one) for one in files] != before:
        raise SystemExit("Source image changed during measurement")
    args.out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print("PASS one-CPU paired release measurements and 4 MiB boot")


if __name__ == "__main__":
    main()
