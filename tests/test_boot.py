"""Check hardware state in paused/sleeping guest, including CPU rejection."""
from vm import VM, IMAGE, BUILD
import struct
import re
import tempfile
from pathlib import Path


def state(vm):
    regs = vm.qmp("human-monitor-command", **{"command-line":"info registers"})
    values = {k:int(v,16) for k,v in re.findall(r"(EFER|CR[034])=([0-9a-fA-F]+)", regs)}
    assert values["EFER"] & 0x500 == 0x500 and "CS64" in regs and "A20=1" in regs
    assert values["CR0"] & 0x80010001 == 0x80010001
    assert values["CR3"] == 0x50000 and values["CR4"] & 32
    info = vm.ram(0x5000,256)
    assert info[:4]==b"MY64" and info[8]==128
    count, addr = struct.unpack_from("<IQ", info, 12)
    assert 0 < count <= 64 and addr==0x5100
    areas = list(struct.iter_unpack("<QQII", vm.ram(addr,count*24)))
    assert any(b <= 0x100000 and b+l>=0x300000 and t==1 for b,l,t,_ in areas)
    assert struct.unpack_from("<QI",info,24)==(0x100000,(BUILD/"kernel.bin").stat().st_size)
    assert struct.unpack_from("<HH",info,68)==(640,480) and info[74]==8
    print("PASS Long Mode CS64 A20 E820",values)
    return areas


def run():
    with VM(memory=4) as vm:
        vm.expect("VBE modes=")
        state(vm)
    with VM(memory=8,cpu="qemu32") as vm:
        vm.expect("CPU requires x86-64")
        assert "CS64" not in vm.qmp("human-monitor-command", **{"command-line":"info registers"})
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        disk=Path(folder)/"corrupt.img"
        data=bytearray(IMAGE.read_bytes())
        data[2880*512]^=1
        disk.write_bytes(data)
        with VM(disk) as vm:
            vm.expect("kernel checksum error")
    print("PASS CPU rejection and corrupted kernel")


if __name__=="__main__":
    run()
