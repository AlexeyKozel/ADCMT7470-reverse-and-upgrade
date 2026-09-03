#!/usr/bin/env python3
"""Fail closed on language, provenance, secret, and artifact drift."""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

import build_public_release_manifest as release_manifest


ROOT = Path(__file__).resolve().parents[1]
MAX_PUBLIC_FILE_BYTES = 5 * 1024 * 1024
FORBIDDEN_SUFFIXES = {
    ".bit",
    ".bin",
    ".dcp",
    ".dll",
    ".elf",
    ".exe",
    ".hwdef",
    ".jou",
    ".log",
    ".pb",
    ".pdf",
    ".raw",
    ".xsa",
}
FORBIDDEN_DIRS = {
    ".Xil",
    ".cache",
    ".gen",
    ".runs",
    "ROM_dump",
    "build",
    "experiments",
    "hypotheses",
}
TEXT_SUFFIXES = {
    "",
    ".c",
    ".h",
    ".hex",
    ".json",
    ".md",
    ".ps1",
    ".py",
    ".sv",
    ".txt",
}
CYRILLIC = re.compile(
    "[\u0400-\u052f\u2de0-\u2dff\ua640-\ua69f]"
)
LOCAL_PATH = re.compile(r"(?<![A-Za-z0-9])[A-Za-z]:[\\/]", re.IGNORECASE)
PRIVATE_ADDRESS = re.compile(r"\b192\.168\.\d{1,3}\.\d{1,3}\b")
SECRET_ASSIGNMENT = re.compile(
    r"(?:password|passwd|api[_ -]?key|access[_ -]?token|private[_ -]?key)"
    r"\s*[:=]\s*['\"][^'\"]+['\"]",
    re.IGNORECASE,
)
PRIVATE_KEY = re.compile(r"BEGIN (?:RSA |OPENSSH |EC )?PRIVATE KEY")
MARKDOWN_LINK = re.compile(r"(?<!!)\[[^\]]+\]\(([^)]+)\)")


class PublicTreeError(RuntimeError):
    """Raised on any public projection policy violation."""


def validate() -> dict[str, object]:
    release_manifest.check_manifest()
    manifest = json.loads(release_manifest.OUTPUT.read_text(encoding="utf-8"))
    errors: list[str] = []

    for row in manifest["files"]:
        relative = Path(row["path"])
        path = ROOT / relative
        if any(part in FORBIDDEN_DIRS for part in relative.parts):
            errors.append(f"forbidden directory: {relative.as_posix()}")
        if path.suffix.lower() in FORBIDDEN_SUFFIXES:
            errors.append(f"forbidden artifact: {relative.as_posix()}")
        if path.stat().st_size > MAX_PUBLIC_FILE_BYTES:
            errors.append(f"oversized file: {relative.as_posix()}")
        if "_RU" in path.name.upper():
            errors.append(f"localized private filename: {relative.as_posix()}")

        if path.suffix.lower() not in TEXT_SUFFIXES:
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            errors.append(f"non-UTF-8 public text: {relative.as_posix()}")
            continue
        if CYRILLIC.search(text):
            errors.append(f"Cyrillic text: {relative.as_posix()}")
        if LOCAL_PATH.search(text):
            errors.append(f"absolute local path: {relative.as_posix()}")
        if PRIVATE_ADDRESS.search(text):
            errors.append(f"private IPv4 address: {relative.as_posix()}")
        if SECRET_ASSIGNMENT.search(text) or PRIVATE_KEY.search(text):
            errors.append(f"secret-like material: {relative.as_posix()}")
        if path.suffix.lower() == ".md":
            for target in MARKDOWN_LINK.findall(text):
                target = target.strip().strip("<>").split("#", 1)[0]
                if not target or "://" in target or target.startswith("mailto:"):
                    continue
                linked = (path.parent / target).resolve()
                try:
                    linked.relative_to(ROOT)
                except ValueError:
                    errors.append(
                        f"markdown link leaves public tree: {relative.as_posix()} -> {target}"
                    )
                    continue
                if not linked.exists():
                    errors.append(
                        f"missing markdown link: {relative.as_posix()} -> {target}"
                    )

    if errors:
        raise PublicTreeError("\n".join(errors))

    return {
        "status": "ok",
        "files": manifest["file_count"],
        "language": manifest["language"],
        "max_file_bytes": MAX_PUBLIC_FILE_BYTES,
        "live_hardware_authorization": False,
    }


def main() -> int:
    try:
        result = validate()
    except (PublicTreeError, release_manifest.ManifestError) as exc:
        print(str(exc), file=sys.stderr)
        return 1
    print(json.dumps(result, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
