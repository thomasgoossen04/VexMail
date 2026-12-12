#!/usr/bin/env python3
"""
Writes a copy of a Windows .exe with its PE subsystem set to `gui` (no console window when started
from Explorer) or `console` (a terminal waits for it and shows its output). `vmm` only links console
programs, so the release ships one of each.

    pe_subsystem.py gui|console IN.exe OUT.exe
"""

import struct
import sys

SUBSYSTEMS = {"gui": 2, "console": 3}


def main() -> int:
    if len(sys.argv) != 4 or sys.argv[1] not in SUBSYSTEMS:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    with open(sys.argv[2], "rb") as f:
        data = bytearray(f.read())
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[:2] != b"MZ" or data[pe:pe + 4] != b"PE\0\0":
        print(f"{sys.argv[2]}: not a PE executable", file=sys.stderr)
        return 1
    # 4-byte signature + 20-byte COFF header, then Subsystem at offset 68 of the optional header.
    struct.pack_into("<H", data, pe + 24 + 68, SUBSYSTEMS[sys.argv[1]])
    with open(sys.argv[3], "wb") as f:
        f.write(data)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
