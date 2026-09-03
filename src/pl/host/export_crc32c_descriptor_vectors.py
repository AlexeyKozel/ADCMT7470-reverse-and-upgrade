#!/usr/bin/env python3
"""Export deterministic CRC32C descriptor vectors for the PL-v2 RTL slice."""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import struct
from pathlib import Path
from types import ModuleType


ROOT = Path(__file__).resolve().parents[1]
ABI_PATH = ROOT / "host" / "afe_pl_abi_v2.py"
DEFAULT_JSON = ROOT / "sim" / "afe_descriptor_crc32c_vectors.json"
DEFAULT_HEX = ROOT / "sim" / "afe_descriptor_crc32c_vectors.hex"


def _load_abi() -> ModuleType:
    spec = importlib.util.spec_from_file_location("afe_pl_abi_v2_crc_export", ABI_PATH)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load ABI reference: {ABI_PATH}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _seal_descriptor(abi: ModuleType, payload: bytearray) -> bytes:
    if len(payload) != 384:
        raise ValueError("descriptor vector must contain exactly 384 bytes")
    payload[12:16] = b"\x00\x00\x00\x00"
    payload[12:16] = struct.pack("<I", abi.descriptor_crc32c(payload))
    return bytes(payload)


def build_vector_bytes() -> list[tuple[str, bytes]]:
    abi = _load_abi()
    structural = abi.pack_record(
        "acquisition_descriptor",
        {
            "descriptor_sequence": 0x0807060504030201,
            "request_id": 0x11223344,
            "slot_incarnation": 0x55667788,
        },
    )
    patterned = bytearray(((index * 73) + 19) & 0xFF for index in range(384))
    patterned = _seal_descriptor(abi, patterned)
    return [
        ("abi_structural", structural),
        ("crc_only_patterned", patterned),
    ]


def build_manifest() -> dict[str, object]:
    abi = _load_abi()
    vectors = []
    for index, (name, raw) in enumerate(build_vector_bytes()):
        stored = struct.unpack_from("<I", raw, 12)[0]
        computed = abi.descriptor_crc32c(raw)
        if stored != computed:
            raise RuntimeError(f"internal vector CRC mismatch for {name}")
        vectors.append(
            {
                "index": index,
                "name": name,
                "length": len(raw),
                "stored_crc32c": f"0x{stored:08X}",
                "computed_crc32c": f"0x{computed:08X}",
                "sha256": hashlib.sha256(raw).hexdigest().upper(),
            }
        )
    return {
        "schema": "afe_pl_v2_descriptor_crc32c_vectors.v1",
        "status": "OFFLINE_GOLDEN_VECTORS_ONLY",
        "algorithm": "CRC32C Castagnoli reflected",
        "polynomial_reflected": "0x82F63B78",
        "initial_value": "0xFFFFFFFF",
        "xor_output": "0xFFFFFFFF",
        "descriptor_size": 384,
        "crc_field_offset": 12,
        "crc_field_size": 4,
        "coverage_rule": "all 384 bytes with offsets 12..15 forced to zero",
        "vectors": vectors,
    }


def render_json() -> bytes:
    return (json.dumps(build_manifest(), indent=2, sort_keys=True) + "\n").encode("utf-8")


def render_hex() -> bytes:
    lines = [f"{byte:02x}" for _name, raw in build_vector_bytes() for byte in raw]
    return ("\n".join(lines) + "\n").encode("ascii")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--json", type=Path, default=DEFAULT_JSON)
    parser.add_argument("--hex", type=Path, default=DEFAULT_HEX)
    args = parser.parse_args()
    args.json.parent.mkdir(parents=True, exist_ok=True)
    args.hex.parent.mkdir(parents=True, exist_ok=True)
    args.json.write_bytes(render_json())
    args.hex.write_bytes(render_hex())
    print(f"AFE_PL_V2_CRC_VECTOR_EXPORT_OK json={args.json} hex={args.hex}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
