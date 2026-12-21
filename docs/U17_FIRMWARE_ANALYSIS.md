# U17 Firmware and FPGA Payload Analysis

## Scope and source identity

This document summarizes the current, non-historical results derived from the
ADCMT 7470 A01 U17 external-Flash snapshot. It does not claim a complete
firmware reconstruction.

| Artifact | Size | SHA-256 |
|---|---:|---|
| Raw `M29W400B` U17 dump | 524,288 bytes | `9F3C193CE15F4B6ADB0E76035D74130CCB65EE0252F3C7B36825C1EF947A0696` |
| 16-bit byte-swapped analysis view | 524,288 bytes | `A3AFB8541B332B82BFD7213661A45C8D6816C2251DBF9915BBAEB64A30DD9F03` |
| Extracted XCS30XL Express payload | 37,337 bytes | `AF35E6D7B062107BE34871EDC87C927A7AFEA8641A6133CE1CE454A22B2BD6ED` |

The raw device was read after desoldering with XGecu T76 read verification.
No independent second dump exists. A later `INT CAL` operation may have
changed calibration records in the physical instrument, so this file remains
a snapshot of its acquisition time.

The binary files are in the
[U17 evidence package](../evidence/README.md#u17-binary-evidence).

## Firmware coverage boundary

The byte-swapped U17 image is analyzed with runtime base `0x100000`. It
contains application code, tables, strings, persistent data, and an FPGA
configuration payload, but it is not a complete self-contained program.
Reachable wrappers call low-address routines such as `0x00761E`, `0x007688`,
and `0x0071A6`, whose bodies are absent. Reset/startup ownership and the exact
physical memory mode therefore remain `OPEN`.

Practical consequence: U17 is sufficient for many command builders,
diagnostic routines, table records, and MMIO access paths, but not for a
bit-exact bootable firmware clone or a complete emulator.

## XCS30XL Express payload

A configuration stream begins at raw U17 offset `0x70000` (458,752). The
verified transform is `wordswap16`, then `bitreverse8`.

- header: `FFFFF2048EC1D2`;
- PROM transport size: 298,696 bits;
- documentary 24-bit count field: 298,689;
- 933 frames of 40 bytes;
- 37,320-byte frame body plus 10 trailing padding bytes;
- exact size relation: `56 + 933*320 + 80 = 298696` bits;
- frame-body SHA-256:
  `C0F121FD2E9772AF809E7A57E61CA5387A16E67675F2FC8AE473082291C68950`.

This proves the presence and exact bytes of the legacy configuration payload.
It does not prove the boot loader, configuration order, pin mapping, or
internal LUT/net semantics. Reconstructing the XCS30XL design is not required
for the replacement controller because the externally observed five-wire
contract is the implementation target.

## Analog-line diagnostics

Static code and table analysis recover three useful diagnostic mechanisms.

### ADTRG line test

- routine: `0x139554`;
- test ID: `0x0012`;
- bounded status fetch routine: `0x1096DA`;
- up to three polls require STDT/status bit 12 to become set after the
  acquisition wrapper;
- mismatch locally produces return `0x0063`.

### ADRST line test

- routine: `0x13967E`;
- test ID: `0x0013`;
- issue the `0x4000` operation and poll up to three times for bit 12 set;
- invoke pulse helper `0x109D80`;
- poll up to three times for bit 12 clear;
- phase-two mismatch locally produces return `0x0063`.

Failure to observe bit 12 in the first ADRST phase is not by itself terminal in
the recovered control flow: the pulse is still issued and the later status
fetch overwrites the temporary local result.

### Exact word loopback

Routine `0x13A178` sends a caller-provided `uint16_t`, reads
`u16[0x00400006]`, and requires exact equality. The static mechanism is
`CONFIRMED`; binding every observed cold-start word to this routine remains an
explicit evidence boundary.

## Error descriptor alignment

The descriptor table uses 28-byte records, with the string pointer at offset
`0x18`. The current aligned records are:

| Runtime record | Code | Text | Status |
|---|---:|---|---|
| `0x15B1FC` | `0x00D2` (210) | `Communication error (Analog)` | `CONFIRMED` table data |
| `0x15B2F8` | `0x00D4` (212) | `ADTRG line error` | `CONFIRMED` table data |
| `0x15B314` | `0x00D5` (213) | `ADRST line error` | `CONFIRMED` table data |

The [dispatcher analysis](A01_EXECUTION.md) resolves the exact 0063
failure path through the selector field. The aggregate startup call
selects 0x0A. Error 210 belongs to 0x09. A missing ADDT in ordinary
operation still has no established mapping to a displayed error.

## Command construction and failure semantics

The recovered U17 code establishes important replacement-controller
requirements:

- sender `0x109B8C` has a single send/wait path and no recovered retry;
- stateful family08 construction uses a retained 16-bit shadow and staged
  bridge words with fixed delay arguments;
- the builder can commit an attempted shadow after an error;
- compound send paths can have an accepted-prefix ambiguity;
- software therefore cannot infer physical state solely from its desired or
  attempted shadow after a transport failure.

The current field evidence in the recovered family08 path is:

| Mask | Recovered role | Evidence status |
|---|---|---|
| `0x000F` | LGU/guard selection (`0x5` FLOAT, `0xA` LOW) | `STRONG`; electrical realization unmeasured |
| `0x0030` | four-wire resistance lead-check selection (`0x10` OFF, `0x20` ON) | `STRONG`; exact nodes unmeasured |
| `0x0800` | transition contribution in the staged sequencer | construction `CONFIRMED`; physical meaning `OPEN` |

The exact physical relay, switch, or ASIC nodes driven by these fields remain
`OPEN` unless separately established by live measurement.

## MMIO result reads

Eight aligned CPU-visible 32-bit reads from `0x00400000` are statically
confirmed. They divide into four pointer-output reads, one control-consumed
read, one known direct-caller data-dead read, and two post-loop data-dead
reads. This is a CPU-side census only: the direct identity of an MMIO word with
an external ADDT frame, producer freshness, queue capacity, and hardware read
side effects remain `OPEN`.

## Published machine contracts

- [`U17_ANALOG_SELFTEST_CONTRACT_V68.json`](../machine/U17_ANALOG_SELFTEST_CONTRACT_V68.json)
- [`U17_SWITCH_COMMAND_CONTRACT_V69.json`](../machine/U17_SWITCH_COMMAND_CONTRACT_V69.json)
- [`U17_MMIO_RESULT_READ_CENSUS_V68.json`](../machine/U17_MMIO_RESULT_READ_CENSUS_V68.json)
- [`CONTROLLER_COLDSTART_ORACLE.json`](../machine/CONTROLLER_COLDSTART_ORACLE.json)
- [`CMDT_KIND1_TRANSITION_CONTRACT.json`](../machine/CMDT_KIND1_TRANSITION_CONTRACT.json)

These are current artifacts with explicit `OPEN` boundaries. Historical or
rejected hypothesis documents are not part of the public repository.
