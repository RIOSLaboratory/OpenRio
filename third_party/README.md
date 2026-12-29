# Third-Party Components

This directory contains the optional upstream RISC-V ISA test suite:

| Path | Upstream | License | Notes |
|---|---|---|---|
| `riscv-tests/` | `https://github.com/riscv-software-src/riscv-tests` | BSD-3-Clause (The Regents of the University of California) | Git submodule kept as an upstream reference. The bundled core co-simulation under `verification/` uses its own prebuilt ELF cases and does not require this submodule to be initialized. |

The open-source operator subsets used by the current backend are vendored beside the RTL they replace, under
[`verification/src/core/be/fu/third_party/`](../verification/src/core/be/fu/third_party/):

- **OpenHW Group CVA6** — integer multiplier (`cva6_multiplier.sv`) and serial divider (`cva6_serdiv.sv`), commit `bc70d82da186048a64b95060fb22f388895a2909`, Solderpad Hardware License v0.51 (SHL-0.51).
- **OpenHW Group CVFPU (FPnew)** — minimal FPnew/common-cells/OpenC910 DivSqrt subset under `cvfpu/` for the FPU, commit `355c388ed0899643d41194aed22d3bd2c09e84b3`, SHL-0.51 and Apache-2.0; see [`cvfpu/README.md`](../verification/src/core/be/fu/third_party/cvfpu/README.md) for the per-file license breakdown.

Provenance and the exact OpenRio changes are documented in
[`verification/src/core/be/fu/third_party/README.md`](../verification/src/core/be/fu/third_party/README.md).
See the root [README](../README.md#6-third-party-components) for the architecture-level acknowledgements and license summary.
