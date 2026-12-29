# Embench-IoT 19 cases (orbe-baremetal, original baseline)

The current baseline is the **original** 19 bare-metal ELFs (with `setStats()`'s `csrr mcycle` reads and
`printf`/HTIF calls), not the "no mcycle read" version rebuilt on 2026-11-28 to work around the counter mismatch.

- Location: `or_cosim/cfg/cases/embench_baremetal/` (list: `cfg/cases/cases_embench.list`)
- Verification: `MANIFEST.sha256`
- Run: `bash scripts/regress_embench.sh <tag> 16`
- The original ELFs' `printf`/`fromhost` polling is supported by the TB's HTIF host mirror (implementation in
  `or_cosim/tb/top/core_dut_glue.svh` and `or_cosim/tb/agents/cache/cache_agent_dside_rtl.svh`); `mcycle`/`cycle` are injected by the environment with the DUT retired values,
  and counter values written to memory are synchronized by the Route-2 counter-store patch (see `or_cosim/docs/COSIM_COUNTERS.md`).
- 2026-12-23 cad1 tag `core1222htif1`: full regression of the original 19 cases `PASS=19 FAIL=0` (wall 5877 s; results at `or_cosim/sim/verilator_core1222htif1/regress/rtl_core/cases_embench/results.txt`).
- History: the 2026-11-28 "rebuilt without `mcycle`" description and `build-embench.sh`/`env/` have been removed from the current snapshot;
  they remain available in git history.
