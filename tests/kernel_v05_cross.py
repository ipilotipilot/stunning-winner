"""Cross-track smoke test on temporary copies of the final IDE image."""
import hashlib
import re
from vm import VM
from test_display import wait_for_idle


def run():
    with VM(memory=8) as v:
        v.ready()
        print("SHA256(booted disk):", hashlib.sha256(v.disk.read_bytes()).hexdigest())
        print("QEMU:", v.qmp("query-version")["qemu"])
        v.key("f3")
        v.expect("Terminal")
        v.command("thread-demo")
        v.expect("Started two CPU jobs")
        v.key("f5")
        v.expect("Settings")
        v.key("end")
        v.key("ret")
        v.expect("Display test")
        v.expect("3440x1440  16 bpp")
        v.key("ret")
        v.expect("Display confirmed")
        v.key("f3")
        v.expect("Terminal")
        v.command("threads")
        v.expect("TID STATE PIT-TICKS")
        v.qmp("screendump", filename="mixed-wide.ppm")
        with (v.work / "mixed-wide.ppm").open("rb") as f:
            assert f.readline().strip() == b"P6"
            w, h = map(int, f.readline().split())
        print("QMP framebuffer dimensions:", w, h)
        assert (w, h) == (3440, 1440)
        v.key("f12")
        v.expect("Display restored")
        wait_for_idle(v)
        v.command("threads")
        v.expect("TID STATE PIT-TICKS")
        v.expect("500500")
        v.expect("1836311903")
        v.command("fsck")
        v.expect("MyFS3: OK")
        out = v.output()
        assert "Kernel panic" not in out
        entries = re.findall(r"^([34] (?:ready|running|terminated) [0-9 ]+)\r?$", out, re.M)
        print("Observed worker snapshots:", entries)
        assert any("ready" in row or "running" in row for row in entries), entries
        print("PASS concurrent CPU jobs, wide Settings preview/confirmation, physical scanout dimensions, F12, two results, MyFS3.")


if __name__ == "__main__":
    run()
