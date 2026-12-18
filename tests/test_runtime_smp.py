"""Check real concurrent Ring 3, guest CPUID, FPU/TLS and host arithmetic."""
import json
from pathlib import Path
import re
import tempfile
import time
from runtime_guest import instrument, BUILD, VM


def observe(vm,n):
    vm.qmp("stop")
    try:
        sample={}
        for i in range(n):
            info=vm.qmp('human-monitor-command',**{'command-line':'info registers','cpu-index':i})
            if 'CPL=3' not in info:
                continue
            def reg(name):
                return int(re.search(r'\b'+name+r'=([0-9a-fA-F]+)',info)[1],16)
            sample[i]=dict(rip=reg('RIP'),rsp=reg('RSP'),cr3=reg('CR3'),r12=reg('R12'))
        return sample
    finally:
        vm.qmp("cont")


def run(image,n,steps):
    with VM(image,memory=32,extra=('-smp',str(n))) as vm:
        vm.ready()
        vm.expect('TEST CR3=')
        best={}
        until=time.monotonic()+35
        while 'TEST complete' not in vm.output() and time.monotonic()<until:
            time.sleep(.017)
            if 'Kernel panic' in vm.output():
                raise AssertionError('panic')
            if len(best)<n:
                sample=observe(vm,n)
                if len(sample)>len(best):
                    best=sample
        vm.expect('TEST complete',timeout=1)
        log=vm.output()
        total=n*steps
        expected=total*(total+1)//2
        mask=(1<<n)-1
        print(n,log[log.index('TEST PID='):], 'QMP simultaneous',len(best),flush=True)
        assert f'Ring 3 execution CPUs={n:016X}' in log
        assert f'{expected}\r\n{mask}\r\n' in log, log
        def value(key):
            return int(re.search('TEST '+key+'=([0-9A-F]+)',log)[1],16)
        assert value('code')==0 and value('preempt')>0
        assert value('heap')==value('pages')==0
        assert len(best)>=min(n,2), best
        if n>1:
            assert value('simultaneous')>=2 and value('CPU mask')==mask
        assert len({item['cr3'] for item in best.values()})==1
        assert len({item['rsp'] for item in best.values()})==len(best)
        assert all(0x400000<=item['rip']<0x410000 for item in best.values())
        vm.key('f3')
        vm.expect('Terminal')
        vm.command('echo guest-ok')
        vm.expect('guest-ok')
        return dict(vcpus=n,guest_cpuid_mask=mask,sum=expected,timer_preemptions=value('preempt'),
                    max_tsc_overlap=value('simultaneous'),qmp_paused_cpl3=best,returned_pages=value('pages'),
                    returned_heap_bytes=value('heap'))


def main():
    steps=30000000
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        image=instrument(folder,"sdk/parallel.asm",defines=(f'-DSTEPS={steps}',))
        results=[run(image,n,steps) for n in (1,2,4,8,16)]
    output=BUILD/'evidence'
    output.mkdir(exist_ok=True)
    (output/'smp.json').write_text(json.dumps(results,indent=2)+'\n')
    print("PASS actual CPL3 on 1,2,4,8,16 CPUs, timer, SSE, x87, TLS, spinlock and atomic sums")


if __name__=="__main__":
    main()
