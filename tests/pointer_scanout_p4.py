"""Read the center of the native 640x480x8 VGA without stopping input delivery."""
import time

def observed_cursor(vm, bar):
    # Do not stop a running VM: QEMU can discard SDL events serviced during
    # a stopped state. Sample only the middle area, clear of clock and Dock.
    width, y0, y1 = 640, 100, 370
    addr, count = width*y0, width*(y1-y0)
    shadow = vm.frame(addr, count)
    scanout = vm.ram(bar+addr, count)
    changed = [divmod(i, width) for i, (a, b) in enumerate(zip(shadow, scanout)) if a != b]
    if changed:
        y = min(row for row, col in changed)
        x = min(col for row, col in changed)
        if max(row for row, col in changed)-y < 64 and max(col for row, col in changed)-x < 64:
            return x, y+y0
    return None


def expect_cursor(vm, bar, expected):
    end = time.monotonic() + 3
    actual = None
    while time.monotonic() < end:
        actual = observed_cursor(vm, bar)
        if actual == expected:
            return actual
        time.sleep(0.02)
    raise AssertionError(f"VGA pointer expected {expected}, observed {actual}")


def cursor(vm,bar):
    end=time.monotonic()+3
    while time.monotonic()<end:
        pos=observed_cursor(vm,bar)
        if pos is not None:
            return pos
        time.sleep(0.01)
    raise AssertionError("no coherent visible 640x480 VGA cursor sample")
