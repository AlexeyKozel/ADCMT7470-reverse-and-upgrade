# Project Status

For subsequent research see [A01 execution](A01_EXECUTION.md),
[startup traces](STARTUP_AND_CALIBRATION.md) and
[analogue measurements](ANALOG_CHARACTERIZATION.md).

## Historical baseline

Snapshot date: 2026-09-03
Internal evidence snapshot: `45731df97b75bc4997d97208d0d86dda1e4b6a32`
Controller manifest v82 SHA-256:
`37B213335527F80FC8FBB811E850A9DC3EEFF85239C6ADB1275B1826114CC521`

## Status matrix

| Area | Status | Evidence-backed result | Boundary |
|---|---|---|---|
| Five-wire interface | `CONFIRMED / OBSERVED` | Line directions and bit-level transports are reconstructed. | Final electrical limits and receiver margins remain open. |
| CMDT corpus | `CONFIRMED` | 190 canonical sources, 19,461 valid frames, 27 observed high bytes, and 127 exact words. | Indirect, RAM, and internal-flash producer completeness remains open. |
| Family08 state model | `CONFIRMED, bounded` | Exact stateful replay covers 71/71 canonical frames. | Physical meaning and safe synthesis of every possible state are incomplete. |
| U1 multiplexer control | `STRONG, bounded` | Retained `8 + 7` control planes and multi-hot capability were externally measured. | Safe physical configurations must be enforced by the replacement controller. |
| Startup replay | `CONFIRMED offline` | The captured startup trace is executable as a hash-bound oracle. | It is not proven to be minimal or universally safe for live startup. |
| U17 static analysis | `CONFIRMED / STRONG, bounded` | External-Flash dump, XCS30XL payload, diagnostic routines, command builders, and MMIO read census are published. | Low-address firmware, boot ownership, direct MMIO-to-pin causality, and complete binary coverage remain open. |
| Status and recovery | `CONFIRMED static / OBSERVED wire` | Contextual STDT handling, self-test, epoch, and fail-closed recovery contracts exist. | Physical producer causality, queue drain, freshness, and live timeout limits remain open. |
| Ordinary acquisition | `CONFIRMED offline / OPEN live` | Nineteen static output plans and bounded DCV lifecycle contracts exist. | Live validity, generic phase identity, ordinary ohms acquisition, and metrology remain open. |
| PL v2 | `OFFLINE SOURCE SCAFFOLD` | ABI, integrity, ownership primitives, and a host-side U1 compiler are present. | No integrated sequencer, physical top, current-hash full simulation, or live authorization. |
| Unrestricted controller replacement | `NOT READY` | Implementation work can proceed behind fail-closed gates. | Physical and end-to-end closure is incomplete. |

## Current public deliverables

- selected machine-readable protocol and hardware-control contracts;
- canonical/inclusive CMDT corpus separation;
- selected command/state control contracts and wire test vectors;
- U1 15-bit bitmap evidence and a source-bound host transaction compiler;
- a portable C wire/transaction reference layer;
- PL ABI v2 and isolated integrity, ownership, ring, fault, and guard primitives;
- all 397 raw logic-analyzer acquisitions with per-file SHA-256 and explicit
  canonical-versus-supplemental evidence status;
- the raw U17 dump, derived binary views, and current U17 static-analysis
  contracts;
- English evidence, interface, architecture, and provenance documents.

## Important findings

### The analog-board ASIC is permissive

Observed multi-hot U1 states disprove a hardware one-hot interlock for the
tested combinations. This provides flexibility for a future multiplexer
upgrade, but it also means that the replacement controller must enforce every
safety rule. Its production API must use named allowlisted states, not
unrestricted raw bitmaps.

One possible two-device `MUX36S08` replacement is published separately as a
`DESIGN CANDIDATE`; it has not been built or metrologically validated.

### Status is contextual

`STDT=0x8003` and `STDT=0xB003` cannot be globally renamed `READY`, `SUCCESS`,
`BUSY`, or `ERROR`. Status words are stored raw and interpreted using the
active request and consumer context.

### Conversion timeout is a fault

Each conversion has its own ADTRG event. If no complete ADDT frame arrives in
the profile-specific window, the result is not an empty measurement. The
controller must latch a fault, stop further triggers, preserve trace context,
invalidate the affected state, and require an explicit recovery boundary or
instrument restart.

### Current-source off supports a zero-current phase

The verified `0C00` state physically disables the current source while
retaining its selected family-0B step and without requiring K5 to change. A
replacement-controller profile can use this to estimate and subtract the
connection thermoelectric EMF of a resistor or resistance standard. This is a
documented design capability; settling and metrological validation remain
open.

### PL acceleration is a target, not a current claim

The intended architecture delegates deterministic timing, framing, request
identity, raw phase capture, deadlines, and first-fault recording to PL. Mode,
range, autorange, calibration, linearization, and final engineering results
remain processor responsibilities. The present v2 files are building blocks
for that architecture, not a completed acquisition engine.

## Immediate milestone

Connect the existing PL primitives into an output-free integration test,
publish typed ADDT/STDT raw events with immutable request identity, and prove
fault behavior. Physical outputs remain disconnected until current-source,
multiplexer, reset, clock, CDC, timing, and waveform gates have passed.
