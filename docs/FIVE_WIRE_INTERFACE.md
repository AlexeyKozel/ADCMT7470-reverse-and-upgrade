# ADCMT 7470 Analog-Board Five-Wire Interface

Status: **Evidence-bounded draft. This is not an electrical integration
specification and does not authorize unrestricted live operation.**

This document describes the externally observed interface between the ADCMT
7470 digital controller and the A01-lineage analog board. It separates
confirmed wire behavior from incomplete electrical, physical-state, and safety
knowledge.

## 1. Evidence labels

- `CONFIRMED`: reproduced from direct ADCMT 7470 evidence or exact executable
  corpus conformance.
- `OBSERVED`: present in the captured population, but not a guaranteed limit.
- `STRONG`: supported by consistent evidence paths, while part of the causal
  chain remains open.
- `DESIGN`: proposed replacement-controller behavior, not native-board
  evidence.
- `OPEN`: insufficient evidence for a production claim.

| Area | Status |
|---|---|
| Five-wire directions and digital-side polarity | `CONFIRMED, bounded` |
| CMDT, ADDT, and STDT line coding | `CONFIRMED` |
| CMDT retained-state mechanics | `STRONG, partial` |
| U1 15-control bitmap | `STRONG, externally measured` |
| Physical relay and source mapping | `STRONG, partial` |
| Complete electrical limits and margins | `OPEN` |
| Minimal safe startup | `OPEN` |
| Generic command acknowledgement | `OPEN / not observed` |
| Generic ADDT phase identity | `OPEN` |
| Universal STDT semantic enum | `unsupported by evidence` |
| Recovery freshness after timeout or reset | `OPEN` |
| Unrestricted replacement operation | `NOT READY` |

## 2. Signals

| Signal | Direction | Evidence-bounded role | Logical idle |
|---|---:|---|---|
| `CMDT`, Command Data | controller to analog board | 16-bit command/state stream | HIGH |
| `ADTRG` | controller to analog board | active-low conversion trigger | HIGH |
| `ADRST` | controller to analog board | active-low reset/abort-related pulse | HIGH |
| `ADDT`, A/D Data | analog board to controller | framed 32-bit ADC conversion result | HIGH |
| `STDT`, Status Data | analog board to controller | 16-bit status/readback frame | HIGH |

No separate serial clock line is required: all three serial streams are
self-clocked. Captured levels are absolute at the digital-board observation
boundary; the decoder does not apply a global inversion.

### 2.1 Electrical boundary

The logical specification does not establish a safe direct FPGA connection.

- ADDT and STDT were observed near 5 V at the relevant interface node.
- Connector-level thresholds, current limits, optocoupler margins, edge rates,
  pull-up topology, and high-impedance behavior are not fully specified here.
- The sink/release model for controller-to-analog optocoupler LEDs is
  electrically plausible, but waveform polarity alone does not prove
  open-collector drive.
- A production design may require level translation and external
  transistor/driver stages.
- Exactly one controller may own CMDT, ADTRG, and ADRST.

Do not derive an electrical design solely from the logical levels above.

## 3. Serial coding

The nominal observed bit-cell rate is approximately 1.5 Mbit/s:

- bit cell: approximately `666.667 ns`;
- half cell: approximately `333.333 ns`.

These are transmitter observations, not receiver tolerance limits.

### 3.1 CMDT

CMDT carries a 16-bit word, MSB first. For each cell:

1. a transition occurs at the cell boundary;
2. data `1` adds a transition at the midpoint;
3. data `0` has no midpoint transition.

A logical frame occupies 16 bit cells, approximately `10.667 us`. The
first-visible-edge to last-visible-edge interval depends on the payload and is
not the frame duration. Canonical transmission begins at idle HIGH and restores
idle HIGH.

### 3.2 ADDT

ADDT uses the same boundary-plus-midpoint principle. The frame is:

```text
0 framing bit + payload[31:0] MSB first + 0 framing bit
```

Total length is 34 bit cells, approximately `22.667 us`.

In the current evidence, ADDT is specifically the result-data output of the
instrument ADC. No broader analog-data transport role has been observed.

The payload is one lossless `uint32_t`. Splitting it into two independent
16-bit values is disproved by observed arithmetic carry and borrow across bit
15/16. Signedness, scale, physical unit, and overload policy are not generic
wire properties.

For demonstrated paired DCV paths, this reduction is `STRONG`, but not
universal:

```text
candidate_raw = int32((raw_second - raw_first) mod 2^32)
```

A single ADDT word is not necessarily a complete measurement.

### 3.3 STDT

STDT carries 16 bits, MSB first, using differential Manchester coding:

1. every cell has a mandatory midpoint transition;
2. data `1` adds an end-boundary transition;
3. data `0` does not;
4. transition direction has no data meaning.

If payload popcount is odd, the canonical waveform includes an additional
transition at half-tick 33 to restore idle HIGH.

## 4. Observed timing

The current 50 MHz timing census contains 179 unique acquisitions, 19,382
valid CMDT frames, and 1,947 valid ADDT frames.

| Measurement | Observed range |
|---|---:|
| CMDT visible edge span | `9.98...10.68 us` |
| ADTRG low width | `0.48...0.50 us` |
| Short ADRST low width | `9.36...12.12 us` |
| Terminal `7000` last visible edge to ADTRG falling edge | `5.92...23.18 us` |
| Intra-burst CMDT gap | `30.08...476.74 us` |

The dominant `7000 -> ADTRG` cluster is approximately `22.9 us`, but it is
context-dependent. Long ADRST-low intervals near `388.9 ms` also occur during
captured startup and must not replace the ordinary short pulse without a
profile-specific reason.

No observed minimum is promoted to a guaranteed receiver or analog-settling
limit.

## 5. Command and status semantics

CMDT words update retained state banks. They are not generally stateless
commands. For ordinary kind-0 descriptor records:

```text
new_word = raw | (old_shadow & mask)
```

A controller therefore needs initialized per-family shadow state and exact
ordered recipes. An interrupted or ambiguous transmission makes the affected
shadow `UNKNOWN`.

### 5.1 Important words

- `0x6000`: status fetch; the analog board responds on STDT.
- `0x7000`: observed terminal/pre-trigger configuration word; it does not
  generate ADTRG.
- `0x4000`: creates the condition used by the ADRST line self-test; broader
  semantics remain open.
- `0x36C4`, `0x0000`, `0x2AAA`, `0x5555`, and `0x7FFF`: observed diagnostic
  loopback/readback values in their specific contexts.

No generic acknowledgement of an arbitrary CMDT state has been identified.

### 5.2 Contextual STDT policy

The current global corpus contains 842 valid frames and three retained
malformed bursts. Frequently observed values include `0x8003` and `0xB003`.
Neither may be globally renamed `READY`, `SUCCESS`, `BUSY`, or `ERROR`.

Evidence-bounded semantics:

- bit 12 is a `STRONG` diagnostic/event latch: observed set after an ADTRG test
  event or `CMDT=0x4000`, and observed cleared after ADRST;
- bit 13 has a `CONFIRMED` keep-waiting role in one result-stream consumer,
  while its physical producer remains open;
- bits 14 and 15 have no closed global semantics;
- bits 0 and 1 participate in ohms overload-alarm paths, but their complete
  polarity and latching behavior remain incomplete.

Store STDT as raw `uint16_t` and interpret it in request and consumer context.

## 6. Startup and acquisition lifecycle

A full captured cold-start sequence is available as a hash-bound research
oracle. Its first ten valid CMDT words are:

```text
36C4 3400 2151 202B 2300 2204 2513 2487 2740 2600
```

This is an observed prefix, not a minimal startup requirement. A physical-ready
predicate, universal safe idle, minimal initialization, and complete power
sequence remain open. `STDT=0x8003` does not prove complete board readiness.

A conservative acquisition model is:

```text
CONFIGURED
  -> replay an allowlisted, hash-bound route/profile
ARMED
  -> emit the complete profile-specific pre-trigger sequence
CONVERT
  -> pulse ADTRG
  -> receive exactly one framed ADDT in the opened window
OPTIONAL NEXT PHASE
  -> execute the next profile-defined phase
SOFTWARE POLICY
  -> preserve raw data and metadata
  -> apply only route-proven reduction and calibration
```

Each conversion has its own ADTRG. A timeout is a fault, not a valid empty
result. ADDT and STDT remain separate typed receive paths. They may share a
publication ring only as explicitly typed records.

## 7. ADRST self-test and recovery

Recovered line tests observe consequences rather than directly sampling the
line level.

ADTRG test:

```text
armed 7000 path -> ADTRG
6000 -> require STDT bit12 = 1
bare 7000 -> no new ADTRG
ADRST cleanup
6000 -> require STDT bit12 = 0
```

ADRST test:

```text
4000
6000 -> attempt to observe bit12 = 1
ADRST pulse
6000 -> require bit12 = 0
```

These tests strongly validate line delivery, but do not prove a universal
recovery sequence. Re-arming a receiver does not create a new physical epoch;
ADRST does not prove queue drain or freshness; a reset-associated zero ADDT is
not a valid measurement zero; and a late ADDT can cross a software RX re-arm
boundary.

After timeout, partial CMDT, processor restart, PL reload, or ambiguous reset:

1. latch the first fault;
2. stop issuing ADTRG;
3. close the current receive window;
4. preserve raw words, counters, and timestamps;
5. invalidate phase pairing and affected configuration state;
6. prohibit blind retry;
7. require a proven recovery/freshness boundary or a power cycle.

Releasing digital outputs does not clear retained relays or an enabled current
source.

## 8. U1 input multiplexer

The original U1 hybrid contains 12 input JFETs and three bank JFETs. External
behavior is represented as a retained 15-control bitmap split across two
independently retained CMDT planes.

For bitmap `B`:

```text
word10 = 0x1000 | (B & 0x00FF)
word11 = 0x1180 | ((B >> 8) & 0x007F)
```

Family-11 bit 7 belongs to the observed `0x1180` base form and is not a
sixteenth U1 control bit.

| Bitmap bit | CMDT field | U1 control |
|---:|---|---|
| 0...7 | family 10 bits 0...7 | `P26...P19` |
| 8...11 | family 11 bits 0...3 | `P18...P15` |
| 12 | family 11 bit 4 | `P13` |
| 13 | family 11 bit 5 | `P14` |
| 14 | family 11 bit 6 | `P29` |

Observed multi-hot states disprove a one-hot interlock for the tested patterns.
For example, `CMDT=0x1003` produced `P26=P25=P29=1`. Retained vector
`B=0x7DDF`, emitted as `10DF` and `11FD`, left only P21 and P17 off.

This does not prove all `2^15` combinations, atomic update, glitch freedom,
reset state, latency, readback, or safety of arbitrary multi-hot states.
`STDT=0x8003` is not a bitmap acknowledgement.

Production control exposes named allowlisted configurations, not raw bitmap
access. A candidate break-before-make sequence remains `DESIGN` until physical
timing and safety are verified.

## 9. Relays and current source

Evidence supports exact replay of captured full states, not a complete
independent `CMDT bit -> coil/contact` map.

Strong full-word associations include:

| CMDT state | Functional association |
|---|---|
| `0906` | 1 Mohm artifact path; K13 associated |
| `090A` | 100 kohm artifact path; K14 associated |
| `0912` | 10 kohm artifact path; K15 associated |
| `0922` | 1 kohm artifact path; K16 associated |
| `0942` | 100 ohm artifact path; K17 associated |
| `0901` | voltage-calibration/K12 candidate; direct ownership unresolved |

K6/common-enable decoding remains ambiguous. Use complete captured states rather
than standalone bit operations.

Families `0B` and `0C` jointly select current-source state. Verified
approximate classes include:

```text
0B09/0C27  ~1 uA       0B0D/0C27  ~2 uA
0B29/0C26  ~10 uA      0B2D/0C26  ~20 uA
0B49/0C25  ~100 uA     0B4D/0C25  ~200 uA
0B69/0C08  ~1 mA       0B6D/0C08  ~2 mA
0B89/0C10  ~10 mA      0B8D/0C10  ~20 mA
```

`0C00` physically disables the source while preserving family-0B state; direct
measurement found less than the 1 nA instrument resolution. Two nominal 1 mA
states have different unloaded compliance observations:

- `0B69/0C08`: approximately `-18 V`;
- `0B81/0C10`: approximately `-21 V`.

K5 disconnects the source from the measurement path but does not necessarily
turn it off. Source state and routing-relay state are tracked independently.

### 9.1 Thermoelectric-EMF compensation capability

The measured source-off state creates a useful replacement-controller option.
`0C00` turns the current source physically off while retaining the selected
family-0B current step, and it does not require toggling K5. A resistance
profile can therefore keep the resistor or resistance standard connected and
acquire two bounded phases:

```text
V_on  = I * R + V_thermal
V_off =         V_thermal
R_candidate = (V_on - V_off) / I
```

This can compensate connection thermoelectric EMF without adding a relay
transition between the two readings. The source-off behavior is measured; the
complete paired profile, settling times, uncertainty model, and metrological
performance remain a `DESIGN CAPABILITY / OPEN VALIDATION`.

The allowlisted research shutdown tail is:

```text
0C00 0A00 0900
```

It is not yet a universal power-fail-safe state.

## 10. Replacement-controller requirements

A production controller shall:

- reject unsupported capabilities before driving an output;
- use hash-bound, versioned, allowlisted recipes;
- prohibit arbitrary CMDT and U1 bitmap access outside an isolated research
  capability;
- perform no automatic retry after an ambiguous transmission;
- block ADTRG whenever physical-state confidence is unknown;
- keep logical configuration, transport shadow, and physical-state confidence
  separate;
- preserve raw ADDT and STDT with timestamps;
- treat conversion timeout as a fatal acquisition fault;
- interpret status only in request context;
- never assume output release de-energizes retained analog hardware;
- perform no calibration or NVM write through the research interface.

The principal remaining blockers are electrical integration, power-up safe
idle, a physical-ready predicate, minimal startup, receiver tolerance, per-route
ADDT identity, contextual STDT policy, stale-result recovery, complete relay and
source safe-state behavior, and reset/clock/watchdog closure.
