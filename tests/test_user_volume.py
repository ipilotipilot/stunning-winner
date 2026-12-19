"""Boot disposable system + MyVolume copies, then verify every byte independently."""
import hashlib
from pathlib import Path
import re
import shutil
import struct
import tempfile
from vm import BUILD,IMAGE,VM
from images import data_args,prepare_data
from volume import build_volume,inspect_volume


def exercise(path,table):
    expected=b''.join(struct.pack('<I',i)+b'A'*(16377-4) for i in range(129))
    with VM(memory=32,extra=['-smp','4']+data_args(path)) as v:
        v.ready()
        assert 'MyVolume mounted' in v.output() and 'FAT32 mounted read-only' in v.output()
        v.key('f3')
        v.expect('Terminal')
        def check(cmd,*texts):
            v.command(cmd)
            for s in texts:
                v.expect(s,timeout=22)
        check('mount','MyVolume '+table,'FAT32  /fat')
        check('ls /bin','hello.elf')
        check('which args.elf','/bin/args.elf')
        check('hello.elf','Hello from MyOS ELF64!', 'Process exit status: 0')
        check('run args.elf abc "two words"','args.elf\r\nabc\r\ntwo words\r\n','Process exit status: 0')
        check('family.elf','Child replied and exited','Process exit status: 0')
        check('sync.elf','thread and memory checks passed','Process exit status: 0')
        check('io.elf','Access denied to /data','Process exit status: 13')
        check('status','13')
        check('cat /fat/readme.txt','MyOS FAT32 volume')
        check('cp /fat/pattern.bin /data/copy')
        check('stat /data/copy','File 1305 bytes')
        check('echo old > /data/safe')
        check('run --data rollback.elf','User fault vector=0000000000000006','Process exit status: 134')
        check('cat /data/safe','old\r\n')
        check('run --data io.elf',str(len(expected)),'Process exit status: 0')
        check('stat /data/stream.bin',f'File {len(expected)} bytes')
        check('echo more >> /data/safe')
        check('cat /data/safe','old\r\nmore\r\n')
        check('echo no > /bin/bad','Read-only namespace')
        check('echo no > /data/../bad','Invalid path')
        check('umount /data')
        check('ls /data','File or volume not found')
        check('mount /data','MyVolume '+table)
        check('timer.elf &','Started PID ')
        check('jobs','sleeping','/bin/timer.elf')
        pid=re.findall(r'Started PID (\d+)',v.output())[-1]
        check('renice '+pid+' 2')
        check('pgrep timer',pid+' /bin/timer.elf')
        check('taskkill '+pid,'Process terminated')
        check('wait '+pid,'Process exit status: 143')
        check('cpustat','Execution CPUs: 4')
        check('echo finished','finished\r\n')
        assert 'Kernel panic' not in v.output() and 'commit failure' not in v.output()
    files=inspect_volume(path)
    assert files['/data/safe']==b'old\nmore\n' and '/bin/bad' not in files
    assert files['/data/copy']==b'A'*512+b'B'*512+b'C'*281
    assert files['/data/stream.bin']==expected
    with VM(memory=8,extra=data_args(path)) as v:
        v.ready()
        v.key('f3')
        v.expect('Terminal')
        v.command('stat /data/stream.bin')
        v.expect(f'File {len(expected)} bytes')
        v.command('cat /data/safe')
        v.expect('old\r\nmore\r\n')
        v.command('hello.elf')
        v.expect('Process exit status: 0')
    print('PASS',table,'CPL3 file IO, spawn/wait + IPC, isolation, COW rollback, FAT chains, reboot,',
          len(expected),'bytes',hashlib.sha256(expected).hexdigest(),flush=True)


def malformed(d):
    payload=(BUILD/'sdk/hello.elf').read_bytes()
    disk=build_volume(d/'broken.img',{'hello.elf':payload},mib=6)
    with disk.open('r+b') as f:
        f.seek((2048+321)*512+160)
        f.write(b'\xff')
    with VM(memory=8,extra=data_args(disk)) as v:
        v.ready()
        v.key('f3');v.expect('Terminal')
        v.command('hello.elf')
        v.expect('Invalid volume or file checksum')
        v.command('echo ok');v.expect('ok')
        assert 'Started PID' not in v.output()
    with disk.open('r+b') as f:
        f.seek((2048+1)*512+40)
        f.write(b'X')
    before=hashlib.sha256(disk.read_bytes()).digest()
    with VM(memory=8,extra=data_args(disk)) as v:
        v.ready()
        assert 'MyVolume mounted' not in v.output()
        v.key('f3');v.expect('Terminal')
        v.command('mount /data')
        v.expect('Invalid volume or file checksum')
    assert hashlib.sha256(disk.read_bytes()).digest()==before
    print('PASS corrupted media rejected without write or execution')


if __name__=='__main__':
    img=hashlib.sha256(IMAGE.read_bytes()).digest()
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        d=Path(folder)
        seed=prepare_data(d/'data.img')
        exercise(seed,'GPT')
        assert prepare_data(seed)==seed and '/data/stream.bin' in inspect_volume(seed)
        exercise(build_volume(d/'mbr.img',BUILD/'sdk',mib=48),'MBR')
        malformed(d)
    assert hashlib.sha256(IMAGE.read_bytes()).digest()==img
