"""Install with actual guest PS/2 input + QMP and power on the result, exclusively temporary files."""
from pathlib import Path
import hashlib
import tempfile
from vm import VM, IMAGE, BUILD
from p3_installer import BYTES, MAGIC, get_media, install, make_media, target_args
from test_display import wait_for_idle


def blank(path, size=BYTES):
    with path.open("xb") as f:
        f.truncate(size)


def review(vm):
    vm.key("ret");vm.key("ret");vm.expect("P3 Installer: review, no writes")
    vm.key("ret");vm.expect("explicit confirmation required")


def run(image=IMAGE, setup=None, installed=None):
    image = Path(image)
    payload = image.read_bytes()
    with tempfile.TemporaryDirectory(dir=BUILD) as temp:
        temp = Path(temp)
        media, target = temp/"install.img",temp/"new.img"
        make_media(image, media)
        assert get_media(media)[1] == payload
        if setup: make_media(image, setup)
        try:
            make_media(image,media)
        except FileExistsError: pass
        else: raise AssertionError("Overwrote installer")
        blank(target)
        with VM(source=media, memory=32, extra=target_args(target)) as vm:
            vm.ready()
            assert "P3 Installer: bootable setup media" in vm.output()
            wait_for_idle(vm);vm.shot("p3-installer-welcome")
            vm.key("l");vm.expect("Installer language changed")
            wait_for_idle(vm);vm.shot("p3-installer-ru")
            vm.click(136+205,50+28+218);vm.expect("Installer keyboard layout changed")
            vm.click(136+205,50+28+218);vm.expect("Installer keyboard layout changed")
            vm.key("t");vm.expect("Appearance: Dark")
            vm.key("t");vm.expect("Appearance: Light")
            vm.key("l");vm.expect("Installer language changed")
            vm.key("ret");wait_for_idle(vm);vm.shot("p3-installer-target")
            vm.key("ret");vm.expect("P3 Installer: review")
            vm.key("ret");vm.expect("explicit confirmation required")
            vm.key("ret")
            assert not any(target.read_bytes()), "Enter bypassed final confirmation"
            vm.key("esc");vm.expect("cancelled before writing")
            assert not any(target.read_bytes())
            vm.key("ret");vm.expect("explicit confirmation required")
            wait_for_idle(vm);vm.shot("p3-installer-confirm")
            vm.click(136+388,50+28+274);vm.expect("P3 Installer: all 4096 sectors verified",timeout=120)
            wait_for_idle(vm);vm.shot("p3-installer-complete")
        assert target.read_bytes() == payload
        if installed:
            with Path(installed).open("xb") as f: f.write(target.read_bytes())
        with VM(source=target,memory=32) as vm:
            vm.ready()
            assert 'P3 Installer: bootable' not in vm.output()
            vm.key("f3");vm.command("fsck");vm.expect("MyFS3: OK")
            vm.command("process-demo");vm.expect("Started bundled native ELF64")
            vm.command("ps");vm.expect("PID STATE PIT-TICKS")
            vm.key("f4");vm.key("m");vm.expect("Activity Monitor")
            vm.key("s");vm.expect("SYSTEM RESOURCES")
            from time import sleep
            wait_for_idle(vm);sleep(2.2);wait_for_idle(vm);vm.shot("p3-activity-resources")
            vm.key("p");vm.expect("Processes");wait_for_idle(vm);vm.shot("p3-activity-processes")
            vm.key("f9");vm.key("f9");wait_for_idle(vm);vm.shot("p3-installed-desktop")
        dirty=temp/"not-blank.img";blank(dirty)
        with dirty.open("r+b") as f:
            f.seek(BYTES-1);f.write(b'X')
        expected=dirty.read_bytes()
        with VM(source=media,extra=target_args(dirty)) as vm:
            vm.ready();review(vm);vm.key("i")
            vm.expect("target contains data. Nothing written.",timeout=60)
        assert dirty.read_bytes()==expected
        for args in ([],target_args(dirty,serial="NOT-AN-INSTALL-DISK")):
            with VM(source=media,extra=args) as vm:
                vm.ready();vm.key("ret");vm.key("ret")
                vm.expect("no eligible target; no write")
        assert dirty.read_bytes()==expected
        malformed=temp/"corrupt.img"
        b=bytearray(media.read_bytes());b[-1]^=1;malformed.write_bytes(b)
        zero=temp/"clean.img";blank(zero)
        with VM(source=malformed,extra=target_args(zero)) as vm:
            vm.ready();review(vm);vm.key("i")
            vm.expect("Invalid embedded payload. No installation.",timeout=60)
        assert not any(zero.read_bytes())
        # Force an actual controller failure partway through the target copy.
        interrupted=temp/"interrupted.img";blank(interrupted)
        cfg=temp/"write-fail.conf"
        cfg.write_text('[inject-error]\nevent = "write_aio"\niotype = "write"\nsector = "1200"\nerrno = "5"\nonce = "off"\nimmediately = "on"\n')
        args=target_args(interrupted)
        args[1]=args[1].replace("file="+str(interrupted.resolve()),
            "file=blkdebug:"+str(cfg.resolve())+":"+str(interrupted.resolve()))+",werror=report"
        with VM(source=media,extra=args) as vm:
            vm.ready();review(vm);vm.key("i")
            vm.expect("Disk I/O failed",timeout=60)
        partial=interrupted.read_bytes()
        assert partial[:512]==bytes(512), "Boot sector published on failed copy"
        assert partial[512:1200*512]==payload[512:1200*512] and any(partial[512:1200*512])
        assert partial[1201*512:]==bytes(BYTES-1201*512)
        for unsafe in (target,temp/"link.img"):
            if not unsafe.exists(): unsafe.symlink_to(target)
            try: install(media,unsafe)
            except FileExistsError: pass
            else: raise AssertionError("Existing output accepted")
        print("PASS guest BIOS setup, explicit authorization, cancel, entire disk verified; "
              "cold boot + fsck, resource panel. Dirty last sector, absent/wrong disk and "
              "corrupt payload refused. Injected sector-1200 write failure kept sector 0 blank. No replacement of existing host file/symlink. "
              f"Installed SHA256={hashlib.sha256(payload).hexdigest()}",flush=True)


if __name__=="__main__":
    import argparse
    parser=argparse.ArgumentParser()
    parser.add_argument("--image",type=Path,default=IMAGE)
    parser.add_argument("--setup-output",type=Path)
    parser.add_argument("--installed-output",type=Path)
    args=parser.parse_args()
    run(args.image,args.setup_output,args.installed_output)
