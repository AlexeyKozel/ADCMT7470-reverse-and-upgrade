#!/usr/bin/env python3
"""Unit tests for the public cross-data edge extractor."""

from __future__ import annotations

import csv
import hashlib
import importlib.util
import json
import struct
import tempfile
import unittest
from pathlib import Path


MODULE_PATH = Path(__file__).resolve().parents[1] / "extract_cross_data_edges.py"
SPEC = importlib.util.spec_from_file_location("extract_cross_data_edges", MODULE_PATH)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class ExtractCrossDataEdgesTest(unittest.TestCase):
    def test_hash_bound_two_channel_capture(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            capture = root / "captures" / "synthetic" / "capture.raw"
            capture.parent.mkdir(parents=True)
            words = (
                0,
                ((1 << 32) - 1) << 32,
                (1 << 64) - 1,
                (1 << 64) - 1,
            )
            capture.write_bytes(struct.pack("<QQQQ", *words))
            digest = hashlib.sha256(capture.read_bytes()).hexdigest().upper()
            manifest = {
                "schema": "adcmt7470-raw-capture-supplemental-package-v1",
                "captures": [
                    {
                        "capture_id": "synthetic",
                        "archive_path": "captures/synthetic/capture.raw",
                        "source_format": "raw",
                        "size_bytes": capture.stat().st_size,
                        "sha256": digest,
                        "samplerate_hz": 64,
                        "captured_channels": [1, 4],
                        "channel_map": {"ADDT": 1, "CMDT": 4},
                        "raw_format": {
                            "name": "dreamsourcelab_la_cross_data_v1",
                            "cross_data_word_samples": 64,
                            "bit_order_within_channel_word": "lsb_first",
                        },
                    }
                ],
            }
            manifest_path = root / "CAPTURE_PACKAGE_MANIFEST.json"
            manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
            output = root / "edges"

            result = MODULE.extract(root, manifest_path, "synthetic", output)

            self.assertEqual(result["total_samples"], 128)
            self.assertEqual(result["sample_rate_hz"], 64)
            self.assertEqual(
                [(row["signal"], row["edge_count"]) for row in result["channels"]],
                [("ADDT", 1), ("CMDT", 1)],
            )
            with (output / "channel_1_ADDT.csv").open(newline="") as stream:
                rows = list(csv.reader(stream))
            self.assertEqual(rows[1], ["0", "0.000000000", "0"])
            self.assertEqual(rows[2], ["64", "1.000000000", "1"])
            with (output / "channel_4_CMDT.csv").open(newline="") as stream:
                rows = list(csv.reader(stream))
            self.assertEqual(rows[1], ["0", "0.000000000", "0"])
            self.assertEqual(rows[2], ["32", "0.500000000", "1"])


if __name__ == "__main__":
    unittest.main()
