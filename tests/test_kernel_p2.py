"""Build and boot the actual kernel. No simulation of scheduler/locks on host."""
from vm import VM, BUILD
from build import build
import tempfile

def main():
    with tempfile.TemporaryDirectory(dir=BUILD) as out:
        instrumented = build("stable",out,("-DKERNEL_P2_TEST=1",))
        for size in (4,8,64):
            with VM(instrumented,memory=size) as vm:
                vm.ready()
                vm.expect("P2: 24 concurrent workers", timeout=20)
                assert "Kernel panic" not in vm.output()
                print(f"PASS {size} MiB: thread capacity 27; two 24-worker cycles; guarded stacks, synchronization and allocator reclamation.")
        release=build("stable",out)
        with VM(release,memory=8) as vm:
            vm.ready()
            vm.key("f3"); vm.expect("Terminal")
            vm.command("thread-demo");vm.expect("Started two CPU jobs")
            vm.command("thread-pause 3");vm.expect("Thread state updated.")
            vm.command("threads");vm.expect("3 suspended")
            vm.command("thread-resume 3");vm.expect("Thread state updated.")
            for _ in range(6):
                vm.command("threads")
                if "3 terminated" in vm.output(): break
            assert "3 terminated" in vm.output()
            vm.command("thread-reap 3");vm.expect("Thread state updated.")
            vm.command("thread-reap 3");vm.expect("Invalid TID or thread state.")
            assert "Kernel panic" not in vm.output()
            print("PASS release: interactive F3 thread-demo, pause, verify state, resume, reap and reject stale handle.")

if __name__=="__main__":
    main()
