"""Cold-boot pointer regression. All simulated input goes to the guest through QMP."""
import socket
import time

from vm import VM, IMAGE
from test_display import wait_for_idle


def rel(vm, dx, dy):
    # One input synchronization frame with two independent relative axes.
    vm.qmp("input-send-event", events=[
        {"type": "rel", "data": {"axis": "x", "value": dx}},
        {"type": "rel", "data": {"axis": "y", "value": dy}},
    ])


def cursor(vm, bar):
    """Observe the presented pointer, not VM.mouse (which records requested input)."""
    wait_for_idle(vm)
    vm.qmp("stop")
    try:
        # The safe, native starting mode is 640x480x8. The desktop back buffer
        # is deliberately cursor-free; only the presented scanout has a pointer.
        count = 640 * 480
        shadow = vm.frame(0, count)
        displayed = vm.ram(bar, count)
    finally:
        vm.qmp("cont")
    changed = [divmod(i, 640) for i, (a, b) in enumerate(zip(shadow, displayed)) if a != b]
    assert changed, "no pointer visible in VGA scanout"
    y = min(row for row, col in changed)
    x = min(col for row, col in changed)
    assert max(row for row, col in changed) - y < 64 and max(col for row, col in changed) - x < 64
    return x, y


def expect_cursor(vm, bar, expected):
    end = time.monotonic() + 2.5
    while True:
        actual = cursor(vm, bar)
        if expected == actual:
            return actual
        if time.monotonic() >= end:
            raise AssertionError(f"VGA pointer: expected {expected}, observed {actual}")
        time.sleep(0.01)


def cold_boot(image=IMAGE):
    # Each quadrant is the FIRST motion of a separate fresh desktop; no
    # warm-up clicks, mode switches, fake guest RAM writes or keyboard input.
    for delta in [(47, 29), (-43, 31), (-53, -37), (41, -33)]:
        with VM(source=image, memory=32) as vm:
            vm.ready()
            # Use enumerated VGA BAR, not a helper's expected position.
            bar = vga_bar(vm)
            x, y = cursor(vm, bar)
            assert (x, y) == (320, 240), (x, y)
            for dx, dy in [delta, (26, 0), (0, -19), (-17, 18)]:
                rel(vm, dx, dy)
                x, y = x + dx, y + dy
                expect_cursor(vm, bar, (x, y))
            print(f"PASS first motion {delta}, then horizontal, vertical, diagonal; observed x={x}, y={y}")


def vga_bar(vm):
    devices = vm.qmp("query-pci")[0]["devices"]
    vga = next(d for d in devices if d["class_info"]["class"] == 768)
    return next(r["address"] for r in vga["regions"] if r["bar"] == 0)


def hmp(vm, cmd):
    return vm.qmp("human-monitor-command", **{"command-line": cmd}).strip()


def port_in(vm, port):
    result = hmp(vm, f"i /b {port:#x}")
    return int(result.split(" = ")[1], 16)


def port_out(vm, port, value):
    assert not hmp(vm, f"o /b {port:#x} {value:#x}")


def aux_byte(vm):
    status = port_in(vm, 0x64)
    assert status & 0x21 == 0x21, f"missing auxiliary device reply (status={status:#x})"
    return port_in(vm, 0x60)


def aux_command(vm, value):
    port_out(vm, 0x64, 0xd4)
    port_out(vm, 0x60, value)
    assert aux_byte(vm) == 0xfa, f"command {value:#x} not acknowledged"


def rsp(conn, payload):
    """Minimal GDB remote protocol for a hardware execution breakpoint; no RAM writes."""
    body = payload.encode("ascii")
    conn.sendall(b"$" + body + b"#" + f"{sum(body)%256:02x}".encode("ascii"))

    def read_exact(n):
        data = bytearray()
        while len(data) < n:
            part = conn.recv(n - len(data))
            if not part:
                raise RuntimeError("QEMU debugger disconnected")
            data.extend(part)
        return bytes(data)

    assert read_exact(1) == b"+"
    assert read_exact(1) == b"$"
    reply = bytearray()
    while (c := read_exact(1)) != b"#":
        reply += c
    assert int(read_exact(2), 16) == sum(reply) % 256
    conn.sendall(b"+")
    return bytes(reply)


def inherited_mouse(image=IMAGE, second_rate=100):
    # Simulate what firmware can leave behind. Stop before the unmodified
    # guest's first kernel instruction and configure the *emulated device*,
    # never its guest-memory driver. The test disk and BIOS still boot normally.
    with socket.create_server(("127.0.0.1", 0), family=socket.AF_INET) as listener:
        listener.settimeout(8)
        port = listener.getsockname()[1]
        opts = ("-S", "-chardev", f"socket,id=mousegdb,host=127.0.0.1,port={port}",
                "-gdb", "chardev:mousegdb")
        with VM(source=image, memory=32, extra=opts) as vm:
            conn, _ = listener.accept()
            with conn:
                conn.settimeout(8)
                assert rsp(conn, "Z1,100000,1") == b"OK"
                assert rsp(conn, "c")[:3] in (b"T05", b"S05")
                port_out(vm, 0x64, 0xa8)  # enable auxiliary PS/2 port
                aux_command(vm, 0xf5)     # keep reporting off during configuration
                for rate in (200, second_rate, 80):
                    aux_command(vm, 0xf3)
                    aux_command(vm, rate)
                aux_command(vm, 0xf2)
                device_id = aux_byte(vm)
                assert device_id == (3 if second_rate == 100 else 4)
                assert rsp(conn, "z1,100000,1") == b"OK"
                assert rsp(conn, "D") == b"OK"
            vm.ready()
            bar = vga_bar(vm)
            expect_cursor(vm, bar, (320, 240))
            # Wheel-up produces a fourth byte with the usual header bit set.
            # A 3-byte parser mistakes it for the next header and loses axes.
            vm.qmp("input-send-event", events=[
                {"type": "btn", "data": {"button": "wheel-up", "down": True}},
                {"type": "btn", "data": {"button": "wheel-up", "down": False}}])
            rel(vm, -39, 27)
            expect_cursor(vm, bar, (281, 267))
            rel(vm, 18, -33)
            expect_cursor(vm, bar, (299, 234))
            print(f"PASS inherited device ID {device_id}: wheel + two diagonals, real VGA (299, 234)")


def overflow_axes(image=IMAGE):
    with VM(source=image, memory=32) as vm:
        vm.ready()
        bar = vga_bar(vm)
        expect_cursor(vm, bar, (320, 240))
        # PS/2 motion via QMP usually splits long motion into valid packets.
        # D3h exercises the guest IRQ path for hardware overflow flags, without
        # bypassing that path by modifying a queue or coordinates in guest RAM.
        for packet, expected in [((0x48, 0x7f, 17), (320, 223)),
                                 ((0x98, 0xe9, 0x7f), (297, 223))]:
            for byte in packet:
                port_out(vm, 0x64, 0xd3)
                port_out(vm, 0x60, byte)
                deadline = time.monotonic() + 1
                while port_in(vm, 0x64) & 1:
                    if time.monotonic() > deadline:
                        raise AssertionError("guest did not read an injected i8042 byte")
            expect_cursor(vm, bar, expected)
        print("PASS per-axis overflow through i8042 IRQs: VGA (320, 223), (297, 223)")


if __name__ == "__main__":
    cold_boot()
    inherited_mouse()
    inherited_mouse(second_rate=200)
    overflow_axes()
