"""Collect BIOS loader, native code, tools and clean binaries of a tested stage."""
from pathlib import Path
import sys
import hashlib
from zipfile import ZipFile, ZIP_DEFLATED
from build import BUILD, ROOT, IMAGE, STAGES

stage = sys.argv[1]
if stage not in STAGES:
    raise SystemExit("Unknown stage")
folder = ROOT / "checkpoints"
folder.mkdir(exist_ok=True)
target = folder / ("MyOS-V0.4-"+stage+".zip")
if target.exists():
    raise SystemExit("Checkpoint already exists. Existing files are preserved.")
with ZipFile(target,"x",ZIP_DEFLATED) as z:
    for directory in ("apps","boot","include","kernel","memory","fs","graphics","drivers","gui","tools","tests"):
        for path in (ROOT/directory).rglob("*"):
            if path.suffix in (".asm",".inc",".py"):
                z.write(path,path.relative_to(ROOT))
    for item in ("kernel.bin","boot.bin","stage2.bin","myos.img"):
        z.write(BUILD/item,"build/"+item)
    z.writestr("stage.txt",f"python tools/build.py --stage {stage}\n{hashlib.sha256(IMAGE.read_bytes()).hexdigest()}\n")
with ZipFile(target) as z:
    assert z.testzip() is None
print(target, target.stat().st_size)
