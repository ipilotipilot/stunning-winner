"""Verify the shipped guest, not a rescaled host window or an SVG mockup."""
import hashlib
import json
import re
from vm import VM, ROOT, BUILD
from test_display import COLORS, inventory, compare, wait_for_idle


def cut(frame, pitch, x, y, w, h):
    return [frame[j*pitch+x:j*pitch+x+w] for j in range(y,y+h)]


def inside(points, x, y):
    """Integer ray crossing independently in physical quarter-pixel units."""
    odd = False
    for (a,b),(c,d) in zip(points,points[1:]+points[:1]):
        if d < b:
            a,b,c,d = c,d,a,b
        if b <= y < d and (x-a)*(d-b) < (y-b)*(c-a):
            odd = not odd
    return odd


def check_outline(rows, points, factor, fg, bg, *, require_edge=True):
    scaled = [(a*factor,b*factor) for a,b in points]
    edges = 0
    for j,row in enumerate(rows):
        for i,col in enumerate(row):
            n = sum(inside(scaled,4*i+u,4*j+v) for u in (1,3) for v in (1,3))
            target = tuple((n*a+(4-n)*b+2)//4 for a,b in zip(COLORS[fg],COLORS[bg]))
            assert COLORS[col] == target, (i,j,n,col,COLORS[col],target)
            edges += 0 < n < 4
    if require_edge:
        assert edges > 0
    return edges


def glyph(code):
    text = (ROOT / 'graphics/harbor.asm').read_text(encoding="ascii")
    nums = list(map(int,re.search(r'^harbor_%d: db ([\d,]+)'%code,text,re.M)[1].split(',')))
    return list(zip(nums[3::2],nums[4::2]))


def native_check(vm, scale):
    shadow = vm.frame(0,3440*1440)
    # First M in top-left MyOS label: 8x12 box and independently rasterized
    # glyph outline. For scale 2 output must NOT be a doubled 1x bitmap.
    rows = cut(shadow,3440,36*scale,7*scale,8*scale,12*scale)
    glyph_edges=check_outline(rows,glyph(ord('M')),scale,1,8)
    # Small interior cut of the aqua terminal chevron at the bottom Dock.
    # Its backdrop is uniformly dark there; the baseline is farther right.
    x=((3440//scale-640)//2+28+4*78)*scale
    y=(1440//scale-480+410)*scale
    area=cut(shadow,3440,x+6*scale,y+7*scale,13*scale,21*scale)
    path=[(7,10),(9,8),(19,17),(9,26),(7,24),(15,17)]
    edges=check_outline(area,[(a-6,b-7) for a,b in path],4*scale,17,10)
    return rows,(glyph_edges,edges)


def run():
    report={}
    with VM(memory=8) as vm:
        vm.ready()
        inv=inventory(vm)
        valid=[m for m in inv['modes'] if m['valid']]
        wide=next(m for m in valid if (m['width'],m['height'],m['bits'])==(3440,1440,16))
        bar=next(r for d in vm.qmp('query-pci')[0]['devices']
                 if d['class_info']['class']==768 for r in d['regions'] if r['bar']==0)
        assert wide['pitch']==6880 and wide['framebuffer']==bar['address']
        # The new mode is last on QEMU Standard VGA. Enter it exactly as
        # through Settings; don't poke mode indices or state in guest RAM.
        assert valid[-1]==wide
        vm.key('f5'); vm.expect('Settings')
        vm.key('end')
        end=wide['pitch']*wide['height']
        guard=vm.ram(bar['address']+end,1024)
        vm.key('ret'); vm.expect('Display test'); vm.expect('3440x1440  16 bpp')
        vm.key('ret'); vm.expect('Display confirmed')
        vm.mouse=(1720,720)
        wait_for_idle(vm)
        compare(vm,wide,bar['address'],guard)  # all RGB565 bytes + host PPM size
        vm.shot('desktop-wide-v05')
        before,edge1=native_check(vm,1)
        for _ in range(4):
            vm.key('f11'); vm.expect('UI scale changed')
        wait_for_idle(vm)
        after,edge2=native_check(vm,2)
        assert any(after[j*2][i*2:i*2+2]!=bytes([v,v])
                   for j,row in enumerate(before) for i,v in enumerate(row))
        compare(vm,wide,bar['address'],guard,scale=8)
        vm.shot('desktop-wide-v05-2x')
        vm.key('f12'); vm.expect('Display restored'); vm.expect('640x480  8 bpp')
        report=dict(image_sha256=hashlib.sha256(vm.disk.read_bytes()).hexdigest(),
                    qemu_version=vm.qmp('query-version')['qemu'],guest_mib=8,
                    valid_modes=len(valid),raster=[3440,1440],bpp=16,pitch=6880,
                    checked_frame_bytes_per_scale=end,guard_bytes=1024,
                    coverage_pixels={'1x_glyph_icon':edge1,'2x_glyph_icon':edge2})
    with VM(memory=4) as vm:
        vm.ready();vm.key('f5');vm.expect('Settings');vm.key('end');vm.key('ret')
        vm.expect('Display reverted');vm.expect('640x480  8 bpp')
    report['low_ram_reverts_to_safe']=True
    (BUILD/'display-v05.json').write_text(json.dumps(report,indent=2)+'\n')
    print('PASS 3440x1440x16 at 8 MiB; 2x9,907,200 VRAM bytes; guard; QEMU screen dimensions; '
          'glyph and icon antialias coverage at 1x/2x; F12 reset; allocation rollback at 4 MiB.')


if __name__=='__main__':
    run()
