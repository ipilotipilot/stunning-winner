"""Guest acceptance on read-only images made by unmodified NTFS-3G utilities.
Usage: PYTHONPATH=tests:tools python tests/test_ntfs_p4.py. Requires mkntfs, ntfscp,
ntfscat, QEMU and a built MyOS image. Only temporary regular files are created.
"""
from pathlib import Path
from struct import unpack_from
import hashlib, shutil, tempfile, os
from vm import BUILD
from test_storage_p3 import guest, patch
from volumes_p3 import partition, run, sized

def u(fmt,data,at):
    return unpack_from('<'+fmt,data,at)[0]
def attrs(image,ino):
    b=image.read_bytes()
    base=u('Q',b,48)*4096+ino*1024
    at=base+u('H',b,base+20)
    while (t:=u('I',b,at)) != 0xffffffff:
        yield t,at
        at+=u('I',b,at+4)
def lcn(b,a):
    r=a+u('H',b,a+32)
    return int.from_bytes(b[r+1+(b[r]&15):r+1+(b[r]&15)+(b[r]>>4)],'little')
def fixture(d):
    f=d/'nt.img'
    sized(f,8*1024**2)
    big=b'NTFS multi-cluster start\n'+b'0123456789\n'*900+b'NTFS multi-cluster finish\n'
    run('mkntfs','-F','-Q','-s',512,'-c',4096,'-L','MYOS_NT4',f)
    files={'README.txt':b'NTFS resident actual payload\n','LARGE.txt':big,'EMPTY':b'','PROBE':b'\x7fELF'+b'\0'*12}
    for name,data in files.items():
        src=d/name;src.write_bytes(data)
        run('ntfscp',f,src,'/'+name)
        assert run('ntfscat',f,'/'+name)==data
    return f,big

def main():
    with tempfile.TemporaryDirectory(dir=BUILD) as tmp:
        d=Path(tmp)
        if folder:=os.environ.get('MYOS_FIXTURES'):
            from fixture_oracle import verified
            f=verified(folder,'nt4.img')
            big=verified(folder,'nt4.bin').read_bytes()
        else:
            f,big=fixture(d)
        guest(f,[('blkid',['TYPE=NTFS access=read-only']),('ls user:/',['EMPTY','LARGE.txt','PROBE','README.txt']),
                 ('stat user:/LARGE.txt',['bytes='+str(len(big))]),('cat user:/README.txt',['NTFS resident actual payload']),
                 ('cat user:/EMPTY user:/LARGE.txt',['NTFS multi-cluster start','NTFS multi-cluster finish']),
                 ('file user:/PROBE',['ELF signature (not executed).']),
                 ('file user:/LARGE.txt',['Data (unrecognized header).']),
                 ('cat user:/missing',['NTFS: unavailable']),('cat user:/../README.txt',['NTFS: unavailable']),
                 ('fsck',['MyFS3: OK'])])
        print('PASS NTFS-3G oracle matches; native resident/empty + nonresident multi-cluster, stat/list, signatures, missing/nested refusal; byte-identical disk',flush=True)
        for layout in ('gpt','mbr'):
            dest=d/(layout+'.img');partition(f,dest,layout)
            guest(dest,[('cat user:/README.txt',['NTFS resident actual payload'])])
            print('PASS '+layout+' partition-relative NTFS bytes, unchanged SHA-256',flush=True)
        b=f.read_bytes();m=u('Q',b,48)*4096
        _,v=next(x for x in attrs(f,3) if x[0]==0x70)
        _,idx=next(x for x in attrs(f,5) if x[0]==0xa0)
        _,dat=next(x for x in attrs(f,65) if x[0]==0x80)
        for name,pos,value,cmd,needle in [
            ('dirty',v+u('H',b,v+20)+10,b'\1','blkid','boot-sector-probe-only'),
            ('mft-usa',m+510,b'\0\0','blkid','boot-sector-probe-only'),
            ('idx-usa',lcn(b,idx)*4096+510,b'\0\0','ls user:/','file access not enabled'),
            ('file-usa',m+65*1024+1022,b'\0\0','cat user:/LARGE.txt','NTFS: unavailable'),
            ('file-run-outside',dat+u('H',b,dat+32)+1+(b[dat+u('H',b,dat+32)]&15),b'\xff\x7f','cat user:/LARGE.txt','NTFS: unavailable'),
        ]:
            dest=d/(name+'.img'); shutil.copyfile(f,dest);patch(dest,pos,value)
            guest(dest,[(cmd,[needle]),('fsck',['MyFS3: OK'])]);print('PASS refused '+name+'; system FS OK, unchanged disk',flush=True)
if __name__=='__main__': main()
