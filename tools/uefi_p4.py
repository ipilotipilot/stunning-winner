"""Build a NEW regular UEFI GPT disk; never opens devices or overwrites a file.
Run after tools/build.py. Requires NASM and GNU ld with i386pep emulation.
Includes exactly the kernel.bin used by the BIOS image; no UEFI shell required.
"""
import argparse, os, stat, struct, subprocess as sp, tempfile, uuid, zlib
from pathlib import Path
from build import ROOT, BUILD
from volumes_p3 import sized
from myfs import inspect_image

def make(path, *, source=BUILD):
    source=Path(source);path=Path(path)
    if path.exists() or path.is_symlink(): raise FileExistsError(path)
    for name in ('myos.img','kernel.bin'):
        if not stat.S_ISREG((source/name).lstat().st_mode): raise ValueError('regular build files required')
    image=(source/'myos.img').read_bytes(); kernel=(source/'kernel.bin').read_bytes()
    if len(image)!=2097152 or not (0<len(kernel)<=262144) or image[2880*512:2880*512+len(kernel)]!=kernel:
        raise ValueError('kernel and BIOS source image do not match')
    inspect_image(image)
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        tmp=Path(tmp);obj=tmp/'efi.obj';pe=tmp/'BOOTX64.EFI'
        sp.run(['nasm','-f','win64','-DEFI_KERNEL="'+str((source/'kernel.bin').resolve())+'"','boot/uefi_p4.asm','-o',obj],check=True,cwd=ROOT)
        sp.run(['ld','-mi386pep','--subsystem','10','--image-base','0x400000','--dynamicbase','--no-insert-timestamp','-e','efi_main','-o',pe,obj],check=True)
        exe=pe.read_bytes()
        # FAT32's classification is by count of *data* clusters (>=65525),
        # not by its on-disk label. Sparse zeroes keep the archive small.
        esp=4096; reserved=32; nf=2; nclus=65536
        fat=((nclus+2)*4+511)//512
        data=reserved+nf*fat; esp_len=data+nclus; n=esp+esp_len+33
        out=tmp/'build.img';sized(out,n*512)
        with out.open('r+b') as f:
            def at(lba,bytes_):f.seek(lba*512);f.write(bytes_)
            # This copy preserves both original MyFS3 table generations / file data.
            at(0,image)
            m=bytearray(512);m[:4]=b'\xfa\xf4\xeb\xfd';m[5:11]=image[5:11];m[446+4]=0xee;struct.pack_into('<II',m,454,1,n-1);m[510:]=b'\x55\xaa';at(0,m)
            guid=lambda s:uuid.UUID(s).bytes_le
            parts=bytearray(128*128);dg=guid('09d15b3f-2c2e-4728-a890-2319966cb05c')
            for i,(typ,uid,first,last,name) in enumerate((
              ('37906ba5-d70e-4e9e-b726-816c3b9a4405','d0769a07-ab2f-4ac4-a894-2443fef3afe0',34,esp-1,'MyOS MyFS3'),
              ('c12a7328-f81f-11d2-ba4b-00a0c93ec93b','50c2039c-9ef0-4b54-a32e-7dc69ec0c255',esp,esp+esp_len-1,'EFI System'))):
                off=i*128;parts[off:off+16]=guid(typ);parts[off+16:off+32]=guid(uid)
                struct.pack_into('<QQ',parts,off+32,first,last)
                name=name.encode('utf-16le');parts[off+56:off+56+len(name)]=name
            for here,other,arr in ((1,n-1,2),(n-1,1,n-33)):
                hdr=bytearray(512);struct.pack_into('<8sIIIIQQQQ16sQIII',hdr,0,b'EFI PART',0x10000,92,0,0,here,other,34,n-34,dg,arr,128,128,zlib.crc32(parts))
                struct.pack_into('<I',hdr,16,zlib.crc32(hdr[:92]));at(here,hdr);at(arr,parts)
            boot=bytearray(512);boot[:11]=b'\xEB\x58\x90MyOSUEFI'
            struct.pack_into('<HBHBHHBHHHII',boot,11,512,1,reserved,nf,0,0,0xf8,0,63,16,esp,esp_len)
            struct.pack_into('<IHHIHH',boot,36,fat,0,0,2,1,6)
            struct.pack_into('<BBBI',boot,64,0x80,0,0x29,0x4d594f34)
            boot[71:82]=b'MYOS ESP   ';boot[82:90]=b'FAT32   ';boot[510:]=b'\x55\xaa'
            at(esp,boot);at(esp+6,boot)
            def entry(name,cluster,length=0,directory=True):
                v=bytearray(32);v[:11]=name;v[11]=0x10 if directory else 0x20;struct.pack_into('<H',v,24,0x21);struct.pack_into('<HI',v,26,cluster,length);return v
            table=bytearray(fat*512)
            count=(len(exe)+511)//512;first=5;last=first+count-1
            if last>=nclus+2:raise ValueError('EFI binary exceeds ESP')
            for i in range(0,last+1):
                val=(0x0ffffff8 if i==0 else 0x0fffffff if i in (1,2,3,4,last) else i+1)
                struct.pack_into('<I',table,i*4,val)
            info=bytearray(512);struct.pack_into('<I',info,0,0x41615252)
            struct.pack_into('<III',info,484,0x61417272,nclus-(3+count),last+1)
            struct.pack_into('<I',info,508,0xaa550000);at(esp+1,info);at(esp+7,info)
            at(esp+reserved,table);at(esp+reserved+fat,table)
            label=bytearray(32);label[:11]=b'MYOS ESP   ';label[11]=8
            at(esp+data,label+entry(b'EFI        ',3))
            at(esp+data+1,entry(b'.          ',3)+entry(b'..         ',0)+entry(b'BOOT       ',4))
            at(esp+data+2,entry(b'.          ',4)+entry(b'..         ',3)+entry(b'BOOTX64 EFI',first,len(exe),False))
            at(esp+data+3,exe)
        # no replacement even if another writer races this build
        os.link(out,path)
    return path

if __name__=='__main__':
    a=argparse.ArgumentParser();a.add_argument('output',type=Path);a.add_argument('--source',type=Path,default=BUILD)
    opts=a.parse_args();print(make(opts.output,source=opts.source))
