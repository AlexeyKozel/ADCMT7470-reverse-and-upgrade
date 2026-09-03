#!/usr/bin/env python3
"""Extract transition CSV files from published DSLogic headless captures.

The ``dreamsourcelab_la_cross_data_v1`` format stores one little-endian
``uint64`` per selected channel for every group of 64 samples. Channel words
are ordered by ascending physical channel number and bits are time-ordered
least-significant bit first.
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import struct
from pathlib import Path


SUPPORTED_SCHEMAS = {
    "adcmt7470-raw-capture-package-v1",
    "adcmt7470-raw-capture-supplemental-package-v1",
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def safe_member(root: Path, relative: str) -> Path:
    root = root.resolve()
    path = (root / relative).resolve()
    try:
        path.relative_to(root)
    except ValueError as exc:
        raise ValueError(f"capture path escapes extraction root: {relative}") from exc
    return path


def find_entry(manifest: dict[str, object], capture_id: str) -> dict[str, object]:
    if manifest.get("schema") not in SUPPORTED_SCHEMAS:
        raise ValueError(f"unsupported package schema: {manifest.get('schema')!r}")
    matches = [
        entry
        for entry in manifest.get("captures", [])
        if entry.get("capture_id") == capture_id
    ]
    if len(matches) != 1:
        raise ValueError(
            f"capture_id must select exactly one entry; found {len(matches)}"
        )
    return matches[0]


def channel_mapping(entry: dict[str, object]) -> list[tuple[str, int]]:
    mapping: dict[str, int] = {}
    for field in ("channel_map", "additional_channels"):
        value = entry.get(field)
        if isinstance(value, dict):
            for signal, channel in value.items():
                mapping[str(signal)] = int(channel)

    captured = entry.get("captured_channels")
    if isinstance(captured, list):
        used = set(mapping.values())
        for channel_value in captured:
            channel = int(channel_value)
            if channel not in used:
                mapping[f"CH{channel}"] = channel

    if not mapping:
        raise ValueError("capture entry has no channel map or captured channel list")
    if len(set(mapping.values())) != len(mapping):
        raise ValueError("multiple signal names map to the same physical channel")
    return sorted(mapping.items(), key=lambda item: item[1])


def validate_format(entry: dict[str, object]) -> None:
    raw_format = entry.get("raw_format")
    if raw_format is None:
        # Canonical v1 entries predate per-entry format duplication. Their
        # source class and .raw extension bind this documented corpus format.
        return
    if not isinstance(raw_format, dict):
        raise ValueError("raw_format must be an object")
    if raw_format.get("name") != "dreamsourcelab_la_cross_data_v1":
        raise ValueError(f"unsupported raw format: {raw_format.get('name')!r}")
    if int(raw_format.get("cross_data_word_samples", 64)) != 64:
        raise ValueError("only 64-sample channel words are supported")
    if raw_format.get("bit_order_within_channel_word") != "lsb_first":
        raise ValueError("only lsb_first channel words are supported")


def extract(
    extraction_root: Path,
    package_manifest: Path,
    capture_id: str,
    output_dir: Path,
) -> dict[str, object]:
    manifest = json.loads(package_manifest.read_text(encoding="utf-8"))
    entry = find_entry(manifest, capture_id)
    if entry.get("source_format") != "raw":
        raise ValueError("selected entry is not a headless .raw capture")
    validate_format(entry)

    raw = safe_member(extraction_root, str(entry["archive_path"]))
    if raw.stat().st_size != int(entry["size_bytes"]):
        raise ValueError("raw size does not match package manifest")
    actual_hash = sha256(raw)
    if actual_hash != str(entry["sha256"]).upper():
        raise ValueError("raw SHA-256 does not match package manifest")

    ordered = channel_mapping(entry)
    sample_rate = int(entry["samplerate_hz"])
    if sample_rate <= 0:
        raise ValueError("sample rate must be positive")
    channel_count = len(ordered)
    group_bytes = channel_count * 8
    raw_size = raw.stat().st_size
    if raw_size % group_bytes:
        raise ValueError("raw size is not a whole 64-sample channel group")
    total_samples = raw_size // group_bytes * 64

    output_dir.mkdir(parents=True, exist_ok=False)
    streams = []
    writers = []
    paths = []
    for signal, channel in ordered:
        path = output_dir / f"channel_{channel}_{signal}.csv"
        stream = path.open("x", encoding="utf-8", newline="")
        writer = csv.writer(stream)
        writer.writerow(["sample", "time_s", "level"])
        streams.append(stream)
        writers.append(writer)
        paths.append(path)

    previous: list[int | None] = [None] * channel_count
    edge_counts = [0] * channel_count
    sample_base = 0
    unpack = struct.Struct("<" + "Q" * channel_count)
    mask = (1 << 64) - 1
    try:
        with raw.open("rb") as source:
            while group := source.read(group_bytes):
                if len(group) != group_bytes:
                    raise ValueError("truncated channel group")
                for index, value in enumerate(unpack.unpack(group)):
                    if previous[index] is None:
                        level = value & 1
                        writers[index].writerow([0, "0.000000000", level])
                        previous[index] = level
                    changes = (value ^ (value << 1)) & mask
                    if (value & 1) == previous[index]:
                        changes &= ~1
                    else:
                        changes |= 1
                    while changes:
                        low = changes & -changes
                        bit = low.bit_length() - 1
                        sample = sample_base + bit
                        level = (value >> bit) & 1
                        writers[index].writerow(
                            [sample, f"{sample / sample_rate:.9f}", level]
                        )
                        previous[index] = level
                        edge_counts[index] += 1
                        changes ^= low
                sample_base += 64
    finally:
        for stream in streams:
            stream.close()

    result = {
        "schema": "adcmt7470-public-cross-data-edges-v1",
        "capture_id": capture_id,
        "source_archive_path": entry["archive_path"],
        "source_raw_sha256": actual_hash,
        "sample_rate_hz": sample_rate,
        "total_samples": total_samples,
        "duration_seconds": total_samples / sample_rate,
        "channels": [
            {
                "signal": signal,
                "channel": channel,
                "csv": paths[index].name,
                "edge_count": edge_counts[index],
                "csv_sha256": sha256(paths[index]),
            }
            for index, (signal, channel) in enumerate(ordered)
        ],
    }
    summary = output_dir / "summary.json"
    summary.write_text(
        json.dumps(result, ensure_ascii=True, indent=2) + "\n",
        encoding="utf-8",
    )
    return result


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Extract edge CSV files from a published headless capture"
    )
    parser.add_argument("extraction_root", type=Path)
    parser.add_argument("package_manifest", type=Path)
    parser.add_argument("capture_id")
    parser.add_argument("output_dir", type=Path)
    args = parser.parse_args()
    result = extract(
        args.extraction_root,
        args.package_manifest,
        args.capture_id,
        args.output_dir,
    )
    print(json.dumps({"status": "ok", **result}, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
