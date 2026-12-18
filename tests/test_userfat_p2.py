"""Production image + GUI Terminal. Only temp drives are ever modified."""
from pathlib import Path
import hashlib
import shutil
import struct
import tempfile
from vm import VM, BUILD, IMAGE
from userdisk import arguments, create, RESERVED, FAT, DATA
from myfs import inspect_image


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def guest(disk, commands, *, sys_write=False):
    with VM(IMAGE, extra=arguments(disk) if disk else []) as vm:
        vm.ready()
        vm.key("f3")
        for line, expected in commands:
            vm.command(line)
            for snippet in expected:
                vm.expect(snippet)
        if sys_write:
            vm.command("halt")
            vm.expect("MyOS halted")
            assert inspect_image(vm.disk.read_bytes()).entries["/marker"] == b"fromsys"


def run():
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        folder = Path(folder)
        fat = folder/"user.img"
        content = b'A-start\n' + b'1234567890\n'*110 + b'B-end\n'
        create(fat, {"HELLO.TXT": content, "EMPTY.TXT": b"",
                     "PROBE.ELF": b'\x7fELF'+b'\0'*100}, fragmented=True)
        original = digest(fat)
        try:
            create(fat)
        except FileExistsError:
            pass
        else:
            raise AssertionError("Replaced existing disk")
        guest(fat, [
            ("ls user:/", ["HELLO.TXT", "EMPTY.TXT", "PROBE.ELF"]),
            ("cat user:/hello.txt", ["A-start","B-end"]),
            ("cat user:/empty.txt user:/hello.txt", ["A-start","B-end"]),
            ("file user:/probe.elf", ["ELF signature (not executed)."]),
            ("set-content /marker fromsys", []),
            ("cat sys:/marker user:/hello.txt", ["fromsys","A-start","B-end"]),
            ("ls sys:/", ["marker"]), ("fsck", ["MyFS3: OK"]),
            ("cat user:/notthere.txt", ["User FAT32: name, data chain or size unsupported."]),
            ("cat user:/../marker", ["User FAT32: name, data chain or size unsupported."]),
        ], sys_write=True)
        assert digest(fat)==original
        print("PASS secondary IDE; fragmented 3-cluster FAT32 file; zero length; visible names;"
              " ELF header only; multi-file/mixed VFS reads; independent MyFS3 writes; user disk unchanged", flush=True)
        guest(None, [("ls user:/", ["User FAT32 volume unavailable or invalid."]),
                     ("fsck", ["MyFS3: OK"])])
        print("PASS missing user disk: no fallback to system drive, MyFS3 remains healthy", flush=True)
        def patch(path, offset, data):
            with path.open('r+b') as out:
                out.seek(offset);out.write(data)
        bad = folder/"geometry.img"
        shutil.copyfile(fat,bad)
        patch(bad,32,struct.pack('<I',0xffffffff))
        guest(bad,[("ls user:/",["User FAT32 volume unavailable or invalid."])])
        print("PASS BPB exceeding the actual IDENTIFY capacity is refused", flush=True)
        bad = folder/"cycle.img"
        shutil.copyfile(fat,bad)
        patch(bad,RESERVED*512+12,struct.pack('<I',3))  # first file refers to itself
        guest(bad,[("cat user:/hello.txt",["User FAT32: name, data chain or size unsupported."])])
        print("PASS cyclic file chain refused before streaming",flush=True)
        # Explicitly select FAT copy 1; sabotage copy 0. Put the file entries in
        # a non-contiguous second root cluster (the first is entirely deleted).
        bad = folder/"active-fat.img"
        shutil.copyfile(fat,bad)
        with bad.open('rb') as f:
            f.seek(DATA*512); root=f.read(512)
        patch(bad,40,struct.pack('<H',0x81))
        patch(bad,RESERVED*512+12,struct.pack('<I',3))
        patch(bad,(RESERVED+FAT)*512+2*4,struct.pack('<I',23))
        patch(bad,(RESERVED+FAT)*512+23*4,struct.pack('<I',0x0fffffff))
        patch(bad,DATA*512,(b'\xe5'+b'\0'*31)*16)
        patch(bad,(DATA+23-2)*512,root)
        guest(bad,[("ls user:/",["HELLO.TXT","PROBE.ELF"]),
                   ("cat user:/hello.txt",["A-start","B-end"])])
        print("PASS active FAT copy selection and non-contiguous multi-cluster root directory",flush=True)

if __name__=="__main__":
    run()
