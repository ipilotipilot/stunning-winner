# Preview 4: boot and storage

## Two boot paths, one kernel

The ordinary two-MiB BIOS IDE image is unchanged in layout. A separate GPT disk works
on **QEMU PC / Standard VGA / primary IDE, x86-64 OVMF, Secure Boot off**. Its EFI
System Partition is genuine FAT32 (65,536 data clusters, two FAT copies, primary and
backup boot sectors). The firmware locates `\EFI\BOOT\BOOTX64.EFI` by itself.
No shell command, legacy BIOS, CSM, GRUB or host Python runs inside the guest.

The native NASM PE32+ application embeds the same flat kernel bytes as the BIOS
build. It obtains the GOP framebuffer, claims fixed kernel/BootInfo memory through
AllocatePages, obtains the EFI memory map, retries a stale ExitBootServices key,
and enters the kernel with the MyOS page tables and GDT. Only EFI conventional
pages are marked usable. The kernel then brings up its own interrupts, memory
manager, primary IDE, MyFS3, PS/2, scheduler, Standard VGA and desktop.

This is **not** a generic GOP-only port: the unmodified desktop driver subsequently
programs QEMU Standard VGA. On this path it gets a conservative safe driver mode
and the current BGRX GOP mode, not the BIOS mode catalogue or full VRAM size.
The firmware map and fixed address reservations can reject other machines. No
claim is made for UEFI Secure Boot, AHCI, NVMe, physical hardware, firmware
runtime services, reading arbitrary boot devices or GUI installation to GPT.
This is a *factory image builder*, not an installer for real disks.

Keep BIOS and UEFI images separate. The UEFI image deliberately has a protective
MBR, not a second BIOS stage over the GPT header; its MyFS3 tables and original
file data occupy the same checked LBAs as in the BIOS image. The primary driver
never writes outside its existing MyFS3 range. To regenerate after changing
the kernel, build the kernel first and choose an unused output filename:

```sh
python tools/build.py
python tools/uefi_p4.py build/myos-uefi.img
# Supply matching ordinary OVMF CODE and VARS template files (not SecureBoot).
OVMF_CODE=/path/OVMF_CODE_4M.fd OVMF_VARS=/path/OVMF_VARS_4M.fd \
  PYTHONPATH=tests:tools python tests/test_uefi_p4.py --image build/myos-uefi.img
```

The test checks both GPT CRCs/tables, ESP GUID, FAT32 geometry/mirrors and EFI
binary chain/subsystem. It cold-boots twice with private copies of both the disk
and variable store, asserts kernel and desktop logs, opens Terminal, executes
`fsck`, writes a marker to MyFS3 and checks that marker after the second
boot. An optional `--evidence DIR` saves the actual two serial logs and GUI image.

## NTFS: native, bounded, read-only

`blkid`, `ls user:/`, `cat user:/README.txt`, `stat user:/README.txt` and
`file user:/NAME` operate on a real, secondary IDE NTFS disk. Raw volumes and the
existing supported MBR/GPT single-volume layouts share the same bounds-checked
block transport. This is not a mount through Linux or a builder-provided list of names.

| Supported | Actual limits |
|---|---|
| Clean NTFS 3.1 volume | 512-byte sectors, 4 KiB clusters, 1 KiB FILE records, 4 KiB index buffers |
| MFT records | Base records from a single allocated MFT run; update-sequence fixups, initialized size and end bounds validated |
| Live root directory | Resident $I30 leaf or an end-only root pointing to one validated INDX leaf; checks bitmap, record/parent sequence and live file flags |
| Names | Root-level exact printable ASCII names. System records and DOS aliases suppressed; hard links/multiple name attributes, alternate streams, symlinks/reparse and nested navigation unsupported |
| Regular file contents | Unnamed resident, empty or fully initialized nonresident file up to 1 MiB in **one contiguous data run**; multiple clusters supported, fragmentation refused |
| Safety | No writes, no allocation, no journal replay, no third-party execution. Dirty/unsupported metadata degrades to explicit boot-sector probe-only; unsupported files are refused. FAT32/ext4 and system MyFS3 APIs retained. |

Reproduce the native-driver tests (requires NTFS-3G's mkntfs/ntfscp/ntfscat):

```sh
PYTHONPATH=tests:tools python tests/test_ntfs_p4.py
PYTHONPATH=tests:tools python tests/test_storage_p3.py /path/to/preview3/fixtures
```

The fixtures are regular files in temporary directories, independently populated
and read back by NTFS-3G, then read by the QEMU guest. The tests cover resident,
empty and multi-cluster files, an extensionless signature, missing/nested paths,
MBR/GPT offsets, a dirty volume, broken MFT/INDX protection and an out-of-volume
data run. The original fixture hashes stay unchanged. NTFS journaling, validated
ext4 writes and foreign-filesystem installation are intentionally **not enabled**.
