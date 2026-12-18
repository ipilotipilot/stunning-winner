"""Exercise the graphical apps via the VM's virtual keyboard and COM1."""


def check_apps(vm):
    """Start with /note.txt selected in Files. Keep it for the reboot test."""

    def submit(text, expected):
        vm.type(text)
        vm.key("ret")
        vm.expect(expected)

    vm.key("f1")
    vm.key("d")
    submit("qa", "FILES created")
    vm.key("ret")
    vm.expect("FILES opened dir")
    vm.key("n")
    submit("draft.txt", "FILES created")
    vm.key("ret")
    vm.expect("ED opened")

    # Exercise both sides of the caret and both ends of a line.
    vm.type("mintxq")
    for key in ("left", "backspace", "delete", "home", "a", "end", "z", "ret"):
        vm.key(key)
    vm.type("blue")
    for key in ("up", "down", "ctrl-s"):
        vm.key(key)
    vm.expect("ED saved")
    vm.key("ctrl-a")
    submit("draft.txt", "Already exists")
    vm.key("esc")
    vm.key("ctrl-a")
    submit("spare.txt", "ED saved")

    # Cancel closing a modified document, then discard edits explicitly.
    vm.key("x")
    vm.key("f9")
    vm.expect("ED discard?")
    vm.key("esc")
    vm.key("ctrl-n")
    vm.expect("ED discard?")
    vm.key("y")
    vm.key("ctrl-o")
    submit("draft.txt", "ED opened")
    vm.key("f9")

    vm.key("f1")
    vm.key("r")
    submit("renamed.txt", "FILES moved")
    vm.key("c")
    submit("copy.txt", "FILES copied")
    vm.key("m")
    submit("/moved.txt", "FILES moved")
    vm.key("backspace")
    vm.key("delete")
    vm.key("ret")
    vm.expect("Busy or not empty")

    vm.key("f3")
    for path in ("/qa/renamed.txt", "/qa/spare.txt", "/moved.txt"):
        vm.command("cat " + path)
        vm.expect("amintz")
        vm.expect("blue")

    vm.key("f1")
    vm.key("ret")
    vm.expect("FILES opened dir")
    for _ in range(2):
        vm.key("delete")
        vm.key("ret")
        vm.expect("FILES removed")
    vm.key("backspace")
    vm.key("f3")
    # Preview 5: these files were moved, not destroyed. Verify the GUI
    # really retained their contents, then purge only our own QA fixtures.
    for name in ("renamed.txt", "spare.txt"):
        vm.command("cat /.Trash/qa/" + name)
        vm.expect("amintz")
        vm.expect("blue")
        vm.command("rm /.Trash/qa/" + name)
    vm.command("rmdir /.Trash/qa")
    vm.command("rmdir /.Trash")
    vm.command("rm /qa")
    vm.command("rm /moved.txt")
    vm.command("ls /qa")
    vm.expect("Not found")
    vm.command("cat /moved.txt")
    vm.expect("Not found")
    vm.key("f1")


def check_apps3(vm):
    """Run on a blank disk and the default display. Inputs go through QMP."""
    from storage import read_files

    def submit(text, expected):
        vm.type(text)
        vm.key("ret")
        vm.expect(expected)

    name = "Рабочий план 2026.txt"
    vm.key("f1")
    vm.key("d")
    submit("lab", "FILES created")
    vm.key("n")
    submit(name, "FILES created")
    vm.key("ret")
    vm.expect("ED opened")
    vm.type("Привет мир")
    vm.key("home")
    for _ in range(6):
        vm.key("shift-right")
    vm.key("ctrl-c")
    vm.expect("ED copied")
    vm.key("end")
    vm.key("ret")
    vm.key("ctrl-v")
    vm.key("ctrl-f")
    submit("Привет", "ED match")
    vm.key("ctrl-g")
    vm.expect("ED match")
    vm.key("ctrl-r")
    submit("мир", "ED match")
    submit("MyOS", "ED replaced")
    vm.key("ctrl-s")
    vm.expect("ED saved")
    expected = "Привет MyOS\nПривет".encode()
    assert read_files(vm.disk)["/" + name] == expected
    vm.shot("editor-utf8")
    vm.key("ctrl-l")
    vm.key("ctrl-x")
    vm.expect("ED copied")
    vm.key("ctrl-v")
    # Double a multiline selection without requiring thousands of QMP events.
    for _ in range(6):
        vm.key("ctrl-l")
        vm.key("ctrl-c")
        vm.expect("ED copied")
        vm.key("end")
        vm.key("ctrl-v")
    vm.key("ctrl-a")
    submit("long text.txt", "ED saved")
    assert read_files(vm.disk)["/long text.txt"] == expected * 64
    vm.key("f9")

    vm.key("f1")
    for x in (345, 420, 105):
        vm.click(x, 126)
        vm.expect("FILES sorted")
    vm.key("ctrl-f")
    submit("план", "FILES filter")
    vm.click(119, 147, "right")
    vm.expect("FILES context")
    vm.shot("files-context")
    vm.click(142, 160)
    vm.expect("ED opened")
    vm.key("end")
    vm.type(" 2")
    vm.key("ctrl-s")
    vm.expect("ED saved")
    expected = "Привет MyOS 2\nПривет".encode()
    assert read_files(vm.disk)["/" + name] == expected
    vm.key("f9")
    vm.key("f1")
    vm.key("esc")
    vm.key("home")
    vm.key("end")
    vm.shot("files-utf8")
    vm.key("f3")
    vm.command("reboot")
    vm.ready()
    vm.key("f2")
    vm.key("ctrl-o")
    submit("long text.txt", "ED opened")
    vm.key("ctrl-s")
    vm.expect("ED saved")
    docs = read_files(vm.disk)
    assert docs["/long text.txt"] == "Привет MyOS\nПривет".encode() * 64
    assert docs["/" + name] == expected


def check_app_limits():
    """Full directory, crossing the old 8 KiB limit, failed opens and ID reuse."""
    import tempfile
    from pathlib import Path
    from vm import VM, IMAGE, BUILD
    from storage import read_files
    from myfs import format_image

    entries = {f"/a{i:03}.txt": b"" for i in range(252)}
    entries.update({
        "/x.txt": b"a\0b",
        "/y.txt": b"\xed\xa0\x80",  # UTF-8 surrogate
        "/z.txt": b"b" * 8193,
        "/zz.txt": b"a" * 8190 + "Ё".encode(),
    })
    with tempfile.TemporaryDirectory(dir=BUILD) as folder:
        source = Path(folder) / "fixture.img"
        source.write_bytes(format_image(IMAGE.read_bytes(), entries))
        with VM(source, memory=4) as vm:
            vm.ready()
            vm.key("f1")
            vm.key("end")
            vm.key("ret")
            vm.expect("ED opened")
            vm.key("end")
            vm.key("x")
            vm.key("ctrl-s")
            vm.expect("ED saved")
            entries["/zz.txt"] += b"x"
            assert read_files(vm.disk) == entries
            for name in ("z.txt", "zz.txt"):
                vm.key("ctrl-o")
                vm.type(name)
                vm.key("ret")
                vm.expect("ED opened")
            for name in ("y.txt", "x.txt"):
                vm.key("ctrl-o")
                vm.type(name)
                vm.key("ret")
                vm.expect("Expected UTF-8 text")
                vm.key("esc")
            vm.key("end")
            vm.key("backspace")
            vm.key("backspace")
            vm.type("Я")
            vm.key("ctrl-s")
            vm.expect("ED saved")
            entries["/zz.txt"] = b"a" * 8190 + "Я".encode()
            assert read_files(vm.disk) == entries

            # Reuse the sole freed ID while the editor holds an unsaved change.
            vm.key("backspace")
            vm.key("f3")
            vm.command("rm /zz.txt")
            vm.command("touch /zz.txt")
            vm.command("rm /x.txt")
            vm.key("f2")
            vm.key("ctrl-s")
            vm.expect("File changed or removed")
            vm.key("ctrl-a")
            vm.type("recovered.txt")
            vm.key("ret")
            vm.expect("ED saved")
            del entries["/x.txt"]
            entries["/zz.txt"] = b""
            entries["/recovered.txt"] = b"a" * 8190
            assert read_files(vm.disk) == entries


def check_large_documents():
    """Grow a Cyrillic file beyond 128 KiB, test discard prompts and volume limits."""
    from pathlib import Path
    from tempfile import TemporaryDirectory
    from vm import VM, IMAGE, BUILD
    from storage import read_files
    from myfs import format_image, CLUSTERS, SECTOR

    unit = "Текст на новой строке\n".encode()
    original = unit * 2048
    assert len(original) > 65536
    with TemporaryDirectory(dir=BUILD) as folder:
        source = Path(folder) / "large.img"
        source.write_bytes(format_image(IMAGE.read_bytes(), {"/memo.txt": original}))
        with VM(source, memory=8) as vm:
            vm.ready()
            vm.key("f1")
            vm.key("ret")
            vm.expect("ED opened")
            vm.key("ctrl-l")
            vm.key("ctrl-c")
            vm.expect("ED copied")
            vm.key("end")
            vm.key("ctrl-v")
            vm.type("Конец")
            vm.key("ctrl-n")
            vm.expect("ED discard?")
            vm.key("esc")
            vm.key("ctrl-a")
            vm.type("large.txt")
            vm.key("ret")
            vm.expect("ED saved")
            vm.shot("editor-large")
            saved = original * 2 + "Конец".encode()
            assert len(saved) > 128 * 1024
            assert read_files(vm.disk) == {"/memo.txt": original, "/large.txt": saved, "/.myos-input.p4": b"INP4\x00\x03\x02"}
            vm.key("f3")
            vm.command("reboot")
            vm.ready()
            vm.key("f2")
            vm.key("ctrl-o")
            vm.type("large.txt")
            vm.key("ret")
            vm.expect("ED opened")
            vm.key("ctrl-r")
            vm.type("Конец")
            vm.key("ret")
            vm.expect("ED match")
            vm.type("Готово")
            vm.key("ret")
            vm.expect("ED replaced")
            vm.key("ctrl-s")
            vm.expect("ED saved")
            final = original * 2 + "Готово".encode()
            assert read_files(vm.disk) == {"/memo.txt": original, "/large.txt": final, "/.myos-input.p4": b"INP4\x00\x03\x02"}

        # A document occupying every cluster is readable. Growing it is
        # rejected before the text changes. A full-size rewrite needs
        # scratch clusters, so preserve the original on that error too.
        full = b"x" * (CLUSTERS * SECTOR)
        source.write_bytes(format_image(IMAGE.read_bytes(), {"/full.txt": full}))
        # With 4 MiB one full document fits, but a second buffer of the same
        # size would exhaust the heap. A failed Cut must leave all text intact.
        with VM(source, memory=4) as vm:
            vm.ready()
            vm.key("f1")
            vm.key("ret")
            vm.expect("ED opened")
            vm.key("ctrl-l")
            vm.key("ctrl-x")
            vm.expect("Not enough memory. Text unchanged.")
            vm.key("esc")
            vm.key("x")
            vm.expect("Document exceeds MyFS3 capacity.")
            vm.key("ctrl-n")
            vm.type("ok")
            vm.key("ctrl-l")
            vm.key("ctrl-c")
            vm.expect("ED copied")
            assert read_files(vm.disk) == {"/full.txt": full}
        with VM(source, memory=16) as vm:
            vm.ready()
            vm.key("f1")
            vm.key("ret")
            vm.expect("ED opened")
            vm.key("x")
            vm.expect("Document exceeds MyFS3 capacity.")
            vm.key("delete")
            vm.key("ctrl-s")
            vm.expect("Volume full")
            assert read_files(vm.disk) == {"/full.txt": full}
            vm.key("ctrl-l")
            vm.type("small")
            vm.key("f3")
            vm.command("touch empty.txt")
            vm.key("f2")
            vm.key("ctrl-s")
            vm.expect("Volume full")
            vm.key("f9")
            vm.expect("ED discard?")
            vm.key("y")
            assert read_files(vm.disk) == {"/full.txt": full, "/empty.txt": b""}


def check_adaptive_windows():
    """Use guest mouse hit tests beyond the old list, row and column limits."""
    from pathlib import Path
    from tempfile import TemporaryDirectory
    from vm import VM, IMAGE, BUILD
    from storage import read_files
    from myfs import format_image
    from test_integration import preview
    from test_display import wait_for_idle

    lines = [f"{i:02} " + "текст " * 13 + "\n" for i in range(32)]
    doc = "".join(lines).encode()
    files = {f"/{n:02}.txt": doc for n in range(20)}
    with TemporaryDirectory(dir=BUILD) as folder:
        source = Path(folder) / "resize.img"
        source.write_bytes(format_image(IMAGE.read_bytes(), files))
        with VM(source, memory=16) as vm:
            vm.ready()
            vm.key("f5")
            vm.expect("Settings")
            preview(vm, (1024, 768, 24))
            vm.key("ret")
            vm.expect("Display confirmed")
            vm.key("f9")
            vm.key("f1")
            vm.expect("Files")
            wait_for_idle(vm)
            # At 1024x768 Files has 18 rows. The new, real settings file
            # sorts before 00.txt, so 16.txt is now the eighteenth row.
            settings = b"MD04\x00\x04\x00\x03\x18\x04\x00\x00"
            assert read_files(vm.disk)["/.myos-display.p4"] == settings
            for _ in range(2):
                vm.click(126 + 52, 135 + 76 + 17 * 18 + 5)
            vm.expect("ED opened")
            wait_for_idle(vm)
            # The editor now exposes 28 rows and 76 columns. Insert in the
            # 23rd line, well outside the old 16x52 client area.
            vm.click(176 + 52 + 60 * 8, 148 + 58 + 22 * 12 + 4)
            vm.key("x")
            vm.click(176 + 154, 148 + 14)
            vm.expect("ED saved")
            lines[22] = lines[22][:60] + "x" + lines[22][60:]
            files["/16.txt"] = "".join(lines).encode()
            assert read_files(vm.disk) == {**files, "/.myos-display.p4": settings}
            vm.key("f12")
            vm.expect("Display restored")
            vm.mouse = (320, 240)
            wait_for_idle(vm)
            vm.key("ctrl-s")
            vm.expect("ED saved")
            assert read_files(vm.disk) == files


if __name__ == "__main__":
    from vm import VM
    with VM(memory=4) as guest:
        guest.ready()
        check_apps3(guest)
    check_app_limits()
    check_large_documents()
    check_adaptive_windows()
    print("PASS Files, UTF-8, document growth, stale IDs, and MyFS3 capacity")
