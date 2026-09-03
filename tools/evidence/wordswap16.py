#!/usr/bin/env python3
"""Swap the two bytes in every 16-bit word of a binary image."""

from __future__ import annotations

import argparse
import hashlib
from pathlib import Path


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Create a derived image with bytes swapped in each 16-bit word."
    )
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()

    source = args.source.read_bytes()
    if len(source) % 2:
        raise SystemExit("Source size must be even.")

    transformed = bytearray(len(source))
    transformed[0::2] = source[1::2]
    transformed[1::2] = source[0::2]

    args.destination.parent.mkdir(parents=True, exist_ok=True)
    args.destination.write_bytes(transformed)

    print(f"source_sha256={sha256(source)}")
    print(f"destination_sha256={sha256(transformed)}")
    print(f"size={len(source)}")


if __name__ == "__main__":
    main()
