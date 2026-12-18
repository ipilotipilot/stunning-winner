"""QEMU on private image copies, headless unless a test requests a specific display."""
import json
from pathlib import Path
import queue
import shutil
import subprocess
import sys
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from build import BUILD, IMAGE
from run import machine

SHOTS = ROOT / "docs" / "screenshots"


class VM:
    def __init__(self, source=IMAGE, memory=8, readonly=False, cpu="qemu64", extra=(), display="none"):
        self.temp = tempfile.TemporaryDirectory(dir=BUILD)
        self.work = Path(self.temp.name)
        self.disk = self.work / "test.img"
        shutil.copyfile(source, self.disk)
        self.log = self.work / "serial.log"
        self.offset = 0
        self.mouse = (320, 240)
        args = machine(self.disk, memory, cpu)
        if readonly and self.disk.stat().st_size > 1474560:
            (self.work/"error.conf").write_text(
                '[inject-error]\nevent = "write_aio"\niotype = "write"\nerrno = "5"\nonce = "off"\nimmediately = "on"\n')
            args[-1] = args[-1].replace('file=test.img','file=blkdebug:error.conf:test.img') + ',werror=report'
        elif readonly:
            args[-1] += ",readonly=on"
        args.extend(extra)
        args.extend(["-display", display, "-qmp", "stdio", "-serial", "file:serial.log"])
        self.responses = queue.Queue()
        self.start = time.monotonic()
        self.process = subprocess.Popen(args, cwd=self.work, stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, text=True, encoding="utf-8")
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.process.stdout:
            response = json.loads(line)
            if "event" not in response:
                self.responses.put(response)
        self.responses.put({"error": "QEMU terminated"})

    def receive(self):
        response = self.responses.get(timeout=10)
        if "error" in response:
            raise RuntimeError(response)
        return response

    def __enter__(self):
        try:
            self.receive()
            self.qmp("qmp_capabilities")
            return self
        except Exception:
            self.close()
            raise

    def __exit__(self, kind, value, tb):
        try:
            if kind and self.process.poll() is None:
                print(self.output()[-1200:])
                self.shot("failure", BUILD)
        finally:
            self.close()

    def close(self):
        if self.process.poll() is None:
            try:
                self.qmp("quit")
                self.process.wait(timeout=3)
            finally:
                if self.process.poll() is None:
                    self.process.kill()
                    self.process.wait()
        self.temp.cleanup()

    def qmp(self, command, **arguments):
        self.process.stdin.write(json.dumps({"execute": command, "arguments": arguments}) + "\n")
        self.process.stdin.flush()
        return self.receive()["return"]

    def output(self):
        return self.log.read_bytes().decode("utf-8", "replace") if self.log.exists() else ""

    def ram(self, address, count):
        self.qmp("pmemsave", val=address, size=count, filename="memory.bin")
        return (self.work / "memory.bin").read_bytes()

    def frame(self, offset, count):
        # The guest publishes the virtual back buffer at BootInfo+112.
        addr = int.from_bytes(self.ram(0x5070, 8), "little")
        assert addr
        self.qmp("memsave", val=addr+offset, size=count, filename="memory.bin")
        return (self.work / "memory.bin").read_bytes()

    def expect(self, text, timeout=12):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            log = self.output()
            index = log.find(text, self.offset)
            if index >= 0:
                self.offset = index + len(text)
                return
            time.sleep(0.01)
        raise AssertionError(f"Expected serial output {text!r}, got {self.output()[self.offset:]!r}")

    def ready(self):
        self.expect("PS/2 ready")
        self.expect("Desktop ready")
        self.mouse = (320, 240)
        return time.monotonic() - self.start

    def shot(self, name, directory=SHOTS):
        time.sleep(0.15)
        self.qmp("screendump", filename="screen.png", format="png")
        directory.mkdir(parents=True, exist_ok=True)
        png = (self.work / "screen.png").read_bytes()
        assert png[:8] == b"\x89PNG\r\n\x1a\n"
        shutil.copyfile(self.work / "screen.png", directory / (name + ".png"))
        return png

    def key(self, name):
        keys = [{"type": "qcode", "data": key} for key in name.split("-")]
        self.qmp("send-key", keys=keys, **{"hold-time": 12})
        time.sleep(0.035)

    def type(self, line):
        symbols = {" ": "spc", ".": "dot", "/": "slash", "-": "minus", ",": "comma",
                   "=": "equal", "+": "shift-equal", "_": "shift-minus", "|": "shift-backslash",
                   "\\": "backslash", "'": "apostrophe", '"': "shift-apostrophe", ";": "semicolon",
                   ":": "shift-semicolon", "<": "shift-comma", ">": "shift-dot", "?": "shift-slash",
                   "[": "bracket_left", "]": "bracket_right", "`": "grave_accent", "~": "shift-grave_accent"}
        symbols.update(dict(zip("!@#$%^&*()", ("shift-" + c for c in "1234567890"))))
        ru = dict(zip("ёйцукенгшщзхъфывапролджэячсмитьбю", "`qwertyuiop[]asdfghjkl;'zxcvbnm,."))
        russian = False
        for char in line:
            physical = ru.get(char.lower())
            if bool(physical) != russian:
                self.key("f7")
                russian = not russian
            code = physical or char.lower()
            self.key(("shift-" if char.isupper() else "") + symbols.get(code, code))
        if russian:
            self.key("f7")

    def command(self, line):
        self.type(line)
        self.key("ret")
        self.expect("os> " + line)

    def move(self, x, y):
        old_x, old_y = self.mouse
        while (old_x, old_y) != (x, y):
            dx = max(-95, min(95, x - old_x))
            dy = max(-95, min(95, y - old_y))
            self.qmp("input-send-event", events=[
                {"type": "rel", "data": {"axis": "x", "value": dx}},
                {"type": "rel", "data": {"axis": "y", "value": dy}},
            ])
            old_x += dx
            old_y += dy
            time.sleep(0.025)
        self.mouse = x, y

    def button(self, down, button="left"):
        self.qmp("input-send-event", events=[
            {"type": "btn", "data": {"button": button, "down": down}}])
        time.sleep(0.07)

    def click(self, x, y, button="left"):
        self.move(x, y)
        self.button(True, button)
        self.button(False, button)
