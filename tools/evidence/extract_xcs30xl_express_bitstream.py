#!/usr/bin/env python3
"""Fail-closed extraction/validation of the ADCMT 7470 XCS30XL stream.

This is a static raw-source transform only.  It makes no claim about boot
authority or the physical configuration path (both remain OPEN).
"""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
from typing import Any

RAW_SHA256 = "9f3c193ce15f4b6adb0e76035d74130ccb65ee0252f3c7b36825c1ef947a0696"
SOURCE_OFFSET = 0x70000
TRANSFORMED_LENGTH = 37337
HEADER = bytes.fromhex("fffff2048ec1d2")
DECLARED_BIT_COUNT = 298689
PROM_SIZE_BITS = 298696
FRAME_COUNT = 933
FRAME_LENGTH = 40
BODY_LENGTH = FRAME_COUNT * FRAME_LENGTH
TRANSFORMED_SHA256 = "af35e6d7b062107be34871edc87c927a7afea8641a6133ce1ce454a22b2bd6ed"
BODY_SHA256 = "c0f121fd2e9772af809e7a57e61ca5387a16e67675f2fc8ae473082291c68950"
TRAILER = bytes.fromhex("ffd2ffffff")

_BIT_REVERSE = bytes(int(f"{i:08b}"[::-1], 2) for i in range(256))


def _fail(message: str) -> None:
    raise ValueError(message)


def transform_wordswap16_bitreverse8(raw: bytes) -> bytes:
    """Transform a complete even-length ROM image, preserving source order."""
    if len(raw) % 2:
        _fail("raw source length must be even for wordswap16")
    swapped = bytearray(len(raw))
    for i in range(0, len(raw), 2):
        swapped[i] = raw[i + 1]
        swapped[i + 1] = raw[i]
    return bytes(_BIT_REVERSE[x] for x in swapped)


def validate_transformed(transformed: bytes) -> dict[str, Any]:
    """Validate the exact transformed slice and return machine metadata."""
    if len(transformed) != TRANSFORMED_LENGTH:
        _fail(f"transformed length mismatch: {len(transformed)}")
    if transformed[: len(HEADER)] != HEADER:
        _fail("XCS30XL header mismatch")
    declared_count = int.from_bytes(transformed[3:6], "big")
    if declared_count != DECLARED_BIT_COUNT:
        _fail(f"legacy bit-count mismatch: {declared_count}")
    actual_hash = hashlib.sha256(transformed).hexdigest()
    if actual_hash != TRANSFORMED_SHA256:
        _fail(f"transformed SHA-256 mismatch: {actual_hash}")
    body = transformed[len(HEADER) : len(HEADER) + BODY_LENGTH]
    if len(body) != BODY_LENGTH:
        _fail("frame body length mismatch")
    body_hash = hashlib.sha256(body).hexdigest()
    if body_hash != BODY_SHA256:
        _fail(f"frame body SHA-256 mismatch: {body_hash}")
    for index in range(FRAME_COUNT):
        frame = body[index * FRAME_LENGTH : (index + 1) * FRAME_LENGTH]
        if frame[0] != 0xFE:
            _fail(f"frame {index} marker mismatch")
        if frame[34] != 0xD2:
            _fail(f"frame {index} D2 marker mismatch")
        if frame[35:40] != TRAILER:
            _fail(f"frame {index} trailer mismatch")
    if transformed[len(HEADER) + BODY_LENGTH :] != b"\xff" * (TRANSFORMED_LENGTH - len(HEADER) - BODY_LENGTH):
        _fail("post-frame padding mismatch")
    return {
        "format": "ADCMT7470 XCS30XL Express bitstream slice",
        "status": "CONFIRMED",
        "source_offset": SOURCE_OFFSET,
        "transformed_length": TRANSFORMED_LENGTH,
        "header_hex": HEADER.hex().upper(),
        "declared_bit_count": declared_count,
        "prom_size_bits": PROM_SIZE_BITS,
        "count_to_prom_delta_bits": PROM_SIZE_BITS - declared_count,
        "count_field_semantics": (
            "CONFIRMED documentary dummy 24-bit length-count field; exact value verified, "
            "not an authoritative stream-size field"
        ),
        "frame_count": FRAME_COUNT,
        "frame_length": FRAME_LENGTH,
        "body_length": BODY_LENGTH,
        "opaque_frame_data_bytes_per_frame": 33,
        "post_frame_padding_bytes": TRANSFORMED_LENGTH - len(HEADER) - BODY_LENGTH,
        "exact_transport_size_equation_bits": "56 + 933*320 + 80 = 298696",
        "transformed_sha256": actual_hash,
        "body_sha256": body_hash,
        "boot_authority": "OPEN",
        "transform": ["wordswap16", "bitreverse8"],
    }


def extract(raw: bytes) -> tuple[bytes, dict[str, Any]]:
    """Validate raw U17 identity, transform, slice, and return metadata."""
    if hashlib.sha256(raw).hexdigest() != RAW_SHA256:
        _fail("raw U17 SHA-256 mismatch")
    if len(raw) < SOURCE_OFFSET + TRANSFORMED_LENGTH:
        _fail("raw source is shorter than requested slice")
    transformed = transform_wordswap16_bitreverse8(raw)[SOURCE_OFFSET : SOURCE_OFFSET + TRANSFORMED_LENGTH]
    metadata = validate_transformed(transformed)
    metadata.update({"raw_length": len(raw), "raw_sha256": RAW_SHA256})
    return transformed, metadata


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Extract and strictly validate the XCS30XL stream from U17"
    )
    parser.add_argument("--input", required=True, type=Path, help="raw U17 .BIN")
    parser.add_argument(
        "--output", required=True, type=Path, help="exact transformed .bin"
    )
    parser.add_argument(
        "--metadata", required=True, type=Path, help="machine-readable JSON"
    )
    args = parser.parse_args(argv)
    transformed, metadata = extract(args.input.read_bytes())
    args.output.write_bytes(transformed)
    args.metadata.write_text(
        json.dumps(metadata, ensure_ascii=True, indent=2) + "\n",
        encoding="utf-8",
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError) as exc:
        raise SystemExit(f"ERROR: {exc}")
