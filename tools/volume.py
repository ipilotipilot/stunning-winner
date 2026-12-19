"""Create a new secondary IDE image with a MyVolume partition and optional FAT32."""
import argparse
import binascii
import gzip
from io import BytesIO
from pathlib import Path
import struct
import tarfile
import uuid
import zipfile

SECTOR = 512
SLOTS = 1024
DATA = 1 + SLOTS // 4 + 64
MAGIC = b"MYVFS5\0\0"
ENTRY = struct.Struct("<IIQQII48s44sI")
VOLUME_GUID = uuid.UUID("88f3ad03-9272-4c12-90cd-4d794f533035").bytes_le
BASIC_GUID = uuid.UUID("ebd0a0a2-b9e5-4433-87c0-68b6b72699c7").bytes_le
LABELS = {1:"bin", 2:"data", 3:"apps", 4:"packages"}
FAT_TEXT = b"MyOS FAT32 volume\r\n"
crc = binascii.crc32


def name_bytes(name, maximum=47):
    raw = name.encode("utf-8")
    if (not raw or len(raw)>maximum or name in (".","..") or
            any(b<32 or b in (47,92,127) for b in raw)):
        raise ValueError(f"Invalid leaf name {name!r}")
    return raw


def package(name, content, version=1, dependency=""):
    """Build one non-script package. All metadata and payload bytes have CRC32."""
    if not 1 <= version <= 0xffffffff or not 1 <= len(content) <= 8*1024*1024-128:
        raise ValueError("Invalid package size or version")
    dep = name_bytes(dependency,43) if dependency else b""
    header = struct.pack("<4sIIII48s44s12x",b"MPK5",1,version,len(content),crc(content),
                         name_bytes(name),dep)
    return header + struct.pack("<I",crc(header)) + content


def archive(name, content, fmt):
    name_bytes(name)
    stream = BytesIO()
    if fmt=="tar":
        with tarfile.open(fileobj=stream,mode="w",format=tarfile.USTAR_FORMAT) as tar:
            info = tarfile.TarInfo(name)
            info.size=len(content)
            tar.addfile(info,BytesIO(content))
    elif fmt=="zip":
        with zipfile.ZipFile(stream,mode="w") as z:
            z.writestr(zipfile.ZipInfo(name),content)
    elif fmt=="gz":
        return gzip.compress(content,compresslevel=0,mtime=0)
    else:
        raise ValueError(fmt)
    return stream.getvalue()


def _write(f,lba,data):
    f.seek(lba*SECTOR)
    f.write(data)


def _mbr(f,total,parts,gpt):
    sector = bytearray(SECTOR)
    sector[510:]=b"\x55\xaa"
    entries = [(0xee,1,total-1)] if gpt else parts
    for i,(kind,first,count) in enumerate(entries):
        struct.pack_into("<B3sB3sII",sector,446+i*16,0,b"\xfe\xff\xff",kind,b"\xfe\xff\xff",first,count)
    _write(f,0,sector)
    if not gpt:
        return
    table = bytearray(128*128)
    for i,(kind,first,count) in enumerate(parts):
        guid = VOLUME_GUID if kind==0x7f else BASIC_GUID
        name = "MyVolume" if kind==0x7f else "FAT32"
        struct.pack_into("<16s16sQQQ72s",table,i*128,guid,uuid.UUID(int=i+1).bytes_le,
                         first,first+count-1,0,name.encode("utf-16le"))
    for current,other,lba in ((1,total-1,2),(total-1,1,total-33)):
        header = bytearray(struct.pack("<8sIIIIQQQQ16sQIII",b"EFI PART",0x10000,92,0,0,
                          current,other,34,total-34,uuid.UUID(int=0x5ab1).bytes_le,lba,128,128,crc(table)))
        struct.pack_into("<I",header,16,crc(header))
        _write(f,current,header)
        _write(f,lba,table)


def _fat(f,first,count):
    # One sector/cluster, 32 reserved sectors, two mirrors, 8.3 root entries.
    fatsize = (count-32+129)//130
    clusters = count-32-2*fatsize
    if clusters < 65525:
        raise ValueError("FAT32 needs at least 65525 clusters")
    boot=bytearray(SECTOR)
    boot[:11]=b"\xeb\x58\x90MYOSFAT "
    struct.pack_into("<HBHBHHBHHHIIIHHIHH",boot,11,512,1,32,2,0,0,248,0,63,255,first,count,
                     fatsize,0,0,2,1,6)
    struct.pack_into("<BBBI11s8s",boot,64,128,0,41,0x53594d,"MYOS DATA  ".encode(),b"FAT32   ")
    boot[510:]=b"\x55\xaa"
    info=bytearray(SECTOR)
    info[:4]=b"RRaA"
    struct.pack_into("<4sII",info,484,b"rrAa",clusters-5,7)
    info[510:]=b"\x55\xaa"
    for index in (0,6):
        _write(f,first+index,boot)
        _write(f,first+index+1,info)
    for index in (0,fatsize):
        _write(f,first+32+index,struct.pack("<7I",0x0ffffff8,0xffffffff,0x0fffffff,
                                           0x0fffffff,6,0x0fffffff,5))
    root=bytearray(SECTOR)
    root[:11]=b"MYOS DATA  "
    root[11]=8
    for i,(name,cluster,size) in enumerate(((b"README  TXT",3,len(FAT_TEXT)),(b"PATTERN BIN",4,1305)),1):
        struct.pack_into("<11sB14xHI",root,i*32,name,32,cluster,size)
    data = first+32+2*fatsize
    _write(f,data,root)
    _write(f,data+1,FAT_TEXT)
    _write(f,data+2,b"A"*512)
    _write(f,data+4,b"B"*512)
    _write(f,data+3,b"C"*281)


def build_volume(path, programs=None, mib=64, *, gpt=False, fat=None, files=None):
    """Create exclusively. Relative program names go in /bin; absolute names select a namespace."""
    if not 4 <= mib <= 131072:
        raise ValueError("Use 4..131072 MiB for LBA28")
    if fat is None:
        fat = mib>=48
    if fat and mib<40:
        raise ValueError("A hybrid image requires at least 40 MiB")
    total = mib*2048
    fat_count = 36*2048 if fat else 0
    start = 2048
    stop = total - (2048 if gpt else 0)
    sectors = stop-fat_count-start
    parts = [(0x7f,start,sectors)]
    if fat:
        parts.append((0x0c,start+sectors,fat_count))
    payloads={}
    if isinstance(programs,(str,Path)):
        programs = {p.name:p for p in sorted(Path(programs).iterdir()) if p.is_file()}
    for key,value in (programs or {}).items():
        key = str(key)
        key = key if key.startswith("/") else "/bin/"+key
        payloads[key] = value if isinstance(value,bytes) else Path(value).read_bytes()
    if "/bin/hello.elf" in payloads:
        payloads["/packages/hello.myp"]=package("hello",payloads["/bin/hello.elf"])
    for fmt in ("zip","tar","gz"):
        payloads["/packages/demo."+fmt]=archive("readme.txt",b"MyOS archive sample\n",fmt)
    payloads.update(files or {})
    if len(payloads)>SLOTS:
        raise ValueError("Too many directory entries")
    path=Path(path)
    path.parent.mkdir(parents=True,exist_ok=True)
    records = bytearray(SLOTS*ENTRY.size)
    data = DATA
    allocations=[]
    for index,(key,value) in enumerate(sorted(payloads.items())):
        parent,leaf = key.rsplit("/",1)
        kind = next((k for k,v in LABELS.items() if "/"+v==parent),None)
        if kind not in (1,2,4):
            raise ValueError(f"Invalid folder {parent!r}")
        name=name_bytes(leaf)
        end = data+(len(value)+511)//512
        if end>sectors:
            raise ValueError("User disk full")
        ENTRY.pack_into(records,index*128,kind,index+1,data if value else 0,len(value),
                        crc(value),0,name,b"",0)
        struct.pack_into("<I",records,index*128+124,crc(records[index*128:index*128+124]))
        allocations.append((start+data,value))
        data=end
    with path.open("xb") as f:
        f.truncate(total*512)
        _mbr(f,total,parts,gpt)
        header=struct.pack("<8sQIIII",MAGIC,sectors,SLOTS,DATA,0,1)
        _write(f,start,header+struct.pack("<I",crc(header)))
        _write(f,start+1,records)
        for lba,value in allocations:
            _write(f,lba,value)
        if fat:
            _fat(f,start+sectors,fat_count)
    return path


def inspect_volume(path):
    """Independently verify and read all native files of an image produced by this tool."""
    with Path(path).open("rb") as f:
        def read(lba,count):
            f.seek(lba*512)
            raw=f.read(count)
            if len(raw)!=count:
                raise ValueError("Short read")
            return raw
        mbr=read(0,512)
        if mbr[510:]!=b"\x55\xaa":
            raise ValueError("Invalid MBR")
        if mbr[450]==0xee:
            head=bytearray(read(1,92))
            expected,=struct.unpack_from("<I",head,16)
            head[16:20]=bytes(4)
            entries=read(2,128*128)
            if (head[:8]!=b"EFI PART" or crc(head)!=expected or
                    crc(entries)!=struct.unpack_from("<I",head,88)[0] or entries[:16]!=VOLUME_GUID):
                raise ValueError("Invalid GPT")
            start,last=struct.unpack_from("<QQ",entries,32)
            sectors=last-start+1
        else:
            start,sectors=struct.unpack_from("<II",mbr,454)
        header=read(start,512)
        if (struct.unpack_from("<8sQIIII",header)!=(MAGIC,sectors,SLOTS,DATA,0,1)
                or crc(header[:32])!=struct.unpack_from("<I",header,32)[0]):
            raise ValueError("Invalid native header")
        records=read(start+1,SLOTS*128)
        ranges=[]
        files={}
        for index in range(SLOTS):
            raw=records[index*128:index*128+128]
            if not any(raw):
                continue
            kind,gen,base,size,check,version,leaf,dep,expected=ENTRY.unpack(raw)
            if crc(raw[:124])!=expected or not gen:
                raise ValueError("Damaged record")
            if not kind:
                continue
            name=leaf.rstrip(b"\0").decode()
            name_bytes(name)
            key="/"+LABELS[kind]+"/"+name
            end=base+(size+511)//512
            if (key in files or (size and (base<DATA or end>sectors or
                    any(b<end and e>base for b,e in ranges)))):
                raise ValueError("Invalid or overlapping extent")
            ranges.append((base,end))
            content=read(start+base,size)
            if crc(content)!=check:
                raise ValueError("File CRC mismatch")
            files[key]=content
        return files


if __name__=="__main__":
    cli=argparse.ArgumentParser(description="Create an additional MyOS user disk or check its native files")
    cli.add_argument("path",type=Path)
    cli.add_argument("--programs",type=Path)
    cli.add_argument("--mib",type=int,default=64)
    cli.add_argument("--gpt",action="store_true")
    cli.add_argument("--no-fat",action="store_true")
    cli.add_argument("--check",action="store_true")
    opts=cli.parse_args()
    if not opts.check:
        build_volume(opts.path,opts.programs,opts.mib,gpt=opts.gpt,fat=False if opts.no_fat else None)
    for name,value in inspect_volume(opts.path).items():
        print(name,len(value))
