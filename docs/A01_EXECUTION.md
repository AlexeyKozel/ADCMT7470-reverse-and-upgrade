# Following A01 from command to measurement

All addresses and selectors below are hexadecimal. Subtract 0x100000 from
a Flash address to obtain the offset in the word-swapped U17 image.
Two analyses used the same 524288-byte image. Agreement checks the
interpretation of one revision. It gives no coverage of other revisions.

## Command decoding

The common matcher at 116748 is called at 116958. The native matcher at
129D74 is called at 129CAE. Starting eight bytes later misses the entry.
The command tree has 765 nodes and 243 canonical paths. A spelling in the
tree alone does not establish a working command or a persistent write.
The 5 and 100 microsecond COMPLETE OUT settings control output timing.
They do not select the ADC aperture.

## Startup error routing

The self-test table at 13B0C6 contains 83 active 14-byte records and a
terminator. IDs repeat. Keep the table position, selector and displayed
code separate. On the exact 0063 failure path, 137C3C forwards the
16-bit field at offset +4 unchanged to 114A00. The descriptor address is
15B100 + 1C times the selector, with no increment.

| Selector | Record | First code |
|---|---|---|
| 09 | 15B1FC | 00D2 (decimal 210) |
| 0A | 15B218 | 0000 |
| 14 | 15B330 | 00CD |
| 17 | 15B384 | 00D7 |
| 21 | 15B49C | 00FA |

The aggregate failure call at 138AA2 selects the empty entry 0A.
Attributing error 210 to this call was incorrect. Both paths through
1389B0 return zero and startup continues at 11142E. Individual test
failures can still be recorded. The 17 stored values at 2024FC through
20253C feed nine ratios. A normal conversion missing ADDT has no proven
link to this startup message. Cleanup at 143A6C pulses a reset-like
signal and polls status. Its maximum duration remains open.

## Calibration data flow

The [calibration map](../machine/A01_CALIBRATION_MAP.json) lists 34 CID
references, eleven dispatch entries, 23 calculation records and 40 zero
records. CID references include primary RAM, constants and working data.
Treating them all as writable calibration values gives incorrect results.

Selected entries follow.

| Exact selector | Operation |
|---|---|
| 0001 / 0002 | CALZF / CALZR |
| 0004 / 0008 | CALDC / CALOH |
| 0010 / 0020 | ICALDC / ICALOH |
| 0040 | ICAL |
| 0400 | XPOLCAL |

Dispatch compares for equality. The list walker at 134344 feeds 74-byte
records to 1341F6. The primary writer is at 13412E. For ten readings in
a slot, discard its own minimum and maximum and average the other eight.
Trimming already subtracted pairs would select a different sample.

- CALDC gives C0 = ((S2 - S3) / (S0 - S1 - C25)) * C23.
- CALOH gives C1 = ((S4 - S5 - S6 + S7) / (S0 - S1 - S2 + S3)) * C24.

C23 and C24 supply external values. Follow the destination CIDs in the
map to distinguish the initial transfer from subsequent range transfers.
The WZDT path covers 38 electrical zeros. Two temperature entries bring
the record count to 40. For the electrical zeros use base 204206 (front)
or 2042AE (rear), plus 0x38 per group and eight bytes per range.

If both banks fail validation, 11192A uses the 1230-byte template at
14E97E through 14EE4B. Each historical bank matches 955 template bytes.
CalDataInit at 135360 retains four fields during reconstruction. The
falling transition of !CAL reaches the same save path as XWR. Handler
acceptance does not demonstrate a completed nonvolatile write.

## Normal conversion and linearity

The transform starts at 135962 and ends at 135A5B (250 bytes). The next
routine occupies 135A5C through 135AD7. Including it in the transform
would conflate two functions. The working model for the first stage is

    gain   = f64[0x271196 + 0x38*lo + 8*hi]
    offset = f64[0x27123E + 0xA8*s8[0x205910] + 0x38*lo + 8*hi]
    value  = signed32(raw) * gain - offset

At 134A22 a key change relative to u16[271170] or zero E0 triggers a
rebuild. !XCC sets E0 to one and !XCV sets it to zero. The 100 PLC path
at 120C50 calls 11FE4A and aggregates ten 10 PLC integrations. No
amplitude-indexed INL correction was identified in the examined high-side
CPU path for 10 V. This does not exclude correction inside other devices.

See [startup and calibration traces](STARTUP_AND_CALIBRATION.md) for wire
evidence and [analogue observations](ANALOG_CHARACTERIZATION.md) for
independent reductions. The offline checker verifies selected bytes and
record identities. It does not execute H8 code or prove formula semantics.
