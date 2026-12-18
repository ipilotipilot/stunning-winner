# Preview 3: media and compatibility

## Try it

Both supplied 8 MiB images are **data fixtures**, not boot disks. Keep the system IMG as the first IDE drive and attach **one** fixture as the secondary master:

```sh
python tools/run.py --memory 32 --user-disk ext4.img
```

Open Terminal (F3):

```text
lsblk
blkid
ls user:/Applications
cat user:/System/Boot/manifest.txt
stat user:/etc/elf.sig
file user:/etc/elf.sig
```

The manifest prints `MyOS volume fixture: Preview 3`. The 16-byte `elf.sig` holds test data, not an executable program. Its real size, inode, numerical ownership and octal mode come from ext4 metadata. Files and directories under `/System`, `/Applications`, `/Library`, `/Users`, `/Volumes`, `/bin`, `/dev`, `/etc`, `/var` and `/tmp` exist on the sample volume. The `.app` fixture directories are not runnable applications. The booted OS **still uses MyFS3**, not this sample root.

With `ntfs.img`, `blkid` reports `TYPE=NTFS access=boot-sector-probe-only`. MyOS does not mount NTFS; `ls` and `cat` refuse explicitly. On a Linux host with ntfs-3g installed, `ntfscat ntfs.img /README.txt` reads the real NTFS file.

## What the filesystem interface actually supports

| Media | Native MyOS support | Deliberate limits |
|---|---|---|
| MyFS3 (`sys:/` or default) | Existing read/write storage; previous commands intact | Legacy tree/capacity semantics remain; storage work does not introduce ACL-based access control. |
| FAT32 (`user:/`) | Existing root short-name listing and file reads; `stat` returns byte count of a root short-name file. Raw and MBR-partitioned reads regression-tested. | No guest writes, subdirectory traversal or long-name lookup. |
| ext4 (`user:/`) | Read-only real directory traversal, `ls`, `cat`, header inspection by `file`; `stat` reports inode, size, UID/GID and octal permission/special bits. | Linux dynamic-revision superblock, clean state; exact incompatible bits FILETYPE + EXTENTS; no compatible flags; optional SPARSE_SUPER/LARGE_FILE read-only bits. No journals, external xattrs, encryption, inline data, directory indexing, btree extent nodes, unwritten/sparse files, symbolic link traversal or writes. Enforced size ceiling: 1 MiB per inode. Regular files and directories only. UID/GID/mode are reported, **not an authorization boundary**. |
| NTFS (`user:/`) | Boot sector signature and bounded 512-byte-sector geometry recognition. | No guest mount, directory/data access, ACLs, writes, formatting or replay. Probe is not a full-volume validator. |
| Other filesystems / unsupported profiles | No native filesystem fallback | Do not format, restore, replay or silently treat an incompatible volume as a working system disk. |

Ext4 accepts 1, 2 and 4 KiB blocks, and 128- or 256-byte inodes. Directory records, extent ranges, group descriptors and inode positions are bounded before I/O. Extents must be initialized and directly present in the inode (up to four leaf records). No recovery or writes occur, even if a filesystem is unclean. The Linux defaults for new ext4 often enable a journal, 64-bit addressing and metadata checksums: such ordinary volumes are **outside this reader’s profile**, not silently treated as compatible. The sample is real ext4 with explicitly chosen standard features; never disable production volume features just to try this preview.

`blkid` reports formats/read policy, not UUIDs. `lsblk` reports the detected secondary ATA capacity in sectors and, if recognized, the volume base/count. These two commands are intentionally narrower than their full Linux counterparts. MyFS3 does not receive requests intended for the external `user:/` volume. These readers are called synchronously on the desktop thread; the bounce buffer and metadata are not advertised as safe for simultaneous kernel callers.

### Partition layer and storage ABI

`p3_probe` first resets previous partition/format context and uses ATA IDENTIFY. On success: CF=0, `p3_kind`=1 FAT32, 2 readable ext4, or 3 NTFS boot sector only. Relative-sector reads (`uide_read`, EAX = sector, data in 512-byte `fx_sector`) check both the active volume bound and the physical device bound **after adding the partition start**. There is no write opcode on this user-volume path.

- **Raw:** filesystem starts at LBA 0.
- **MBR:** select the first primary entry only, type 07/0b/0c/83, valid flag and bounded start/length; no extended/logical volume enumeration. Recognition is by actual filesystem bytes, not just partition type.
- **GPT:** one populated first entry, standard protective MBR, 512-byte sectors, 128 × 128-byte entries, primary at LBA 1 and backup at the last LBA. Both header CRCs and both array CRCs are checked; the disk GUID, usable limits, array checksum, partition range and reciprocal header placement must agree. Non-standard or multi-partition tables are not mounted by this reader. This does **not** make a GPT volume bootable, implement a UEFI loader or establish a chain of trust.

No writable FAT32/NTFS/ext4 or NTFS/ext4 installer destination is enabled. No real host disk is used. Linux fixture compatibility was checked with e2fsprogs, libblkid and ntfs-3g; no Windows machine was available for independent verification.

## Application probes

The existing host-side `python tools/inspect_format.py PATH` also reports an ELF ET_DYN header (could be a shared library **or** PIE), and AppImage type 1/2 *candidates* if both ELF and AppImage identification bytes match. It does not inspect/mount the AppImage payload. Usual 16 MiB inspection ceiling applies. No foreign application is extracted, installed, loaded or executed by this detector. The existing unsigned data-bundle pipeline is separate from application install/execution; the existence of a recognizable header, manifest or container is not API compatibility.

## Reproducing tests

Prebuilt fixture images require Python, NASM, QEMU, and the same project dependencies as Preview 2. Run from the sources:

```sh
python tools/build.py
PYTHONPATH=tools python tests/test_storage_p3.py /path/to/fixture-directory
PYTHONPATH=tools python tests/test_userfat_p2.py
python tests/test_formats_p2.py
```

Alternatively, generate fresh fixture files (Linux host: e2fsprogs, ntfs-3g):

```sh
python tools/volumes_p3.py fresh-new-directory
```

The generator requires a **new output directory**. It works only on fresh regular images, never a block device. `mke2fs -d` creates the real tree, `e2fsck -fn` checks the resulting volume, and `debugfs` independently reads file payloads; `mkntfs` creates NTFS and `ntfscp`, `ntfscat` and the read-only compatibility probe check that volume. UUIDs/timestamps from a regenerated sample need not match shipped image checksums.

QEMU test cases cover real ext4 root and nested directories, multi-block and empty files, metadata, rejected traversal, raw/MBR/GPT access, secondary FAT32 via MBR, explicit NTFS refusal and unchanged image hashes. Six independent rejection cases cover out-of-disk MBR length, damaged primary GPT header/backup entry array, unclean ext4, unimplemented features and ext4 size outside its volume. For every rejected medium MyFS3 remains available. Independent 2 KiB and 4 KiB ext4 fixtures also produced correct text and octal modes. These results are not a write/recovery, access-control or simultaneous-reader certification.

References: [Linux ext4 superblock](https://docs.kernel.org/filesystems/ext4/super.html), [ext4 inode layout](https://docs.kernel.org/filesystems/ext4/inodes.html), [extent trees](https://docs.kernel.org/filesystems/ext4/ifork.html), [directory entries](https://docs.kernel.org/filesystems/ext4/directory.html), [UEFI GPT layout](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html), [AppImage specification](https://github.com/AppImage/AppImageSpec).
