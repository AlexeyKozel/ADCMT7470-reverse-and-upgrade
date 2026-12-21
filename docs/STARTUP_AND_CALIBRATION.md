# Startup and calibration observations

Research update, 21 December 2026. The baseline in [Project Status](PROJECT_STATUS.md)
describes the September snapshot. This note adds later offline analysis of
the original controller.

## U1 control and the high bit of family 11

The measured U1 map accounts for eight bits in family 10 and seven in
family 11. In the A01 image, searching even addresses for a type-zero
14-byte operation targeting the 16-bit shadow at 0x202186 with a family
11 word gives 261 candidates. Of these, 132 write 1180 with a zero mask.
The other 129 preserve bit 7 with mask 80. The raw payloads are 10, 11,
12, 20, 24, 40 and 48 in hex. For example, 1111 after 1180 produces
1191 on the wire. This is a static count of descriptors, not executions.

Bit 7 was high in every family 11 word in T39, T41, INTCAL_DCV and
INTCAL_OHM. None of these observations identifies a physical function
for bit 7. A logic analyser sees the transmitted command, not the switch
position. See the [five-wire map](FIVE_WIRE_INTERFACE.md).

## Power-on self-test

The tested sequence includes four status echoes, five paired ADC checks,
two status transitions, 48 analogue readings and nine computed ratios.
For DIAG 011 through 015, the centres for (B minus A) / 2 are 1200, 4800,
19200, 76800 and 76800 counts. During the analogue checks, 17 stored
readings supply the operands for ratios of zero-corrected differences.
DIAG 024 selects the tap before connecting P10. DIAG 065 through 067
use a 100 ms integration instead of the usual 20 ms.

Offline comparisons against T39 covered 1701 command positions directly.
For T41, 1584 of 1698 matched directly and 114 required the documented
timing-word encoding adjustment (families 24 and 25). Both comparisons
included 151 status responses. This evidence does not establish absolute
accuracy or a minimum safe startup delay.

## Internal calibration

| Recording | CMDT words | Working conversions | Return conversions |
|---|---:|---:|---:|
| INTCAL_DCV | 1430 | 200 | 3 |
| INTCAL_OHM | 4575 | 420 | 3 |

Each phase pair repeats ten times. DCV covers the positive reference,
two gain comparisons, direct and divided spans, and temperature.
The resistance sequence starts at 10 kohm. It visits 1 kohm and 100 ohm,
returns to 10 kohm and continues through 100 kohm to 1 Mohm. At each
of ten current and load settings it records signal and zero with drive
enabled, then signal and zero with drive disabled. Temperature adds
twenty conversions. The two recordings do not establish the transition
between sections of a combined calibration.

The comparison checked command order and trigger/response placement.
All 620 working conversions passed the existing individual code windows.
The largest deviations from centre were 33.27% and 28.29% of half-width
in DCV and OHM respectively, both on the temperature channel. These
figures describe two records and cannot set population tolerances.
