"""Read-only format probes. A match means structural evidence, never runtime support."""
from __future__ import annotations
import argparse
import io
import json
from pathlib import Path
import re
import struct
import zipfile

MAX_BYTES = 16 * 1024 * 1024
MACH = {b'\xfe\xed\xfa\xce', b'\xce\xfa\xed\xfe', b'\xfe\xed\xfa\xcf', b'\xcf\xfa\xed\xfe'}
ZIP = (b'PK\x03\x04', b'PK\x05\x06')
CFB = bytes.fromhex('d0cf11e0a1b11ae1')
RPM = bytes.fromhex('edabeedb')


def executable(b):
    if b.startswith(b'\x7fELF') and len(b) >= 16:
        cls, order = b[4:6]
        if cls in (1, 2) and order in (1, 2) and b[6] == 1 and len(b) >= (52 if cls == 1 else 64):
            elf = f'ELF{32 if cls==1 else 64}'
            typ = int.from_bytes(b[16:18], 'little' if order==1 else 'big')
            if typ in (2, 3) and b[8:11] in (b'AI\x01', b'AI\x02'):
                return (f'AppImage type {b[10]} candidate',
                        f'{elf} and AppImage identification marker; payload not verified')
            if typ == 3:
                return elf + ' ET_DYN', 'Shared-object header; may be a library or PIE executable'
            return elf, 'ELF identification and minimum header'
    if b.startswith(b'MZ') and len(b) >= 64:
        offset = int.from_bytes(b[60:64], 'little')
        if 64 <= offset <= len(b)-24 and b[offset:offset+4] == b'PE\0\0':
            machine, n, _, _, _, opt, flags = struct.unpack_from('<HHIIIHH',b,offset+4)
            end = offset+24+opt+40*n
            if (machine and n and opt>=2 and end<=len(b)
                    and b[offset+24:offset+26] in (b'\x0b\x01', b'\x0b\x02')):
                return ('PE DLL' if flags & 0x2000 else 'PE image'), 'COFF/PE headers and section table bounds'
        return 'DOS MZ', 'MZ header; not a verified PE executable'
    if b[:4] in MACH and len(b)>= (32 if b[:4] in {b'\xfe\xed\xfa\xcf',b'\xcf\xfa\xed\xfe'} else 28):
        return 'Mach-O', 'thin Mach-O magic and minimum header'
    if b[:4] in (b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca') and len(b)>=8:
        endian = '>' if b[0]==0xca else '<'
        n, = struct.unpack_from(endian+'I',b,4)
        if 0<n<=32 and 8+20*n<=len(b):
            for i in range(n):
                _,_,off,sz,_=struct.unpack_from(endian+'IIIII',b,8+i*20)
                if off<8+n*20 or not sz or off+sz>len(b) or b[off:off+4] not in MACH:
                    break
            else:
                return 'Mach-O universal', 'bounded architecture table and embedded Mach-O signatures'


def archives(b):
    if b.startswith(b'!<arch>\n'):
        names,off=[],8
        while off<len(b) and len(names)<256:
            if off+60>len(b) or b[off+58:off+60]!=b'`\n': break
            name=b[off:off+16].rstrip(b' /')
            length=b[off+48:off+58].strip()
            if not length.isdigit(): break
            start=off+60; end=start+int(length)
            if end>len(b):break
            names.append((name, b[start:end] if end-start<=4 else b''))
            off=end+(int(length)&1)
        if (off==len(b) and names and names[0]==(b'debian-binary',b'2.0\n')
                and any(k.startswith(b'control.tar') for k,_ in names)
                and any(k.startswith(b'data.tar') for k,_ in names)):
            return 'DEB', 'ar layout with Debian version and control/data members'
        return 'ar', 'ar container; not a verified DEB layout'
    if b.startswith(RPM) and len(b)>=112 and b[96:99]==b'\x8e\xad\xe8':
        return 'RPM', 'RPM lead and signature-header marker'
    if len(b)>=512 and b[-512:-508]==b'koly':
        return 'UDIF/DMG', 'UDIF trailer; filesystem not mounted'
    if b.startswith(b'xar!') and len(b)>=28:
        return 'XAR (PKG candidate)', 'XAR container; member metadata not parsed'
    if b.startswith(CFB) and len(b)>=512 and b[28:30]==b'\xfe\xff':
        return 'CFB (MSI candidate)', 'OLE Compound File; not enough to establish Windows Installer type'
    if not b.startswith(ZIP): return
    # Inspect central-directory names only, never extract/decompress ZIP input.
    # Bound central directory entries PRIOR to constructing ZipInfo objects.
    eocd=b.rfind(b'PK\x05\x06',max(0,len(b)-65557))
    if eocd<0 or eocd+22>len(b): return 'ZIP signature', 'no complete ZIP EOCD'
    disk,cddisk,on_disk,total,cdsize,cdoff,comment=struct.unpack_from('<HHHHIIH',b,eocd+4)
    if (disk or cddisk or on_disk!=total or total>1024 or cdsize>1024*1024
            or cdoff+cdsize!=eocd or eocd+22+comment!=len(b)):
        return 'ZIP signature', 'unsupported directory geometry or limits'
    pos=cdoff
    for _ in range(total):
        if pos+46>eocd or b[pos:pos+4]!=b'PK\x01\x02':
            return 'ZIP signature','invalid central directory'
        fn,extra,cm=struct.unpack_from('<HHH',b,pos+28);pos+=46+fn+extra+cm
    if pos!=eocd: return 'ZIP signature','invalid central directory bounds'
    try:
        with zipfile.ZipFile(io.BytesIO(b)) as z:
            names=set(z.namelist())
    except (ValueError,UnicodeError,zipfile.BadZipFile):
        return 'ZIP signature','unreadable directory'
    if any(re.fullmatch(r'Payload/[^/]+\.app/Info\.plist',n) for n in names):
        return 'IPA layout','Payload/*.app/Info.plist'
    if 'toc.pb' in names and any(n.endswith('.apk') for n in names):
        return 'APKS layout','toc.pb and APK member'
    if 'manifest.json' in names and any(n.endswith('.apk') for n in names):
        return 'XAPK layout','manifest.json and APK member'
    if {'AppxManifest.xml','[Content_Types].xml'}<=names:
        return 'MSIX/APPX layout','Windows package manifest and content types'
    if 'AndroidManifest.xml' in names:
        return 'APK layout','AndroidManifest.xml in ZIP; no signature verification'
    return 'ZIP','bounded central directory'


PROBES = (executable, archives)


def sniff(data):
    if len(data)>MAX_BYTES: raise ValueError('16 MiB probe limit exceeded')
    data=bytes(data)
    for probe in PROBES:
        result=probe(data)
        if result:return result
    return 'unknown','no supported structural marker'


def inspect(path):
    path=Path(path)
    if path.is_dir():
        fmt, ev = (('APP bundle layout','Contents/Info.plist exists') if path.suffix.lower()=='.app'
                   and (path/'Contents'/'Info.plist').is_file() else ('directory','not a recognized bundle'))
    else:
        with path.open('rb') as f:data=f.read(MAX_BYTES+1)
        fmt, ev=sniff(data)
    return dict(format=fmt,evidence=ev,extracted=False,installed=False,executed=False)


if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('path',type=Path)
    print(json.dumps(inspect(ap.parse_args().path),ensure_ascii=False,indent=2))
