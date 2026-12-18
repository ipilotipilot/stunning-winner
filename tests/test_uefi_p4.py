"""Boot native GPT/ESP through pristine OVMF (no CSM), shell + reboot persistence.
Set OVMF_CODE and OVMF_VARS to matching x64 non-SecureBoot 4M firmware files.
All writes target temporary copies, never the supplied firmware/disk template.
"""
import argparse, hashlib, os, shutil, stat, struct, tempfile, uuid, zlib
from pathlib import Path
from vm import VM, BUILD
from uefi_p4 import make

def digest(p):return hashlib.sha256(Path(p).read_bytes()).digest()
def check_layout(src,kernel=None):
    raw=Path(src).read_bytes(); n=len(raw)//512
    def u(fmt,blob,at):return struct.unpack_from('<'+fmt,blob,at)[0]
    assert len(raw)%512==0 and raw[450]==0xee and raw[510:512]==b'\x55\xaa'
    tables=[]
    for here,other in ((1,n-1),(n-1,1)):
        hdr=bytearray(raw[here*512:here*512+92]);assert hdr[:8]==b'EFI PART'
        crc=u('I',hdr,16);hdr[16:20]=bytes(4);assert zlib.crc32(hdr)==crc
        assert u('Q',hdr,24)==here and u('Q',hdr,32)==other
        pos=u('Q',hdr,72)*512;table=raw[pos:pos+u('I',hdr,80)*u('I',hdr,84)]
        assert zlib.crc32(table)==u('I',hdr,88);tables.append(table)
    assert tables[0]==tables[1]
    entry=tables[0][128:256]
    assert uuid.UUID(bytes_le=entry[:16])==uuid.UUID('c12a7328-f81f-11d2-ba4b-00a0c93ec93b')
    start=u('Q',entry,32);end=u('Q',entry,40);esp=raw[start*512:(end+1)*512]
    assert esp[:512]==esp[6*512:7*512] and esp[82:90]==b'FAT32   '
    assert u('H',esp,11)==512 and esp[13]==1 and u('H',esp,17)==u('H',esp,22)==0
    reserved=u('H',esp,14);fats=esp[16];length=u('I',esp,36);data=reserved+fats*length
    clusters=(u('I',esp,32)-data)//esp[13];assert clusters>=65525 and fats==2
    table=esp[reserved*512:(reserved+length)*512]
    assert table==esp[(reserved+length)*512:(reserved+2*length)*512]
    def cluster(i):
        assert 2<=i<clusters+2
        return esp[(data+i-2)*512:(data+i-1)*512]
    def find(i,name):
        page=cluster(i)
        for t in range(0,len(page),32):
            if page[t:t+11]==name:return page[t:t+32]
        raise AssertionError(name)
    cl=lambda e: (u('H',e,20)<<16)|u('H',e,26)
    directory=u('I',esp,44)
    for name in (b'EFI        ',b'BOOT       '):
        e=find(directory,name);assert e[11]&16;directory=cl(e)
    e=find(directory,b'BOOTX64 EFI');assert not (e[11]&16)
    i=cl(e);size=u('I',e,28);seen=set();parts=[]
    while i<0xffffff8:
        assert i not in seen;seen.add(i);parts.append(cluster(i));i=u('I',table,i*4)&0xfffffff
    assert len(parts)==(size+511)//512;exe=b''.join(parts)[:size]
    assert exe[:2]==b'MZ';pe=u('I',exe,60);assert exe[pe:pe+4]==b'PE\0\0'
    assert u('H',exe,pe+4)==0x8664 and u('H',exe,pe+24)==0x20b and u('H',exe,pe+24+68)==10
    if kernel is not None:assert Path(kernel).read_bytes() in exe
    print('PASS protective MBR, both GPT headers/table CRCs, EFI partition GUID, FAT32 cluster count, identical FATs, complete BOOTX64.EFI chain and PE32+ EFI subsystem',flush=True)

def main(image=None, evidence=None):
    template=Path(os.environ['OVMF_VARS']);code=Path(os.environ['OVMF_CODE'])
    for inp in (template,code,*([Path(image)] if image else [])):
        if not stat.S_ISREG(inp.stat().st_mode):raise ValueError('regular files only')
    code_before=digest(code);vars_before=digest(template)
    with tempfile.TemporaryDirectory(dir=BUILD) as td:
        d=Path(td)
        src=Path(image) if image else make(d/'uefi.img')
        check_layout(src,None if image else BUILD/"kernel.bin")
        original=digest(src)
        for i in [0,1]:
            v=d/f'vars{i}.fd';shutil.copyfile(template,v)
            args=['-drive',f'if=pflash,format=raw,readonly=on,file={code.resolve()}','-drive',f'if=pflash,format=raw,file={v.resolve()}']
            with VM(src if not i else d/'persisted.img',memory=128,extra=args) as vm:
                vm.expect('MyOS UEFI: native PE32+',timeout=30)
                vm.expect('boot services exited; handing off')
                vm.expect('Memory and interrupts OK')
                vm.expect('MyFS3 mounted')
                vm.ready()
                if evidence and not i:
                    vm.shot('uefi-desktop',evidence)
                vm.key('f3');vm.command('fsck');vm.expect('MyFS3: OK')
                if i:
                    vm.command('cat /probe4');vm.expect('UEFI-PERSIST4')
                else:
                    vm.command('echo UEFI-PERSIST4 > /probe4')
                    vm.command('cat /probe4');vm.expect('UEFI-PERSIST4')
                if evidence:
                    evidence.mkdir(exist_ok=True,parents=True)
                    (evidence/f'boot{i+1}.log').write_text(vm.output())
                vm.command('halt');vm.expect('MyOS halted')
                if not i:shutil.copyfile(vm.disk,d/'persisted.img')
        assert digest(src)==original and digest(template)==vars_before and digest(code)==code_before
        print('PASS OVMF cold boot twice from GPT/ESP; native PE32+, ExitBootServices, actual kernel, IRQ/PMM, MyFS3, desktop, Terminal, fsck, write/read persistent marker across power cycles; templates byte-identical.',flush=True)
if __name__=='__main__':
    a=argparse.ArgumentParser();a.add_argument('--image',type=Path);a.add_argument('--evidence',type=Path)
    opt=a.parse_args();main(opt.image,opt.evidence)
