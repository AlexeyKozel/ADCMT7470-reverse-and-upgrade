# ADCMT 7470 Reverse Engineering and Replacement Controller

Evidence-bound reverse engineering of the ADCMT 7470 digital-to-analog control
boundary, with an experimental replacement-controller path.

> **Active development** — The replacement controller implementation has moved to [ADCMT7470-alternative-controller](https://github.com/AlexeyKozel/ADCMT7470-alternative-controller).

## Research update

- [A01 execution](docs/A01_EXECUTION.md) follows the error dispatcher,
  calibration records and normal voltage transform.
- [Startup and calibration](docs/STARTUP_AND_CALIBRATION.md) compares
  command sequences with four original logic analyser recordings.
- [Analogue characterisation](docs/ANALOG_CHARACTERIZATION.md) covers
  current settling, relay isolation, resistance transfer and ADC spread.

Run `python -B tools/evidence/check_research.py` with Python 3.10 or
later. It reads local evidence only. See [provenance](docs/PROVENANCE.md)
for the scope of the update.

## Purpose

This project reconstructs the observable interface between the original
digital controller and the ADCMT 7470 analog board. The practical goal is a
safe, evidence-based replacement controller, not a byte-for-byte clone of the
original firmware.

The public scope covers:

- the five-wire `CMDT`, `ADTRG`, `ADRST`, `ADDT`, and `STDT` interface;
- command/state transport and externally observable analog-board behavior;
- bounded machine-readable controller contracts and offline replay;
- a portable C reference layer;
- an experimental Antminer/Xilinx Zynq PL scaffold.

Front-panel emulation, GPIB compatibility, exact original display arithmetic,
native NVM writes, vendor manuals, and unrestricted live control are outside
this public release. A hash-bound U17 external-Flash snapshot is included as
research evidence; it is not a complete bootable firmware image.

## Evidence status

The repository deliberately distinguishes `CONFIRMED`, `OBSERVED`, `STRONG`,
`INFERRED`, `HYPOTHESIS`, `DESIGN`, and `OPEN`. Repetition of one inference is
not independent evidence, and offline replay is not physical validation.

Current evidence-backed results include:

- self-clocked line encodings for 16-bit CMDT, 32-bit ADDT, and 16-bit STDT;
- a canonical native/OEM CMDT corpus of 190 sources and 19,461 valid frames;
- an inclusive research inventory of 198 paths and 20,100 frames, kept
  separate from canonical evidence;
- 27 observed CMDT high-byte families and 127 exact words;
- exact stateful family08 replay for 71/71 canonical frames;
- a retained two-plane `8 + 7` U1 control bitmap with observed multi-hot states
  and no demonstrated hardware one-hot interlock;
- fail-closed offline controller, status, recovery, and acquisition contracts.

See [Project Status](docs/PROJECT_STATUS.md) and the
[Five-Wire Interface Specification](docs/FIVE_WIRE_INTERFACE.md).
The measured U1 control freedom and one explicitly non-validated replacement
option are documented in [U1 Multiplexer Upgrade Candidate](docs/U1_MULTIPLEXER_UPGRADE_CANDIDATE.md).
The complete logic-analyzer acquisition inventory and the U17 binary evidence
package are documented in [Evidence Corpus](evidence/README.md). Current U17
static findings are summarized in [U17 Firmware Analysis](docs/U17_FIRMWARE_ANALYSIS.md).

## Historical controller and PL status (September snapshot)

The AFE PL v2 tree is an offline design and verification scaffold. It contains
ABI, ownership, integrity, raw-ring, first-fault, and output-guard primitives,
plus an offline U1 transaction compiler. It is not an integrated controller:

- there is no physical top level or XDC;
- there is no CMDT emitter, ADTRG/ADRST generator, or ADDT/STDT decoder;
- there is no integrated profile sequencer or RTL U1 transaction guard;
- current-hash dynamic simulation, synthesis, implementation, and timing
  closure are incomplete;
- there is no public live-authorized bitstream.

The current source must not be loaded as a live analog-board controller. See
[PL Architecture](docs/PL_ARCHITECTURE.md).

## Repository layout

```text
docs/        English public specifications, status, and provenance
machine/     Selected compact machine-readable contracts and test vectors
reference/c/ Portable C reference components and unit tests
src/pl/host/ Python ABI and fail-closed U1 transaction compiler
src/pl/      Selected ABI, RTL primitives, testbenches, and simulation runners
tools/       Evidence decoding and inspection utilities
evidence/    Hash-bound raw capture and U17 evidence packages
.github/     CI and publication-integrity plumbing
```

Vendor manuals, local project journals, generated Vivado outputs, private
workspace paths, and historical/rejected hypothesis files are not part of this
projection. Raw captures and U17 binary evidence are distributed as ZIP files
because their uncompressed logical size is about 81.7 GB.

## Quick verification

```powershell
python -B .github/scripts/build_public_release_manifest.py --check
python -B .github/scripts/validate_public_tree.py
python -B src/pl/host/test_u1_bitmap_transaction.py
```

The C and SystemVerilog files are reference and scaffold sources. Their
availability here does not imply physical readiness or metrological validity.

## Safety boundary

An unexpected frame, ambiguous state update, reset during a transaction, or
conversion timeout is a fault. A replacement controller must preserve raw
evidence, invalidate uncertain state, block further triggers, and require an
explicitly proven recovery procedure or instrument restart.

No raw bitmap, arbitrary CMDT word, relay state, or live experiment should be
assumed safe merely because it appears in an offline artifact.

## Roadmap

1. Integrate fail-closed request validation and typed raw-event publication.
2. Implement and verify five-wire codecs and the bounded profile sequencer.
3. Add an RTL U1 shadow ledger and staged sequencer, initially on dummy pins.
4. Close reset, clock, watchdog, CDC, synthesis, and timing behavior.
5. Validate an LA-only bitstream with the analog board disconnected.
6. Promote only named, bounded profiles after electrical and waveform closure.
7. Add calibration and linearization only after deterministic raw acquisition.

## License

No license has been granted yet. See [NOTICE.md](NOTICE.md).
