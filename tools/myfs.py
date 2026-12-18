"""Validate MyFS2/MyFS3, prepare verified MyFS3 images and migrate private copies."""
import argparse
from dataclasses import dataclass
import os
from pathlib import Path
import struct
import tempfile

SECTOR = 512
LEGACY_SIZE = 2880 * SECTOR
DISK_SIZE = 2 * 1024 * 1024
TABLES = (160, 204)
TABLE_SIZE = 44 * SECTOR
SLOTS = 256
ENTRY = struct.Struct("<BBHIHHI48s")
FAT = SECTOR + SLOTS * ENTRY.size
DATA_LBA = 248
CLUSTERS = 2880 - DATA_LBA
END = 0xFFFF
OLD_TABLES = (160, 163)
OLD_ENTRY = struct.Struct("<BBHBxH16s8x")


@dataclass(frozen=True)
class Volume:
    version: int
    generation: int
    table_lba: int
    entries: dict[str, bytes | None]


def _crc_table():
    for index in range(256):
        crc = index
        for _ in range(8):
            crc = (crc >> 1) ^ (0xA001 if crc & 1 else 0)
        yield crc


CRC_TABLE = tuple(_crc_table())


def crc16(data):
    crc = 0xFFFF
    for byte in data:
        crc = (crc >> 8) ^ CRC_TABLE[(crc ^ byte) & 255]
    return crc


def _validate_name(name, version):
    raw = name.encode("utf-8" if version == 3 else "ascii")
    limit = 47 if version == 3 else 15
    if not raw or len(raw) > limit or name in (".", "..") or "/" in name or "\\" in name:
        raise ValueError(f"Invalid MyFS{version} name {name!r}")
    if any(ch < (32 if version == 3 else 33) or ch == 127 for ch in raw):
        raise ValueError(f"Invalid character in name {name!r}")
    return raw


def _decode_table(image, version, lba):
    length = TABLE_SIZE if version == 3 else 3 * SECTOR
    raw = bytearray(image[lba * SECTOR:lba * SECTOR + length])
    generation, checksum = struct.unpack_from("<IH", raw, 4)
    raw[8:10] = b"\0\0"
    if raw[:4] != f"MFS{version}".encode() or crc16(raw) != checksum:
        raise ValueError("Invalid metadata checksum")

    nodes = {}
    sectors = set()
    for slot in range(SLOTS if version == 3 else 32):
        if version == 3:
            kind, _, parent, size, head, crc, _, name = ENTRY.unpack_from(
                raw, SECTOR + slot * ENTRY.size)
        else:
            kind, parent, size, head, crc, name = OLD_ENTRY.unpack_from(
                raw, SECTOR + slot * OLD_ENTRY.size)
        if not kind:
            continue
        if kind not in (1, 2) or (kind == 2 and size):
            raise ValueError("Invalid node type or directory size")
        name, sep, padding = name.partition(b"\0")
        if not sep or any(padding):
            raise ValueError("Incorrect name padding")
        name = name.decode("utf-8")
        _validate_name(name, version)
        chain = []
        if version == 3:
            if size > CLUSTERS * SECTOR or (not size and head):
                raise ValueError("Invalid length or starting cluster")
            for _ in range((size + SECTOR - 1) // SECTOR):
                if not 1 <= head <= CLUSTERS or head in sectors:
                    raise ValueError("Invalid chain, cycle or cross-linked sectors")
                sectors.add(head)
                chain.append(DATA_LBA + head - 1)
                head = struct.unpack_from("<H", raw, FAT + 2 * (head - 1))[0]
            if size and head != END:
                raise ValueError("Incorrect chain length")
        else:
            if size > 1024 or head > 1:
                raise ValueError("Invalid MyFS2 data bank")
            start = 166 + 4 * slot + 2 * head
            chain = [start, start + 1]
        nodes[slot + 1] = (name, parent, kind, size, crc, chain)
    if version == 3:
        for index in range(CLUSTERS):
            link = struct.unpack_from("<H", raw, FAT + index * 2)[0]
            if link and index + 1 not in sectors:
                raise ValueError("Orphaned cluster")

    paths = {}
    for index, (name, parent, kind, size, crc, chain) in nodes.items():
        seen = {index}
        parts = [name]
        while parent:
            if parent in seen or parent not in nodes or nodes[parent][2] != 2:
                raise ValueError("Invalid directory parent or cycle")
            seen.add(parent)
            dirname, parent, *_ = nodes[parent]
            parts.append(dirname)
        path = "/" + "/".join(reversed(parts))
        if path in paths or len(path.encode()) >= (256 if version == 3 else 128):
            raise ValueError(f"Duplicate or oversized path {path!r}")
        paths[path] = kind, size, crc, chain
    return generation, paths


def inspect_image(image):
    if len(image) != (DISK_SIZE if image[5:11] == b"MYOS04" else LEGACY_SIZE):
        raise ValueError("Incorrect MyOS disk size")
    version = {b"MYOS02": 2, b"MYOS03": 3, b"MYOS04": 3}.get(bytes(image[5:11]))
    if not version:
        raise ValueError("Unrecognized boot sector")
    best = None
    for lba in TABLES if version == 3 else OLD_TABLES:
        try:
            generation, paths = _decode_table(image, version, lba)
        except ValueError:
            continue
        if best is None or 0 < (generation - best[0]) % (1 << 32) < (1 << 31):
            best = generation, lba, paths
    if best is None:
        if version == 2 and not any(image[160 * SECTOR:294 * SECTOR]):
            return Volume(2, 0, 0, {})
        raise ValueError(f"No valid MyFS{version} metadata copy")

    generation, lba, paths = best
    entries = {}
    for path, (kind, size, crc, chain) in paths.items():
        if kind == 2:
            entries[path] = None
            continue
        data = b"".join(image[n * SECTOR:(n + 1) * SECTOR] for n in chain)[:size]
        if size and crc16(data) != crc:
            raise ValueError(f"Data CRC mismatch: {path}")
        entries[path] = data
    return Volume(version, generation, lba, entries)


def format_image(clean_image, entries=None):
    """Populate only a new system image. None denotes a directory, b'' an empty file."""
    entries = entries or {}
    if (len(clean_image), bytes(clean_image[5:11])) not in ((LEGACY_SIZE,b"MYOS03"),(DISK_SIZE,b"MYOS04")):
        raise ValueError("Expected a V0.3 or V0.4 system image")
    if len(entries) > SLOTS:
        raise ValueError("No free directory entries")
    output = bytearray(clean_image[:TABLES[0] * SECTOR]).ljust(LEGACY_SIZE, b"\0")
    output.extend(clean_image[LEGACY_SIZE:])
    table = bytearray(TABLE_SIZE)
    struct.pack_into("<4sI", table, 0, b"MFS3", 1)
    directories = {"": 0}
    next_cluster = 1
    for index, path in enumerate(sorted(entries, key=lambda p: (p.count("/"), p)), 1):
        parent, sep, name = path.rpartition("/")
        if not sep or parent not in directories or len(path.encode()) > 255:
            raise ValueError(f"Invalid path or missing directory: {path}")
        raw = _validate_name(name, 3)
        data = entries[path]
        kind = 1 if data is not None else 2
        if kind == 2:
            directories[path] = index
            data = b""
        count = (len(data) + SECTOR - 1) // SECTOR
        if next_cluster + count > CLUSTERS + 1:
            raise ValueError("Insufficient data space")
        ENTRY.pack_into(table, SECTOR + (index - 1) * ENTRY.size, kind, 0, directories[parent],
                        len(data), next_cluster if count else 0, crc16(data), 1, raw)
        start = (DATA_LBA + next_cluster - 1) * SECTOR
        output[start:start + len(data)] = data
        for offset in range(count):
            link = next_cluster + 1 if offset + 1 < count else END
            struct.pack_into("<H", table, FAT + 2 * (next_cluster - 1), link)
            next_cluster += 1
    struct.pack_into("<H", table, 8, crc16(table))
    for lba in TABLES:
        pos = lba * SECTOR
        output[pos:pos + TABLE_SIZE] = table
    return bytes(output)


def publish_new(temporary, target):
    """Atomically publish within one volume, without overwriting existing files."""
    if os.name == "nt":
        # Windows rename fails if the destination exists. No hard link required.
        os.rename(temporary, target)
    else:
        os.link(temporary, target)


def migrate(source, target, clean_image):
    """Read the old disk without mutation. Publish only a checked, new output file."""
    source = Path(source)
    target = Path(target)
    if target.exists():
        raise FileExistsError(f"Choose a new target path: {target}")
    snapshot = source.read_bytes()
    old = inspect_image(snapshot)
    if len(snapshot) != LEGACY_SIZE:
        raise ValueError("Expected V0.2 or V0.3 source")
    if isinstance(clean_image, (str, Path)):
        clean_image = Path(clean_image).read_bytes()
    if len(clean_image) != DISK_SIZE or clean_image[5:11] != b"MYOS04":
        raise ValueError("Expected a V0.4 IDE system image")
    if old.version == 3:
        start = TABLES[0] * SECTOR
        result = clean_image[:start] + snapshot[start:] + clean_image[LEGACY_SIZE:]
    else:
        result = format_image(clean_image, old.entries)
    with tempfile.TemporaryDirectory(dir=target.parent) as temp:
        disk = Path(temp) / "checked.img"
        disk.write_bytes(result)
        volume = inspect_image(disk.read_bytes())
        if volume.entries != old.entries:
            raise ValueError("Migration verification failed")
        publish_new(disk, target)
    return volume


def main():
    parser = argparse.ArgumentParser(description="Check MyFS2/MyFS3 or migrate to a new disk")
    commands = parser.add_subparsers(dest="command", required=True)
    check = commands.add_parser("check")
    check.add_argument("disk", type=Path)
    convert = commands.add_parser("migrate")
    convert.add_argument("source", type=Path)
    convert.add_argument("target", type=Path)
    convert.add_argument("--system", type=Path,
                         default=Path(__file__).resolve().parents[1] / "build" / "myos.img")
    args = parser.parse_args()
    try:
        if args.command == "check":
            volume = inspect_image(args.disk.read_bytes())
        else:
            volume = migrate(args.source, args.target, args.system)
            print(f"Original preserved: {args.source}")
        print(f"MyFS{volume.version}: generation {volume.generation}, "
              f"{len(volume.entries)} entries, {sum(len(v or b'') for v in volume.entries.values())} bytes OK")
    except (OSError, ValueError) as exc:
        parser.exit(1, f"myfs: {exc}\n")


if __name__ == "__main__":
    main()
