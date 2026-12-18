"""Measure the unmodified shipping image via independent monitor observations."""
import argparse, io, json, math, shutil, statistics, struct, subprocess, tempfile, time
from pathlib import Path
from PIL import Image, ImageChops
from vm import VM,ROOT,BUILD
from test_integration import preview
from test_display import wait_for_idle,inventory
from myfs import inspect_image

def symbols(tree):
    # NASM's map is not executable instrumentation. Prove byte identity against
    # the exact kernel that is in the image before trusting a single address.
    with tempfile.TemporaryDirectory() as t:
        t=Path(t); src=t/'original.asm'; out=t/'bare.bin'; mp=t/'symbols'
        src.write_text(f'[map symbols {mp}]\n%include "kernel/kernel.asm"\n')
        subprocess.run(['nasm','-fbin','-DSTAGE=7',str(src),'-o',str(out)],cwd=tree,check=True)
        kernel=out.read_bytes()
        assert kernel==(tree/'build/kernel.bin').read_bytes()
        assert (tree/'build/myos.img').read_bytes()[2880*512:2880*512+len(kernel)]==kernel
        import re
        return {n:int(a,16) for a,n in re.findall(r'^\s*[0-9A-Fa-f]+\s+([0-9A-Fa-f]+)\s+(\w+)\s*$',mp.read_text(),re.M)}

def rd(vm,sy,n,offset=0,size=4):
    return int.from_bytes(vm.ram(sy[n]+offset,size),'little')
def geom(vm,sy,app):
    return tuple(rd(vm,sy,k,app*4) for k in ('win_x','win_y','win_w','win_h'))
def native(vm,name,out):
    vm.qmp('screendump',filename='native.png',format='png')
    data=(vm.work/'native.png').read_bytes()
    (out/(name+'.png')).write_bytes(data)
    return Image.open(io.BytesIO(data)).convert('RGB')
def screen_edges(im):
    # Entire border strips, not just corner pixels. If a black bar occupied
    # either outer column, that entire column would have zero range and luminance.
    w,h=im.size
    result={}
    for k,box in {'left':(0,0,1,h),'right':(w-1,0,w,h),'top':(0,0,w,1),'bottom':(0,h-1,w,h)}.items():
        px=list(im.crop(box).getdata())
        result[k]={'samples':len(px),'nonblack':sum(max(p)>4 for p in px),'distinct_colors':len(set(px))}
        assert result[k]['nonblack']==len(px),(k,result[k])
    return result

def functional(tree,out):
    sy=symbols(tree);report={}
    with VM(tree/'build/myos.img',memory=48) as vm:
        vm.ready(); vm.key('f3');vm.expect('Terminal');vm.type('echo Preview5');vm.key('ret')
        wait_for_idle(vm)
        base=geom(vm,sy,2); x,y,w,h=base
        vm.click(x+55,y+14);vm.expect('P5 fullscreen');wait_for_idle(vm)
        assert geom(vm,sy,2)==(0,0,640,480)
        full=native(vm,'p5-fullscreen',out)
        vm.click(55,14);vm.expect('P5 geometry restored');wait_for_idle(vm);assert geom(vm,sy,2)==base
        # Maximize, enter/exit exclusive fullscreen, then double-click to return
        # to the original, exactly as if an ordinary user did it.
        vm.click(x+100,y+14); vm.click(x+100,y+14);vm.expect('P5 workspace maximized')
        wait_for_idle(vm);maxgeo=geom(vm,sy,2);assert maxgeo==(1,28,637,371)
        vm.click(56,42);vm.expect('P5 fullscreen');vm.click(55,14);vm.expect('P5 workspace maximized')
        assert geom(vm,sy,2)==maxgeo
        vm.click(200,40);vm.click(200,40);vm.expect('P5 geometry restored')
        assert geom(vm,sy,2)==base
        report['window_geometry']={'normal':base,'workspace':maxgeo,'exclusive':(0,0,640,480),'exact_restore':True}
        vm.move(x+35,y+14);wait_for_idle(vm)
        native(vm,'p5-before-minimize',out)
        count=rd(vm,sy,'p5_frame_count')
        vm.qmp('input-send-event',events=[{'type':'btn','data':{'down':True,'button':'left'}}])
        vm.expect('P5 minimizing');time.sleep(.075)
        frame=native(vm,'p5-mid-minimize',out)
        vm.qmp('input-send-event',events=[{'type':'btn','data':{'down':False,'button':'left'}}])
        wait_for_idle(vm);mini=native(vm,'p5-minimized',out)
        assert ImageChops.difference(frame,mini).getbbox()
        assert rd(vm,sy,'visible',2,1)==0 and rd(vm,sy,'minimized',2,1)==1
        inward=rd(vm,sy,'p5_frame_count')-count
        assert inward>=2
        vm.click(355,428);vm.expect('P5 restoring');wait_for_idle(vm)
        assert rd(vm,sy,'visible',2,1)==1 and geom(vm,sy,2)==base
        outward=rd(vm,sy,'p5_frame_count')-count-inward
        assert outward>=2
        # Interrupt an inward flight using the keyboard: same window is reopened.
        vm.key('f8');vm.expect('P5 minimizing');vm.key('f3');vm.expect('P5 restoring');wait_for_idle(vm)
        assert rd(vm,sy,'visible',2,1)==1 and rd(vm,sy,'p5_anim_id',size=1)==255
        report['minimize']={'inward_scene_frames':inward,'outward_scene_frames':outward,'reversed_midflight':True}
        vm.click(119,430);vm.expect('Activity Monitor');wait_for_idle(vm)
        vm.click(40,430);vm.expect('Settings')
        vm.key('d');vm.expect('Desktop & Dock');vm.key('m');vm.expect('Reduce motion')
        assert inspect_image(vm.disk.read_bytes()).entries['/.myos-desktop.p5']==b'MDK5\x01\x00'
        vm.key('esc');vm.key('f8');wait_for_idle(vm);assert rd(vm,sy,'p5_anim_id',size=1)==255
        report['reduce_motion']='Settings toggle performs immediate minimize, writes 6-byte MDK5 config'
        vm.key('f5'); vm.key('d');vm.expect('Desktop & Dock');vm.key('m');vm.expect('Reduce motion')
        vm.key('a');vm.expect('UI scale changed');vm.key('esc')
        assert inspect_image(vm.disk.read_bytes()).entries['/.myos-desktop.p5']==b'MDK5\x00\x01'
        screen={}
        for w,h in ((1920,1080),(2560,1440),(3440,1440),(3840,2160)):
            bits=32 if w<=2560 else 16
            preview(vm,(w,h,bits));vm.key('ret');vm.expect('Display confirmed');wait_for_idle(vm)
            q=rd(vm,sy,'ui_scale');assert q=={1080:6,1440:7,2160:8}[h]
            vm.key('f3');vm.expect('Terminal');vm.type('echo Привет');vm.key('ret');wait_for_idle(vm)
            im=native(vm,f'p5-{w}x{h}-desktop',out);assert im.size==(w,h)
            x,y,_,_=geom(vm,sy,2)
            im.crop((x*q//4,y*q//4,(x+430)*q//4,(y+155)*q//4)).save(out/f'p5-{w}x{h}-text-1to1.png')
            screen[f'{w}x{h}']={'bpp':bits,'scale_percent':q*25,'edges':screen_edges(im)}
            vm.key('f5');vm.expect('Settings')
        report['native_scanout']=screen
        assert sum(m['valid']!=0 for m in inventory(vm)['modes'])==75
    (out/'fluid-functional.json').write_text(json.dumps(report,indent=2)+'\n')
    print('PASS P5 desktop',report,flush=True)

def bench(tree,out,label,n):
    sy=symbols(tree);r={}
    def q(arr,p):return round(sorted(arr)[math.ceil(len(arr)*p)-1],3)
    with VM(tree/'build/myos.img',memory=48) as vm:
        vm.ready();vm.key('f5');vm.expect('Settings')
        for w,h in ((1920,1080),(2560,1440),(3440,1440),(3840,2160)):
            bits=32 if w<=2560 else 16
            preview(vm,(w,h,bits));vm.key('ret');vm.expect('Display confirmed')
            vm.key('f3');vm.expect('Terminal');wait_for_idle(vm)
            x,y,ww,hh=geom(vm,sy,2)
            vm.move(x+100,y+14);vm.button(True);vm.expect('Window drag');wait_for_idle(vm)
            def tick(dx):
                prev=rd(vm,sy,'p4_present_count');t=time.perf_counter_ns()
                vm.qmp('input-send-event',events=[{'type':'rel','data':{'axis':'x','value':dx}},{'type':'rel','data':{'axis':'y','value':0}}])
                vm.mouse=(vm.mouse[0]+dx,vm.mouse[1])
                while rd(vm,sy,'p4_present_count')==prev:
                    if time.perf_counter_ns()-t>5e9:raise AssertionError('no completed dirty presentation')
                return (time.perf_counter_ns()-t)/1e6
            for i in range(4):tick(48 if i%2==0 else -48)
            samples=[tick(48 if i%2==0 else -48) for i in range(n)]
            f={'n':n,'bpp':bits,'window':[ww,hh],'median_ms':round(statistics.median(samples),3),'p95_ms':q(samples,.95),'p99_ms':q(samples,.99),'max_ms':round(max(samples),3),'over16_67':sum(v>1000/60 for v in samples),'samples_ms':[round(v,3) for v in samples]}
            if 'p5_scene_hits' in sy:
                f['scene_hits_cumulative']=rd(vm,sy,'p5_scene_hits');f['face_hits_cumulative']=rd(vm,sy,'p5_face_hits')
                f['layer_policy_enabled']=bool(rd(vm,sy,'p5_layers_enabled',size=1))
                assert bool(f['scene_hits_cumulative'])==f['layer_policy_enabled']
                assert bool(f['face_hits_cumulative'])==f['layer_policy_enabled']
            r[f'{w}x{h}']=f
            vm.button(False); vm.key('f5');vm.expect('Settings')
            print(label,w,h,f['median_ms'],f['p99_ms'],flush=True)
    (out/(label+'-drag.json')).write_text(json.dumps({'metric':'host QMP relative input submission to observed guest native damage blit completion; physical refresh, vsync and dropped display frames NOT observable','raster_scale':'100%', 'guest':'TCG, 48 MiB, 1 vCPU','modes':r},indent=2)+'\n')

if __name__=='__main__':
    a=argparse.ArgumentParser();a.add_argument('--tree',type=Path,default=ROOT);a.add_argument('--out',type=Path,default=BUILD/'preview5-desktop');a.add_argument('--bench',default='');a.add_argument('--samples',type=int,default=50)
    args=a.parse_args();args.out.mkdir(parents=True,exist_ok=True)
    if args.bench:bench(args.tree,args.out,args.bench,args.samples)
    else:functional(args.tree,args.out)
