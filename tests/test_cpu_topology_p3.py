"""Check BIOS boots with requested QEMU CPU topology; not a test of SMP scheduling."""
import hashlib
import json

from vm import BUILD, IMAGE, VM


def main():
    before = hashlib.sha256(IMAGE.read_bytes()).hexdigest()
    results = []
    for cpus in (1, 2, 4, 8, 16):
        with VM(memory=32, extra=("-smp", str(cpus))) as vm:
            vm.ready()
            observed = vm.qmp("query-cpus-fast")
            assert len(observed) == cpus, observed
            vm.key("f3")
            vm.expect("Terminal")
            vm.command("process-demo")
            vm.expect("Started bundled native ELF64")
            results.append({"configured_vcpus": cpus, "qmp_vcpus": len(observed),
                            "desktop_boot": True, "process_demo_opened": True,
                            "smp_scheduling_test": False})
    assert hashlib.sha256(IMAGE.read_bytes()).hexdigest() == before
    (BUILD / "cpu-topology-p3.json").write_text(json.dumps({
        "image_sha256": before, "scope": "BIOS boot with presented QEMU topology, not SMP",
        "runs": results,
    }, indent=2) + "\n", encoding="utf-8")
    print("PASS BIOS desktop boots with 1, 2, 4, 8, 16 presented vCPUs (not a test of SMP)")


if __name__ == "__main__":
    main()
