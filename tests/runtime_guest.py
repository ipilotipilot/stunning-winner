"""Boot a NASM-compiled test process under the production Ring 3 dispatcher."""
import re
import tempfile
from pathlib import Path
from vm import VM, BUILD, ROOT
from build import build, assemble


def instrument(folder, asm, copies=1, defines=()):
    out=Path(folder)
    elf=out/"test.elf"
    assemble(asm,elf,*defines)
    return build('stable',out,('-DRUNTIME_TEST',f'-I{out.relative_to(ROOT).as_posix()}/',
                               f'-DPROBE_COPIES={copies}'))


def run_trial(image, cpus=1, memory=32, timeout=15):
    with VM(image,memory=memory,extra=('-smp',str(cpus))) as guest:
        guest.ready()
        guest.expect('TEST complete',timeout=timeout)
        guest.key('f3')
        guest.expect('Terminal')
        log=guest.output()
        assert 'Kernel panic' not in log
        def values(key):
            return [int(n,16) for n in re.findall(r'^TEST '+key+r'=([A-F0-9]+)',log,re.M)]
        assert f'Ring 3 execution CPUs={cpus:016X}' in log, log
        result={key:values(key) for key in ('PID','CR3','code','preempt','simultaneous','CPU mask','pages','heap')}
        print(cpus,result,flush=True)
        return log,result


if __name__=="__main__":
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        image=instrument(folder,"sdk/hello.asm",2)
        for n in (1,2,4,8,16):
            log,r=run_trial(image,n)
            assert log.count('Hello from MyOS ELF64!')==2 and r['code']==[0,0], log
            assert len(set(r['CR3']))==2 and r['heap']==[0] and r['pages']==[0], log
            print(f'PASS {n} vCPU, two private native processes and complete cleanup')
