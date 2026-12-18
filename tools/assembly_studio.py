"""Offline Assembly Studio CLI. A small reversible x86-64 subset; never runs output."""
import argparse
from pathlib import Path
import re
import struct
from myfs import publish_new
import tempfile

REGS = 'rax rcx rdx rbx rsp rbp rsi rdi'.split()
SIMPLE={'nop':b'\x90','ret':b'\xc3','hlt':b'\xf4'}
ALU={'add':0,'sub':5,'cmp':7}
MAX=65536


def assemble(source):
    out=bytearray()
    for line_no, original in enumerate(source.splitlines(),1):
        line=original.split(';',1)[0].strip().lower()
        if not line:continue
        try:
            if line in SIMPLE:code=SIMPLE[line]
            else:
                parts=re.split(r'[\s,]+',line)
                op,reg=parts[:2]; r=REGS.index(reg)
                if op in ('push','pop') and len(parts)==2:code=bytes([(0x50 if op=='push' else 0x58)+r])
                elif op=='mov' and len(parts)==3:code=bytes([0x48,0xb8+r])+struct.pack('<Q',int(parts[2],0))
                elif op in ALU and len(parts)==3:code=bytes([0x48,0x83,0xc0+8*ALU[op]+r])+struct.pack('b',int(parts[2],0))
                else:raise ValueError('instruction outside subset')
            out.extend(code)
        except (ValueError,struct.error) as e:
            raise ValueError(f'line {line_no}: {original}: {e}') from e
        if len(out)>MAX:raise ValueError('64 KiB output limit')
    return bytes(out)


def disassemble(data):
    if len(data)>MAX:raise ValueError('64 KiB input limit')
    result=[];i=0
    while i<len(data):
        b=data[i]
        if bytes([b]) in SIMPLE.values():
            result.append(next(k for k,v in SIMPLE.items() if v==bytes([b])));i+=1
        elif 0x50<=b<=0x5f:
            result.append(('push ' if b<0x58 else 'pop ')+REGS[b&7]);i+=1
        elif i+10<=len(data) and b==0x48 and 0xb8<=data[i+1]<=0xbf:
            result.append(f"mov {REGS[data[i+1]&7]}, {int.from_bytes(data[i+2:i+10],'little'):#x}");i+=10
        elif i+4<=len(data) and data[i:i+2]==b'\x48\x83' and data[i+2]>=0xc0 and ((data[i+2]>>3)&7) in ALU.values():
            op=next(k for k,v in ALU.items() if v==((data[i+2]>>3)&7))
            result.append(f'{op} {REGS[data[i+2]&7]}, {struct.unpack_from("b",data,i+3)[0]}');i+=4
        else:raise ValueError(f'unsupported/truncated instruction at offset {i:#x}')
    return '\n'.join(result)+('\n' if result else '')


if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('mode',choices=['asm','disasm']);ap.add_argument('source',type=Path);ap.add_argument('output',type=Path)
    a=ap.parse_args()
    with a.source.open('rb') as f:raw=f.read((MAX if a.mode=='disasm' else MAX*8)+1)
    if len(raw)>(MAX if a.mode=='disasm' else MAX*8):ap.error('input too large')
    data=assemble(raw.decode('ascii')) if a.mode=='asm' else disassemble(raw).encode('ascii')
    with tempfile.TemporaryDirectory(dir=a.output.parent) as tmp:
        path=Path(tmp)/'new';path.write_bytes(data);publish_new(path,a.output)
