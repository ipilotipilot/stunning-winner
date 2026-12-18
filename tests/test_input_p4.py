"""Release input through native i8042/QEMU devices; use private regular disk copies.
QMP input does not represent a host capture shortcut. See the separate SDL test.
"""
import argparse
from pathlib import Path
import tempfile
import time
from vm import IMAGE, BUILD, VM
from test_display import wait_for_idle
from test_mouse_v05 import port_in, port_out, rel, vga_bar
from pointer_scanout_p4 import cursor, expect_cursor
from myfs import format_image, inspect_image

PREF='/.myos-input.p4'


def aux(vm, data):
    for value in data:
        port_out(vm, 0x64, 0xd3)
        port_out(vm, 0x60, value)
        end=time.monotonic()+2
        while port_in(vm,0x64)&1:
            if time.monotonic()>end:
                raise AssertionError('guest did not read an injected i8042 byte')


def gap(image, baseline=False):
    with VM(image,memory=32) as vm:
        vm.ready()
        bar=vga_bar(vm)
        pos=cursor(vm,bar)
        assert pos==(320,240),pos
        # A dropped final byte leaves a *complete-looking* old header and X.
        # Neither the driver nor the queue is patched through guest memory.
        aux(vm,[0x08,11])
        time.sleep(.48)
        rel(vm,19,23)
        if baseline:
            time.sleep(.12)
            after=cursor(vm,bar)
            assert after!=(339,263),after
            print(f'BASELINE Preview 3 truncated-packet/gap: expected (339,263), got {after}; independent from SDL cause.', flush=True)
            return
        expect_cursor(vm,bar,(339,263))
        # Discard one orphan non-header too, then accept the next real packet.
        aux(vm,[0x08]);time.sleep(.45);aux(vm,[0x02]);rel(vm,-27,-17)
        expect_cursor(vm,bar,(312,246))
        print('PASS stale partial/long idle, orphan, positive/negative 2-axis recovery; actual VGA position.',flush=True)


def stress(image,count):
    assert count>=100
    with VM(image,memory=32) as vm:
        vm.ready();bar=vga_bar(vm)
        x,y=cursor(vm,bar)
        for i in range(count):
            sign=1 if i%2==0 else -1
            vm.key('ctrl-alt-g')   # delivered to guest; NOT host release
            vm.qmp('input-send-event',events=[
                {'type':'btn','data':{'button':'left','down':True}},
                {'type':'btn','data':{'button':'left','down':False}}])
            for dx,dy in [(sign*13,0),(0,sign*-17),(sign*9,sign*11)]:
                rel(vm,dx,dy);x+=dx;y+=dy;expect_cursor(vm,bar,(x,y))
        assert (x,y)==((320,240) if count%2==0 else (342,234))
        print(f'PASS {count} click/key sequences, {3*count} independent real VGA coordinate pairs, no axis lock (synthetic QMP, not SDL-host recapture).', flush=True)


def event(vm,key,down):
    vm.qmp('input-send-event',events=[{'type':'key','data':{'down':down,'key':{'type':'qcode','data':key}}}])
    time.sleep(.012)


def pref(vm,expected,wait=3):
    end=time.monotonic()+wait
    while True:
        wait_for_idle(vm)
        active=inspect_image(vm.disk.read_bytes()).entries.get(PREF)
        if active==expected:return
        if time.monotonic()>=end:raise AssertionError((expected,active))
        time.sleep(.03)


def keys(image):
    with tempfile.TemporaryDirectory(dir=BUILD) as d:
        saved=Path(d)/'state.img'
        with VM(image,memory=16) as vm:
            vm.ready();vm.key('f3');vm.expect('Terminal')
            vm.type('echo ')
            vm.key('meta_l-spc')
            pref(vm,b'INP4\x01\x03\x02')
            for k in ('r','j','n'):vm.key(k)  # physical r,j,n -> кот
            vm.key('shift-alt')  # alternate order
            pref(vm,b'INP4\x00\x03\x02')
            vm.key('ret');vm.expect('os> echo кот');vm.expect('кот')
            vm.key('alt_r-shift_r');pref(vm,b'INP4\x01\x03\x02')
            # Hold/repeat space; release Win before space; no extra spaces.
            for k,down in [('meta_r',1),('spc',1),('spc',1),('meta_r',0),('spc',1),('spc',0)]:
                event(vm,k,bool(down))
            pref(vm,b'INP4\x00\x03\x02')
            vm.command('echo ok');vm.expect('ok')
            vm.key('f5') # non-text Settings focus, same shortcut
            vm.key('meta_l-spc');pref(vm,b'INP4\x01\x03\x02')
            vm.qmp('stop');saved.write_bytes(vm.disk.read_bytes());vm.qmp('cont')
        with VM(saved,memory=16) as vm:
            vm.ready();vm.key('f3');vm.expect('Terminal')
            for k in ('r','j','n'):vm.key(k)
            vm.key('ret');vm.expect('os> кот')
            vm.key('f7');pref(vm,b'INP4\x00\x03\x02')
            vm.command('echo ok');vm.expect('ok')
        print('PASS global left/right Win+Space/Alt+Shift, both make orders, typematic, correct translated text with no stray space, Terminal + Settings focus, state restored across reboot, F7 fallback.',flush=True)
        for shortcuts,disabled,enabled in [(1,'alt-shift','meta_l-spc'),(2,'meta_l-spc','shift-alt')]:
            active=b'INP4'+bytes([0,shortcuts,2])
            saved.write_bytes(format_image(image.read_bytes(),{PREF:active}))
            with VM(saved,memory=16) as vm:
                vm.ready();vm.key(disabled);vm.key(enabled)
                pref(vm,b'INP4'+bytes([1,shortcuts,2]))
        for gain in (1,3):
            saved.write_bytes(format_image(image.read_bytes(),{PREF:b'INP4'+bytes([0,3,gain])}))
            with VM(saved,memory=16) as vm:
                vm.ready();bar=vga_bar(vm);x,y=cursor(vm,bar);rx=ry=0
                for dx,dy in [(1,0),(1,1),(0,1),(-1,-1),(-1,-1),(-13,9),(3,-5)]:
                    rel(vm,dx,dy)
                    vx=dx*gain+rx;vy=dy*gain+ry
                    qx=int(vx/2);qy=int(vy/2)
                    rx=vx-2*qx;ry=vy-2*qy;x+=qx;y+=qy
                    expect_cursor(vm,bar,(x,y))
                vm.key('f7');pref(vm,b'INP4'+bytes([1,3,gain]))
        print('PASS 50% and 150% mouse gain from saved state; per-axis fractions, alternating directions and identity at default 100%.',flush=True)
        # An unrelated file with the same name must not be overwritten. Data
        # longer than 7 bytes must not be copied past the 8-byte input buffer.
        foreign=b'not an owned configuration file'
        saved.write_bytes(format_image(image.read_bytes(),{PREF:foreign}))
        with VM(saved,memory=16) as vm:
            vm.ready();vm.key('f7');pref(vm,foreign);vm.key('f7')
            vm.key('f3');vm.expect('Terminal');vm.command('echo preserved');vm.expect('preserved')
        print('PASS individual shortcut masks, invalid/oversize prefs left untouched, no host files or OS disk modified.',flush=True)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--image',type=Path,default=IMAGE)
    parser.add_argument('--count',type=int,default=100)
    parser.add_argument('--baseline',action='store_true',help='show controlled framing defect on original Preview 3, not the Windows frontend report')
    args=parser.parse_args()
    gap(args.image,args.baseline)
    if not args.baseline:
        keys(args.image);stress(args.image,args.count)
