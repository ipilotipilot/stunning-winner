"""Run the complete MyOS command registry against a private QEMU IDE disk."""
import re
import tempfile
import time
from pathlib import Path
from zipfile import ZipFile

from vm import BUILD, IMAGE, ROOT, VM
from myfs import format_image, inspect_image


class CommandVM(VM):
    """Use short QMP key strokes for the 300+ command lines in this suite."""

    def key(self, name):
        keys = [{"type": "qcode", "data": key} for key in name.split("-")]
        self.qmp("send-key", keys=keys, **{"hold-time": 3})
        time.sleep(0.013)


def registry():
    source = (ROOT / "apps/terminal/registry.asm").read_text(encoding="utf-8")
    limits = {}
    for handler, minimum, maximum in re.findall(r"^OP (\w+), (\d+), (\d+),", source, re.M):
        limits[handler] = int(minimum), int(maximum)
    commands = {}
    for handler, name in re.findall(r"^    COMMAND (\w+), \d+, '([^']+)'", source, re.M):
        assert name.lower() not in commands
        commands[name.lower()] = name, limits[handler]
    # Keep every spelling and operation from the verified V0.3 archive.
    with ZipFile(ROOT / "backups/v0.3/MyOS-V0.3.zip") as old:
        original = old.read("MyOS-V0.3/apps/terminal/registry.asm").decode("utf-8")
    pattern = r"^    COMMAND (\w+), (\d+), '([^']+)'"
    legacy = set(re.findall(pattern, original, re.M))
    assert len(legacy) == 122 and len({h for h, _, _ in legacy}) == 75
    assert legacy <= set(re.findall(pattern, source, re.M))
    assert len(commands) == 166 and len(limits) == 110
    return commands


def check_syntax(vm):
    """Probe the per-command help and an invalid arity for every spelling."""
    for name, (minimum, maximum) in registry().values():
        vm.command(name + " --help")
        vm.expect("\r\n" + name + " ")
        vm.command(name if minimum else name + " x" * (maximum + 1))
        vm.expect("Invalid arguments.")


def check_pci(vm, run):
    """Match the actual guest response against QEMU's independent inventory."""
    expected = []
    for bus in vm.qmp("query-pci"):
        for dev in bus["devices"]:
            expected.append(f"{bus['bus']:02x}:{dev['slot']:02x}.{dev['function']} "
                            f"{dev['class_info']['class']:04x} "
                            f"{dev['id']['vendor']:04x}:{dev['id']['device']:04x}")
    assert expected
    run("lspci", *sorted(expected))


def check_accounting(vm, minimum_bytes=0):
    """Validate PMM counters in both units. Also usable in a 5 GiB VM."""
    start = vm.offset
    vm.command("free -b")
    vm.command("free -k")
    vm.command("vmstat")
    vm.expect("PIT ticks  ")
    log = vm.output()[start:]
    triples = re.findall(r"^(\d+)  (\d+)  (\d+)\r?$", log, re.M)
    assert len(triples) == 2, log
    byte, kib = [[int(v) for v in group] for group in triples]
    assert byte[0] >= minimum_bytes and byte[0] == byte[1] + byte[2]
    assert byte[2] > 0 and byte == [x * 1024 for x in kib]
    assert f"Pages (managed / free)  {byte[0]//4096}  {byte[2]//4096}" in log
    sizes = re.search(r"Heap bytes \(capacity / used\)  (\d+)  (\d+)", log)
    assert sizes and int(sizes[1]) >= int(sizes[2])
    return byte


def check_commands(vm):
    """Test execution and side effects on a clean boot with Terminal active."""
    tested = set()

    def run(line, *expected):
        tested.add(line.split()[0].lower())
        vm.command(line)
        for text in expected:
            vm.expect(text)

    def exists(path, result=True):
        run("Test-Path " + path, str(result))

    for name in ("help", "man", "Get-Help"):
        run(name + " cp", "Copy a file or a directory tree.")
    run("help macOS", "mdfind")
    run("help Files", "Get-ChildItem")
    for name in ("which", "type_linux", "where", "whereis", "Get-Command"):
        run(name + " cat", "Built-in: cat")
    for name in ("clear", "cls", "Clear-Host", "reset"):
        run(name)
    run("echo zebra", "zebra")
    for name in ("history zebra", "Get-History", "fc_linux -l"):
        run(name, "echo zebra")
    run("Clear-History")
    run("alias e echo")
    run("Set-Alias e2 echo")
    run("Get-Alias", "e2=echo", "e=echo")
    vm.command("e short")
    vm.expect("short")
    run("unalias e")
    run("Remove-Alias e2")
    vm.command("e short")
    vm.expect("Unknown command")
    run("exit")
    vm.key("f3")
    vm.expect("Terminal")
    print("PASS shell", flush=True)

    run("mkdir dir")
    run("md alt")
    run("New-Item folder -ItemType Directory")
    for name in ("cd", "chdir", "Set-Location"):
        run(name + " dir")
        run("pwd", "/dir")
        run("cd ..")
    run("Get-Location", "/")
    run("touch empty")
    run('Set-Content dir/note "hello world"')
    run('Add-Content dir/note "!"')
    run("cat dir/note", "hello world!")
    for name in ("ls", "dir", "Get-ChildItem"):
        run(name + " dir", "note  12 B")
    run("tree dir", "/dir/note")
    run("find_linux dir -name note", "/dir/note")
    run("find_linux -name note", "/dir/note")
    run("mdfind ote", "/dir/note")
    for name in ("stat", "Get-Item", "file"):
        run(name + " dir/note", "File  12 B")
    for name in ("realpath", "Resolve-Path"):
        run(name + " ./dir/note", "/dir/note")
    run("dirname dir/note", "\r\ndir\r\n")
    run("basename dir/note", "\r\nnote\r\n")
    for index, name in enumerate(("cp", "copy", "Copy-Item")):
        run(f"{name} dir/note c{index}")
        run(f"cat c{index}", "hello world!")
    previous = "c0"
    for index, name in enumerate(("mv", "move", "ren", "rename", "Move-Item", "Rename-Item")):
        target = f"n{index}"
        run(f"{name} {previous} {target}")
        exists(previous, False)
        exists(target)
        previous = target
    run("Clear-Content n5")
    run("stat n5", "File  0 B")
    for name, path in zip(("del", "erase", "rm", "Remove-Item", "rmdir", "rd"),
                          ("n5", "c1", "c2", "empty", "alt", "folder")):
        run(name + " " + path)
        exists(path, False)
    for name in ("open", "start", "Invoke-Item"):
        run(name + " dir/note", "ED opened")
        vm.key("f9")
        vm.key("f3")
        vm.expect("Terminal")
    for name in ("cat", "type_win", "Get-Content", "more", "less"):
        run(name + " dir/note", "hello world!")
    print("PASS files", flush=True)

    for name in ("echo", "Write-Output", "Write-Host"):
        run(name + ' "two  words" and more', "two  words and more")
    run(r"printf '%s\n%s\n%s\n' beta alpha alpha > lines")
    run("cat lines", "beta\r\nalpha\r\nalpha\r\n")
    for name in ("grep", "find_win", "Select-String", "findstr"):
        run(name + " pha lines", "alpha\r\nalpha")
    run("head -n 1 lines", "beta")
    run("tail -n 1 lines", "alpha")
    run("wc lines", "3  3  17")
    run("uniq lines", "beta\r\nalpha")
    run("sort lines", "alpha\r\nalpha\r\nbeta")
    run("sort -r lines", "beta\r\nalpha\r\nalpha")
    run("rev lines", "ateb\r\nahpla")
    run("cut -c 2 lines", "e\r\nl\r\nl")
    run("tr a x lines", "betx\r\nxlphx")
    run("strings lines", "beta\r\nalpha")
    for name in ("cmp", "comp", "fc_win"):
        run(name + " lines lines", "Identical")
        run(name + " lines dir/note", "Different at byte 1")
    run("diff lines dir/note", "<beta", ">hello world!")
    run("pbcopy lines")
    run("pbpaste", "beta\r\nalpha")
    run('Set-Clipboard "shared clipboard"')
    run("Get-Clipboard", "shared clipboard")
    run("cat lines | sort | uniq | wc -l", "\r\n2\r\n")
    run("cat lines|grep beta>filtered")
    run("echo more >> filtered")
    run("cat filtered", "beta\r\nmore")
    run("echo 'Привет мир' > 'длинное имя.txt'")
    run('cat "длинное имя.txt"', "Привет мир")
    run('rev "длинное имя.txt"', "рим тевирП")
    print("PASS text, clipboard, UTF-8 and pipelines", flush=True)

    for name in ("version", "ver", "sw_vers"):
        run(name, "MyOS V0.4")
    run("uname -m", "x86-64")
    run("uname -s", "MyOS")
    run("uname -a", "MyOS V0.4", "Long Mode")
    run("arch", "x86-64")
    for name in ("systeminfo", "Get-ComputerInfo"):
        run(name, "Long Mode", "KiB usable")
    run("cpuinfo", "Long Mode")
    run("lscpu", "Long Mode", "Vendor  ", "Model   ", "CPUID signature", "Address bits")
    run("meminfo", "KiB usable", "Managed / used / free")
    run("free", "Managed / used / free (KiB)")
    run("vmstat", "Pages (managed / free)", "Heap bytes", "Page tables / dynamic mappings", "PIT ticks")
    check_accounting(vm)
    check_pci(vm, run)
    run("dmesg", "MyOS V0.4", "EFER=", "E820 entries=", "Desktop ready")
    run("hexdump -C dir/note", "00000000  68 65 6c 6c 6f 20 77 6f", "|hello wo|")
    run("hexdump dir/note", "00000008  72 6c 64 21")
    run("xxd dir/note", "00000000: 6865 6c6c 6f20 776f", "|hello wo|")
    run("printf 'ABC' | xxd -p", "414243")
    run("echo Test | hexdump -C", "54 65 73 74 0a", "|Test.|")
    for name in ("uptime", "Get-Uptime"):
        run(name, "Uptime:")
    for name in ("date", "Get-Date", "time_win"):
        run(name, ":")
    run("time_linux echo measured", "\r\nmeasured", "Elapsed:", "PIT ticks")
    run("df", "B free,", "slots free")
    run("du dir", "12 B")
    run("set NAME value")
    run("env", "NAME=value")
    run("printenv NAME", "value")
    run("unset NAME")
    run("printenv NAME", "Name not defined")
    for name in ("fsck", "chkdsk"):
        run(name, "MyFS3: OK")
    run("sleep 0")
    start = time.monotonic()
    run("Start-Sleep 1")
    run("echo awake", "awake")
    assert time.monotonic() - start >= 0.9
    print("PASS system information and filesystem checks", flush=True)

    for cmd in ("find", "type", "fc", "time", "unknown"):
        vm.command(cmd)
        vm.expect("Unknown command")
    for line in ('echo "incomplete', "echo x |", "echo x >", "echo x > a b",
                 "free -z", "xxd -z lines", "hexdump -p lines", "xxd", "hexdump",
                 "uname -bad", "wc -z lines", "sleep -1", "sleep 11", "head -n x lines",
                 "cut -c 0 lines", "printf %s", "echo x | grep y lines"):
        vm.command(line)
        vm.expect("Invalid arguments.")
    vm.command("grep needle missing > lines")
    vm.expect("Not found")
    run("cat lines", "beta")
    vm.command("cat lines | pwd")
    vm.expect("does not support this stream")
    vm.type("Get-Chi")
    vm.key("tab")
    vm.type("dir")
    vm.key("ret")
    vm.expect("os> Get-ChildItem dir")
    vm.expect("note  12 B")
    run("echo search-marker", "search-marker")
    run("echo other", "other")
    vm.type("marker")
    vm.key("ctrl-r")
    vm.key("ret")
    vm.expect("os> echo search-marker")
    vm.expect("search-marker")
    vm.type("echo " + "x" * 280 + " endword")
    vm.key("ret")
    vm.expect("endword")
    vm.expect("endword")
    print("PASS boundary cases, completion and history search", flush=True)

    for name in ("Restart-Computer", "shutdown /r", "reboot"):
        run(name, "Restarting MyOS")
        vm.ready()
        vm.key("f3")
        vm.expect("Terminal")
        run('cat "длинное имя.txt"', "Привет мир")
    for operation in ("thread-pause","thread-resume","thread-reap"):
        run(operation+" 1", "Invalid TID or thread state.")
    run("kill 1", "Not a valid process")
    run("wait 1", "Not a valid process")
    run("ipc-demo", "IPC round trip verified:")
    run("lsblk", "sys:/ system IDE disk, MyFS3")
    run("blkid", "sys:/ TYPE=MyFS3")
    for cmd in ("jobs", "top", "tasklist", "Get-Process"):
        run(cmd, "PID PPID STATE")
    run("cpustat", "Execution CPUs: 1")
    run("lsof", "PID VOLUME POSITION/SIZE")
    run("mount", "MyFS3  /  system")
    run("umount /data", "File or volume not found")
    run("diskutil", "sys:/ system IDE disk, MyFS3")
    for cmd in ("Stop-Process", "taskkill", "bg", "fg"):
        run(cmd+" 0", "Not a valid process")
    for cmd in ("pgrep", "pkill", "killall"):
        run(cmd+" unused")
    for cmd in ("run", "Start-Process", "nice 1"):
        run(cmd+" /bin/missing", "File or volume not found")
    run("renice 0 1", "Not a valid process")
    run("status", "127")
    run("export JOB fixture")
    run("printenv JOB","fixture")
    run("process-demo", "Started bundled native ELF64")
    run("ps", "PID STATE PIT-TICKS")
    run("thread-demo", "Started two CPU jobs")
    run("threads", "TID STATE PIT-TICKS")
    run("halt", "MyOS halted")
    assert set(registry()) == tested, (set(registry()) - tested, tested - set(registry()))
    print(f"PASS all {len(tested)} registered names", flush=True)


def check_streams(image=IMAGE):
    """Verify exact stream limits, rollback and byte preservation on the IDE disk."""
    full = b"x" * 8192
    inputs = {
        "/full": full, "/over": full + b"y", "/keep": b"original",
        "/binary": b"a\0z", "/rows": b"abc\n" * 1025,
        "/split": b"a" * 511 + "я".encode() + b"z",
        "/huge": b"text\n" * 14500,
    }
    with tempfile.TemporaryDirectory(dir=BUILD) as directory:
        seed = Path(directory) / "streams.img"
        seed.write_bytes(format_image(image.read_bytes(), inputs))
        with CommandVM(seed) as vm:
            vm.ready()
            vm.key("f3")
            vm.expect("Terminal")
            vm.command("cat full | wc -c")
            vm.expect("8192")
            vm.command("cat full > copy")
            vm.command("cat full >> copy")
            vm.command("cat split > utf")
            vm.command("cat binary > raw")
            vm.command("xxd -p binary")
            vm.expect("61007a")
            vm.command("xxd -p split > dump")
            vm.command("hexdump -C split")
            vm.expect("00000200  8f 7a")
            vm.command("cat binary | hexdump -C")
            vm.expect("61 00 7a")
            vm.expect("|a.z|")
            for line, message in (
                ("cat over > keep", "Stream exceeds"),
                ("xxd -p huge > keep", "Stream exceeds"),
                ("cat huge | wc -l > keep", "Stream exceeds"),
                ("cat binary | sort > keep", "without NUL"),
                ("cat rows | uniq > keep", "Maximum 1024 lines"),
                ("cat full missing >> keep", "Not found"),
                ("printf bad%s > keep", "Invalid arguments"),
            ):
                vm.command(line)
                vm.expect(message)
            vm.command("cat keep")
            vm.expect("original")
            vm.command("halt")
            vm.expect("MyOS halted")
            files = inspect_image(vm.disk.read_bytes()).entries
            split = inputs["/split"]
            dump = "".join(split[i:i+8].hex() + "\n" for i in range(0, len(split), 8))
            assert files == {**inputs, "/copy": full * 2, "/utf": split, "/dump": dump.encode(),
                             "/raw": inputs["/binary"]}
    print("PASS stream limits, binary data and failed redirections")


if __name__ == "__main__":
    with CommandVM() as guest:
        guest.ready()
        guest.key("f3")
        guest.expect("Terminal")
        check_commands(guest)
    with CommandVM() as guest:
        guest.ready()
        guest.key("f3")
        guest.expect("Terminal")
        check_syntax(guest)
        print("PASS per-name help and invalid arity")
    check_streams()
