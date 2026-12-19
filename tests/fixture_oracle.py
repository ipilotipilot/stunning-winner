"""Make NTFS-3G and e2fsprogs fixtures for separate read-only QEMU tests.

On Linux: python3 tests/fixture_oracle.py build/fixtures
On the test host: point MYOS_FIXTURES at that directory to use the same
verified files with test_ntfs_p4 and test_storage_p5, and pass the directory
as a positional argument to test_storage_p3. Only new regular files are made.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import tempfile


def verified(folder,leaf):
    folder=Path(folder)
    path=folder/leaf
    expected=json.loads((folder/'hashes.json').read_text())[leaf]
    if hashlib.sha256(path.read_bytes()).hexdigest()!=expected:
        raise ValueError(f'Corrupt fixture {leaf}')
    return path


def create(out):
    from vm import ROOT
    import test_ntfs_p4,test_storage_p5,volumes_p3
    volumes_p3.fixtures(out)
    with tempfile.TemporaryDirectory(dir=out) as d:
        disk,data=test_ntfs_p4.fixture(Path(d))
        shutil.copyfile(disk,out/'nt4.img')
        (out/'nt4.bin').write_bytes(data)
    with tempfile.TemporaryDirectory(dir=out) as d:
        disk,data,pos,ino,pino=test_storage_p5.fixture(Path(d))
        shutil.copyfile(disk,out/'nt5.img')
        (out/'nt5.bin').write_bytes(data)
        (out/'nt5.json').write_text(json.dumps([pos,ino,pino]))
    checks={p.name:hashlib.sha256(p.read_bytes()).hexdigest() for p in out.iterdir()}
    (out/'hashes.json').write_text(json.dumps(checks,indent=2)+'\n')
    print('PASS independently generated filesystem fixtures',len(checks))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('out',type=Path)
    create(parser.parse_args().out)
