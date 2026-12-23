"""Write a small diffuse studio map for Filament in KTX1 format."""
from math import sqrt
from pathlib import Path
from struct import pack
import sys


def sky():
    # First-order diffuse irradiance, blue-white sky over a darker river.
    coeffs = [(0.64, 0.66, 0.68), (0.10, 0.10, 0.10)] + [(0, 0, 0)] * 7
    sh = b"sh\0" + "".join("%f %f %f\n" % c for c in coeffs).encode() + b"\0"
    meta = pack("<I", len(sh)) + sh + bytes(-len(sh) % 4)
    buf = bytearray(b"\xabKTX 11\xbb\r\n\x1a\n")
    buf += pack("<13I", 0x04030201, 0x1401, 1, 0x1908, 0x8058, 0x1908,
                32, 32, 0, 0, 6, 6, len(meta))
    buf += meta
    for mip in range(6):
        size = 32 >> mip
        buf += pack("<I", size * size * 4)
        for face in range(6):
            for j in range(size):
                for i in range(size):
                    u, v = (2*i+1)/size - 1, (2*j+1)/size - 1
                    h = (-v, -v, 1, -1, -v, -v)[face] / sqrt(1 + u*u + v*v)
                    h *= 1 - mip / 8
                    rgb = [k + h * .08 for k in (.30, .31, .32)]
                    buf += bytes(round(c * 255) for c in rgb) + b"\xff"
    return buf


if __name__ == "__main__":
    Path(sys.argv[1]).write_bytes(sky())
