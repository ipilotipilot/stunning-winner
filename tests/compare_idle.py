"""Matched 8 MiB samples with a warm-up, no simulated keystrokes or mouse."""
import hashlib
import json
from pathlib import Path
import tempfile
import time
from zipfile import ZipFile
from vm import VM, ROOT, IMAGE, BUILD
from test_myos import cpu_seconds


def run():
    report = {"image_sha256":hashlib.sha256(IMAGE.read_bytes()).hexdigest(),"memory_mib":8}
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        old = Path(folder)/"v03.img"
        with ZipFile(ROOT/"backups/v0.3/MyOS-V0.3.zip") as archive:
            old.write_bytes(archive.read("MyOS-V0.3/build/myos.img"))
        report["old_image_sha256"] = hashlib.sha256(old.read_bytes()).hexdigest()
        with VM(old) as previous, VM() as current:
            guests = (previous,current)
            for guest in guests:
                guest.ready()
            time.sleep(3)
            starts = [cpu_seconds(guest.process) for guest in guests]
            start = time.monotonic()
            time.sleep(60)
            elapsed = time.monotonic()-start
            report["elapsed"] = round(elapsed,3)
            for guest,initial,name in zip(guests,starts,("V0.3","V0.4")):
                used = cpu_seconds(guest.process) - initial
                assert guest.output().count("Desktop ready")==1
                assert "Kernel panic" not in guest.output()
                report[name] = dict(cpu_seconds=round(used,5),one_core_pct=round(100*used/elapsed,3))
    (BUILD/"idle.json").write_text(json.dumps(report,indent=2)+"\n")
    print(report)


if __name__=="__main__":
    run()
