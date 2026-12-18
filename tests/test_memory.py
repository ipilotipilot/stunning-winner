"""Exercise the same AMD64 exception, paging and allocator code as the release."""
from vm import VM, BUILD
from build import build
import tempfile
import time
import re


def run():
    with tempfile.TemporaryDirectory(dir=BUILD) as out:
        for flag,marker in (("TEST_PM_FAULT","P!"),("TEST_LM_FAULT","L!")):
            image = build("dev2",out,("-D"+flag+"=1",))
            with VM(image,memory=4) as vm:
                vm.expect(marker)
                time.sleep(0.2)
                assert vm.output().count(marker)==1 and "HLT=1" in vm.qmp(
                    "human-monitor-command", **{"command-line":"info registers"})
            print("PASS early exception",flag,flush=True)
        for case, vector, error in (("UD", 6, 0), ("PF", 14, 0), ("RO", 14, 3),
                                    ("NX",14,17), ("CORRUPT",None,None),("HEAP",None,None)):
            image = build("dev2",out,("-DTEST_"+case+"=1",))
            for _ in range(3 if vector else 1):
                with VM(image,memory=4) as vm:
                    if case=="HEAP":
                        vm.expect("20000 heap cycles and OOM passed", timeout=60)
                        vm.expect("Memory and interrupts OK")
                    else:
                        vm.expect("Kernel panic")
                        if vector:
                            vm.expect(f"Vector={vector:016X}")
                            vm.expect(f"Error={error:016X}")
                            vm.expect("RIP=")
                            if vector==14:
                                vm.expect("CR2=0000000060000000")
                            vm.expect("CR4=")
                        else:
                            vm.expect("Memory integrity or allocation failure")
                        time.sleep(.12)
                        assert vm.output().count("MyOS V0.4")==1
                        assert "HLT=1" in vm.qmp("human-monitor-command", **{"command-line":"info registers"})
            print("PASS",case,flush=True)
        for cpu in ("qemu64,-nx","qemu64"):
            image = build("dev2",out)
            with VM(image,memory=4,cpu=cpu) as vm:
                vm.expect("Memory and interrupts OK")
                efer=int(re.search(r"EFER=([a-fA-F0-9]+)",vm.output())[1],16)
                assert bool(efer&2048)==(",-nx" not in cpu)
        print("PASS NX detection")


if __name__=="__main__":
    run()
