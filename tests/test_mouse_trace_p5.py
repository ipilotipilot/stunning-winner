"""Real i8042 input and VGA aperture readback, not a physical host capture test."""
import argparse
from contextlib import contextmanager, ExitStack
from pathlib import Path
import socket
import time

from vm import VM
from test_input_p4 import aux
from test_mouse_v05 import aux_byte, aux_command, port_out, rel, rsp, vga_bar
from pointer_scanout_p4 import expect_cursor
from mouse_diag_p5 import DIAG, LINE, events

@contextmanager
def boot(image, device_id=0):
    with ExitStack() as stack:
        if device_id == 0:
            vm=stack.enter_context(VM(image,memory=32))
        else:
            listen=stack.enter_context(socket.create_server(('127.0.0.1',0),family=socket.AF_INET))
            listen.settimeout(8)
            opts=('-S','-chardev',f'socket,id=p5dbg,host=127.0.0.1,port={listen.getsockname()[1]}','-gdb','chardev:p5dbg')
            vm=stack.enter_context(VM(image,memory=32,extra=opts))
            with listen.accept()[0] as conn:
                conn.settimeout(8)
                assert rsp(conn,'Z1,100000,1')==b'OK'
                assert rsp(conn,'c')[:3] in (b'T05',b'S05')
                port_out(vm,0x64,0xa8);aux_command(vm,0xf5)
                for rate in (200,100 if device_id==3 else 200,80):
                    aux_command(vm,0xf3);aux_command(vm,rate)
                aux_command(vm,0xf2)
                assert aux_byte(vm)==device_id
                assert rsp(conn,'z1,100000,1')==b'OK' and rsp(conn,'D')==b'OK'
        vm.ready()
        yield vm

def wait(vm,pred):
    end=time.monotonic()+5
    while time.monotonic()<end:
        rows=list(events(vm.output()))
        if pred(rows):return rows
        time.sleep(.025)
    raise AssertionError(('expected trace entry',rows[-20:]))

def scenario(path,ident,save):
    length=4 if ident else 3
    with boot(path,ident) as vm:
        bar=vga_bar(vm);expect_cursor(vm,bar,(320,240))
        def offer(h,x,y,wheel=0):
            aux(vm,[h,x,y]+([wheel] if length==4 else []))
        # This is the first motion, there are no warm-up clicks.
        offer(0x28,17,0xf5,0x08)
        expect_cursor(vm,bar,(337,251))
        rows=wait(vm,lambda r: any(k=='S' and (a,b)==(337,251) for k,_,a,b in r))
        attrs=lambda kind:[(a,b) for k,t,a,b in rows if k==kind]
        assert (ident,0) in attrs('I') and any(b==0x300+length for a,b in attrs('F'))
        raw=attrs('R')
        assert [a&255 for a,b in raw[:length]]==[0x28,17,0xf5,0x08][:length],raw
        assert all((a>>8)&0x21==0x21 and b>>8 in (0x21,0x2c) for a,b in raw)
        assert any(b>>8 == 0x2c for a,b in raw), raw
        assert (0x00f51128+(0x08000000 if length==4 else 0),length) in attrs('P')
        assert attrs('Q') and attrs('U') and (17,11) in attrs('D')
        assert (337,251) in attrs('V') and (337,251) in attrs('G')
        # A stale prefix must not consume the next fresh packet.
        aux(vm,[0x08,19]);time.sleep(.45);aux(vm,[0x01])
        offer(0x18,0xed,20);expect_cursor(vm,bar,(318,231))
        offer(0x48,9,7);expect_cursor(vm,bar,(318,224))
        offer(0x88,6,9);expect_cursor(vm,bar,(324,224))
        rows=wait(vm,lambda r:any(k=='S' and (a,b)==(324,224) for k,_,a,b in r))
        assert attrs('T') and attrs('O') and (0x80000000,0xfffffff9) in attrs('D')
        assert (6,0x80000000) in attrs('D')
        assert not(attrs('L') or attrs('!'))
        if save is not None:
            save.mkdir(parents=True,exist_ok=True)
            out='\n'.join(l for l in vm.output().splitlines() if LINE.fullmatch(l))+'\n'
            (save/f'ps2-id{ident:02d}-trace.txt').write_text(out,encoding='ascii')
        print(f'PASS ID {ident}, {length}-byte frames: first diagonal, raw/status/vector, packet, queue, deltas, GUI, VGA; stale+orphan, X- and Y-overflow independently.',flush=True)

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--image',type=Path,default=DIAG)
    p.add_argument('--save',type=Path)
    args=p.parse_args()
    for ident in (0,3,4):scenario(args.image,ident,args.save)
