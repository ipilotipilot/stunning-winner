"""Exercise hardware state, high pages, app I/O, accounting and RTC in one VM per size."""
from datetime import datetime
import hashlib
import json
import re
import struct
from vm import VM, IMAGE, BUILD
from test_boot import state
from test_commands import check_accounting
from myfs import inspect_image


def check_paging(vm, addr, root=0x50000):
    for shift in (39,30,21,12):
        value = int.from_bytes(vm.ram(root+((addr>>shift)&511)*8,8), "little")
        assert value & 1 and not (value & 128), (addr,shift,value)
        root = value & 0x000ffffffffff000
    return root, value


def run():
    report = {"image_sha256":hashlib.sha256(IMAGE.read_bytes()).hexdigest(),"runs":[]}
    for size in (4,8,16,32,64,256,1024,5120):
        with VM(memory=size) as vm:
            boot = vm.ready()
            areas = state(vm)
            log = vm.output()
            assert "MyFS3 mounted" in log and "Memory and interrupts OK" in log
            usable = sum(length for _,length,kind,_ in areas if kind==1)
            assert f"RAM: {usable//1024} KiB usable" in log
            regs = vm.qmp("human-monitor-command", **{"command-line":"info registers"})
            assert "TR =0030" in regs and re.search("IDT= +[0-9a-f]+ 00000fff", regs)
            assert vm.ram(0x53000,8) == bytes(8)
            info = vm.ram(0x5000,256)
            stack_top = struct.unpack_from("<Q",info,104)[0]
            guard = stack_top - 32768 - 4096
            assert not guard % 4096 and vm.ram(0x53000 + guard//4096*8,8)==bytes(8)
            kernel_end = struct.unpack_from("<Q",info,120)[0]
            reserved = int(re.search(r"Reserved end=([0-9A-F]+)",log)[1],16)
            assert kernel_end < reserved <= 0x300000
            faddr,pte = check_paging(vm,0x70000000)
            assert faddr == struct.unpack_from("<Q",info,56)[0] and pte & 0x1b == 0x1b and pte>>63
            frame,frame_pte = check_paging(vm,0x50000000)
            assert frame_pte>>63 and frame>=reserved and frame_pte&3==3
            # Released boot probe is untouched by ordinary low-memory allocations.
            high = re.search("High physical page=([A-F0-9]+)",log)
            if size > 4096:
                assert high and int(high[1],16)>2**32
                assert vm.ram(int(high[1],16),8)==struct.pack("<Q",0x1234)
            else:
                assert not high
            vm.key("f3")
            vm.expect("Terminal")
            managed, allocated, free = check_accounting(vm, 2**32 if size>4096 else 0)
            assert managed == sum(max(0, ((min(b+n,1<<33) & -4096) -
                                  ((max(b,reserved)+4095) & -4096))) for b,n,t,_ in areas if t==1)
            if size == 8:
                vm.command("time_linux sleep 1")
                vm.expect("PIT ticks")
                elapsed = re.search(r"Elapsed: (\d+) PIT ticks", vm.output())
                assert elapsed and 21 <= int(elapsed[1]) <= 24
            vm.command("date")
            text = vm.output()
            date = re.search(r"\b(\d{4}-\d{2}-\d{2} \d{2}:\d{2})\b",text)
            assert date and abs((datetime.now()-datetime.strptime(date[1],"%Y-%m-%d %H:%M")).total_seconds())<125
            vm.command('echo working > memory.txt')
            vm.command('cat memory.txt')
            vm.expect('working')
            vm.command('fsck')
            vm.expect("MyFS3: OK")
            assert inspect_image(vm.disk.read_bytes()).entries == {"/memory.txt":b"working\n"}
            assert "Kernel panic" not in vm.output()
            row = dict(memory_mib=size, boot_seconds=round(boot,3), e820_usable_bytes=usable,
                       managed_bytes=managed, managed_in_use=allocated, free_bytes=free,
                       kernel_reserved_bytes=kernel_end-0x100000, bitmap_bytes=reserved-kernel_end,
                       kernel_and_runtime_bytes=reserved-0x100000+allocated+5*4096,
                       high_physical_address=int(high[1],16) if high else None)
            print("PASS",row,flush=True)
            report["runs"].append(row)
    (BUILD/"ram.json").write_text(json.dumps(report,indent=2)+"\n",encoding="utf-8")


if __name__=="__main__":
    run()
