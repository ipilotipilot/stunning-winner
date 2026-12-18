"""Functional Terminal checks using only QEMU virtual keyboard, video memory and COM1."""

from time import monotonic, sleep


def check_terminal(vm):
    """Run after the editor saved /note.txt. Keep that document for the reboot."""
    vm.command("clear")
    vm.command("version")
    vm.expect("MyOS V0.4")
    vm.command("pwd")
    vm.expect("/")
    vm.command("ls")
    vm.expect("note.txt")
    vm.command("cat note.txt")
    vm.expect("Hello MyOS")
    vm.command("meminfo")
    vm.expect("KiB usable")
    vm.command("cpuinfo")
    vm.expect("Long Mode")
    vm.command("uptime")
    vm.expect("Uptime:")
    vm.shot("terminal")

    # Remove characters on both sides of the caret, then edit a recalled line.
    vm.type("echo editqx")
    for key in ("left", "backspace", "delete", "ret"):
        vm.key(key)
    vm.expect("os> echo edit")
    vm.expect("edit")
    vm.key("up")
    vm.type("ed")
    vm.key("ret")
    vm.expect("os> echo edited")
    vm.expect("edited")
    vm.command("help")
    vm.expect("PgUp/PgDn")
    # Compare the terminal viewport in the guest back buffer, excluding the clock.
    def viewport():
        return vm.frame(120 * 640, 250 * 640)

    from test_display import wait_for_idle
    wait_for_idle(vm)
    before = viewport()

    def await_viewport(want_original):
        deadline = monotonic() + 8
        while monotonic() < deadline:
            if (viewport() == before) == want_original:
                return
            sleep(0.02)
        raise AssertionError("Terminal did not repaint the expected scroll position")

    vm.key("pgup")
    await_viewport(False)
    vm.key("pgdn")
    await_viewport(True)

    vm.command("mkdir tmp")
    vm.command("cd tmp")
    vm.command("pwd")
    vm.expect("/tmp")
    vm.command("touch a")
    vm.command("ls")
    vm.expect("a  0 B")
    vm.command("cp /note.txt b")
    vm.command("mv b c")
    vm.command("cat c")
    vm.expect("Hello MyOS")
    vm.command("cat b")
    vm.expect("Not found")
    vm.command("cp c a")
    vm.expect("Already exists")
    vm.command("rm a")
    vm.command("cd ..")
    vm.command("rm tmp")
    vm.expect("Busy or not empty")
    vm.command("rm tmp/c")
    vm.command("rm tmp")
    vm.command("cd tmp")
    vm.expect("Not found")
