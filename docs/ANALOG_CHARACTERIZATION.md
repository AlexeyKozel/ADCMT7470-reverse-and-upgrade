# Analogue board measurements

[76 observation sets](../evidence/ANALOG_OBSERVATIONS.json) retain the
original experiment numbers. These are bench measurements with externally
controlled switching on one instrument. The stock INTCAL recording below
provides a timing comparison. A bench sequence alone cannot establish
the timing, accuracy or calibration policy of the original instrument.

## Reading the data

Each numbered object has a sources dictionary of SHA-256 digests of the
underlying laboratory records. Some records contain only selected columns
or reduced summaries. The digests identify the originals, not the extracts.
The public manifest covers the extracts. The external standard is labelled
by nominal value and connection.

- words are hexadecimal ADDT payloads in capture order. edge_samples are
  sample indices at 20 MHz. Subtract indices within the same recording.
  delay_ms gives measured enable-to-trigger delays for the driven samples
  following an initial OFF reading.
- fields defines the column order of rows. Numeric strings retain the
  precision of the original reductions. C-numbered objects hold decimal
  ADC values grouped by slot. P8, P9 and P9_P8 contain hexadecimal codes.
- Missing numbers can denote a plan, rejected attempt or unrelated work.
  Series 139 overloaded. Series 190 is partial. Series 195 proposed shorter
  intervals offline. None establishes a valid short settling time.

## Four-wire subtraction and current profiles

For each pair use D = B - A. In 136 the FRONT 10 kohm pair gives
819229745 counts. In 137 the two driven readings differ by -403 counts
and the intermediate OFF difference is 89. In 138 the OFF differences
at 50 ms and 1 s are 107 and 158. OFF cannot simply be assumed zero.

For 140 through 151 subtract the middle OFF difference from each driven
difference. Divide the larger nominal drive by the smaller, or alternate
by main at equal current. Report one million times (ratio / nominal - 1).
The two columns show separate recordings.

| Runs | Load and comparison | Residuals (ppm) |
|---|---|---:|
| 140, 141 | 1 kohm, main 2 / 1 mA | -17.059, -16.814 |
| 142, 143 | 100 ohm, 2 / 1 mA, different gain settings | +2.441, -15.582 |
| 144, 145 | 100 ohm, 20 / 10 mA | -11.001, -10.927 |
| 146, 147 | 100 ohm, alternate 2 / 1 mA | -252.167, -252.021 |
| 148, 150 | 100 ohm, alternate / main at 1 mA | +271.065, +269.526 |
| 149, 151 | 100 ohm, alternate / main at 2 mA | +35.790, +35.381 |

Main uses 0B69 or 0B6D with 0C08. Alternate uses 0B81 or 0B85
with 0C10. Equal nominal currents do not justify sharing a coefficient.
The residuals include the whole path and its history.

## Enable timing and load history

In 153-162, main 1 mA into 100 ohm, the last two scans show +257 and
+86 ppm at 3.789 ms relative to 3.989 ms. At 3.889 ms they show about
+14 and +1.36 ppm. In the alternate scans (163-171) the residual at
4.389 ms relative to 4.989 ms changed from +3.447 ppm in 169 to
+413.654 ppm after a long OFF interval in 171.

At 2 mA, 172 and 173 give +1.260 and +6.976 ppm at 4.989 ms relative
to 49.994 ms for main and alternate. In 174 the alternate path after
a long OFF gives +1.412 ppm at 5.489 ms. Single-ended drift in 175-179
motivated matched subtraction in 180-182. At 20 and 10 mA the 4.989 ms
residuals in 183 and 184 are +0.426 and +1.340 ppm.

The first ten K15 pairs in the stock INTCAL_OHM capture have a mean
delay of 502.136 ms from the end of 0C08 to ADTRG against an 11.509 ms
baseline. From the end of 0912 the corresponding values are 501.542
and 10.915 ms. These are wire intervals. They cannot identify contact
closure time. In 186-188 the 5 versus 500 ms comparison yielded
-0.251 ppm for K16 (1 kohm, 10 mA) and +1.904 and +1.421 ppm for
K15 (10 kohm, 1 mA). Series 191 spans 2.937 ppm over 180 s on K15.
Series 192 is a separate REAR voltage observation.

## Terminal isolation and transfer

With an external 10 kohm standard connected, 193 gave roughly half the
expected internal K15 signal. Changing 0804 to 0800 in 194 increased
it by a factor of 1.99991227, consistent with removing a parallel path.
Do not use the halved signal to estimate the internal resistor.

Series 200 covered K13 through K17 and a nonstationary FRONT two-wire
short. The four-wire short in 201 gave 161.15 counts with sample SD
40.112 over 20 pairs. Series 202-204 compared external, K15 and K16
signals. In 205 the delay after relay selection mattered even with a
fixed source timing.

| Path | Test budget (counts) | 50 ms, 500 ms, 5 s | 15 s, 45 s |
|---|---:|---|---|
| K15 | 1638.375 | within | within |
| K16 | 163.807 | outside | within |

These are experiment budgets. In 206, bracketing K15 and K16 with
external readings gave a +0.269136 ppm effective scale change. Assuming
9999.9457 ohm gave 9999.450095 and 999.756507 ohm respectively.
The 120 ohm run in 207 failed its OFF-slope check. The separate
temperature model in 208-210 used 9999.9478189 ohm at 25.7095 degrees C
and yielded 9999.459128 and 999.760099 ohm. This model differs from
the [A01 calculation](A01_EXECUTION.md).

## Replaying the calibration arithmetic

Series 212 with C24 = 9999.947502005875 ohm gives C1 = 9999.47150256
ohm, +0.548 ppm against historical C1 = 9999.46602358 ohm.
The checker then combines 212 with historical factors and 213-215.

| Series | Destinations | Qualification |
|---|---|---|
| 213 | C10, C14 | Recovered samples, final acquisition status unknown |
| 214 | C11, C13 | Inherits the mixed inputs from 213 |
| 215 | C12 | First attempt yielded no accepted raw set. Second supplied the data |

C10-C12 retain the signed internal scale, including a factor of two.
Do not read them as amperes. This chain tests arithmetic across sessions.
It cannot serve as a single calibration or a traceable accuracy result.

## ADC spread and warm-up

Series 217 stopped after 434 P8 readings and 146 pairs. Repeated relay
activity coincided with repeated 0A01 commands. Keep it separate from
the following observations. All spreads are sample SD in ADC counts.

| Series | Acquisition | SD |
|---|---|---:|
| 219 | Fixed P8, 48 blocks of 29 | 97.623 |
| 219 | 375 alternating pairs, P9 then P8 | 64.390 and 63.331 |
| 219 | P8 minus P9 | 36.768 |
| 220 | Fixed P9, 47 blocks of 29 | 128.949 |
| 221 | Fixed P8, gain 1, 200 ms | 1805.514 |
| 222 | Same nominal settings | 594.823 |

The paired correlation of 0.834379 explains why subtraction reduced
spread. In 221 and 222 omit the first point of each 29-point block,
fit a separate line to points 2-29 and pool the residuals. Their SDs
are 33.139 and 22.432 counts. Cover placement and elapsed warm-up time
changed together. This comparison cannot isolate shielding effects.
