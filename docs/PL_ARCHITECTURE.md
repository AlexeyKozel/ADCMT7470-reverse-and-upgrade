# Antminer XC7Z010 Platform and AFE PL v2

Status: **OFFLINE DESIGN AND VERIFICATION SCAFFOLD - NOT SAFE FOR LIVE LOAD**

AFE PL v2 is the current development path for an ADCMT 7470 replacement
controller on the Antminer Ctrl_C41 board and its Xilinx Zynq-7000
`XC7Z010-CLG400-1`. The platform can load PL from Linux and has demonstrated
deterministic five-wire transport in a bounded research configuration. That
platform capability does not validate v2: the current v2 tree has no physical
top level and no bitstream.

## Platform baseline

- Antminer Ctrl_C41 with `xc7z010clg400-1`;
- Vivado 2026.1 development environment;
- nominal PL clock: 50 MHz;
- volatile PL loading through Linux `/dev/xdevcfg`;
- host-controlled deterministic scheduling;
- independent ADDT and STDT receive paths in the validated research platform.

The research adapter mapping is:

| Signal | Antminer connector | Zynq ball | Direction |
|---|---|---|---|
| ADDT | J8-3 | W19 | input |
| STDT | J7-4 | W18 | input |
| ADRST | J8-11 | V16 | tri-stated output |
| ADTRG | J7-15 | U20 | tri-stated output |
| CMDT | J7-11 | V20 | tri-stated output |

These assignments are not included as v2 XDC constraints and are not part of
the current v2 implementation.

## Intended subsystem graph

```text
Linux host / PS
    |
    | immutable ABI records and host validation
    v
Submission-slot primitive
    |
    | private immutable descriptor snapshot
    v
Request-confidence primitive
    |
    v
[profile validator / sequencer / five-wire codecs - ABSENT]
    |
    v
Platform-output guard primitive
    |
    v
[physical top, XDC, CMDT/ADTRG/ADRST outputs - ABSENT]

ADDT/STDT inputs
    |
    v
[wire decoders and typed record builder - ABSENT]
    |
    v
Atomic protocol-raw ring primitive

Host-side U1 compiler
    |
    | source-bound staged CMDT plan
    v
[RTL U1 ledger/sequencer and CMDT emitter - ABSENT]
```

The included blocks are isolated primitives, not an executable acquisition
datapath.

## ABI and responsibility split

The little-endian ABI uses fixed-width integer fields, fixed record sizes,
reserved-zero regions, SHA-256 identities, and CRC32C descriptor integrity.

| Record | Size |
|---|---:|
| PL capability block | 256 bytes |
| Submission-slot control | 64 bytes |
| Submission descriptor | 384 bytes |
| Profile ISA state | 64 bytes |
| Protocol-raw event | 256 bytes |
| Optional reduction record | 256 bytes |

The host implementation packs, unpacks, and validates records and rejects
wrong endian, unknown mandatory fields, non-zero reserved bytes, invalid
bounds, and incomplete identities.

Intended ownership:

- PL: immutable request intake, exact timing, five-wire codecs, expected-event
  windows, deadlines, first-fault capture, and raw-event publication;
- PS: mode/range/AZ policy, profile compilation, autorange, calibration,
  linearization, recovery authority, and final engineering results.

Calibration coefficients are deliberately absent from acquisition descriptors.
Raw protocol records remain available independently of processed results.

## Included RTL primitives

- `afe_crc32c_byte_stream.sv`;
- `afe_descriptor_crc32c_validator.sv`;
- `afe_submission_slot.sv`;
- `afe_request_confidence_gate.sv`;
- `afe_protocol_raw_ring.sv`;
- `afe_first_fault_latch.sv`;
- `afe_platform_guard.sv`.

The submission slot implements explicit PS/PL ownership and a private immutable
snapshot. The raw ring prevents torn multiword publication and preserves
simultaneous ADDT/STDT events as an unordered batch. The first-fault primitive
retains the first reported fault.

The platform guard is an isolated digital-release primitive. It does not prove
safe retained states of relays, the current source, or U1. The request-
confidence primitive is not integrated and is not a physical-state oracle.

## U1 host compiler

The external U1 model has fifteen retained JFET-control states:

```text
word10 = 0x1000 | bitmap[7:0]
word11 = 0x1180 | bitmap[14:8]
```

Here bitmap `1` means that the corresponding JFET path is on; it does not name
an electrical logic level.

The compiler:

- binds the exact source bitmap, generation, and digest;
- accepts production transitions only through a named immutable allowlist;
- produces a deterministic plan digest;
- keeps research override capability separate and disabled by default;
- rejects an unknown or stale source shadow;
- makes no hardware-readback or physical-state claim.

Its candidate non-atomic transition is:

```text
1180
WAIT t_break
WORD10_SELECTORS
WORD11_SELECTORS_BANKS_OFF
WAIT t_prearm
WORD11_TARGET
```

Family10 and family11 are separate frames, so the update is not atomic. Reset
state, update latency, glitches, and valid delay values remain open. A partial
emission or PL reset invalidates the shadow and blocks ADTRG; blind retry is
forbidden. `STDT=8003` is not a bitmap acknowledgement.

## Source identity and verification boundary

Internal source snapshot:
`45731df97b75bc4997d97208d0d86dda1e4b6a32`.

| Artifact | SHA-256 |
|---|---|
| Private 27-file v2 snapshot manifest | `5095416D013E5AEBDD93C6DE8DA2459F9274AD9B051AED0CBE9C458D01DE3826` |
| Private v2 aggregate source set | `8B52F51DDC77E64E4A4560824539545D0F73E102F42E8CD2B7A6B7C24549DE69` |
| ABI layout | `3A12FBDC43B95F8DEC663404CA0902D83D66E7EF0B539426BA7191E3D04C46A2` |
| Generated ABI header | `A9FB9C187DEE8215A21F36DE0C4DC808E20D062B05D68344C3A5376744551033` |
| Python ABI implementation | `6FFF911ADAAD53B1E298EE0FADDACE0F77BDC1576D1703096FDA6A2678095AB9` |
| U1 compiler | `BB79129797FC46790DF36194A105EA41983F57C2E106976B166FEDD3CD7DDF56` |
| U1 evidence contract | `3E0E74376D53D76E755AAA426894C6F0E3B1CFE9D0EBA494211D04BD5DF77E31` |

Recorded host-side gates include 24/24 ABI tests, 6/6 U1 contract tests,
13/13 U1 compiler tests, and 10/10 private snapshot tests in normal and
optimized Python modes.

The exact current public RTL bytes do not have a complete hash-bound dynamic
simulation receipt. This release therefore makes no current-tree simulation,
synthesis, implementation, timing, or live-readiness claim.

## Not implemented

The current v2 source has no:

- integrated top-level module or AXI integration;
- XDC or verified pin constraints;
- CMDT encoder/transmitter;
- ADTRG or ADRST pulse generator;
- ADDT or STDT decoder;
- typed protocol-raw record builder;
- profile validator or executable sequencer;
- integrated authorization-to-output path;
- RTL U1 ledger or transaction guard;
- physical state readback;
- independent clock/watchdog safety path;
- CDC closure;
- synthesis, implementation, timing, or resource report;
- bitstream or v2 live validation.

## Promotion gates

1. Re-run all self-checking testbenches against exact public hashes.
2. Complete dynamic tests and OOC synthesis, including BRAM inference.
3. Exhaust ownership, reset, wrap/full, and torn-publication cases.
4. Prove that every descriptor mismatch produces zero output edges.
5. Integrate the U1 ledger and sequencer on dummy outputs first.
6. Add codecs and a bounded profile ISA with orphan-frame quarantine.
7. Integrate the physical guard, AXI, XDC, reset, clock, and watchdog paths.
8. Complete CDC, place-and-route, timing, I/O, and resource closure.
9. Validate an LA-only bitstream with the ADCMT analog board disconnected.
10. Promote only named profiles after separately approved live testing.

Safe summary:

> AFE PL v2 is a hash-pinned offline scaffold containing ABI, ownership,
> integrity, raw-ring, first-fault, and output-guard primitives plus an offline
> U1 transaction compiler. It is not an integrated controller, has no physical
> top or bitstream, and has never been loaded into the live ADCMT interface.
