"""Measure QMP submission to completed guest scanout, not vsync/display latency.
Optional baseline checkout must contain Preview 3. No conversion/recompilation is
timed. A private instrumentation build increments a counter after present returns.
QMP observations include host overhead. All input goes to disposable guest disks.
"""
import argparse, json, statistics, subprocess, shutil, tempfile, time
from pathlib import Path
from vm import VM,ROOT
from test_integration import preview
from test_display import wait_for_idle
from PIL import Image

def measure(tree,out,label,n,pictures):
    with tempfile.TemporaryDirectory() as t:
        copy=Path(t)
        for directory in ('kernel','include','apps','drivers','fs','graphics','gui','memory','boot','tools','tests'):
            shutil.copytree(tree/directory,copy/directory,ignore=shutil.ignore_patterns('__pycache__'))
        p=copy/'gui/desktop.asm'
        s=p.read_text()
        # Immediately after every completed *scene* frame. Cursor-only not counted.
        assert '    je present\n' in s and '    jmp present\n' in s
        s=s.replace('    je present\n','    je .measured\n',1).replace('    jmp present\n','    .measured:\n    call present\n    inc dword [bench_count]\n    ret\n    db "P4BCMARK"\nbench_count dd 0\n',1)
        p.write_text(s)
        subprocess.run(['python', 'tools/build.py'],cwd=copy,check=True)
        b=(copy/'build/kernel.bin').read_bytes()
        mark=b.index(b'P4BCMARK')+0x100000+8
        with VM(copy/'build/myos.img', memory=32) as vm:
            vm.ready();vm.key('f5');vm.expect('Settings')
            preview(vm,(1024,768,32)); vm.key('ret');vm.expect('Display confirmed')
            vm.move(435,201); vm.button(True);vm.expect('Window drag');wait_for_idle(vm)
            def count(): return int.from_bytes(vm.ram(mark,4),'little')
            def move(dx,dy=0):
                vm.qmp('input-send-event',events=[{'type':'rel','data':{'axis':'x','value':dx}},{'type':'rel','data':{'axis':'y','value':dy}}])
                vm.mouse=(vm.mouse[0]+dx,vm.mouse[1]+dy)
            def tick(dx):
                prev=count(); start=time.monotonic_ns(); move(dx)
                while count()==prev:
                    if time.monotonic_ns()-start>3e9: raise AssertionError('no native presentation')
                return (time.monotonic_ns()-start)/1e6
            for i in range(8): tick(24 if i%2==0 else -24)
            samples=[]
            for i in range(n): samples.append(tick(24 if i%2==0 else -24))
            if pictures:
                frames=[]
                for dx in ([9]*9+[-9]*9):
                    tick(dx)
                    vm.qmp('screendump',filename='evidence.png',format='png')
                    frames.append(Image.open(vm.work/'evidence.png').convert('RGB'))
                frames[0].save(out/'p4-window-drag.gif',save_all=True,append_images=frames[1:],duration=80,loop=0,optimize=True)
            vm.button(False)
            s=sorted(samples)
            return dict(name=label, samples=n, qemu=vm.qmp('query-version')['qemu'], mode='1024x768x32 TCG 1 vCPU / 32MiB', end_to_end_ms=samples,
                        median_ms=round(statistics.median(s),3),p95_ms=round(s[(95*n+99)//100-1],3),
                        over_16_67_ms=sum(i>1000/60 for i in s),avg_completion_rate_hz=round(1000/statistics.mean(s),2))

if __name__=='__main__':
    a=argparse.ArgumentParser();a.add_argument('--baseline',type=Path);a.add_argument('--samples',type=int,default=50);a.add_argument('--out',type=Path,default=ROOT/'build/preview4-evidence')
    opt=a.parse_args(); assert opt.samples>0;opt.out.mkdir(parents=True,exist_ok=True)
    records=[]
    if opt.baseline: records.append(measure(opt.baseline,opt.out,'Preview 3',opt.samples,False))
    records.append(measure(ROOT,opt.out,'Preview 4',opt.samples,True))
    (opt.out/'desktop-drag.json').write_text(json.dumps(records,indent=2)+'\n')
    print([{k:v for k,v in row.items() if k!='end_to_end_ms'} for row in records])
