"""Reversible MyFS3 regular-file Trash, via release guest and standard image reader.
All QEMU devices and recovery simulations are disposable regular file copies.
Run after tools/build.py: PYTHONPATH=tests:tools python tests/test_trash_p5.py
"""
from pathlib import Path
import tempfile
from vm import VM, IMAGE, BUILD
from myfs import format_image, inspect_image, TABLE_SIZE
from build import DATA_OFFSET,KERNEL_OFFSET


def terminal(image, steps, readonly=False):
    with VM(image, readonly=readonly) as vm:
        vm.ready();vm.key('f3')
        for cmd, expected in steps:
            vm.command(cmd)
            if expected:
                vm.expect(expected)
        vm.command('fsck');vm.expect('MyFS3: OK')
        return vm.disk.read_bytes()


def main():
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        d=Path(folder);source=d/'start.img'
        baseline={'/work':None,'/work/a.txt':b'payload A','/other':None,'/other/a.txt':b'payload B'}
        before=format_image(IMAGE.read_bytes(),baseline)
        source.write_bytes(before)
        steps=[('rm --trash work/a.txt',None),('cat /.Trash/work/a.txt','payload A')]
        after=terminal(source,steps)
        original=inspect_image(before); moved=inspect_image(after)
        assert moved.generation == original.generation+1
        assert '/work/a.txt' not in moved.entries and moved.entries['/.Trash/work/a.txt']==b'payload A'
        assert after[:DATA_OFFSET]==before[:DATA_OFFSET] and after[KERNEL_OFFSET:]==before[KERNEL_OFFSET:]
        mutated=d/'moved.img';mutated.write_bytes(after)
        restored=terminal(mutated,[('rm --restore /.Trash/work/a.txt',None),('cat /work/a.txt','payload A')])
        assert inspect_image(restored).generation==moved.generation+1
        assert inspect_image(restored).entries['/work/a.txt']==b'payload A'
        print('PASS MyFS3: one metadata generation per trash/restore; cold reboot preserves original path and bytes',flush=True)
        for label,old,new,path in [('move',before,after,'/work/a.txt'),('restore',after,restored,'/.Trash/work/a.txt')]:
            newvol=inspect_image(new); base=newvol.table_lba*512; oldvol=inspect_image(old)
            assert old[:base]==new[:base] and old[base+TABLE_SIZE:]==new[base+TABLE_SIZE:]
            for n in range(44):
                partial=bytearray(old);partial[base+512:base+(n+1)*512]=new[base+512:base+(n+1)*512]
                view=inspect_image(partial)
                assert view.entries==oldvol.entries and view.generation==oldvol.generation
                if n in (1,43):
                    broken=d/(label+str(n)+'.img');broken.write_bytes(partial)
                    cold=terminal(broken,[('cat '+path,'payload A')])
                    assert inspect_image(cold).entries==oldvol.entries
            print(f'PASS {label}: 44 pre-header complete-sector cut points old state; 2 cold QEMU remounts; after header new state',flush=True)
        failed=terminal(source,[('rm --trash work/a.txt','Disk I/O error')],readonly=True)
        assert inspect_image(failed).entries==baseline
        same=terminal(mutated,[
            ('rm --trash other/a.txt',None),('cat /.Trash/other/a.txt','payload B'),
            ('Set-Content work/a.txt NEW',None),('rm --restore /.Trash/work/a.txt','Already exists'),
            ('cat /work/a.txt','NEW'),('cat /.Trash/work/a.txt','payload A'),
            ('rm --trash work/a.txt','Already exists'),('mv /.Trash /renamed','protected Trash path'),
            ('mv /.Trash/work /changed','protected Trash path'),('rm --trash user:/a.txt','requires a file on sys:/'),
            ('rm --trash /.Trash/work/a.txt','protected Trash path'),
            ('rm --restore other','Not a file'),('rm --restore work/a.txt','protected Trash path'),
            ('rm work/a.txt',None),('rmdir work',None),('rm --restore /.Trash/work/a.txt','Not found')])
        view=inspect_image(same).entries;assert view['/.Trash/work/a.txt']==b'payload A' and view['/.Trash/other/a.txt']==b'payload B'
        full={f'/f{i}':b'x' for i in range(256)};packed=d/'full.img';packed.write_bytes(format_image(IMAGE.read_bytes(),full))
        unchanged=terminal(packed,[('rm --trash f10','Volume full')])
        assert inspect_image(unchanged).entries==full
        other=d/'occupied-name.img';occupied={'/.Trash':None,'/important':b'unmoved'}
        other.write_bytes(format_image(IMAGE.read_bytes(),occupied))
        refused=terminal(other,[('rm --trash important','protected Trash path')])
        assert inspect_image(refused).entries==occupied
        print('PASS refused I/O failure, full table, unrelated .Trash, collisions, missing parent, unmarked items, raw rename and foreign volume',flush=True)
        gui=d/'gui.img';gui.write_bytes(format_image(IMAGE.read_bytes(),{'/note.txt':b'preserved'}))
        with VM(gui) as v:
            v.ready();v.key('f1');v.key('home');v.key('delete');v.key('esc')
            assert '/note.txt' in inspect_image(v.disk.read_bytes()).entries
            v.key('delete');v.key('ret');v.expect('FILES removed from folder to Trash')
            v.key('t');v.expect('FILES opened Trash');v.key('home');v.key('r')
            v.expect('FILES restored from Trash')
            assert inspect_image(v.disk.read_bytes()).entries['/note.txt']==b'preserved'
            v.key('f3');v.command('rm --trash /note.txt');v.command('fsck');v.expect('MyFS3: OK')
            v.key('f1');v.key('t');v.expect('FILES opened Trash');v.key('home')
            v.key('delete');v.key('esc');assert '/.Trash/note.txt' in inspect_image(v.disk.read_bytes()).entries
            v.key('delete');v.key('ret');v.expect('FILES removed')
            assert '/.Trash/note.txt' not in inspect_image(v.disk.read_bytes()).entries
        print('PASS graphical Files via QMP: cancel, move to Trash, open, restore, cancel purge, confirm permanent removal',flush=True)
if __name__=='__main__': main()
