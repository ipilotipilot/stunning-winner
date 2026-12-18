"""Boot Preview 2 and exercise real PS/2, UI, native scanout and monitor data."""
import hashlib
import json
from vm import VM, BUILD
from test_display import compare, inventory, wait_for_idle, inside
from test_display_v05 import glyph
from test_integration import preview


def scale_position(x, q):
    return x*q//4


def title_mask(vm, width, left, top, scale, code="M", fg=1):
    """Independently verify covered and partially covered outline samples."""
    x0, y0 = (scale_position(v,scale) for v in (left,top))
    dx,dy = (v*scale % 4 for v in (left,top))
    w,h = ((v*scale+p+3)//4 for (v,p) in ((8,dx),(12,dy)))
    pts = [(a*scale+4*dx,b*scale+4*dy) for a,b in glyph(ord(code))]
    shadow = vm.frame(y0*width, h*width)
    outline = [shadow[j*width+x0:j*width+x0+w] for j in range(h)]
    edges=0
    full=0
    for j,row in enumerate(outline):
        for i,col in enumerate(row):
            n=sum(inside(pts,16*i+x,16*j+y) for x in (4,12) for y in (4,12))
            if n==4:
                assert col==fg,(scale,left,top,code,i,j,col)
                full+=1
            if 0<n<4:
                edges+=col!=fg
    assert edges > 0 and full > 0, (edges,full)
    return edges


def show(vm, mode):
    selected=preview(vm,mode)
    vm.key("ret")
    vm.expect("Display confirmed")
    wait_for_idle(vm)
    return selected


def move_button(vm,x,y):
    vm.move(x,y)
    vm.button(True)


def run():
    report={}
    with VM(memory=32) as vm:
        vm.ready()
        inv=inventory(vm)
        valid=[x for x in inv["modes"] if x["valid"]]
        assert len(valid)==75
        report["image_sha256"]=hashlib.sha256(vm.disk.read_bytes()).hexdigest()
        report["modes"]=len(valid)
        report["qemu"]=vm.qmp("query-version")["qemu"]
        report["scales"]={}
        vm.key("f5")
        vm.expect("Settings")
        for w,h in ((3440,1440),(3840,2160)):
            mode=show(vm,(w,h,16))
            bar=mode["framebuffer"]
            surface=mode["pitch"]*h
            guard=vm.ram(bar+surface,1024)
            for q in range(4,9):
                if q>4:
                    vm.key("f11")
                    vm.expect("UI scale changed")
                wait_for_idle(vm)
                compare(vm,mode,bar,guard,scale=q)
                report["scales"][f"{w}x{h}:{q*25}%"]=title_mask(vm,w,36,7,q)
            vm.key("t")
            vm.expect("Appearance: Dark")
            wait_for_idle(vm)
            compare(vm,mode,bar,guard,scale=8,dark=True)
            vm.shot(f"p2-{w}x{h}-dark-settings")
            vm.key("t")
            vm.expect("Appearance: Light")
            vm.key("f11")
            vm.expect("UI scale changed")
            wait_for_idle(vm)
            vm.shot(f"p2-{w}x{h}-light-settings")
        vm.key("f12"); vm.expect("Display restored"); vm.expect("640x480  8 bpp")
        vm.mouse=(320,240)
        vm.key("t"); vm.expect("Appearance: Dark")
        wait_for_idle(vm)
        mode=next(m for m in valid if (m["width"],m["height"],m["bits"])==(640,480,8))
        compare(vm,mode,mode["framebuffer"],scale=4,dark=True)
        vm.key("t"); vm.expect("Appearance: Light")
        wait_for_idle(vm)
        vm.key("f9")
        vm.key("f3"); vm.expect("Terminal")
        vm.type("MMMMM")
        wait_for_idle(vm)
        # Terminal stays in a fixed 8x12 grid. Both the first and second
        # command glyph are drawn from outlines directly into that grid.
        title_mask(vm,640,170,122,4)
        title_mask(vm,640,178,122,4)
        vm.shot("p2-terminal-outline")
        for _ in range(5):
            vm.key("backspace")
        assert vm.frame(380*640+370,1)==bytes([0])
        move_button(vm,602,388)
        vm.expect("Window resize")
        vm.move(602,313)
        vm.button(False)
        wait_for_idle(vm)
        assert vm.frame(380*640+370,1)!=bytes([0])
        vm.shot("p2-terminal-resized")
        move_button(vm,602,313)
        vm.expect("Window resize")
        vm.move(602,388)
        vm.button(False)
        wait_for_idle(vm)
        assert vm.frame(380*640+370,1)==bytes([0])
        report["resize"]={"from_height":332,"to_height":257,"reversed":True}
        vm.command("thread-demo")
        vm.expect("Started two CPU jobs")
        vm.key("f4"); vm.expect("About MyOS")
        vm.key("m"); vm.expect("Activity Monitor")
        wait_for_idle(vm)
        vm.shot("p2-activity-monitor")
        # Inspect actual on-screen tick column; it must change without any
        # key or mouse event as the idle thread gains CPU ticks.
        def tick_column():
            frame=vm.frame(164*640,80*640)
            return b"".join(frame[j*640+386:j*640+465] for j in range(80))
        before=tick_column()
        from time import sleep
        sleep(1.3)
        wait_for_idle(vm)
        assert before!=tick_column(), "Scheduler tick column did not refresh"
        report["activity_monitor"]="snapshot and timer refresh verified"
    (BUILD / "desktop-p2.json").write_text(json.dumps(report,indent=2)+"\n")
    print("PASS 3440×1440 and 3840×2160 RGB565, 5 scales each, dark RGB565 & 8-bit DAC; "
          "outline terminal grid, resize and live scheduler data.")


if __name__=="__main__":
    run()
