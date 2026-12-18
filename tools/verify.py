"""Run release checks on private QEMU disks and retain an image-bound report."""
import hashlib
import json
from concurrent.futures import ThreadPoolExecutor
import os
import subprocess
import sys
import time
from build import ROOT, BUILD, IMAGE


def run_test(name):
    command = [sys.executable, "-u", "tests/test_" + name + ".py"]
    if name == "myos":
        command.append("--soak")
    start = time.monotonic()
    proc = subprocess.Popen(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            env={**os.environ, "PYTHONIOENCODING":"utf-8"}, text=True, encoding="utf-8")
    lines = []
    for line in proc.stdout:
        lines.append(line.rstrip().replace(str(ROOT), "<project>"))
        if line.startswith("PASS"):
            print(f"{name} {line.rstrip()}", flush=True)
    code = proc.wait()
    if code:
        print(name, "\n".join(lines[-35:]), flush=True)
    return dict(test=name, command="python " + " ".join(command[2:]), exit_code=code,
                elapsed_seconds=round(time.monotonic()-start,3), output=lines)


def main():
    digest = hashlib.sha256(IMAGE.read_bytes()).hexdigest()
    with ThreadPoolExecutor(max_workers=3) as pool:
        trials = [pool.submit(run_test, "myos")]
        # Keep the initial 2 s + 8 s host CPU benchmark free of our other guests.
        time.sleep(13)
        trials.extend(pool.submit(run_test, name) for name in (
            "commands", "display", "memory", "integration", "storage", "ram", "boot"))
        results = [trial.result() for trial in trials]
    if hashlib.sha256(IMAGE.read_bytes()).hexdigest() != digest:
        raise SystemExit("Image changed during verification.")
    report = {"image_sha256":digest,"tests":results}
    (BUILD/"verification.json").write_text(json.dumps(report,indent=2)+"\n", encoding="utf-8")
    if any(item["exit_code"] for item in results):
        raise SystemExit("Test failure. See build/verification.json")
    print("PASS all release checks for",digest)


if __name__=="__main__":
    main()
