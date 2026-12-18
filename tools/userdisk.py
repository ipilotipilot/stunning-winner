"""Create a new, non-bootable, conventional FAT32 user volume without dependencies."""
import argparse
from pathlib import Path
import re
import struct
import tempfile

from myfs import publish_new

SECTOR = 512
RESERVED = 32
CLUSTERS = 65536
FAT = ((CLUSTERS + 2) * 4 + SECTOR - 1) // SECTOR
DATA = RESERVED + 2 * FAT
SECTORS = DATA + CLUSTERS
MAX_FILE = 1024 * 1024
DEMO = {"WELCOME.TXT": b"Hello from the separate MyOS user disk!\n"}
NAME = re.compile(r"[A-Z0-9_-]{1,8}(?:\.[A-Z0-9_-]{1,3})?", re.ASCII)


def short_name(key):
    if not key.isascii() or not NAME.fullmatch(key.upper()):
        raise ValueError(f"Unsupported short filename: {key!r}")
    stem, _, ext = key.upper().partition(".")
    return (stem.ljust(8) + ext.ljust(3)).encode("ascii")


def create(path, files=None, *, fragmented=False):
    """Atomically publish a new image. Never modify a disk which already exists."""
    path = Path(path)
    if path.exists():
        raise FileExistsError(path)
    files = DEMO if files is None else files
    if len(files) > 15:
        raise ValueError("Image builder accepts at most 15 root files")
    entries, seen, cluster = [], set(), 3
    table = bytearray(FAT * SECTOR)
    struct.pack_into("<III", table, 0, 0x0ffffff8, 0x0fffffff, 0x0fffffff)
    root = bytearray(SECTOR)
    used = 1  # root cluster
    for i, (name, data) in enumerate(files.items()):
        sfn = short_name(name)
        if sfn in seen or len(data) > MAX_FILE:
            raise ValueError("Duplicate short name or file above one MiB")
        seen.add(sfn)
        chain = []
        for off in range(0, len(data), SECTOR):
            if cluster > CLUSTERS + 1:
                raise ValueError("Volume full")
            chain.append(cluster)
            entries.append((cluster, data[off:off+SECTOR]))
            cluster += 2 if fragmented else 1
        used += len(chain)
        for c, nxt in zip(chain, chain[1:] + [0x0fffffff]):
            struct.pack_into("<I", table, c*4, nxt)
        first = chain[0] if chain else 0
        pos = i * 32
        root[pos:pos+12] = sfn + b"\x20"
        struct.pack_into("<H", root, pos+20, first >> 16)
        struct.pack_into("<HI", root, pos+26, first & 0xffff, len(data))
    boot, info = bytearray(SECTOR), bytearray(SECTOR)
    boot[:11] = b"\xEB\x58\x90MyOSFAT "
    struct.pack_into("<HBHBHHBHHHII", boot, 11, 512, 1, RESERVED, 2, 0, 0,
                     0xf8, 0, 63, 16, 0, SECTORS)
    struct.pack_into("<IHHIHH", boot, 36, FAT, 0, 0, 2, 1, 6)
    struct.pack_into("<BBBI", boot, 64, 0x80, 0, 0x29, 0x4D594F53)
    boot[71:82] = b"MYOS USER  "
    boot[82:90] = b"FAT32   "
    boot[510:] = b"\x55\xaa"
    struct.pack_into("<I", info, 0, 0x41615252)
    free_hint = next((i for i in range(3, CLUSTERS+2) if table[4*i:4*i+4] == b"\0"*4), 0xffffffff)
    struct.pack_into("<III", info, 484, 0x61417272, CLUSTERS-used, free_hint)
    struct.pack_into("<I", info, 508, 0xaa550000)
    with tempfile.TemporaryDirectory(dir=path.parent) as temp:
        out = Path(temp)/"fresh.img"
        with out.open("xb") as f:
            f.truncate(SECTORS*SECTOR)
            for lba, chunk in [(0, boot), (1, info), (6, boot), (7, info),
                               (RESERVED, table), (RESERVED+FAT, table), (DATA, root)]:
                f.seek(lba*SECTOR)
                f.write(chunk)
            for c, chunk in entries:
                f.seek((DATA+c-2)*SECTOR)
                f.write(chunk)
        publish_new(out, path)
    return path


def arguments(path):
    # QEMU interprets doubled commas in -drive argument values as literal commas.
    value = str(Path(path).resolve()).replace(",", ",,")
    return ["-drive", f"file={value},format=raw,if=ide,index=2,media=disk,snapshot=on"]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("files", nargs="*", help="NAME.EXT=local-path (default: WELCOME.TXT)")
    args = parser.parse_args()
    items = {}
    for arg in args.files:
        name, sep, src = arg.partition("=")
        if not sep or name in items:
            parser.error("Use a unique NAME.EXT=local-path for each file")
        with open(src, "rb") as f:
            items[name] = f.read(MAX_FILE+1)
    create(args.output, items if args.files else None)
    print(f"Created {args.output} ({SECTORS} sectors); attach as secondary IDE master.")
