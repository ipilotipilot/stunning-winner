"""Host-side fixture checks for metadata only; no embedded code is executed."""
from pathlib import Path
import hashlib
import io
import json
import struct
import subprocess
import sys
import tempfile
import zipfile
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools'))
from inspect_format import sniff, inspect
from assembly_studio import assemble, disassemble
from mypkg import pack, verified
from userdisk import create, DATA


def zipbytes(names):
    f=io.BytesIO()
    with zipfile.ZipFile(f,'w') as z:
        for name in names:z.writestr(name,b'x')
    return f.getvalue()


def ar(entries):
    b=b'!<arch>\n'
    for k,data in entries:
        header=(f'{k+"/":<16}{0:<12}{0:<6}{0:<6}{"100644":<8}{len(data):<10}`\n').encode()
        b+=header+data+(b'\n' if len(data)&1 else b'')
    return b


def check():
    count=0
    def expect(data,name):
        nonlocal count
        assert sniff(data)[0]==name,(sniff(data),name)
        count+=1
    expect(zipbytes(['AndroidManifest.xml']),'APK layout')
    expect(zipbytes(['toc.pb','sets/base.apk']),'APKS layout')
    expect(zipbytes(['manifest.json','base.apk']),'XAPK layout')
    expect(zipbytes(['Payload/Demo.app/Info.plist']),'IPA layout')
    expect(zipbytes(['AppxManifest.xml','[Content_Types].xml']),'MSIX/APPX layout')
    expect(zipbytes(['plain.txt']),'ZIP')
    expect(b'PK\x03\x04'+'no directory'.encode(),'ZIP signature')
    expect(ar([('debian-binary',b'2.0\n'),('control.tar.xz',b'x'),('data.tar.xz',b'y')]),'DEB')
    expect(ar([('debian-binary',b'1'),('data.tar.xz',b'y')]),'ar')
    expect(b'koly'+bytes(508),'UDIF/DMG')
    expect(b'xar!'+bytes(24),'XAR (PKG candidate)')
    cfb=bytearray(512);cfb[:8]=bytes.fromhex('d0cf11e0a1b11ae1');cfb[28:30]=b'\xfe\xff'
    expect(cfb,'CFB (MSI candidate)')
    rpm=bytearray(112);rpm[:4]=bytes.fromhex('edabeedb');rpm[96:99]=bytes.fromhex('8eade8')
    expect(rpm,'RPM')
    expect(b'\x7fELF\x02\x01\x01'+bytes(57),'ELF64')
    header=bytearray(b'\x7fELF\x02\x01\x01'+bytes(57));header[16:18]=b'\x03\0'
    expect(header,'ELF64 ET_DYN')
    for n in (1,2):
        header[8:11]=b'AI'+bytes([n]);expect(header,f'AppImage type {n} candidate')
    header[8:11]=b'AI\x03';expect(header,'ELF64 ET_DYN')
    expect(b'AI\x02 without ELF','unknown')
    expect(b'\x7fELF','unknown')
    expect(b'\xcf\xfa\xed\xfe'+bytes(28),'Mach-O')
    expect(b'\xca\xfe\xba\xbe'+bytes(16),'unknown')
    pe=bytearray(512);pe[:2]=b'MZ';struct.pack_into('<I',pe,60,64);pe[64:68]=b'PE\0\0'
    struct.pack_into('<HHIIIHH',pe,68,0x8664,1,0,0,0,112,0x22);pe[88:90]=b'\x0b\x02'
    expect(pe,'PE image');struct.pack_into('<H',pe,86,0x2022);expect(pe,'PE DLL')
    struct.pack_into('<I',pe,60,0xffffffff);expect(pe,'DOS MZ')
    with tempfile.TemporaryDirectory() as temp:
        t=Path(temp);app=t/'Test.app';(app/'Contents').mkdir(parents=True)
        (app/'Contents'/'Info.plist').touch()
        assert inspect(app)['format']=='APP bundle layout'
        fake=t/'wrong.apk';fake.write_text('plain text')
        assert inspect(fake)==dict(format='unknown',evidence='no supported structural marker',
                                   extracted=False,installed=False,executed=False)
        # Compare actual machine bytes independently against NASM for the entire supported subset.
        src='nop\nret\nhlt\n'+''.join(
            f'push {r}\npop {r}\nmov {r}, 0x1122334455667788\nadd {r}, 1\nsub {r}, -128\ncmp {r}, 127\n'
            for r in 'rax rcx rdx rbx rsp rbp rsi rdi'.split())
        a=t/'src.asm';a.write_text('BITS 64\n'+src);binary=t/'nasm.bin'
        subprocess.run(['nasm','-f','bin','-o',str(binary),str(a)],check=True)
        ours=assemble(src);assert binary.read_bytes()==ours
        assert assemble(disassemble(ours))==ours
        for data in (b'\x48',b'\x48\xb8',b'\xff'):
            try:disassemble(data)
            except ValueError:pass
            else:raise AssertionError('unsupported instruction accepted')
        srcp=t/'input.asm';srcp.write_text(src)
        for args in [('asm',str(srcp),str(t/'cli.bin')),('disasm',str(t/'cli.bin'),str(t/'out.asm'))]:
            subprocess.run([sys.executable,str(ROOT/'tools/assembly_studio.py'),*args],check=True)
        assert assemble((t/'out.asm').read_text())==ours
        # Run the actual package CLI and recover staged payload through independent byte offsets.
        plain=t/'payload.txt';plain.write_bytes(b'Hello data bundle!')
        tool=[sys.executable,str(ROOT/'tools/mypkg.py')]
        p=t/'demo.mypkg';disk=t/'staged.img'
        subprocess.run(tool+['pack',str(p),'DEMO.TXT='+str(plain)],check=True)
        subprocess.run(tool+['verify',str(p)],check=True)
        subprocess.run(tool+['stage',str(p),str(disk)],check=True)
        with disk.open('rb') as f:
            f.seek(DATA*512); entry=f.read(32)
            assert entry[:11]==b'DEMO    TXT';cluster=struct.unpack_from('<H',entry,26)[0]
            f.seek((DATA+cluster-2)*512);assert f.read(18)==b'Hello data bundle!'
        record=json.loads(p.read_bytes());record['files'][0]['sha256']='0'*64;p.write_text(json.dumps(record))
        try:verified(p)
        except ValueError:pass
        else:raise AssertionError('tampered package accepted')
        for k in ('../A','a/b','C:FILE'):
            try:pack(t/'bad',{k:b'x'})
            except ValueError:pass
            else:raise AssertionError('unsafe package name accepted')
    print(f'PASS {count} binary/container cases, APP directory, misleading filename, explicit no-execute state')
    print('PASS 51 assembler instructions compared byte-for-byte with NASM; exact disassembly round trip; invalid bytes rejected')
    print('PASS actual bundle pack/verify/stage CLI; raw staged bytes; checksum and path rejection')

if __name__=='__main__':check()
