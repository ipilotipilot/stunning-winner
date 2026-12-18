"""Package the verified IDE image, source, checkpoints and reports. Exclude user disks."""
import hashlib
import json
import os
from pathlib import Path
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

from build import BUILD, IMAGE, ROOT, KERNEL_OFFSET, STAGES
from myfs import inspect_image


def package():
    image = IMAGE.read_bytes()
    digest = hashlib.sha256(image).hexdigest()
    kernel = (BUILD / "kernel.bin").read_bytes()
    reports = {}
    for name in ("metrics","ram","display-modes","verification","idle"):
        report = json.loads((BUILD / (name+".json")).read_text(encoding="utf-8"))
        if report["image_sha256"] != digest:
            raise SystemExit(f"Test report {name} is for another image. Run python tools/verify.py.")
        reports[name] = report
    if (len(kernel) != reports["metrics"]["kernel_bytes"]
            or len(image) != reports["metrics"]["image_bytes"]
            or not image.startswith((BUILD/"boot.bin").read_bytes() + (BUILD/"stage2.bin").read_bytes())
            or not image.startswith(kernel, KERNEL_OFFSET)):
        raise SystemExit("Boot and kernel binaries do not match the IDE image.")
    volume = inspect_image(image)
    if volume.version != 3 or volume.entries:
        raise SystemExit("The release requires a clean MyFS3 image.")
    trials = reports["verification"]["tests"]
    if len(trials)!=8 or any(test["exit_code"] for test in trials):
        raise SystemExit("Incomplete or failed tests.")
    for stage in STAGES:
        path = ROOT/"checkpoints"/("MyOS-V0.4-"+stage+".zip")
        with ZipFile(path) as archive:
            if archive.testzip():
                raise SystemExit(f"Corrupt checkpoint {stage}")
            if stage == "stable" and archive.read("build/myos.img") != image:
                raise SystemExit(f"Different disk in checkpoint {stage}")
    patterns = (
        "README.md", "CHANGELOG.md", "apps/**/*.asm", "boot/*.asm", "drivers/*.asm",
        "fs/*.asm", "graphics/*.asm", "gui/*.asm", "include/*.inc", "kernel/*.asm",
        "memory/*.asm", "tests/*.py", "tests/*.asm", "tools/*.py", "docs/*.md",
        "docs/screenshots/*.png", "backups/v0.1/*", "backups/v0.2/MyOS-V0.2.zip",
        "backups/v0.3/MyOS-V0.3.zip", "checkpoints/MyOS-V0.4-*.zip",
        "build/boot.bin", "build/kernel.bin", "build/stage2.bin", "build/myos.img",
        "build/metrics.json", "build/idle.json", "build/display-modes.json", "build/ram.json", "build/verification.json",
    )
    files = sorted({p for pattern in patterns for p in ROOT.glob(pattern) if p.is_file()})
    release = BUILD / "MyOS-V0.4.zip"
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        temporary = Path(folder) / release.name
        with ZipFile(temporary, "w", ZIP_DEFLATED, compresslevel=9) as archive:
            for path in files:
                archive.write(path, "MyOS-V0.4/" + path.relative_to(ROOT).as_posix())
        with ZipFile(temporary) as archive:
            if archive.testzip() or archive.read("MyOS-V0.4/build/myos.img") != image:
                raise SystemExit("ZIP verification failed.")
        os.replace(temporary, release)
    print(f"{release.name}: {len(files)} files, {release.stat().st_size} bytes")


if __name__ == "__main__":
    package()
