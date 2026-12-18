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

        hold(.4)
        vm.key("f2")
        vm.expect("Text Editor")
        hold(.45)
        vm.move(180, 62)
        vm.button(True)
        for k in range(1,21):
            x = 180+int(60*k/20)
            y = 62+int(34*k/20)
            vm.move(x, y)
            frame()
        vm.button(False)
        hold(.3)
        for k in range(1,21):
            vm.move(240-int(60*k/20),96-int(34*k/20))
            if k == 1:
                vm.button(True)
            frame()
        vm.button(False)
        hold(.45)
        vm.key("ctrl-o")
        hold(.8)
        vm.key("esc")
        hold(.3)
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
