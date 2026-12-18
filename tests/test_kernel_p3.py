"""Release QEMU checks: real paired ELF, native process management, ACPI vs vCPU inventory."""
import hashlib
from pathlib import Path
import re
import subprocess
import tempfile
from vm import VM, ROOT, BUILD
from build import build
from test_commands import CommandVM

def main():
    with tempfile.TemporaryDirectory(dir=BUILD) as out:
        app = ROOT / 'apps/native/mailcheck.asm'
        rebuilt = Path(out) / 'mailcheck.elf'
        subprocess.run(['nasm','-f','bin',str(app),'-o',str(rebuilt)],check=True)
        assert rebuilt.read_bytes() == app.with_suffix('.elf').read_bytes()
        print('PASS reproducible first-party mailcheck.elf:',hashlib.sha256(rebuilt.read_bytes()).hexdigest(),flush=True)
        image = build('stable', out)
        print('Release IMG',hashlib.sha256(image.read_bytes()).hexdigest(),flush=True)
        for cpus in (1,2,4,8,16):
            with CommandVM(image,memory=16,extra=('-smp',str(cpus))) as v:
                v.ready()
                assert len(v.qmp('query-cpus-fast')) == cpus
                v.key('f3'); v.expect('Terminal')
                v.command('lscpu'); v.expect(f'ACPI MADT enabled CPU entries: {cpus} / executing: 1')
                v.command('ipc-demo'); v.expect('IPC round trip verified:')
                print(f'PASS SeaBIOS MADT records {cpus} vs QMP; BSP-only execution; two Ring 3 ELF processes exchanged payloads.',flush=True)
        with CommandVM(image,memory=4) as v:
            v.ready();v.key('f3');v.expect('Terminal')
            def account():
                start=v.offset
                v.command('vmstat'); v.expect('PIT ticks  ')
                s=v.output()[start:]
                return tuple(re.search(p,s)[1] for p in (r'Pages \(managed / free\)  \d+  (\d+)',r'Heap bytes \(capacity / used\)  \d+  (\d+)'))
            # Warm the small heap's shared translation tables, then compare used heap/free frames.
            v.command('ipc-demo'); v.expect('IPC round trip verified:')
            before = account()
            for i in range(10):
                v.command('ipc-demo'); v.expect('IPC round trip verified:')
            after = account()
            assert before==after, (before,after)
            v.command('process-demo');v.expect('Started bundled native ELF64, PID ')
            log=v.output()
            pid=int(re.findall(r'Started bundled native ELF64, PID (\d+)',log)[-1])
            v.command('thread-pause '+str(pid));v.expect('Thread state updated.')
            v.command('kill '+str(pid));v.expect('Process terminated with status 143.')
            v.command('wait '+str(pid));v.expect('Process exit status: 143')
            v.command('thread-reap '+str(pid));v.expect('Thread state updated.')
            v.command('wait '+str(pid));v.expect('Not a valid process')
            v.command('kill 1');v.expect('Not a valid process')
            v.command('kill 2');v.expect('Not a valid process')
            v.command('process-demo');v.expect('Started bundled native ELF64, PID ')
            v.command('wait '+str(pid+1));v.expect('Process exit status: 42')
            v.command('thread-reap '+str(pid+1));v.expect('Thread state updated.')
            v.command('echo kernel-ok');v.expect('kernel-ok')
            assert 'Kernel panic' not in v.output()
            print('PASS 4 MiB: ten additional paired exchanges, no free-page/used-heap drift; cancel + wait + reap, normal wait, stale handle and protected kernel IDs.',flush=True)
        for opts, cpu in [(['-machine','acpi=off'],'qemu64'), ([], 'qemu64,-nx')]:
            with CommandVM(image,memory=8,extra=opts,cpu=cpu) as v:
                v.ready();v.key('f3');v.expect('Terminal')
                if opts:
                    v.command('lscpu');v.expect('ACPI MADT unavailable')
                else:
                    v.command('ipc-demo');v.expect('Cannot launch paired processes')
                v.command('echo fallback-ok');v.expect('fallback-ok')
        print('PASS missing ACPI and no NX fail closed without losing the desktop.',flush=True)
        probe=build('stable',out,('-DKERNEL_P3_TEST=1',))
        with VM(probe,memory=8) as v:
            v.ready();v.expect('P3: checked copy boundaries and rejections passed')
            assert 'Kernel panic' not in v.output()
        print('PASS copy ranges: first/last bytes, exact end, split regions, wraparound, guard, read-only code, fake address, zero length.',flush=True)
if __name__=='__main__':main()
