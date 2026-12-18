"""Private Linux SDL/X11/XTEST recapture, no QMP input injection."""
import argparse
import os
from pathlib import Path
import secrets
import subprocess as sp
import tempfile
import time

from vm import VM, IMAGE
from test_mouse_v05 import vga_bar
from pointer_scanout_p4 import observed_cursor, expect_cursor


def run(cmd, **kwargs):
    return sp.check_output(cmd, text=True, timeout=7, **kwargs).strip()


def until(fun, n=5):
    end = time.monotonic() + n
    err = None
    while time.monotonic() < end:
        try:
            if value := fun():
                return value
        except sp.CalledProcessError as e:
            err = e
        time.sleep(0.035)
    raise AssertionError(f"SDL/X11 did not reach expected state: {err}")



def test(image, cycles, display_number):
    with tempfile.TemporaryDirectory() as work:
        authority = Path(work) / "xauth"
        with authority.open("xb"):
            pass
        authority.chmod(0o600)
        address = f"127.0.0.1:{display_number}"
        run(["xauth", "-f", str(authority), "add", address,
             "MIT-MAGIC-COOKIE-1", secrets.token_hex(16)])
        private = dict(os.environ, XAUTHORITY=str(authority), DISPLAY=address, SDL_VIDEODRIVER="x11")
        with (Path(work) / "xvfb.log").open("w+") as xlog:
            xserver = sp.Popen(["Xvfb", f":{display_number}", "-screen", "0", "1280x900x24",
                                "-auth", str(authority), "-listen", "tcp", "-nolisten", "unix",
                                "-nolisten", "local"], env=private, stdout=xlog, stderr=xlog)
            old = {k: os.environ.get(k) for k in ("XAUTHORITY", "DISPLAY", "SDL_VIDEODRIVER")}
            os.environ.update({k: private[k] for k in old})
            try:
                def x(*a):
                    return run(["xdotool", *map(str, a)], stderr=sp.DEVNULL)

                until(lambda: x("getdisplaygeometry") if xserver.poll() is None else None)
                with VM(source=image, memory=32, display="sdl,gl=off") as vm:
                    vm.ready()
                    window = until(lambda: x("search", "--onlyvisible", "--name", "QEMU").splitlines()[0])
                    title = lambda: x("getwindowname", window)

                    def click_window():
                        x("windowfocus", window, "mousemove", "--window", window, 290, 200, "click", 1)

                    def grab_state(grabbed):
                        return until(lambda: title() if ("exit grab" in title().lower()) == grabbed else None)

                    def relative(dx, dy):
                        x("mousemove_relative", "--", dx, dy)

                    click_window()
                    print("SDL window:", title(), x("getwindowgeometry",window), flush=True)
                    grabbed_title = grab_state(True)
                    bar = vga_bar(vm)
                    initial = until(lambda: observed_cursor(vm, bar))
                    expected = initial
                    for i in range(cycles):
                        # Keep the modifiers down until SDL's hotkey handler
                        # has sampled its live modifier state, as a human does.
                        x("keydown", "Control_L", "keydown", "Alt_L", "keydown", "g")
                        try:
                            ungrabbed_title = grab_state(False)
                        finally:
                            x("keyup", "g", "keyup", "Alt_L", "keyup", "Control_L")
                        relative(13, 9)
                        expect_cursor(vm, bar, expected)
                        click_window()
                        grab_state(True)
                        sign = 1 if i % 2 == 0 else -1
                        for dx, dy in ((27*sign, 0), (0, 15*sign), (-27*sign, -15*sign)):
                            relative(dx, dy)
                            expected = (expected[0]+dx, expected[1]+dy)
                            expect_cursor(vm, bar, expected)
                        if (i+1) % 25 == 0:
                            print(f"PASS {i+1} SDL release/recapture cycles (XTEST, x/y/diagonal, VGA scanout)", flush=True)
                    assert expected == initial
                    print(f"SDL titles prove capture state: {grabbed_title!r} / {ungrabbed_title!r}")
            finally:
                for k, v in old.items():
                    if v is None:
                        os.environ.pop(k, None)
                    else:
                        os.environ[k] = v
                if xserver.poll() is None:
                    xserver.terminate()
                    try:
                        xserver.wait(timeout=3)
                    except sp.TimeoutExpired:
                        xserver.kill()
                        xserver.wait()
                xlog.seek(0)
                if debug := xlog.read().strip():
                    print("Xvfb:", debug)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--image", type=Path, default=IMAGE)
    p.add_argument("--cycles", type=int, default=100, choices=range(1,1001))
    p.add_argument("--display-number", type=int, default=28, choices=range(20,100))
    a = p.parse_args()
    test(a.image.resolve(), a.cycles, a.display_number)
