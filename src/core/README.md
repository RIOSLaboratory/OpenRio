# Full-Core RTL

The full-core design starts from `core.f`, with `or_core_top` as the top level and the entry file under `top/`. The file list loads the common types, backend, frontend, Cache, MMU, and core interconnect in order. The Cache modules are listed in the sub-list `cache/cache.f`, shared by full-core and Cache verification.

## Package Ownership

| Directory | Defines |
|---|---|
| `pkg/` | Full-core shared definitions. `fe_be_interface_pkg.sv` defines the FE–BE delivery types; `or_pmp_pkg.sv` and `or_pma_pkg.sv` define memory-access protection and attribute configuration. |
| `fe/pkg/` | Pipeline and fetch types maintained by FE itself. |
| `be/pkg/` | Configuration, execution encodings, internal types, and their type checks maintained by BE itself. |
| `cache/pkg/` | Cache parameters and schemas, including internal cache payloads and the BE–Cache port types currently in use. |

New definitions are owned by the module that maintains the contract. New cross-module shared contracts go in `pkg/`; existing BE–Cache types keep their original definition sources. `top/` contains the full-core top level and interconnect modules. `core.f` compiles packages in dependency order.

## Build and Verification

Run the following command from the package root on cad1 to lint the full core.

```bash
verilator --lint-only -DSYNTHESIS -Wno-fatal --top-module or_core_top -F src/core/core.f
```

`scripts/build.sh` builds the default full-core COSIM testbench `be_tb_top`. The design list is this directory's `core.f`. For build and run commands, see the [package root README](../../README.md).

`sleep` allows the SoC to gate the core clock. The core asserts it only when BE is waiting in WFI and FE, DCache, NoC, and MMU each report idle. DCache is responsible for its internal pipeline, queues, SRAM writes and scrubbing, and IO writes not yet accepted by a device. Dirty rows already stored may remain with the core. The NoC independently tracks transfers it has taken over.

The DCache refill interface accepts only valid cache-line data. The shared NoC error bits are still used for instruction fetch and page-table reads.
