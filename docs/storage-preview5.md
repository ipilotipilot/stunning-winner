# Storage in MyOS V0.5 Preview 5

The BIOS/UEFI system disk remains MyFS3. External disks remain **read-only**
in the guest. The release adds two concrete NASM paths: reversible MyFS3
regular-file Trash, and a broader NTFS 3.1 file reader. No third-party code
from the test volumes was installed or executed.

## MyFS3 regular-file Trash

In Files, select a regular file, choose **Remove**, then confirm the move; Esc
cancels it. Open Trash from the Dock when available, or press **T** in Files.
Browse the mirrored original directories. Select a trashed file and choose
**Restore** (R or U). **Purge** is separate and requires confirmation.
Previously supported removal of an *empty* ordinary folder is still permanent
and is explicitly labelled as such; a nonempty directory is not deleted.

Terminal examples:

    rm --trash /work/report.txt
    tree /.Trash
    cat /.Trash/work/report.txt
    rm --restore /.Trash/work/report.txt

Plain shell rm retains its explicit permanent Unix semantics. The new options
never operate on user:/. Restoring requires the original parent path to
exist and the target name to be vacant. The operation refuses a second item
with the same original full path; the same basename from different directories
does not collide. Mirror directories remain after restoration and can be
removed when empty. No directory trash, bulk empty, ACL/multi-user isolation,
or external-drive Trash is claimed.

The P5 service stores the original path in the marked directory hierarchy
/.Trash/<original path>. No host state or in-memory-only recovery list is
required. It refuses to adopt an unrelated pre-existing .Trash directory.
Native fs_move refuses reparenting/renaming the marked structures through
normal operations. To move a file to Trash the service stages the required
mirror directories and changes the original file's parent/marker **in a
single inactive MyFS3 metadata bank**; file contents, CRC and cluster chain
are unchanged. Restore is likewise one metadata publication. The existing
driver writes + flushes the table body before publishing + flushing the
header. On I/O failure the in-memory snapshot is rolled back; the old
validated bank remains the fallback. No claim is made for drive firmware
that ignores flushes, arbitrary torn sectors, SSD hardware or hostile code
with direct sector access.

## NTFS reader

* 512-byte sectors, 4 KiB clusters, 1 KiB FILE records, 4 KiB INDX, clean
  NTFS 3.1. Raw image, MBR p1, and validated GPT single-volume layouts.
* Exact printable ASCII names, paths up to 255 bytes and 16 directory
  descents. Empty components, dot/dot-dot, unexpected parent/sequence
  references, alias ambiguity and unsupported attributes are rejected.
  Use `ls user:/Docs/Notes`, `cat user:/Docs/Notes/data.txt` or `stat` for
  regular file size. Directories support resident leaf indexes or an end-only
  root with one external INDX leaf; arbitrary multilevel B-trees are not
  supported.
* Resident files and up to 1 MiB initialized nonresident file data. For data
  streams, up to 64 physical runs with 1–4 byte positive run lengths and
  signed LCN deltas (including backward deltas). The reader prevalidates the
  terminator, full VCN/allocation/initialized size consistency, volume bounds
  and extent non-overlap before returning data. MFT and index-allocation
  streams must still be contiguous. No alternate streams, sparse,
  compressed/encrypted or reparse data and no fragmented MFT.
* Tests create directories inside **temporary regular files** directly with
  libntfs-3g (not a FUSE/kernel mount), write files with ntfscp, and
  rearrange only already-owned clusters to force a backward extent. The
  independent ntfscat oracle and the guest produce the same 8,211 bytes
  after normalizing the console LF/CRLF convention. No physical Windows
  NTFS volume or physical storage device was touched or certified.

## Reproducible checks

```sh
python tools/build.py
PYTHONPATH=tests:tools python tests/test_trash_p5.py
PYTHONPATH=tests:tools python tests/test_storage_p5.py
PYTHONPATH=tests:tools python tests/test_ntfs_p4.py
```

See `build/preview5-evidence/storage/` for the worker's runs. Trash validation
includes both cold-boot directions; all 44 complete-sector cut points before
header publication for each operation checked by the independent host
reader (two representative cuts per operation also booted in QEMU);
failure-injected QEMU I/O; no-space, conflict, spoofed directory name,
absent-parent and foreign-volume refusal; and Files cancel/move/restore/
cancel-purge/confirm-purge through QMP. The cut-point tests model interrupted
metadata publication; they are not physical power-cut measurements.

FAT32/ext4/NTFS write-capable installers, journaling/recovery for those
formats, unrestricted multiuser ACLs, VFS reentrancy, on-device Assembly
Studio, and external application compatibility remain open. No FAT32 ESP
prepared on the host counts as a guest filesystem write.
