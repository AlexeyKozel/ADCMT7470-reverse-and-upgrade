#!/usr/bin/env python3
"""Fail closed on language, provenance, secret, and artifact drift."""

from __future__ import annotations

import json
import hashlib
import re
import sys
import zipfile
from pathlib import Path

import build_public_release_manifest as release_manifest


ROOT = Path(__file__).resolve().parents[2]
MAX_PUBLIC_FILE_BYTES = 5 * 1024 * 1024
MAX_EVIDENCE_ARCHIVE_BYTES = 40 * 1024 * 1024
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


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def validate_evidence_assets(errors: list[str]) -> None:
    evidence_manifest_path = (
        ROOT / "evidence" / "manifests" / "EVIDENCE_RELEASE_MANIFEST.json"
    )
    corpus_manifest_path = (
        ROOT / "evidence" / "manifests" / "CAPTURE_CORPUS_MANIFEST.json"
    )
    if not evidence_manifest_path.is_file() or not corpus_manifest_path.is_file():
        errors.append("evidence corpus manifests are missing")
        return

    evidence = json.loads(evidence_manifest_path.read_text(encoding="utf-8"))
    corpus = json.loads(corpus_manifest_path.read_text(encoding="utf-8"))
    assets = evidence.get("assets", [])
    if evidence.get("asset_count") != len(assets):
        errors.append("evidence asset_count mismatch")
    archive_dir = ROOT / "evidence" / "archives"
    actual_names = {path.name for path in archive_dir.glob("*.zip")}
    declared_names = {str(row.get("filename")) for row in assets}
    if actual_names != declared_names:
        errors.append("evidence archive set does not match evidence manifest")

    for row in assets:
        name = str(row.get("filename"))
        path = archive_dir / name
        if not path.is_file():
            continue
        if path.stat().st_size != int(row.get("size_bytes", -1)):
            errors.append(f"evidence size mismatch: {name}")
        if sha256(path) != str(row.get("sha256", "")).upper():
            errors.append(f"evidence SHA-256 mismatch: {name}")
        try:
            with zipfile.ZipFile(path) as archive:
                names = archive.namelist()
        except (OSError, zipfile.BadZipFile) as exc:
            errors.append(f"invalid evidence ZIP: {name}: {exc}")
            continue
        for member in names:
            member_path = Path(member)
            if member_path.is_absolute() or ".." in member_path.parts:
                errors.append(f"unsafe ZIP member: {name}: {member}")
        required_manifest = (
            "U17_BINARY_PACKAGE_MANIFEST.json"
            if row.get("kind") == "U17_BINARY_EVIDENCE"
            else "CAPTURE_PACKAGE_MANIFEST.json"
        )
        if names.count(required_manifest) != 1:
            errors.append(f"missing or duplicate package manifest: {name}")

    packages = corpus.get("packages", [])
    capture_names = {
        str(row.get("filename"))
        for row in assets
        if row.get("kind") == "RAW_LOGIC_ANALYZER_CAPTURES"
    }
    if {str(row.get("filename")) for row in packages} != capture_names:
        errors.append("capture package set does not match evidence assets")
    if corpus.get("capture_count") != 397:
        errors.append("unexpected complete capture count")
    if corpus.get("logical_size_bytes") != 81734613436:
        errors.append("unexpected complete capture logical size")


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
        is_evidence_archive = (
            relative.parts[:2] == ("evidence", "archives")
            and path.suffix.lower() == ".zip"
        )
        if path.suffix.lower() == ".zip" and not is_evidence_archive:
            errors.append(f"archive outside evidence/archives: {relative.as_posix()}")
        size_limit = (
            MAX_EVIDENCE_ARCHIVE_BYTES
            if is_evidence_archive
            else MAX_PUBLIC_FILE_BYTES
        )
        if path.stat().st_size > size_limit:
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

    validate_evidence_assets(errors)

    if errors:
        raise PublicTreeError("\n".join(errors))

    return {
        "status": "ok",
        "files": manifest["file_count"],
        "language": manifest["language"],
        "max_file_bytes": MAX_PUBLIC_FILE_BYTES,
        "max_evidence_archive_bytes": MAX_EVIDENCE_ARCHIVE_BYTES,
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
