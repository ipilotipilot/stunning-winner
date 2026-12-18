"""Exercise the quick start, mode switching, clipboard and document conflicts."""
from vm import ROOT, VM
from myfs import inspect_image
from test_display import compare, wait_for_idle, inventory


def choose(vm, target):
    """Select a checked configuration by its actual position in Settings."""
    modes = [m for m in inventory(vm)["modes"] if m["valid"]]
    vm.key("home")
    for mode in modes:
        if (mode["width"], mode["height"], mode["bits"]) == target:
            return mode
        vm.key("down")
    raise AssertionError(("Mode missing from QEMU Standard VGA", target))


def preview(vm, target):
    mode = choose(vm, target)
    vm.key("ret")
    vm.expect("Display test")
    w, h, depth = target
    vm.expect(f"{w}x{h}  {depth} bpp")
    vm.mouse = max(w, 640)//2, max(h, 480)//2
    wait_for_idle(vm)
    return mode


def check_quick_start():
    with VM(memory=8) as vm:
        vm.ready()
        vm.key("f3")
        vm.expect("Terminal")
        vm.command("mkdir work")
        vm.command("cd work")
        vm.command('echo "Привет, MyOS" > "Мой файл.txt"')
        vm.command('echo "MyOS V0.4" >> "Мой файл.txt"')
        vm.command('Get-Content "Мой файл.txt"')
        vm.expect("Привет, MyOS\r\nMyOS V0.4")
        vm.command('cat "Мой файл.txt" | grep MyOS | wc -l')
        vm.expect("\r\n2\r\n")
        vm.command("dir")
        vm.expect("Мой файл.txt  29 B")
        vm.command("fsck")
        vm.expect("MyFS3: OK")
        wait_for_idle(vm)
        vm.shot("terminal-example")
        vm.click(472, 11)
        vm.expect("Settings")
        preview(vm, (1024, 768, 24))
        vm.click(254 + (1024-640)//2, 256 + (768-480)//2)
        vm.expect("Display confirmed")
        vm.key("f9")
        vm.move(858, 393)
        wait_for_idle(vm)
        vm.shot("terminal-1024x768")
        vm.key("f12")
        vm.expect("Display restored")
        vm.mouse = (320, 240)
        vm.command('open "Мой файл.txt"')
        vm.expect("ED opened")
        vm.key("ctrl-l")
        vm.key("ctrl-c")
        vm.key("f3")
        vm.command("pbpaste > clip.txt")
        vm.command("printf draft | pbcopy")
        vm.key("f2")
        vm.key("ctrl-l")
        vm.key("ctrl-v")
        vm.key("f3")
        vm.command('Set-Content "Мой файл.txt" newer')
        vm.key("f2")
        vm.key("ctrl-s")
        vm.expect("File changed or removed")
        vm.key("ctrl-a")
        vm.type("/draft.txt")
        vm.key("ret")
        vm.expect("ED saved")
        vm.key("f3")
        vm.command("halt")
        vm.expect("MyOS halted")
        assert inspect_image(vm.disk.read_bytes()).entries == {
            "/work": None,
            "/work/Мой файл.txt": b"newer",
            "/work/clip.txt": "Привет, MyOS\nMyOS V0.4\n".encode(),
            "/draft.txt": b"draft",
            "/.myos-input.p4": b"INP4\x00\x03\x02",
        }
    print("PASS quick start, Settings, clipboard and protection from conflicting writes")


def check_about(vm):
    """Match architecture, memory and mode glyphs in the actual 2x window."""
    wait_for_idle(vm)
    vm.shot("about-scale-2")
    from test_display_v05 import glyph, check_outline
    frame = vm.frame(0, 1280 * 1024)
    # About starts at (136, 50+16), with a 28-unit title bar in a 640x512 UI.
    def check_line(x, y, text, color):
        edges = 0
        for cell, char in enumerate(text):
            if char == " ":
                continue
            left = 2 * (136+x+cell*8)
            top = 2 * (94+y)
            rows = [frame[row*1280+left:row*1280+left+16] for row in range(top,top+24)]
            edges += check_outline(rows,glyph(ord(char)),2,color,8 if y==30 else 0,require_edge=False)
        # Pixel-aligned glyphs (e.g. a tightened hyphen) can have no partial samples.
        # Every pixel of each glyph is still compared, and the line as a whole uses AA.
        assert edges > 0
    check_line(66, 30, "x86-64  /  Long Mode  /  MyFS3", 3)
    for y, prefix in ((119, "RAM: "), (141, "Kernel: ")):
        label = next(line for line in vm.output().splitlines() if line.startswith(prefix))
        check_line(16, y, label, 1)
    check_line(16, 241, "1280x1024  8 bpp", 3)


def check_scale():
    with VM(memory=16) as vm:
        vm.ready()
        vm.key("f5")
        vm.expect("Settings")
        mode = preview(vm, (1280, 1024, 8))
        vm.key("ret")
        vm.expect("Display confirmed")
        wait_for_idle(vm)
        vm.key("f9")
        wait_for_idle(vm)
        normal = vm.frame(0, 1280 * 54)
        for _ in range(4):
            vm.key("f11")
            vm.expect("UI scale changed")
        wait_for_idle(vm)
        scaled = vm.frame(0, 1280 * 54)
        assert normal != scaled
        # The logo and system menu occupy the same upper-left logical
        # coordinates at both scales. Verify the still pixel-aligned logo, then the native outline label.
        for y in range(26):
            expected = normal[y*1280:y*1280 + 32]
            for dy in (0, 1):
                start = (y*2 + dy) * 1280
                assert scaled[start:start+64:2] == expected
                assert scaled[start+1:start+64:2] == expected
        assert any(
            scaled[(2*y)*1280+2*x:(2*y)*1280+2*x+2] != bytes([normal[y*1280+x]])*2
            for y in range(7,19) for x in range(36,68)
        ), "System menu text must be rasterized again at 2x"
        vm.shot("desktop-scale-2")
        vm.click(2 * 39, 2 * 10)
        vm.click(2 * 74, 2 * 38)
        vm.expect("About MyOS")
        check_about(vm)
        vm.key("f9")
        vm.key("f11")
        vm.expect("UI scale changed")
        wait_for_idle(vm)
        assert vm.frame(0, 92) == normal[:92]
        vm.move(1279, 1023)
        wait_for_idle(vm)
        compare(vm, mode, mode["framebuffer"])
        vm.key("f12")
        vm.expect("Display restored")
    print("PASS 2x UI, About, mouse hit testing and bottom-right cursor clipping")


def check_low_memory():
    with VM(memory=4) as vm:
        vm.ready()
        vm.key("f11")
        vm.expect("125% requires 800x600")
        vm.key("f5")
        vm.expect("Settings")
        choose(vm, (3840, 2160, 16))
        vm.key("ret")
        vm.expect("Display reverted")
        vm.expect("640x480  8 bpp")
        vm.mouse = (320, 240)
        wait_for_idle(vm)
        # Reuse RAM after allocation rollback and cancel by mouse.
        preview(vm, (800, 600, 8))
        vm.click(385 + (800-640)//2, 256 + (600-480)//2)
        vm.expect("Display reverted")
        vm.expect("640x480  8 bpp")
        vm.mouse = (320, 240)
        wait_for_idle(vm)
        safe = choose(vm, (640, 480, 8))
        wait_for_idle(vm)
        compare(vm, safe, safe["framebuffer"])
    print("PASS 4 MiB mode allocation rollback, retry and mouse cancellation")


def run():
    check_quick_start()
    check_scale()
    check_low_memory()


if __name__ == "__main__":
    run()
