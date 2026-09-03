# AFE PL v2 source scaffold

Status: `OFFLINE SCAFFOLD - NOT SAFE FOR LIVE LOAD`.

This directory publishes the current selected ABI, host support, isolated RTL
primitives, and self-checking testbench sources for AFE PL v2.

```text
abi/   fixed binary layout and generated C view
host/  Python ABI support, vector generation, and U1 transaction compiler
rtl/   ownership, integrity, ring, first-fault, and output-guard primitives
sim/   vectors, self-checking testbenches, and Vivado simulation runners
```

It does not contain an integrated top level, AXI integration, XDC constraints,
five-wire codecs, profile sequencer, RTL U1 guard, synthesized design, or
bitstream. See `docs/PL_ARCHITECTURE.md` for exact boundaries and promotion
gates.

The public copy translates comments where necessary, so its public release
hashes are authoritative for this repository. Private snapshot hashes are
provenance identifiers only.
