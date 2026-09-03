#!/usr/bin/env python3
"""Build or verify the deterministic public-release file manifest."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "PUBLIC_RELEASE_MANIFEST.json"
SKIP_DIRS = {".git", "__pycache__", ".pytest_cache"}
SOURCE_COMMIT = "45731df97b75bc4997d97208d0d86dda1e4b6a32"
SOURCE_MANIFEST_SHA256 = (
    "37B213335527F80FC8FBB811E850A9DC3EEFF85239C6ADB1275B1826114CC521"
)


class ManifestError(RuntimeError):
    """Raised when the public release tree is not deterministic."""


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest().upper()


def public_files() -> list[Path]:
    files: list[Path] = []
    for path in ROOT.rglob("*"):
        if not path.is_file() or path == OUTPUT:
            continue
        relative = path.relative_to(ROOT)
        if any(part in SKIP_DIRS for part in relative.parts):
            continue
        if path.suffix.lower() in {".pyc", ".pyo"}:
            continue
        files.append(relative)
    return sorted(files, key=lambda item: item.as_posix())


def build_document() -> dict[str, object]:
    rows: list[dict[str, object]] = []
    for relative in public_files():
        data = (ROOT / relative).read_bytes()
        rows.append(
            {
                "path": relative.as_posix(),
                "size_bytes": len(data),
                "sha256": sha256_bytes(data),
            }
        )
    return {
        "schema": "adcmt7470-public-release-manifest-v1",
        "version": 1,
        "language": "English",
        "source_snapshot": {
            "internal_commit": SOURCE_COMMIT,
            "controller_manifest_version": 82,
            "controller_manifest_sha256": SOURCE_MANIFEST_SHA256,
        },
        "scope": {
            "projection": "CURATED_PUBLIC_SNAPSHOT",
            "raw_firmware_included": False,
            "raw_logic_analyzer_captures_included": False,
            "vendor_documents_included": False,
            "generated_vivado_trees_included": False,
            "historical_or_rejected_hypothesis_files_included": False,
            "live_hardware_authorization": False,
        },
        "file_count": len(rows),
        "files": rows,
    }


def canonical_bytes() -> bytes:
    return (
        json.dumps(build_document(), indent=2, sort_keys=True, ensure_ascii=True)
        + "\n"
    ).encode("utf-8")


def write_manifest() -> None:
    OUTPUT.write_bytes(canonical_bytes())


def check_manifest() -> None:
    if not OUTPUT.is_file():
        raise ManifestError("PUBLIC_RELEASE_MANIFEST.json is missing")
    expected = canonical_bytes()
    actual = OUTPUT.read_bytes()
    if actual != expected:
        raise ManifestError("public release manifest is stale or noncanonical")


def main() -> int:
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--write", action="store_true")
    mode.add_argument("--check", action="store_true")
    args = parser.parse_args()

    if args.write:
        write_manifest()
    else:
        check_manifest()

    document = build_document()
    print(
        json.dumps(
            {
                "status": "ok",
                "file_count": document["file_count"],
                "output": OUTPUT.name,
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
