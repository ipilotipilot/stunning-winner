"""Exercise native ATA PIO and MyFS3 in a private AMD64 QEMU machine."""
from pathlib import Path
import tempfile
import time
from zipfile import ZipFile

from vm import VM, ROOT, BUILD
from build import DATA_OFFSET, KERNEL_OFFSET, build
from myfs import CLUSTERS, DATA_LBA, SECTOR, format_image, inspect_image, migrate


def system(work, scenario):
    """Build the production loader and the dev3 kernel with a single test entry."""
    return build("dev3", work, ("-DFS_TEST=1", "-DTEST_SCENARIO=fs_test_" + scenario)).read_bytes()


def execute(path):
    before = path.read_bytes()
    with VM(path, memory=4) as vm:
        deadline = time.monotonic() + 120
        while time.monotonic() < deadline:
            log = vm.output()
            if "STORAGE PASS" in log:
                result = vm.disk.read_bytes()
                assert result[:DATA_OFFSET] == before[:DATA_OFFSET]
                assert result[KERNEL_OFFSET:] == before[KERNEL_OFFSET:]
                return result
            if any(message in log for message in ("STORAGE FAIL", "PANIC", "Disk I/O error")):
                raise AssertionError(log)
            time.sleep(0.05)
        raise TimeoutError(vm.output())


def check_migration(work, version, clean):
    old = work / f"old-{version}.img"
    with ZipFile(ROOT / f"backups/v{version}/MyOS-V{version}.zip") as archive:
        old.write_bytes(archive.read(f"MyOS-V{version}/build/myos.img"))
    with VM(old, memory=4) as vm:
        vm.expect("Desktop ready")
        vm.key("f3")
        vm.command("mkdir work")
        vm.key("f2")
        vm.type("testdata")
        vm.key("ctrl-s")
        vm.type("/work/note.txt")
        vm.key("ret")
        vm.expect("ED saved")
        vm.key("f3")
        vm.command("halt")
        vm.expect("MyOS halted")
        old.write_bytes(vm.disk.read_bytes())
    original = old.read_bytes()
    expected = {"/work": None, "/work/note.txt": b"testdata"}
    assert inspect_image(original).entries == expected
    new = work / f"new-{version}.img"
    volume = migrate(old, new, clean)
    assert old.read_bytes() == original and volume.entries == expected
    if version == "0.3":
        # MyFS3 is already in its final format. Preserve all sector bytes.
        assert new.read_bytes()[DATA_OFFSET:KERNEL_OFFSET] == original[DATA_OFFSET:KERNEL_OFFSET]
    try:
        migrate(old, new, clean)
    except FileExistsError:
        pass
    else:
        raise AssertionError("Overwrote an existing destination")
    assert inspect_image(execute(new)).entries == expected
    print(f"PASS original V{version} data, migration, target collision and guest remount")


def run():
    BUILD.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        work = Path(folder)
        clean = system(work, "legacy")
        for version in ("0.2", "0.3"):
            check_migration(work, version, clean)
        disk = work / "driver.img"
        disk.write_bytes(format_image(system(work, "slots")))
        entries = inspect_image(execute(disk)).entries
        assert len(entries) == 256
        assert entries["/Длинное имя папки 1234567890/Файл номер 256.txt"] == b"A" * 8192
        print("PASS 256 entries, 16-bit IDs, no slots, reuse and Cyrillic paths")

        disk.write_bytes(format_image(system(work, "capacity")))
        entries = inspect_image(execute(disk)).entries
        assert entries["/entry 000"] == b"A" * (CLUSTERS * SECTOR)
        print("PASS full-volume file, no-space rollback and full CRC scan")

        seed = bytes(range(256)) * 256
        disk.write_bytes(format_image(system(work, "stream"),
                                      {"/work": None, "/work/note.txt": seed}))
        entries = inspect_image(execute(disk)).entries
        assert entries["/copy/note.txt"] == entries["/work/note.txt"] == (
            seed + b"HelloHello" + b"A" * 8192)
        print("PASS large binary stream, unaligned append and recursive copy")

        disk.write_bytes(system(work, "large"))
        assert inspect_image(execute(disk)).entries == {"/entry 000": b"\xAC" + b"\xC5" * 131072}
        print("PASS 131073-byte save, bounded read, rejection of short buffer and replacement")

        disk.write_bytes(system(work, "limits"))
        path = ("/" + "d" * 47) * 5 + "/12345678901234"
        entries = inspect_image(execute(disk)).entries
        assert len(entries) == 7 and entries["/x"] is None and entries[path] == b"A" * 513
        print("PASS 255-byte path, malformed UTF-8, growth rollback and invalidated stream")

        small = {"/work": None, "/work/note.txt": b"testdata"}
        disk.write_bytes(format_image(system(work, "write_fault"), small))
        assert inspect_image(execute(disk)).entries == small
        print("PASS interrupted metadata commit and previous generation recovery")

        bad = bytearray(format_image(system(work, "bad_data"), small))
        bad[DATA_LBA * SECTOR] ^= 1
        disk.write_bytes(bad)
        execute(disk)
        try:
            inspect_image(bad)
        except ValueError as exc:
            assert "Data CRC mismatch" in str(exc)
        else:
            raise AssertionError("Host checker accepted corrupt file data")
        print("PASS damaged data rejected by fs_check, fs_read and host checker")

        disk.write_bytes(system(work, "stress"))
        volume = inspect_image(execute(disk))
        assert not volume.entries and volume.generation == 2049
        print("PASS 1024 create/remove cycles, verified metadata generation and full space recovery")


if __name__ == "__main__":
    run()
