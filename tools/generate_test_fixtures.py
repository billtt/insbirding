"""Generate metadata-only JPEG containers from synthetic values, never photos."""
import json
import struct
from datetime import datetime, timedelta
from pathlib import Path


class TIFF:
    def __init__(self, endian="<"):
        self.endian = endian
        self.data = bytearray(b"II" if endian == "<" else b"MM")
        self.data += self.pack("HI", 42, 8)

    def pack(self, fmt, *values):
        return struct.pack(self.endian + fmt, *values)

    def reserve_ifd(self, count):
        offset = len(self.data)
        self.data += self.pack("H", count) + bytes(count * 12 + 4)
        return offset

    def entry(self, ifd, index, tag, kind, count, value):
        if len(value) > 4:
            stored = self.pack("I", len(self.data))
            self.data += value
        else:
            stored = value.ljust(4, b"\0")
        offset = ifd + 2 + index * 12
        self.data[offset:offset + 12] = self.pack("HHI", tag, kind, count) + stored

    def ascii(self, ifd, index, tag, text):
        value = text.encode("ascii") + b"\0"
        self.entry(ifd, index, tag, 2, len(value), value)

    def jpeg(self):
        payload = b"Exif\0\0" + self.data
        return b"\xff\xd8\xff\xe1" + struct.pack(">H", len(payload) + 2) + payload + b"\xff\xd9"


def burst_metadata(stamp, sequence):
    t = TIFF()
    root = t.reserve_ifd(2)
    exif = t.reserve_ifd(5)
    t.ascii(root, 0, 0x0110, "ILCE-TEST")
    t.entry(root, 1, 0x8769, 4, 1, t.pack("I", exif))
    t.ascii(exif, 0, 0x9003, stamp.strftime("%Y:%m:%d %H:%M:%S"))
    t.ascii(exif, 1, 0x9011, "+00:00")
    # Minimal Sony-style MakerNote, containing only a synthetic sequence count.
    maker = b"SONY DSC\0\0\0\0" + t.pack("H", 1)
    maker += t.pack("HHII", 0xB04A, 4, 1, sequence) + bytes(4)
    t.entry(exif, 2, 0x927C, 7, len(maker), maker)
    t.ascii(exif, 3, 0x9291, f"{stamp.microsecond // 1000:03d}")
    t.ascii(exif, 4, 0xA431, "TEST-CAMERA-0000")
    return t.jpeg()


def gps_metadata(endian):
    t = TIFF(endian)
    root = t.reserve_ifd(1)
    gps = t.reserve_ifd(4)
    t.entry(root, 0, 0x8825, 4, 1, t.pack("I", gps))
    t.ascii(gps, 0, 1, "S")
    t.entry(gps, 1, 2, 5, 3, t.pack("IIIIII", 12, 1, 30, 1, 0, 1))
    t.ascii(gps, 2, 3, "W")
    t.entry(gps, 3, 4, 5, 3, t.pack("IIIIII", 45, 1, 15, 1, 0, 1))
    return t.jpeg()


def main():
    output = Path(__file__).resolve().parents[1] / "Tests/Fixtures"
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    number = 1001
    for batch, count in enumerate((13, 10, 11), start=1):
        for sequence in range(1, count + 1):
            stamp = datetime(2000, 1, 2, 12) + timedelta(seconds=(batch - 1) * 4, milliseconds=(sequence - 1) * 33)
            filename = f"DSC{number:05d}.JPG"
            output.joinpath(Path(filename).stem + ".exif").write_bytes(burst_metadata(stamp, sequence))
            rows.append({"filename": filename, "batch": batch, "capturedAt": stamp.isoformat(timespec="milliseconds")})
            number += 1
    for name, endian in (("gps-le", "<"), ("gps-be", ">")):
        output.joinpath(name + ".exif").write_bytes(gps_metadata(endian))
    output.joinpath("expected.json").write_text(json.dumps(rows, indent=2) + "\n")
    print(f"Generated {len(rows)} synthetic burst samples and 2 synthetic GPS samples")


if __name__ == "__main__":
    main()
