#!/usr/bin/env python3
"""Tests for U17-to-XCS30XL extraction using the published evidence ZIP."""

from __future__ import annotations

import hashlib
import importlib.util
import unittest
import zipfile
from pathlib import Path


TOOLS = Path(__file__).resolve().parents[1]
ROOT = Path(__file__).resolve().parents[3]
MODULE_PATH = TOOLS / "extract_xcs30xl_express_bitstream.py"
SPEC = importlib.util.spec_from_file_location("xcs30xl_extractor", MODULE_PATH)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
ARCHIVE = ROOT / "evidence" / "archives" / "adcmt7470-u17-binary-evidence-v1.zip"
RAW_MEMBER = "ROM_dump/M29W400B@TSOP48_U17_ADC7470_A01.BIN"


class Xcs30xlExtractorTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        with zipfile.ZipFile(ARCHIVE) as archive:
            cls.raw = archive.read(RAW_MEMBER)

    def test_published_raw_reproduces_exact_payload(self) -> None:
        transformed, metadata = MODULE.extract(self.raw)
        self.assertEqual(
            hashlib.sha256(transformed).hexdigest(), MODULE.TRANSFORMED_SHA256
        )
        self.assertEqual(metadata["format"], "ADCMT7470 XCS30XL Express bitstream slice")
        self.assertEqual(metadata["status"], "CONFIRMED")
        self.assertEqual(metadata["body_sha256"], MODULE.BODY_SHA256)
        self.assertEqual(metadata["boot_authority"], "OPEN")

    def test_mutated_raw_is_rejected(self) -> None:
        mutated = bytearray(self.raw)
        mutated[MODULE.SOURCE_OFFSET] ^= 1
        with self.assertRaises(ValueError):
            MODULE.extract(bytes(mutated))


if __name__ == "__main__":
    unittest.main()
