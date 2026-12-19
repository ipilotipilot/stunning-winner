"""Preview 5: real libntfs-3g directories; QEMU reads a backward data extent.

Only new temporary regular-file disk images. No FUSE, mount syscall, loop
device or privileges. Requires NASM, QEMU, ntfs-3g with its shared library.
Run after tools/build.py: PYTHONPATH=tests:tools python tests/test_storage_p5.py
"""
from ctypes import CDLL, c_void_p, c_char_p, c_ulong, c_int, c_uint, c_uint64, c_uint32, c_uint8
from ctypes.util import find_library
from pathlib import Path
import hashlib, os, shutil, stat, tempfile
from vm import BUILD
from test_ntfs_p4 import attrs, lcn, u
from test_storage_p3 import guest, patch
from volumes_p3 import partition, run, sized


def fixture(d):
    # All operations below are on this freshly created regular image only.
    disk = d/'clean.img'
    sized(disk, 8 << 20)
    run('mkntfs','-F','-Q','-s',512,'-c',4096,'-L','MYOS_NT5',disk)
    lib = CDLL(find_library('ntfs-3g') or 'libntfs-3g.so.89', use_errno=True)
    def fn(name, ret, *args):
        f = getattr(lib, name)
        f.restype, f.argtypes = ret, args
        return f
    op = fn('ntfs_mount',c_void_p,c_char_p,c_ulong)
    um = fn('ntfs_umount',c_int,c_void_p,c_int)
    inode = fn('ntfs_inode_open',c_void_p,c_void_p,c_uint64)
    close = fn('ntfs_inode_close',c_int,c_void_p)
    create = fn('ntfs_create',c_void_p,c_void_p,c_uint32,c_void_p,c_uint8,c_uint)
    volume = op(os.fsencode(disk), 0x08000000)  # library session, exclusive, no recovery
    assert volume
    root = inode(volume,5)
    assert root
    docs = create(root,0,'Docs'.encode('utf-16le'),4,stat.S_IFDIR)
    assert docs
    notes = create(docs,0,'Notes'.encode('utf-16le'),5,stat.S_IFDIR)
    assert notes
    for node in (notes,docs,root):
        assert close(node) == 0
    assert um(volume,0) == 0
    def block(tag):
        # Exact 4 KiB; all branches stay below the console wrap width.
        def line(t): return t.encode().ljust(31,b'.')+b'\n'
        return b''.join(line(f'extent-{tag}:{i:03d}') for i in range(127))+line('END '+tag+'!')
    data=block('A')+block('B')+b'FINAL-BACKWARD-RUN\n'
    path='/Docs/Notes/data.txt'
    src=d/'input'; src.write_bytes(data)
    run('ntfscp',disk,src,path)
    assert run('ntfscat',disk,path)==data
    src.write_bytes(b'native nested resident text\n')
    run('ntfscp',disk,src,'/Docs/tiny.txt')
    ino=int(next(line.split()[0] for line in run('ntfsls','-i','-p','/Docs/Notes',disk).splitlines() if line.endswith(b' data.txt')))
    pino=int(next(line.split()[0] for line in run('ntfsls','-i','-p','/Docs',disk).splitlines() if line.endswith(b' Notes')))
    # Exchange ownership only within this file's three already allocated
    # clusters. No cluster bitmap/FAT changes or writes to other owners.
    image=bytearray(disk.read_bytes());a=next(v for t,v in attrs(disk,ino) if t==128)
    pos=a+u('H',image,a+32)
    assert image[pos]&15==1 and image[pos+1]==3
    base=lcn(image,a);assert 0<base<32765
    old=image[base*4096:(base+3)*4096];assert old[:len(data)]==data
    image[base*4096:(base+3)*4096]=old[4096:]+old[:4096]
    pairs=bytes((0x21,1))+(base+2).to_bytes(2,'little',signed=True)+bytes((0x11,2,0xfe,0))
    assert pos+len(pairs)<=a+u('I',image,a+4)
    image[pos:pos+len(pairs)]=pairs
    dest=d/'fragmented.img';dest.write_bytes(image)
    assert run('ntfscat',dest,path)==data
    return dest,data,pos,ino,pino


def main():
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        d=Path(folder)
        if original:=os.environ.get('MYOS_FIXTURES'):
            import json
            from fixture_oracle import verified
            disk=verified(original,'nt5.img')
            data=verified(original,'nt5.bin').read_bytes()
            pos,ino,pino=json.loads(verified(original,'nt5.json').read_text())
        else:
            disk,data,pos,ino,pino=fixture(d)
        cmd='cat user:/Docs/Notes/data.txt'
        b=disk.read_bytes()
        checks=[('ls user:/',['Docs/']),('ls user:/Docs',['Notes/','tiny.txt']),
                ('ls user:/Docs/Notes',['data.txt']),
                ('cat user:/Docs/tiny.txt',['native nested resident text']),
                ('stat user:/Docs/Notes/data.txt',['bytes='+str(len(data))]),
                (cmd,[data.decode().replace('\n','\r\n')]),
                ('cat user:/Docs//Notes/data.txt',['NTFS: unavailable']),
                ('cat user:/Docs/../Notes/data.txt',['NTFS: unavailable']),
                ('cat user:/Docs/tiny.txt/not-a-dir',['NTFS: unavailable']),
                ('ls user:/Docs/tiny.txt',['NTFS: unavailable']),
                ('fsck',['MyFS3: OK'])]
        guest(disk,checks)
        print('PASS nested directories + resident file + nonresident backward two-run stream, all 8211 payload bytes vs oracle (console CRLF), EOF, bounded paths and SHA-256 unchanged',flush=True)
        for layout in ('gpt','mbr'):
            dest=d/(layout+'.img');partition(disk,dest,layout)
            guest(dest,[(cmd,['END A!','END B!','FINAL-BACKWARD-RUN'])])
            print('PASS '+layout+' nested fragmented reads; unchanged image',flush=True)
        fn=next(v for t,v in attrs(disk,ino) if t==0x30)
        parent_fn=next(v for t,v in attrs(disk,pino) if t==0x30)
        changes=[('overlap',pos+6,b'\0'),('sparse',pos+4,b'\1'),
                 ('zero length',pos+5,b'\0'),('missing end',pos+7,b'\x11'),
                 ('file name/parent mismatch',fn+u('H',b,fn+20),b'\x05'),
                 ('directory parent sequence',parent_fn+u('H',b,parent_fn+20)+6,b'\xad\xde')]
        for title,where,patchbytes in changes:
            dest=d/(title.replace('/','-')+'.img')
            shutil.copyfile(disk,dest);patch(dest,where,patchbytes)
            guest(dest,[(cmd,['NTFS: unavailable']),('fsck',['MyFS3: OK'])])
            print('PASS refused '+title+' before exposing file; guest MyFS3 OK; image unchanged',flush=True)
if __name__=='__main__': main()
