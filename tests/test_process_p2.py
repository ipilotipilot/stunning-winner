"""Run native ELF with real Ring 3, process roots, identical virtual addresses."""
import hashlib
from pathlib import Path
import tempfile, subprocess, re, time
from vm import VM, BUILD, ROOT
from build import build
from test_ram import check_paging

def main():
    with tempfile.TemporaryDirectory(dir=BUILD) as out:
        asm=ROOT/'apps/native/threadcheck.asm'
        binary=Path(out)/'threadcheck.elf'
        subprocess.run(['nasm','-f','bin',str(asm),'-o',str(binary)],check=True)
        assert binary.read_bytes()==(asm.parent/'threadcheck.elf').read_bytes()
        elf=binary.read_bytes()
        print("PASS independent ELF reproducibility:",len(elf),"bytes",hashlib.sha256(elf).hexdigest())
        image=build("stable",out)
        with VM(image, memory=8) as v:
            v.ready(); v.key("f3"); v.expect("Terminal")
            v.command("process-demo");v.expect("Started bundled native ELF64, PID 3")
            v.command("process-demo");v.expect("Started bundled native ELF64, PID 4")
            for _ in range(10):
                v.command("ps"); v.expect("PID STATE PIT-TICKS")
                time.sleep(.15)
                if re.search(r"^4 terminated \d+ 42\r?$",v.output(),re.M):break
            else: raise AssertionError(v.output())
            for pid in (3,4):
                assert re.search(fr"^{pid} terminated \d+ 42\r?$",v.output(),re.M)
                v.command(f"thread-reap {pid}");v.expect("Thread state updated.")
            v.command("echo ring3-ok");v.expect("ring3-ok")
            print("PASS production desktop/F3: two independent ELF processes execute CPL3, use ABI and private stacks, return 42 and reap.")
        image=build("stable",out,("-DKPROCESS_P2_TEST=1",))
        with VM(image, memory=8) as v:
            v.ready();v.expect("CPL3 tests: roots and private mappings verified")
            log=v.output()
            roots=[int(re.search(fr"p2-root-{i}=([0-9A-F]+)",log)[1],16) for i in [1,2]]
            assert roots[0]!=roots[1]
            mappings=[]
            for root in roots:
                assert not int.from_bytes(v.ram(root,8),'little')&4
                code,cpte=check_paging(v,0x8000000000,root)
                stack,spte=check_paging(v,0x8000007000,root)
                assert cpte&7==5 and cpte>>63==0 and spte&7==7 and spte>>63==1
                assert v.ram(code,len(elf))==elf
                leaf=root
                for shift in (39,30,21):
                    pte=int.from_bytes(v.ram(leaf+((0x8000006000>>shift)&511)*8,8),'little')
                    assert pte&7==7
                    leaf=pte&0xffffffffff000
                assert v.ram(leaf+6*8,8)==bytes(8)
                mappings.extend([code,stack])
            assert len(set(mappings))==4
            print("PASS QMP independent page-table walk: two CR3, supervisor-only kernel, private RX code, RW/NX stack, unmapped guard.")
            v.expect("CPL3 isolated completion, status, rejection and reclaim passed",timeout=10)
            assert "Kernel panic" not in v.output()
            print("PASS invalid ELF/entry/flags rejected, isolated UD termination, memory returned; other two processes finish.")
        image=build("stable",out)
        with VM(image,memory=8,cpu="qemu64,-nx") as v:
            v.ready();v.key("f3");v.expect("Terminal")
            v.command("process-demo");v.expect("Native ELF unavailable")
            print("PASS no-NX CPU: refuses CPL3 launch; shell remains available.")

if __name__=="__main__":main()
