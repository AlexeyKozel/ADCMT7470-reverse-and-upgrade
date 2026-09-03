# Machine-readable current contracts

This directory contains selected current contracts and vectors from the public
snapshot. It is not a historical archive.

| File | Purpose |
|---|---|
| `CURRENT_PROJECT_STATE_V1.json` | Compact current status and readiness boundary |
| `INPUT_MULTIPLEXER_U1_BITMAP_CONTRACT_V1.json` | Fifteen-control U1 bitmap and fail-closed transition policy |
| `CONTROL_BIT_STATE_MAP_2026_08_31.json` | Current evidence-bounded control-state map |
| `RELAY_ACTUATION_CONTRACT_V1.json` | Current relay actuation and safety boundary |
| `ADDT_WORD_FORMAT_CONTRACT.json` | Lossless 32-bit ADDT transport contract |
| `STDT_HIGH_MASK_POLICY.json` | Contextual STDT high-bit handling policy |
| `WIRE_TEST_VECTORS.json` | Bit-exact wire codec vectors |
| `U17_ANALOG_SELFTEST_CONTRACT_V68.json` | Current ADTRG, ADRST, loopback, and diagnostic-table static contract |
| `U17_SWITCH_COMMAND_CONTRACT_V69.json` | Current U17 command-builder and stateful family08 contract |
| `U17_MMIO_RESULT_READ_CENSUS_V68.json` | Current census of CPU-visible 32-bit MMIO result reads |
| `CONTROLLER_COLDSTART_ORACLE.json` | Hash-bound decoded cold-start event oracle |
| `CMDT_KIND1_TRANSITION_CONTRACT.json` | Stateful kind1 transition algorithm dependency |

The date embedded in an artifact name identifies its evidence snapshot; it
does not make the file a historical alternative when the public release
manifest lists it as the current selected authority.

The U17 raw and derived binary parents are published under
`evidence/archives/`; [the analysis summary](../docs/U17_FIRMWARE_ANALYSIS.md)
states the coverage and causality boundaries.

No machine artifact grants permission to issue a live command. Safety and
readiness are separate properties and remain false unless explicitly closed by
their own evidence gate.
