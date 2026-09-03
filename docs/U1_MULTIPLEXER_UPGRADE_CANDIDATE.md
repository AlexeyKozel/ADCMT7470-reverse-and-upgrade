# U1 Multiplexer Upgrade Candidate

Status: **DESIGN CANDIDATE / NOT BUILT / NOT PHYSICALLY VALIDATED**

This note separates measured behavior of the original ADCMT 7470 U1 hybrid
from one possible replacement design. It is not a construction-ready circuit
and does not claim metrological performance.

## Original U1 facts

External inspection and controlled live tests support this model:

- twelve input JFETs and three bank JFETs;
- input controls `P26...P15` correspond to inputs `P1...P12` in reverse order;
- the common multiplexer output is `P27`;
- bank controls are `P29`, `P14`, and `P13`;
- the input-selector plane and bank-enable plane retain state independently;
- tested multi-hot patterns are accepted; no hardware one-hot interlock was
  observed for those patterns.

| Bank control | Inputs | Individual controls |
|---|---|---|
| `P29` | `P1`, `P2`, `P3`, `P12` | `P26`, `P25`, `P24`, `P15` |
| `P14` | `P4`, `P5`, `P6`, `P11` | `P23`, `P22`, `P21`, `P16` |
| `P13` | `P7`, `P8`, `P9`, `P10` | `P20`, `P19`, `P18`, `P17` |

This retained 15-control interface gives a replacement controller enough
independent outputs to encode a different multiplexer implementation. That is
a design opportunity, not proof that any replacement is electrically or
metrologically equivalent.

## Motivation

The original dynamic use of an input JFET during a signal/AZ transition has a
potential gate-junction stress mechanism at negative input voltage. After the
zero phase, the gate-drive voltage is derived from the amplifier output and
cannot instantaneously follow the newly connected negative input.

For an illustrative `-10 V` input, initial gate drive near `0 V`, a `100 kohm`
gate resistor, and a `0.6...0.7 V` forward junction drop, the initial inferred
gate current is approximately:

```text
Ipeak ~= (10 V - Vf) / 100 kohm ~= 93...94 uA
```

This current estimate is inferred from the traced topology. Its waveform and
integrated charge have not been measured.

## Candidate: two MUX36S08 devices

Two 8:1 `MUX36S08` devices can cover the twelve original inputs and leave four
spare analog channels. A candidate control allocation is:

- one shared three-bit address bus `A0/A1/A2`;
- separate `EN_A` and `EN_B` signals;
- both devices disabled before an address or bank change;
- exactly one device enabled after the required dead time;
- remaining independent controls reserved for future use.

Candidate transition:

```text
EN_A=0, EN_B=0
WAIT t_break
set A0/A1/A2
WAIT t_address
enable exactly one selected device
```

At `VDD=+15 V` and `VSS=-15 V`, Texas Instruments datasheet SBOS705D specifies
logic thresholds compatible with ordinary low-voltage control (`VIH >= 2 V`,
`VIL <= 0.8 V`), analog range to the supply rails, typical on-resistance near
`145 ohm` at `Vs=+/-10 V`, and typical charge injection around `0.3 pC` near
zero, rising to roughly `+/-0.6 pC` over the range.

With tied outputs and only one device enabled, a conservative absolute-sum
estimate for output leakage is:

| Condition | Two devices | Three devices |
|---|---:|---:|
| `25 C`, typical | `13 pA` | `18 pA` |
| `25 C`, maximum | `0.2 nA` | `0.3 nA` |
| `85 C`, maximum | `1.0 nA` | `1.5 nA` |
| `125 C`, maximum | `5.3 nA` | `7.3 nA` |

Two devices are therefore the preferred integrated-switch candidate when
leakage matters more than the extra output capacitance. Board layout,
guarding, contamination control, and final error-budget work remain outside
this logical candidate.

## Controller requirements

The replacement controller must expose named, allowlisted routes rather than
raw selector bits. It must enforce all-off dead time, prevent simultaneous
enables, retain an exact shadow of the commanded route, and invalidate that
shadow after a partial frame, reset, or ambiguous transition.

The following remain `OPEN` before this candidate can be selected:

- complete schematic and rail sequencing;
- off-state bias and protection;
- disabled-output interaction and transient behavior;
- address/enable timing and hardware interlock;
- leakage over the real board temperature and contamination range;
- charge injection in the complete ADCMT input path;
- noise, settling, linearity, and metrological validation.

Source basis: externally traced U1 topology and controlled retained-state tests; U1 design
note SHA-256 `B408286B198484878B621F24C2C0C68E0E1497D1A4A7BD3C5089EFC11A074F89`;
Texas Instruments `MUX36S08/MUX36D04`, document `SBOS705D`, source-file
SHA-256 `F082EB75647FF45935443303674CC644A8731B108B99E592CE25AED0675F671F`.
