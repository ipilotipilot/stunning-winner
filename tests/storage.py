"""Independent host-side verification of the on-disk results produced by the guest."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from myfs import SECTOR, inspect_image


def read_files(path):
    volume = inspect_image(Path(path).read_bytes())
    return {name: data for name, data in volume.entries.items() if data is not None}


def corrupt_latest(path):
    """Flip the active metadata CRC bit only on a disposable test image."""
    with Path(path).open("r+b") as output:
        data = output.read()
        lba = inspect_image(data).table_lba
        if not lba:
            raise ValueError("No metadata to damage")
        offset = lba * SECTOR + 8
        output.seek(offset)
        output.write(bytes([data[offset] ^ 1]))
