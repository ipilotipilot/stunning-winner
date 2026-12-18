"""Ring 3 isolation and synchronization using independent NASM programs."""
import tempfile
from runtime_guest import instrument,run_trial,BUILD


def main():
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        sync=instrument(folder,"sdk/sync.asm",4)
        for n in (1,4,16):
            log,r=run_trial(sync,n)
            assert log.count("thread and memory checks passed")==4 and r['code']==[0]*4, log
            assert r['pages']==r['heap']==[0]
            print(f'PASS {n} vCPU: mutex/sem/event/condvar, suspend/resume, priority, join, pointer checks and mmap')
        isolation=instrument(folder,"tests/guard.asm",10)
        for n in (1,4,16):
            log,r=run_trial(isolation,n)
            assert len(set(r['PID']))==len(set(r['CR3']))==10
            assert sorted(r['code'])==sorted([41,42,142,142,141,134,142,142,141,141]), log
            assert r['pages']==r['heap']==[0]
            assert 'User address=0000000010000000' in log
            print(f'PASS {n} vCPU: 8 isolated failures, intact kernel + siblings, all private pages reclaimed')


if __name__=="__main__":
    main()
