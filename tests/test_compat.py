"""Check real calls, loader rejections, named imports and portable numeric output."""
import hashlib
import json
from pathlib import Path
import struct
import tempfile
from vm import VM,BUILD,IMAGE
from images import data_args
from volume import build_volume


def patch(source,pos,fmt,value):
    raw=bytearray(source)
    struct.pack_into('<'+fmt,raw,pos,value)
    return bytes(raw)


def main():
    sdk=BUILD/'sdk'
    read=lambda name:(sdk/name).read_bytes()
    pe=read('hello.exe')
    elf=read('tinylinux')
    mach=read('hello.macho')
    dll=read('mymath.dll')
    files={
        'hello.raw':read('hello.elf'),'pe.linux':pe,'linux.exe':elf,'macho.elf':mach,
        'calc.bin':read('calc.exe'),'mymath.dll':dll,
        'a.bin':read('darwin-sum'),'b.bin':read('linux-sum'),
    }
    bad={
        'nt':(patch(pe,60,'I',0xfffffffc),'Invalid executable'),
        'ptr':(patch(pe,128+24+240+20,'I',0xfffff000),'Invalid executable'),
        'execdata':(patch(pe,128+24+16,'I',8192),'Invalid executable'),
        'perms':(patch(pe,128+24+240+36,'I',0xe0000020),'Invalid section rights'),
        'fix':(patch(pe,12288+8,'H',0x3000),'DIR64'),
        'api':(pe.replace(b'WriteFile',b'WrongName'),'Unresolved PE import: WrongName'),
        'dep':(pe.replace(b'KERNEL32.dll',b'BROKEN32.dll'),'Missing or incompatible DLL: BROKEN32.dll'),
        'badint':(patch(pe,pe.index(b'GetStdHandle')-2,'H',0)[:9800],'Invalid executable'),
        'elfx':(patch(elf,68,'I',7),'Invalid section rights'),
        'ph':(patch(elf,32,'Q',2**64-24),'Invalid executable'),
        'link':(patch(elf,64,'I',3),'requires dynamic linker'),
        'overlap':(patch(elf,136,'Q',0x400000),'Invalid executable'),
        'arch':(patch(mach,4,'I',0x0100000c),'Unsupported CPU architecture'),
        'cmd':(patch(mach,36,'I',0xfffffff8),'Invalid executable'),
        'dyld':(patch(mach,32,'I',0xe),'requires dyld'),
    }
    with tempfile.TemporaryDirectory(dir=BUILD) as d:
        path=build_volume(Path(d)/'apps.img',{**files,**{k:v[0] for k,v in bad.items()}},mib=8)
        out={}
        before=hashlib.sha256(path.read_bytes()).digest()
        with VM(memory=32,extra=['-smp','4']+data_args(path)) as v:
            v.ready();v.key('f3');v.expect('Terminal')
            def execute(name,expected):
                v.command('run /bin/'+name)
                v.expect('Started PID ')
                v.expect(expected+'\r\n')
                v.expect('Process exit status: 0')
                out[name]=dict(sha256=hashlib.sha256(files[name]).hexdigest(),output=expected,code=0)
            for name,expected in [
                ('hello.raw','Hello from MyOS ELF64!'),('pe.linux','Windows PE32+ WriteFile OK'),
                ('linux.exe','Linux x86-64 write OK'),('macho.elf','Darwin Mach-O write OK'),
                ('calc.bin',str(1979*347+97+3*10000*10001//2)),
                ('a.bin',str(92531*92532//2)),('b.bin',str(92531*92532//2))]:
                execute(name,expected)
            print('PASS 7 independent programs selected by bytes, DLL, relocation, memory and thread calls',flush=True)
            for name,(_,why) in bad.items():
                pos=len(v.output())
                v.command('run /bin/'+name)
                v.expect(why)
                assert 'Started PID' not in v.output()[pos:]
            execute('pe.linux','Windows PE32+ WriteFile OK')
            assert 'Kernel panic' not in v.output() and 'User fault' not in v.output()
        assert before==hashlib.sha256(path.read_bytes()).digest()
        print('PASS',len(bad),'malformed/unsupported programs rejected, media unchanged')
        # Corrupt only the export-name pointer array. The executable stays
        # byte-identical and must not enter the invalid DLL.
        broken=patch(dll,8192+16+32,'I',0xfffffff8)
        path=build_volume(Path(d)/'dll.img',{'mymath.dll':broken,'calc.exe':files['calc.bin']},mib=8)
        with VM(memory=8,extra=data_args(path)) as v:
            v.ready();v.key('f3');v.expect('Terminal')
            v.command('calc.exe');v.expect('Unresolved PE import: MultiplyAdd')
            assert 'Started PID' not in v.output()
        print('PASS malformed export array does not execute')
    rep=BUILD/'evidence'
    rep.mkdir(exist_ok=True)
    (rep/'compat.json').write_text(json.dumps(dict(system_sha256=hashlib.sha256(IMAGE.read_bytes()).hexdigest(),
                 runs=out,rejected={k:e for k,(_,e) in bad.items()}),indent=2)+'\n',newline='\n')


if __name__=='__main__':
    main()
