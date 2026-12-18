"""End-to-end desktop tests: real PS/2, confirmed MyFS3 writes, true scanout PNGs."""
import io,json,struct,tempfile,time
from pathlib import Path
from PIL import Image
from vm import VM,ROOT,BUILD,IMAGE
from myfs import inspect_image,format_image
from test_integration import preview
from test_display import wait_for_idle,inventory
OUT=BUILD/'preview4-evidence'

def snap(vm,name):
    return Image.open(io.BytesIO(vm.shot(name,OUT)))
def entries(vm): return inspect_image(vm.disk.read_bytes()).entries
def type_ret(vm,s): vm.type(s);vm.key('ret')
def clear_clock(b,w):
    # The RTC minute can change during separate QMP observations.
    for y in range(26):
        start=y*w+w-85
        b[start:start+85]=bytes(85)
    return b

def run():
    OUT.mkdir(parents=True,exist_ok=True)
    rep={}
    with tempfile.TemporaryDirectory() as folder:
        source=Path(folder)/'fixture.img'
        e={'/Documents':None,'/Documents/Черновик.txt':'проверка'.encode(),'/memo.txt':b'original'}
        source.write_bytes(format_image(IMAGE.read_bytes(),e))
        with VM(source,memory=32) as vm:
            vm.ready(); assert '/.myos-display.p4' not in entries(vm)
            vm.key('f2'); vm.key('ctrl-o'); wait_for_idle(vm)
            # Folder at the top even if the underlying slot order includes files.
            snap(vm,'p4-picker-open');vm.click(191,148);vm.click(191,148)
            vm.key('ret');vm.expect('ED opened');vm.key('end');vm.type('!')
            vm.key('ctrl-a');vm.type('Новый.txt');snap(vm,'p4-picker-save');vm.key('ret');vm.expect('ED saved')
            assert entries(vm)['/Documents/Новый.txt']=='проверка!'.encode()
            vm.key('ctrl-a');type_ret(vm,'/memo.txt');vm.expect('Already exists')
            assert entries(vm)['/memo.txt']==b'original'
            vm.key('esc');assert entries(vm)['/memo.txt']==b'original'
            vm.key('ctrl-a');type_ret(vm,'/memo.txt');vm.expect('Already exists')
            snap(vm,'p4-picker-replace');vm.key('y');vm.expect('ED saved')
            assert entries(vm)['/memo.txt']=='проверка!'.encode()
            vm.key('ctrl-o');type_ret(vm,'/Documents');vm.key('backspace')
            # Go back to root /; use row keyboard / mouse button for explicit Open.
            vm.key('down');vm.click(512,367);vm.expect('ED opened')
            rep['picker']='double-click into directory, open selected, save new UTF-8 name, cancel and confirm overwrite with independent disk verification, parent/root navigation'
            # Compare both the shadow and actual display with an independent full
            # redraw, including checked cursor removal and new-cursor placement.
            vm.move(240,60);vm.button(True);vm.expect('Window drag')
            vm.move(278,70);wait_for_idle(vm)
            pre=clear_clock(bytearray(vm.frame(0,640*480)),640)
            mode=next(m for m in inventory(vm)['modes'] if (m['width'],m['height'],m['bits'])==(640,480,8) and m['valid'])
            pre_v=clear_clock(bytearray(vm.ram(mode['framebuffer'],640*480)),640)
            vm.button(False);vm.key('f2');wait_for_idle(vm)
            post=clear_clock(bytearray(vm.frame(0,640*480)),640)
            post_v=clear_clock(bytearray(vm.ram(mode['framebuffer'],640*480)),640)
            assert pre==post,'damage compositor left stale backbuffer pixels'
            assert pre_v==post_v,'damage compositor left stale native scanout pixels'
            rep['compositor']='dirty drag matches full repaint pixel-for-pixel in both shadow and native scanout except independently ticking clock'
            vm.key('f5'); vm.key('k'); wait_for_idle(vm)
            snap(vm,'p4-input-settings');vm.key('esc')
            vm.key('t');vm.expect('Appearance: Dark')
            mode=preview(vm,(1024,768,32));vm.key('ret');vm.expect('Display confirmed')
            vm.key('f11');vm.expect('UI scale changed')
            pref=entries(vm)['/.myos-display.p4'];want=struct.pack('<4sHHBBBB',b'MD04',1024,768,32,5,1,0);assert pref==want
            vm.key('down');vm.key('ret');vm.expect('Display test')
            t=time.monotonic();vm.expect('Display reverted',timeout=21);elapsed=time.monotonic()-t
            assert elapsed>12 and entries(vm)['/.myos-display.p4']==want
            vm.qmp('stop');source.write_bytes(vm.disk.read_bytes())
        with VM(source,memory=32) as vm:
            vm.expect('P4 display preferences restored');vm.expect('1024x768  32 bpp');vm.expect('Desktop ready')
            snap(vm,'p4-restored-desktop')
            vm.key('f5');vm.key('t');vm.expect('Appearance: Light')
            vm.key('f12');vm.expect('Display restored');vm.expect('640x480  8 bpp')
            assert '/.myos-display.p4' not in entries(vm)
            vm.mouse=(320,240);vm.click(549,15);snap(vm,'p4-input-sources');vm.click(459,101)
            # System menu: third row opens the native keyboard settings.
            snap(vm,'p4-input-settings')
            rep['preferences']={'cold_boot':'1024x768x32 125%, dark; new QEMU process', 'rollback_wall_seconds':round(elapsed,2),'F12':'safe 640x480, confirmed stale config removed'}
            vm.key('f5');vm.expect('Settings')
            all_modes=inventory(vm)['modes'];assert sum(m['valid']!=0 for m in all_modes)==75
            for w,h,bpp in ((1024,768,24),(3440,1440,16),(3840,2160,16)):
                mode=preview(vm,(w,h,bpp));vm.key('ret');vm.expect('Display confirmed')
                vm.key('f2');vm.key('ctrl-o');type_ret(vm,'/Documents/Черновик.txt');vm.expect('ED opened')
                vm.key('ctrl-a');wait_for_idle(vm)
                shot=snap(vm,f'p4-type-{w}x{h}-{bpp}')
                assert shot.size==(w,h)
                # Editor x/y geometry is assigned in logical pixels by layout.
                ww=min(1024,480+(w-640)//2);wh=min(800,332+(h-480)//2)
                left=80+(w-640-ww+480)//2;top=48+(h-480-wh+332)//2
                cut=shot.crop((left,top,left+480,top+180))
                assert len(cut.getcolors(480*180))>15
                cut.save(OUT/f'p4-type-{w}x{h}-crop-1to1.png')
                vm.key('esc');vm.key('f5')
            rep['fonts']='palette coverage native scanouts; Latin and Cyrillic crops via integer-coordinate crop only, at 24/16 bpp; 32 bpp restored screenshot'
        collision=Path(folder)/'collision.img'; collision.write_bytes(format_image(IMAGE.read_bytes(),{'/.myos-display.p4':b'owner-file'}))
        with VM(collision,memory=8) as vm:
            vm.ready();vm.key('f5');vm.key('t');vm.expect('P4 display preference not saved')
            assert entries(vm)['/.myos-display.p4']==b'owner-file'
            rep['collision']='unrelated file at settings path survives'
    (OUT/'desktop-functional.json').write_text(json.dumps(rep,indent=2,ensure_ascii=False)+'\n')
    print('PASS desktop P4:',rep)

if __name__=='__main__': run()
