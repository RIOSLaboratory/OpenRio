# Embench-IoT 19 条（orbe-baremetal，原版基线）

当前基线是**原版** 19 个 bare-metal ELF（带 `setStats()` 的 `csrr mcycle` 读取与
`printf`/HTIF 调用），不是 2026-11-28 曾用于绕开计数器不一致而重建的“不读 mcycle”版本。

- 位置：`or_cosim/cfg/cases/embench_baremetal/`（清单 `cfg/cases/cases_embench.list`）
- 校验：`MANIFEST.sha256`
- 运行：`bash scripts/regress_embench.sh <tag> 16`
- 原版 ELF 的 `printf`/`fromhost` polling 由 TB 的 HTIF host mirror 支持（实现见
  `or_cosim/tb/top/core_dut_glue.svh`、`or_cosim/tb/agents/cache/cache_agent_dside_rtl.svh`）；`mcycle`/`cycle` 由环境注入 DUT 退休值，
  写入内存的计数器值由 Route-2 counter-store 补丁同步（见 `or_cosim/docs/COSIM_COUNTERS.md`）。
- 2026-12-23 cad1 tag `core1222htif1`：原版 19 条全量回归 `PASS=19 FAIL=0`（wall 5877 s，结果 `or_cosim/sim/verilator_core1222htif1/regress/rtl_core/cases_embench/results.txt`）。
- 历史：2026-11-28 的“去掉 `mcycle` 重建”说明及 `build-embench.sh`/`env/` 已从当前快照移除，
  可在 git 历史中查看。
