"""Verify every native V0.4 display choice using the guest frame and QEMU PCI BAR0."""
import hashlib
import json
import re
import struct
import time

from vm import VM, ROOT, BUILD

SCREENSHOTS = {(320, 200, 16), (640, 480, 8), (800, 600, 15), (1024, 768, 24),
               (1280, 720, 32), (1280, 1024, 8), (1600, 900, 16), (1920, 1080, 32)}


def inventory(vm):
    """Read BootInfo v4 and the current kernel's own per-mode decisions."""
    info = vm.ram(0x5000, 128)
    assert info[:4] == b"MY64" and struct.unpack_from("<I", info, 4)[0] == 4
    address, count = struct.unpack_from("<II", info, 44)
    vram, = struct.unpack_from("<I", info, 64)
    assert address == 0x5A00 and 0 < count <= 256
    data = vm.ram(address, count * 32)
    fields = ("mode", "width", "height", "pitch", "bits", "model", "attributes",
              "framebuffer", "red", "green", "blue", "planes", "valid")
    modes = []
    for n in range(count):
        raw = struct.unpack_from("<HHHHBBHIHHHBxI", data, n * 32)
        modes.append(dict(zip(fields, raw)))
    return {"vram_kib": vram // 1024, "modes": modes}


def wait_for_idle(vm):
    end = time.monotonic() + 8
    while time.monotonic() < end:
        state = vm.qmp("human-monitor-command", **{"command-line": "info registers"})
        if "HLT=1" in state and "CS =0018" in state:
            return
        time.sleep(0.015)
    raise AssertionError("Guest did not finish drawing")


def rejection(mode, bar):
    """Independent check of every firmware entry, including rejected modes."""
    w, h, bits = (mode[k] for k in ("width", "height", "bits"))
    if mode["mode"] < 0x100:
        return "legacy VGA"
    if mode["attributes"] & 0x99 != 0x99 or mode["framebuffer"] != bar["address"]:
        return "no matching PCI linear framebuffer"
    if mode["planes"] != 1 or mode["model"] != (4 if bits == 8 else 6):
        return "unsupported memory model"
    if not (320 <= w <= 4096 and 200 <= h <= 4096 and w % 8 == 0):
        return "geometry"
    masks = {15: (0x0A05, 0x0505, 5), 16: (0x0B05, 0x0506, 5),
             24: (0x1008, 0x0808, 8), 32: (0x1008, 0x0808, 8)}
    if bits != 8 and tuple(mode[k] for k in ("red", "green", "blue")) != masks.get(bits):
        return "unsupported color format"
    if w * ((bits+7)//8) != mode["pitch"] or mode["pitch"] * h > bar["size"]:
        return "stride or VRAM"
    return None


def assets():
    video = (ROOT / "graphics/video.asm").read_text(encoding="utf-8")
    declarations = video.split("palette:")[1].split("palette_end:")[0]
    rgb = bytes(map(int, re.findall(r"\d+", re.sub(r";[^\n]*", "", declarations))))
    sprite = re.findall(r"'([.Xo]{12})'", video.split("cursor_shape:")[1])
    assert len(rgb) % 3 == 0 and len(sprite) == 16
    return list(zip(rgb[0::3], rgb[1::3], rgb[2::3])), sprite


COLORS, SPRITE = assets()


def native_color(mode, index):
    if mode["bits"] == 8:
        return bytes([index])
    value = 0
    for channel, component in zip(("red", "green", "blue"), COLORS[index]):
        mask = mode[channel]
        value |= (component >> (8 - (mask & 255))) << (mask >> 8)
    return value.to_bytes((mode["bits"] + 7) // 8, "little")


def visible_area(shadow, w, h, mouse):
    """Compose the cursor in the shadow copy and crop only small panned modes."""
    mx, my = mouse
    fw, fh = max(w, 640), max(h, 480)
    for dy, row in enumerate(SPRITE):
        for dx, dot in enumerate(row):
            if dot != "." and mx+dx < fw and my+dy < fh:
                shadow[(my + dy) * fw + mx + dx] = int(dot == "X")
    if w == fw and h == fh:
        return shadow
    x0 = min(fw-w, max(mx-w//2, 0))
    y0 = min(fh-h, max(my-h//2, 0))
    return b"".join(shadow[y*fw + x0:y*fw + x0 + w] for y in range(y0, y0+h))


def compare(vm, mode, vram, guard=None):
    """Compare every active framebuffer byte, including the moved cursor."""
    w, h, pitch, bits = (mode[k] for k in ("width", "height", "pitch", "bits"))
    guard_size = len(guard) if guard is not None else 0
    vm.qmp("stop")
    try:
        shadow = bytearray(vm.frame(0, max(w, 640) * max(h, 480)))
        rendered = vm.ram(vram, pitch * h + guard_size)
        vm.qmp("screendump", filename="mode.ppm")
    finally:
        vm.qmp("cont")
    if guard is not None:
        assert rendered[pitch * h:] == guard, ("overrun", mode)
    view = visible_area(shadow, w, h, vm.mouse)
    assert len(view) == w*h and max(view) < len(COLORS)
    pixels = [native_color(mode, i) for i in range(len(COLORS))]
    stride = (bits+7)//8
    assert pitch >= w * stride
    for plane in range(stride):
        table = bytes(pixel[plane] for pixel in pixels).ljust(256, b"\0")
        expected = view.translate(table)
        if pitch == w * stride:
            actual = rendered[plane:pitch*h:stride]
        else:
            actual = b"".join(rendered[y*pitch + plane:y*pitch + w*stride:stride]
                              for y in range(h))
        if actual != expected:
            pos = next(i for i, (a, b) in enumerate(zip(actual, expected)) if a != b)
            raise AssertionError((mode, "pixel mismatch", pos % w, pos // w, plane,
                                  actual[pos], expected[pos]))

    # Compare one displayed RGB sample for every palette entry used. This
    # independently checks DISPI depth and the DAC, even on small displays.
    with (vm.work / "mode.ppm").open("rb") as screen:
        assert screen.readline().strip() == b"P6"
        assert screen.readline().split() == [str(w).encode(), str(h).encode()]
        assert screen.readline().strip() == b"255"
        rgb = screen.read()
    assert len(rgb) == w*h*3
    for index, expected in enumerate(COLORS):
        pos = view.find(bytes([index]))
        if pos >= 0:
            actual = rgb[3*pos:3*pos+3]
            assert all(abs(a-b) < 9 for a, b in zip(actual, expected)), (
                mode, "RGB", index, pos % w, pos // w, tuple(actual), expected)


def run():
    with VM(memory=32) as vm:
        vm.ready()
        report = inventory(vm)
        report["image_sha256"] = hashlib.sha256(vm.disk.read_bytes()).hexdigest()
        report["guest_mib"] = 32
        report["qemu"] = vm.qmp("query-version")["package"]
        devices = vm.qmp("query-pci")[0]["devices"]
        vga = next(d for d in devices if d["class_info"]["class"] == 768)
        bar = next(r for r in vga["regions"] if r["bar"] == 0)
        assert bar["size"] == report["vram_kib"] * 1024
        for mode in report["modes"]:
            reason = rejection(mode, bar)
            assert mode["valid"] == int(reason is None), (mode, reason)
            if reason:
                mode["reason"] = reason
        vm.key("f5")
        vm.expect("Settings")
        vm.key("home")
        modes = [m for m in report["modes"] if m["valid"] == 1]
        assert modes
        for index, mode in enumerate(modes):
            w, h, bits = mode["width"], mode["height"], mode["bits"]
            assert mode["framebuffer"] == bar["address"]
            assert mode["planes"] == 1 and mode["attributes"] & 0x99 == 0x99
            assert bits in (8, 15, 16, 24, 32)
            if index:
                vm.key("down")
            wait_for_idle(vm)
            end = mode["pitch"]*h
            assert 0 < end <= bar["size"]
            count = min(1024, bar["size"] - end)
            guard = vm.ram(bar["address"] + end, count) if count else b""
            vm.key("ret")
            vm.expect("Display test")
            vm.expect(f"{w}x{h}  {bits} bpp")
            vm.mouse = max(w, 640)//2, max(h, 480)//2
            wait_for_idle(vm)
            if w < 640 or h < 480:
                compare(vm, mode, bar["address"], guard)
            vm.key("ret")
            vm.expect("Display confirmed")
            wait_for_idle(vm)
            mx, my = vm.mouse
            vm.move(mx + (17 if index % 2 else -17), my + 11)
            if (w, h, bits) == (320, 200, 16):
                vm.move(234, 212)
            wait_for_idle(vm)
            compare(vm, mode, bar["address"], guard)
            if (w, h, bits) in SCREENSHOTS:
                vm.shot(f"display-{w}x{h}-{bits}")
            mode["verified"] = True
            if index % 10 == 0:
                print(f"{index+1}/{len(modes)} checked through {w}x{h}x{bits}", flush=True)

        vm.key("f12")
        vm.expect("Display restored")
        vm.expect("640x480  8 bpp")
        wait_for_idle(vm)
        vm.key("down")
        vm.key("ret")
        vm.expect("Display test")
        vm.key("esc")
        vm.expect("Display reverted")
        vm.expect("640x480  8 bpp")
        vm.key("down")
        vm.key("ret")
        vm.expect("Display test")
        vm.shot("display-preview")
        vm.expect("Display reverted", timeout=15)
        vm.expect("640x480  8 bpp")
        wait_for_idle(vm)
        vm.mouse = (320, 240)
        safe = next(m for m in modes if (m["width"], m["height"], m["bits"]) == (640, 480, 8))
        compare(vm, safe, bar["address"])
        (BUILD / "display-modes.json").write_text(json.dumps(report, indent=2) + "\n")
        print(f"PASS {len(modes)} linear modes, full pixels, DAC/RGB, cursor, guard bytes, F12, Esc, timeout")


if __name__ == "__main__":
    run()
