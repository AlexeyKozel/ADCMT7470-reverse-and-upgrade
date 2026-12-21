# Public Projection and Provenance

## Purpose

This repository is a curated English snapshot of the current state of a larger
local research workspace. It has a new, clean Git history. The private
canonical workspace remains the authority for detailed evidence records. Raw
acquisition bytes published here are hash-bound copies of that authority.

The projection is intentionally not a byte-for-byte mirror.

## Research supplement

The review covers 74 commits after the baseline below, ending at
`ecb825b830faea8be10301ee679fc8414e1ae9c6`. The update extracts
instrument research only. It preserves the original snapshot identifiers
in the manifest. File hashes cover the combined public tree.

The [A01 map](../machine/A01_CALIBRATION_MAP.json) records addresses,
formulas and record digests. The [bench extracts](../evidence/ANALOG_OBSERVATIONS.json)
contain selected observations and hashes of laboratory sources.
The [offline checker](../tools/evidence/check_research.py) reproduces
selected results from public files. It does not reconstruct private
acquisition logs. The [trace comparison](STARTUP_AND_CALIBRATION.md)
also includes a later reanalysis of earlier stock recordings.

## Source snapshot

| Item | Identity |
|---|---|
| Internal source commit | `45731df97b75bc4997d97208d0d86dda1e4b6a32` |
| Controller manifest schema | `82` |
| Controller manifest SHA-256 | `37B213335527F80FC8FBB811E850A9DC3EEFF85239C6ADB1275B1826114CC521` |
| Canonical CMDT census SHA-256 | `958C9BA381731D610AD106F23EDA68BDDDB0A37C435DD78A00B31968A06CF2CD` |
| CMDT semantic matrix SHA-256 | `4685E65BB315F82E6A2054DBE12D20B462A1D894EE0129DB168E9255D134F416` |
| U1 bitmap contract SHA-256 | `3E0E74376D53D76E755AAA426894C6F0E3B1CFE9D0EBA494211D04BD5DF77E31` |
| Analog-line self-test contract SHA-256 | `9BE288CF506B616321685D75C993849AEA170A65EFFAE89169FB8567F6FB0FC4` |
| PL v2 private snapshot manifest SHA-256 | `5095416D013E5AEBDD93C6DE8DA2459F9274AD9B051AED0CBE9C458D01DE3826` |

The internal source commit is an evidence identity, not a public Git parent.
Files copied without translation preserve their byte hashes; translated
public documents and comments receive new public hashes.

## Included material

- English public specifications and status documents;
- selected compact machine-readable contracts and vectors;
- portable C reference components and tests;
- Python ABI and U1 compiler components;
- selected PL ABI, isolated RTL primitives, testbenches, and runners;
- all 397 preserved logic-analyzer acquisitions in hash-bound ZIP packages;
- the raw U17 external-Flash dump, a byte-swapped analysis view, and the
  extracted XCS30XL Express configuration payload;
- current U17 static-analysis contracts and a deterministic public-release
  manifest.

## Excluded material

- vendor manuals, datasheets, and generated IP;
- local hardware-session logs and orchestration transcripts;
- board credentials, private network addresses, and absolute workstation paths;
- Russian language internal reports, project-management files, and hypotheses
  imported from other instrument projects;
- historical hypothesis files and standalone obsolete analysis versions;
- Vivado build, cache, run, checkpoint, and generated simulation trees.

Exclusion does not invalidate a claim by itself. Public machine contracts pin
their source identities. The evidence packages preserve source bytes while
their public manifests omit private paths and operational session narrative.

Current contracts may reject unsafe input or an invalid state as part of their
runtime API. Such rejection paths are current implementation behavior, not
publication of an old research hypothesis.

## Evidence rules

1. Raw observation, interpretation, hypothesis, and confirmed conclusion are
   separate categories.
2. Decompiler output is not raw fact.
3. Similarity to another instrument is not ADCMT 7470 evidence.
4. Offline replay does not prove electrical, physical, live, or metrological
   behavior.
5. Observed timing extrema are corpus bounds, not guaranteed receiver limits.
6. Every safety or readiness claim remains fail-closed until its own evidence
   gate is satisfied.

## Public manifest

`PUBLIC_RELEASE_MANIFEST.json` lists every public file except itself with its
size and SHA-256. Regenerate or verify it with:

```powershell
python -B .github/scripts/build_public_release_manifest.py --write
python -B .github/scripts/build_public_release_manifest.py --check
python -B .github/scripts/validate_public_tree.py
```

The validator rejects an unlisted file, hash or size drift, Cyrillic text,
absolute local paths, selected secret-like patterns, prohibited binary/build
artifacts, and files larger than the public size limit.
