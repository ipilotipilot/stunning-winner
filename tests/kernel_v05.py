"""Boot the production-shaped disk and exercise real PIT preemption through QMP."""
import re
import struct
import tempfile
import time
from vm import VM, BUILD
from build import build


def test_preemption():
    with tempfile.TemporaryDirectory(dir=BUILD) as out:
        image = build("stable", out, ("-DKERNEL_V05_TEST=1",))
        with VM(image, memory=8) as vm:
            vm.ready()
            address = int(re.search(r"sched-probe=([A-F0-9]+)", vm.output())[1], 16)
            vm.key("f3")
            vm.expect("Terminal")
            vm.command("echo scheduler-ok")
            vm.expect("scheduler-ok")
            vm.expect("Native thread checks passed")
            vm.qmp("stop")
            data = vm.ram(address, 80 + 256*40)
            tid_a, tid_b, loop_a, loop_b, fp_a, fp_b, stack_a, stack_b, result_a, result_b, n = struct.unpack_from("<4Q2I5Q", data)
            assert n <= 256
            events = list(struct.iter_unpack("<5Q", data[80:80+n*40]))
            assert tid_a != tid_b and min(loop_a, loop_b) > 0
            assert (fp_a, fp_b) == (12345, 54321)
            assert (result_a, result_b) == (0x103040506070809, 0x296800518420706)
            assert abs(stack_b-stack_a) >= 12288
            assert not (stack_a+8)%16 and not (stack_b+8)%16
            counts = []
            for tid, stack in ((tid_a, stack_a), (tid_b, stack_b)):
                switches = [(t, frame) for t, vec, old, new, frame in events if old == tid and old != new and vec == 32]
                assert len(switches) >= 3, (tid, events)
                assert all(stack+8-8192 <= frame < stack for _, frame in switches)
                guard = stack+8-8192-4096
                assert not guard % 4096
                table = 0x50000
                for shift in (39,30,21,12):
                    pte = int.from_bytes(vm.ram(table+((guard>>shift)&511)*8,8), "little")
                    if shift == 12:
                        assert not (pte & 1), hex(pte)
                    else:
                        assert pte & 1
                        table = pte & 0x000ffffffffff000
                counts.append(len(switches))
            # Both workers lost the CPU to PIT IRQs before either exited voluntarily.
            first_exit = min(t for t,vec,old,new,frame in events if old in (tid_a,tid_b) and vec==0x81)
            assert all(any(t<first_exit and vec==32 and old==tid for t,vec,old,new,frame in events) for tid in (tid_a,tid_b))
            assert "Kernel panic" not in vm.output()
            print("PASS independent no-yield compute threads, x87/XMM15/GP/TLS sentinels,",
                  "guarded stacks, joining, reaping, timer sleep and interactive terminal.")
            print("TIDs:",tid_a,tid_b,"worker iterations:",loop_a,loop_b,
                  "PIT-forced switches:",*counts,"stack pointers:",hex(stack_a),hex(stack_b))
            print("First 12 actual switches (tick,interrupt,out,in):",
                  [(t,v,o,i) for t,v,o,i,_ in events[:12]])


def test_shell():
    from test_commands import registry
    assert "thread-demo" in registry() and "threads" in registry()
    with tempfile.TemporaryDirectory(dir=BUILD) as out:
        image = build("stable", out)
        with VM(image, memory=8) as vm:
            vm.ready()
            vm.key("f3")
            vm.expect("Terminal")
            vm.command("thread-demo")
            vm.expect("Started two CPU jobs.")
            vm.command("threads")
            vm.expect("TID STATE PIT-TICKS")
            start = vm.output()
            assert "3 terminated" not in start or "4 terminated" not in start, start
            vm.command("echo runner > demo.txt")
            vm.command("cat demo.txt")
            vm.expect("runner")
            end = time.monotonic() + 8
            while time.monotonic() < end:
                pos = len(vm.output())
                vm.command("threads")
                vm.expect("TID STATE PIT-TICKS")
                # Read two separate serial lines in the same listing.
                time.sleep(.08)
                report = vm.output()[pos:]
                match_a = re.search(r"^3 terminated (\d+) 500500\r?$", report, re.M)
                match_b = re.search(r"^4 terminated (\d+) 1836311903\r?$", report, re.M)
                if match_a and match_b:
                    break
            else:
                raise AssertionError(vm.output()[-2000:])
            assert min(int(match_a[1]), int(match_b[1])) >= 20
            vm.command("thread-demo")
            vm.expect("Started two CPU jobs")
            vm.command("threads")
            vm.expect("TID STATE PIT-TICKS")
            vm.expect("5 ")
            vm.expect("6 ")
            vm.command("fsck")
            vm.expect("MyFS3: OK")
            print("PASS release Terminal: thread-demo / threads ->",
                  match_a[0].strip(), ";", match_b[0].strip(),
                  "; new TIDs 5/6 after reap; concurrent desktop file I/O and fsck.")
            assert "Kernel panic" not in vm.output()

if __name__ == "__main__":
    test_preemption()
    test_shell()
