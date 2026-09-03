# Security and hardware-safety policy

This repository is an experimental reverse-engineering snapshot, not a
supported instrument-control product.

Do not connect the published PL scaffold directly to an ADCMT 7470 analog
board. The current source has no integrated physical top level, no verified
electrical interface, no complete output guard, and no live-authorized
bitstream.

Treat unexpected frames, conversion timeouts, partial transmissions, resets,
clock loss, and stale or ambiguous state as fatal acquisition faults. Do not
retry blindly. Preserve the raw trace and return the hardware to a separately
verified safe state or power-cycle it.

Please report software vulnerabilities through GitHub private vulnerability
reporting if it is enabled for this repository. Do not include proprietary
firmware, credentials, private network addresses, or hazardous live-hardware
instructions in a public report.
