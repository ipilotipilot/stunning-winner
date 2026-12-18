"""End-to-end tests, executed on temporary IDE copies of the release image."""
import argparse
import ctypes
import hashlib
import json
import os
import re
from pathlib import Path
import shutil
import tempfile
import time
from zipfile import ZipFile

from apps import check_apps, check_apps3, check_app_limits, check_large_documents, check_adaptive_windows
from storage import corrupt_latest, read_files
from terminal import check_terminal
from vm import ROOT, BUILD, IMAGE, VM
from run import prepare_disk
from build import DISK_SIZE, DATA_OFFSET, KERNEL_OFFSET
from myfs import DATA_LBA, ENTRY, SECTOR, format_image, inspect_image


def cpu_seconds(process):
    """Host kernel + user CPU time for this QEMU process only."""
    if os.name == "nt":
        times = [ctypes.c_ulonglong() for _ in range(4)]
        ok = ctypes.windll.kernel32.GetProcessTimes(
            ctypes.c_void_p(int(process._handle)), *(ctypes.byref(t) for t in times))
        if not ok:
            raise ctypes.WinError()
        return (times[2].value + times[3].value) / 10_000_000
    ticks = Path(f"/proc/{process.pid}/stat")
    if ticks.exists():
        fields = ticks.read_text().split(") ", 1)[1].split()
        return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")
    return None


def idle(vm, metrics):
    # Keep the short burst just after boot visible alongside steady-state idle.
    for phase, duration in (("after_boot", 2), ("idle", 8)):
        started = time.monotonic()
        cpu_start = cpu_seconds(vm.process)
        time.sleep(duration)
        elapsed = time.monotonic() - started
        if cpu_start is not None:
            cpu_used = cpu_seconds(vm.process) - cpu_start
            metrics[phase + "_seconds"] = round(elapsed, 3)
            metrics[phase + "_cpu_seconds"] = round(cpu_used, 5)
            metrics[phase + "_one_core_pct"] = round(100 * cpu_used / elapsed, 3)
    for _ in range(10):
        registers = vm.qmp("human-monitor-command", **{"command-line": "info registers"})
        if "HLT=1" in registers:
            return
        time.sleep(0.02)
    raise AssertionError("Guest did not enter the idle halt loop")


def pixel(vm, x, y):
    return vm.frame(y * 640 + x, 1)[0]


def check_desktop(vm):
    vm.shot("desktop")
    vm.click(39, 10)
    assert pixel(vm, 15, 50) == 0
    vm.shot("menu")
    vm.click(74, 38)
    vm.expect("About MyOS")
    vm.shot("about")
    vm.move(212, 62)
    vm.button(True)
    vm.expect("Window drag")
    vm.move(131, 60)
    vm.button(False)
    assert pixel(vm, 69, 57) == 19  # Close button at the new location
    vm.click(90, 62)               # Minimize, restore using Dock and close
    # P5 animates for 250 ms. Assert settled scanout, not an interpolation frame.
    from test_display import wait_for_idle
    wait_for_idle(vm)
    assert pixel(vm, 69, 57) != 19
    vm.click(441, 429)
    vm.expect("About MyOS")
    wait_for_idle(vm)
    assert pixel(vm, 69, 57) == 19
    vm.click(70, 62)
    assert pixel(vm, 69, 57) != 19
    vm.key("f1")
    vm.expect("Files")
    vm.key("f3")
    vm.expect("Terminal")
    vm.key("f6")
    vm.expect("Files")
    vm.key("f9")
    vm.key("f9")


def check_document(vm):
    vm.click(278, 431)
    vm.expect("Text Editor")
    vm.type("Hello MyOS")
    vm.click(235, 92)              # Save a new document
    vm.type("note.txt")
    vm.key("ret")
    vm.expect("ED saved")
    vm.shot("editor")
    vm.click(197, 426)
    vm.expect("Files")
    vm.shot("files")
    vm.click(128, 147)             # Open selected row with the mouse
    vm.expect("ED opened")
    vm.click(363, 428)
    vm.expect("Terminal")
    check_terminal(vm)
    check_apps(vm)
    vm.key("f2")
    vm.type("discard me")
    vm.key("f3")
    vm.command("reboot")
    vm.expect("ED discard?")
    vm.key("esc")
    vm.key("f9")
    vm.expect("ED discard?")
    vm.key("y")
    vm.key("f3")


def check_reboot(vm):
    vm.command("reboot")
    vm.expect("Restarting MyOS")
    vm.ready()
    vm.key("f3")
    vm.command("cat /note.txt")
    vm.expect("Hello MyOS")
    vm.shot("reboot")
    vm.key("f1")
    vm.key("ret")
    vm.expect("ED opened")
    vm.key("end")
    vm.type(" 2")
    vm.key("ctrl-s")
    vm.expect("ED saved")
    vm.key("f3")
    vm.command("cat /note.txt")
    vm.expect("Hello MyOS 2")
    vm.command("touch last")
    vm.command("halt")
    vm.expect("MyOS halted")
    for _ in range(100):
        regs = vm.qmp("human-monitor-command", **{"command-line": "info registers"})
        flags = re.search(r"RFL=([0-9a-fA-F]+)", regs)
        if "HLT=1" in regs and flags and not int(flags[1], 16) & 0x200:
            break
        time.sleep(0.02)
    else:
        raise AssertionError("Guest did not reach CLI/HLT")
    assert pixel(vm, 10, 10) == 10   # halt banner background
    assert 0 in vm.frame(46 * 640, 12 * 640)  # white text


def check_recovery(source, work, metrics):
    # A new QEMU process, with an independent, smaller RAM configuration.
    with VM(source, memory=4) as vm:
        metrics["boot_4m_seconds"] = round(vm.ready(), 3)
        vm.key("f3")
        vm.command("meminfo")
        vm.expect("KiB usable")
        vm.command("cat note.txt")
        vm.expect("Hello MyOS 2")
        vm.command("mkdir lab")
        vm.command("mv note.txt lab/memo")
        vm.command("cat lab/memo")
        vm.expect("Hello MyOS 2")
    with VM(source, readonly=True) as vm:
        vm.ready()
        vm.key("f3")
        vm.command("touch blocked")
        vm.expect("Disk I/O error")
        vm.command("touch again")
        vm.expect("Read-only volume")
        vm.command("cat note.txt")
        vm.expect("Hello MyOS 2")
        vm.command("fsck")
        vm.expect("MyFS3: OK")
        stats = vm.qmp("query-blockstats")[0]["stats"]
        assert stats["failed_wr_operations"] == 1 and stats["failed_rd_operations"] == 0
        assert vm.disk.read_bytes() == source.read_bytes()
    damaged = work / "damaged.img"
    shutil.copyfile(source, damaged)
    corrupt_latest(damaged)
    assert read_files(damaged) == {"/note.txt": b"Hello MyOS 2"}
    with VM(damaged) as vm:
        vm.ready()
        vm.key("f3")
        vm.command("cat note.txt")
        vm.expect("Hello MyOS 2")
        vm.command("cat last")
        vm.expect("Not found")
    corrupt_latest(damaged)
    with VM(damaged) as vm:
        vm.expect("Damaged filesystem")
        vm.ready()
        vm.key("f3")
        vm.command("touch blocked")
        vm.expect("Read-only volume")
    data = bytearray(source.read_bytes())
    latest = inspect_image(data).table_lba
    entry = ENTRY.unpack_from(data, (latest + 1) * SECTOR)
    assert entry[-1].rstrip(b"\0") == b"note.txt"
    data[(DATA_LBA + entry[4] - 1) * SECTOR] ^= 1
    damaged.write_bytes(data)
    with VM(damaged) as vm:
        vm.ready()
        vm.key("f3")
        vm.command("cat note.txt")
        vm.expect("Damaged filesystem")
    data = bytearray(source.read_bytes())
    data[KERNEL_OFFSET] ^= 1
    damaged.write_bytes(data)
    with VM(damaged) as vm:
        vm.expect("kernel checksum error")
        for _ in range(40):
            if b"kernel checksum error" in vm.ram(0xB8000, 4000)[::2]:
                break
            time.sleep(0.05)
        else:
            raise AssertionError("Damaged kernel was not rejected by bootloader")
    data = bytearray(source.read_bytes())
    data[SECTOR + 128] ^= 1
    damaged.write_bytes(data)
    with VM(damaged) as vm:
        for _ in range(40):
            if b"invalid boot stage" in vm.ram(0xB8000, 4000)[::2]:
                break
            time.sleep(0.05)
        else:
            raise AssertionError("Damaged stage two was not rejected by the boot sector")


def check_limits(work, metrics):
    source = work / "limits.img"
    seed = {f"/seed{i}": b"" for i in range(224)}
    source.write_bytes(format_image(IMAGE.read_bytes(), seed))
    with VM(source, memory=16) as vm:
        metrics["boot_16m_seconds"] = round(vm.ready(), 3)
        vm.key("f2")
        for _ in range(17):
            vm.key("ret")
        vm.type("x" * 60)
        vm.key("pgup")
        vm.key("pgup")
        vm.key("home")
        vm.type("first")
        vm.key("pgdn")
        vm.key("pgdn")
        vm.key("end")
        vm.type("end")
        vm.key("ctrl-s")
        vm.type("lines")
        vm.key("ret")
        vm.expect("ED saved")
        vm.key("f3")
        vm.command("touch " + "x" * 48)
        vm.expect("Invalid name")
        for i in range(31):
            vm.command(f"touch a{i}")
        vm.command("mkdir extra")
        vm.expect("Volume full")
        vm.command("rm a0")
        vm.command("touch reuse")
        vm.command("cat lines")
        vm.expect("first")
        vm.expect("end")
        vm.command("halt")
        vm.expect("MyOS halted")
        documents = read_files(vm.disk)
        assert len(documents) == 256 and "/reuse" in documents
        assert documents["/lines"] == b"first" + b"\n" * 17 + b"x" * 60 + b"end"


def check_tree(source):
    seed = {f"/seed{i}": b"" for i in range(224)}
    seed.update(read_files(source))
    source.write_bytes(format_image(IMAGE.read_bytes(), seed))
    with VM(source, memory=16) as vm:
        vm.ready()
        vm.key("f3")
        for line in ("mkdir a", "mkdir a/b", "cp note.txt a/b/c", "touch a/d",
                     "cp a copy", "mv copy moved"):
            vm.command(line)
        vm.command("cat moved/b/c")
        vm.expect("Hello MyOS 2")
        vm.command("cp a a/b/bad")
        vm.expect("Busy or not empty")
        vm.command("mv a a/b/bad")
        vm.expect("Busy or not empty")
        # Five more copies leave two slots, too few for a four-entry tree.
        for i in range(5):
            vm.command(f"cp a t{i}")
        vm.command("cp a partial")
        vm.expect("Volume full")
        vm.command("ls partial")
        vm.expect("Not found")
        vm.command("touch ok")
        vm.command("halt")
        vm.expect("MyOS halted")
        files = read_files(vm.disk)
        assert files["/moved/b/c"] == files["/a/b/c"] == b"Hello MyOS 2"
        assert "/ok" in files and "/moved/d" in files
        assert not any(name.startswith("/partial/") for name in files)


def check_upgrade(work, metrics):
    disk = work / "disk.img"
    with ZipFile(ROOT / "backups/v0.2/MyOS-V0.2.zip") as archive:
        disk.write_bytes(archive.read("MyOS-V0.2/build/myos.img"))
    with VM(disk) as vm:
        vm.ready()
        vm.key("f2")
        vm.type("legacy document")
        vm.key("ctrl-s")
        vm.type("old.txt")
        vm.key("ret")
        vm.expect("ED saved")
        vm.key("f3")
        vm.command("halt")
        vm.expect("MyOS halted")
        original = vm.disk.read_bytes()
    disk.write_bytes(original)
    prepare_disk(disk)
    assert disk.with_suffix(".v02.img").read_bytes() == original
    assert read_files(disk) == {"/old.txt": b"legacy document"}
    with VM(disk, memory=32) as vm:
        metrics["migration_v02_32m_seconds"] = round(vm.ready(), 3)
        vm.key("f3")
        vm.command("cat old.txt")
        vm.expect("legacy document")
        vm.command('copy old.txt "Старые заметки.txt"')
        vm.command('cat "Старые заметки.txt"')
        vm.expect("legacy document")
        vm.command("fsck")
        vm.expect("MyFS3: OK")
        vm.shot("migration")


def check_upgrade_v03(work, metrics):
    """Create on the archived floppy, preserve the volume exactly, edit via IDE."""
    disk = work / "previous.img"
    path = "/Документы/План дня.txt"
    original_text = "Заметка V0.3"
    with ZipFile(ROOT / "backups/v0.3/MyOS-V0.3.zip") as archive:
        disk.write_bytes(archive.read("MyOS-V0.3/build/myos.img"))
    with VM(disk) as vm:
        vm.ready()
        vm.key("f3")
        vm.command("mkdir Документы")
        vm.key("f2")
        vm.type(original_text)
        vm.key("ctrl-s")
        vm.type(path)
        vm.key("ret")
        vm.expect("ED saved")
        vm.key("f3")
        vm.command("halt")
        vm.expect("MyOS halted")
        original = vm.disk.read_bytes()
    disk.write_bytes(original)
    assert read_files(disk) == {path: original_text.encode()}
    prepare_disk(disk)
    backup = disk.with_suffix(".v03.img")
    assert backup.read_bytes() == original
    assert disk.read_bytes()[DATA_OFFSET:KERNEL_OFFSET] == original[DATA_OFFSET:]
    with VM(disk, memory=8) as vm:
        metrics["migration_v03_8m_seconds"] = round(vm.ready(), 3)
        vm.key("f3")
        vm.command(f'cat "{path}"')
        vm.expect(original_text)
        vm.command(f'open "{path}"')
        vm.expect("ED opened")
        vm.key("end")
        vm.type(" + V0.4")
        vm.key("ctrl-s")
        vm.expect("ED saved")
        vm.key("f3")
        vm.command("reboot")
        vm.ready()
        vm.key("f3")
        vm.command(f'cat "{path}"')
        vm.expect(original_text + " + V0.4")
        vm.command("fsck")
        vm.expect("MyFS3: OK")
        vm.shot("migration-v03")
        expected = {path: (original_text + " + V0.4").encode(),
                    "/.myos-input.p4": b"INP4\x00\x03\x02"}
        assert read_files(vm.disk) == expected, read_files(vm.disk)
    assert backup.read_bytes() == original
    # A different disk must never shadow the existing V0.3 backup.
    other = format_image(original, {"/other": b"unrelated"})
    disk.write_bytes(other)
    try:
        prepare_disk(disk)
    except SystemExit as exc:
        assert "backup exists" in str(exc)
    else:
        raise AssertionError("Migration overwrote a conflicting backup")
    assert disk.read_bytes() == other and backup.read_bytes() == original


def check_stack(vm, metrics):
    """Find the lowest changed dword of the stack painted at early kernel entry."""
    top = int.from_bytes(vm.ram(0x5068, 8), "little")
    assert 0x100000 + 32768 <= top <= 0x300000 and top % 16 == 0
    stack = vm.ram(top - 32768, 32768)
    first = next(i for i in range(0, len(stack), 4) if stack[i:i+4] != b"\x5a\xa5\x5a\xa5")
    assert first > 0, "Stack canary overwritten"
    metrics["stack_used_bytes"] = len(stack) - first
    metrics["stack_reserved_bytes"] = len(stack)
    kernel_end = int.from_bytes(vm.ram(0x5078, 8), "little")
    assert top <= kernel_end <= 0x300000
    metrics["kernel_reserved_bytes"] = kernel_end - 0x100000


def window_memory(vm):
    """Compare live guest counters once the allocator's page tables are warm."""
    vm.key("f3")
    vm.expect("Terminal")
    start = vm.offset
    vm.command("vmstat")
    vm.expect("PIT ticks")
    output = vm.output()[start:]
    vm.key("f9")
    state = {}
    for label, keys in (
        ("Pages (managed / free)", ("managed_pages", "free_pages")),
        ("Heap bytes (capacity / used)", ("heap_capacity", "heap_used")),
        ("Page tables / dynamic mappings", ("page_tables", "dynamic_mappings")),
    ):
        pair = re.search(re.escape(label) + r"  (\d+)  (\d+)", output)
        assert pair, output
        state.update(zip(keys, map(int, pair.groups())))
    return state


def check_stability(metrics, cycles=32, idle_seconds=0):
    """Repeat each window path and verify that the desktop is restored every time."""
    titles = ("Files", "Text Editor", "Terminal", "About MyOS", "Settings")
    with VM(memory=4) as vm:
        vm.ready()
        if idle_seconds:
            start = time.monotonic()
            cpu_start = cpu_seconds(vm.process)
            time.sleep(idle_seconds)
            elapsed = time.monotonic() - start
            metrics["soak_idle_seconds"] = round(elapsed, 3)
            if cpu_start is not None:
                used = cpu_seconds(vm.process) - cpu_start
                metrics["soak_one_core_pct"] = round(100 * used / elapsed, 3)
        # Exclude the clock, but keep the Dock where stale indicators show up.
        desktop = vm.frame(30 * 640, 450 * 640)
        start = time.monotonic()
        for cycle in range(cycles):
            for index, title in enumerate(titles, 1):
                vm.key(f"f{index}")
                vm.expect(title)
                if index == 2:
                    vm.key("x")
                    vm.key("f9")
                    vm.expect("ED discard?")
                    vm.key("y")
                else:
                    vm.key("f9")
            for _ in range(40):
                if vm.frame(30 * 640, 450 * 640) == desktop:
                    break
                time.sleep(0.025)
            else:
                raise AssertionError(f"Desktop not restored after cycle {cycle+1}")
            if cycle == 0:
                metrics["windows_memory_initial"] = window_memory(vm)
        metrics["window_cycles"] = cycles
        metrics["window_open_close_pairs"] = cycles * len(titles)
        metrics["window_test_seconds"] = round(time.monotonic() - start, 3)
        metrics["windows_memory_final"] = window_memory(vm)
        assert metrics["windows_memory_initial"] == metrics["windows_memory_final"], metrics
        vm.key("f3")
        vm.command("fsck")
        vm.expect("MyFS3: OK")
        assert not read_files(vm.disk)
        assert "Kernel panic" not in vm.output()
    print(f"PASS {cycles * len(titles)} application open/close pairs", flush=True)


def run(soak=False):
    image = IMAGE.read_bytes()
    assert image[5:11] == b"MYOS04" and len(image) == DISK_SIZE and image[510:512] == b"\x55\xaa"
    metrics = {"boot_bytes": (BUILD / "boot.bin").stat().st_size,
               "loader_bytes": (BUILD / "stage2.bin").stat().st_size,
               "kernel_bytes": (BUILD / "kernel.bin").stat().st_size,
               "image_bytes": len(image), "image_sha256": hashlib.sha256(image).hexdigest()}
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        work = Path(folder)
        saved = work / "saved.img"
        with VM() as vm:
            metrics["boot_8m_seconds"] = round(vm.ready(), 3)
            metrics["qemu"] = vm.qmp("query-version")["package"]
            print(vm.output(), flush=True)
            idle(vm, metrics)
            check_desktop(vm)
            check_document(vm)
            check_stack(vm, metrics)
            check_reboot(vm)
            shutil.copyfile(vm.disk, saved)
            print("PASS desktop, applications, restart and halt", flush=True)
        assert read_files(saved) == {"/note.txt": b"Hello MyOS 2", "/last": b""}
        # Simulate updating a previous kernel and verify that disk data survives.
        with saved.open("r+b") as output:
            output.seek(KERNEL_OFFSET)
            output.write(b"old")
        volume = saved.read_bytes()[DATA_OFFSET:KERNEL_OFFSET]
        prepare_disk(saved)
        updated = saved.read_bytes()
        assert updated[DATA_OFFSET:KERNEL_OFFSET] == volume
        assert updated[KERNEL_OFFSET:] == image[KERNEL_OFFSET:]
        assert read_files(saved)["/note.txt"] == b"Hello MyOS 2"
        check_recovery(saved, work, metrics)
        check_tree(saved)
        print("PASS low RAM, write errors, metadata recovery and checksums", flush=True)
        check_limits(work, metrics)
        check_upgrade(work, metrics)
        check_upgrade_v03(work, metrics)
        print("PASS original V0.2 and V0.3 data, IDE migration and backup safety", flush=True)
    with VM(memory=4) as vm:
        vm.ready()
        check_apps3(vm)
    check_app_limits()
    check_large_documents()
    check_adaptive_windows()
    print("PASS scrolling, dynamic documents, name and capacity limits", flush=True)
    check_stability(metrics, cycles=64 if soak else 32, idle_seconds=60 if soak else 0)
    print(json.dumps(metrics, indent=2))
    (BUILD / "metrics.json").write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--soak", action="store_true", help="Extra 60 s of idle and 320 open/close pairs")
    run(parser.parse_args().soak)
