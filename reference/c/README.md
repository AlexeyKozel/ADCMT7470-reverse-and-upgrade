# Portable C reference components

This directory contains the current portable C99 reference layer for the
evidence-bounded controller mechanisms published in this snapshot:

- CMDT/ADDT/STDT wire codec primitives;
- edge receiver;
- transaction state machine;
- allowlisted recipe compiler;
- configuration session and emission adapter;
- controller arbiter.

The components are deterministic, allocation-free reference code. They do not
perform hardware access and do not establish electrical or live readiness.

The captured DCV executor is intentionally absent from this public snapshot
because its current private implementation still carries internal evidence and
localization dependencies. This omission does not change the published wire
and transaction contracts.

Each file under `tests/` is a standalone C test program. A public CI job builds
each test against all reference sources with a C99 compiler.
