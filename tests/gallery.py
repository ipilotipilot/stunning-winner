"""Capture actual multi-window desktops with guest PS/2 input only."""
from vm import VM
from test_integration import preview
from test_display import wait_for_idle, compare


def drag(vm, old, new):
    vm.move(old[0]+122, old[1]+13)
    vm.button(True)
    vm.expect("Window drag")
    vm.move(new[0]+122, new[1]+13)
    vm.button(False)
    wait_for_idle(vm)


def run():
    with VM(memory=16) as vm:
        vm.ready()
        vm.key("f5")
        vm.expect("Settings")
        mode = preview(vm, (1280,720,32))
        vm.key("ret")
        vm.expect("Display confirmed")
        wait_for_idle(vm)
        vm.key("f9")
        vm.key("f3")
        vm.expect("Terminal")
        wait_for_idle(vm)
        drag(vm,(290,121),(48,83))
        for command in ("uname -a","lscpu","lspci","vmstat","free -b","fsck"):
            vm.command(command)
        vm.expect("MyFS3: OK")
        vm.key("f4")
        vm.expect("About MyOS")
        wait_for_idle(vm)
        drag(vm,(456,170),(753,228))
        vm.move(683,418)
        wait_for_idle(vm)
        compare(vm,mode,mode["framebuffer"])
        vm.shot("desktop-native")
        print("PASS 1280x720 native desktop, diagnostics, multiple windows and cursor")


if __name__=="__main__":
    run()
