#!/usr/bin/env python3
"""Writes a valid 32x32 PNG padded with a large ancillary chunk, Python 3 standard library only.

Usage: make_png.py <out> <total_bytes>
The padding chunk ("prVt": ancillary, private, safe to copy) sits between IHDR and IDAT, so every
decoder accepts the file and skips the padding. Used by deploy/verify.sh to send a real image of
about 20 MiB through the proxy to the server.
"""
import struct
import sys
import zlib


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def main():
    out, total = sys.argv[1], int(sys.argv[2])
    width = height = 32
    ihdr = chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    row = b"\x00" + b"".join(bytes((x * 8, 90, 160)) for x in range(width))
    idat = chunk(b"IDAT", zlib.compress(row * height))
    iend = chunk(b"IEND", b"")
    head = b"\x89PNG\r\n\x1a\n"
    pad = total - len(head) - len(ihdr) - len(idat) - len(iend) - 12
    if pad < 0:
        sys.exit("total_bytes too small")
    with open(out, "wb") as f:
        f.write(head + ihdr + chunk(b"prVt", b"\x00" * pad) + idat + iend)


if __name__ == "__main__":
    main()
