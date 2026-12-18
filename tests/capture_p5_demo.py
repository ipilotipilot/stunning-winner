"""Record real QEMU framebuffer samples; video sampling is not a guest FPS benchmark."""
import argparse
from pathlib import Path
import subprocess as sp
import time

from vm import VM, IMAGE


def capture(image, output):
    if output.exists():
        raise FileExistsError(output)
    with VM(source=image, memory=32) as vm:
        vm.ready()
        frames = []

        def frame():
            name = f"take-{len(frames):04d}.png"
            vm.qmp("screendump", filename=name, format="png")
            frames.append((name, time.monotonic()))

        def hold(seconds):
            frame()
            time.sleep(seconds)

        def transition(x, y, marker):
            vm.move(x,y)
            vm.qmp("input-send-event", events=[{"type":"btn","data":{"button":"left","down":True}}])
            # Capture immediately, before the standard VM.click sleeps.
            for _ in range(10):
                frame()
                time.sleep(.017)
            vm.qmp("input-send-event", events=[{"type":"btn","data":{"button":"left","down":False}}])
            vm.expect(marker)
            hold(.35)

        hold(.4)
        vm.key("f2")
        vm.expect("Text Editor")
        vm.type("MyOS Preview 5")
        hold(.30)
        vm.click(129,62)
        vm.expect("P5 fullscreen")
        hold(.75)
        vm.click(49,14)
        vm.expect("P5 geometry restored")
        hold(.35)
        transition(114,62,"P5 minimizing to Dock")
        transition(278,431,"P5 restoring from Dock")
        hold(.6)
        frame()
        rows = ["ffconcat version 1.0"]
        for (f, t), (_, next_t) in zip(frames, frames[1:]):
            rows.extend([f"file {f}", f"duration {next_t-t:.6f}"])
        rows.append(f"file {frames[-1][0]}")
        manifest = vm.work / "frames.ffconcat"
        manifest.write_text("\n".join(rows)+"\n", encoding="ascii")
        sp.run(["ffmpeg","-v","error","-n","-f","concat","-safe","1","-i",str(manifest),
                "-vf","fps=30","-pix_fmt","yuv420p","-c:v","libx264","-movflags","+faststart",
                str(output)], check=True)
    print("Recorded QEMU frames:",len(frames),"video bytes:",output.stat().st_size)


if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("output",type=Path)
    p.add_argument("--image",type=Path,default=IMAGE)
    a=p.parse_args()
    capture(a.image.resolve(),a.output.resolve())
