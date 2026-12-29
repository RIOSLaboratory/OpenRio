# core-cosim-fu-swap — core 内 cosim 环境（BE FU 开源算子替换版）

本快照是**自包含**的：RTL + 测试平台 + 预编译参考模型 + 用例清单 + 脚本，克隆仓库后可直接运行。
唯一支持的 DUT kind 是 `rtl_core`，被测整核是 `or_core_top`（FE v3 + BE v2 + Cache + MMU）。
本目录是 `../core-cosim/` 的并列副本，区别只在 `src/core/be/fu/`：三个 BE 执行单元已换为开源算子本体
（CVA6 `multiplier` / CVA6 `serdiv` / OpenHW CVFPU FPnew），TB、参考模型、用例、基线均与 `../core-cosim/` 相同；
基线目录不改动。对应仓库顶层 RTL 快照为 `src/core_fu_swap/`，两者逐字节一致。

## 0. 本版状态（2026-12-11 建；2026-12-18 同步 cad1 当前环境；2026-12-22 换新 core；2026-12-23 HTIF host 修复与原版 Embench 基线；2026-12-28 BE FU 开源算子替换并全量回归）

| 项 | 值 |
|---|---|
| RTL 来源 | 仓库顶层 `src/core_fu_swap/`（与 `verification/core-cosim-fu-swap/src/core/` 逐字节一致）；基线来自 `timing-diagram-rules` 顶层 `src/core/`（tree `6aa9571d…`，最新 `95a4d19`；2026-12-22 同步），仅 BE FU 三个执行单元替换为开源算子本体 |
| cache | 新版 cache RTL（`src/core/cache/`，小写模块名，顶层 `cache_top.sv`；2026-12-09 b24143a..95a4d19 生成/修正）。建快照时为 `68107d7` 旧 cache 9 文件升级 |
| 算子替换 | `mul_simple`→CVA6 `multiplier`（`be/fu/third_party/cva6_multiplier.sv`，保留输出寄存器；固定 3 拍完成/4 拍连发间隔/`winner_grant`/`loser_hold` 不变）；`div_simple`→CVA6 `serdiv`（`third_party/cva6_serdiv.sv`，`STABLE_HANDSHAKE=1`，wrapper 四态 `IDLE/SEND/WAIT_RESULT/RESULT`，延迟随迭代次数变化）；`fpu_simple`→OpenHW CVFPU FPnew `fpnew_top`（`third_party/cvfpu/`，RV64D/EnableVectors=0/EnableNanBox=1/DivSqrtSel=THMULTI，wrapper 四态，DIV/SQRT 多周期可变延迟，fflags 按 `{NV,DZ,OF,UF,NX}` 输出） |
| ISA 用例 | **236 条**（官方已删除 `rv64mi-p-access`） |
| Verilator | `PASS=236 FAIL=0`（cad1 tag `fuswap-div1`，wall 20 s；smoke 5/5） |
| VCS | `PASS=236 FAIL=0`（旧 core 快照记录；新 core 待复跑） |
| Embench | **原版带 `mcycle` 基线**：cad1 tag `fuswap-div1`：`PASS=19 FAIL=0`，wall 6881 s（结果 `or_cosim/sim/verilator_fuswap-div1/regress/rtl_core/cases_embench/results.txt`；基线 `core1222htif1` 为 wall 5877 s） |
| 压力语料 | **2000/2000 PASS**（cad1 tag `fuswap-div1`，wall 6881 s，与 Embench 并发；结果 `~/stress-corpus/results_fuswap-div1.tsv`，baseline `core1222htif1` 同样 2000/2000） |
| TB 关键修正 | 2026-12-11：`cache_agent_dside` 按 `{epoch, tag}` 记账，修掉 `rv64ua-v-amoadd_d` 偶发 `flush would park tag … twice`；2026-12-15：park 记账改为程序顺序队列 `dc_park[$]`、evict 比较 `cut` 由 `next_order` 改为 `0`（见 §7）；2026-12-17：LR/SC reservation 语义对齐（见 §8）；2026-12-22：适配新 cache 接口（`u_isb`/`u_wmb`/`u_dtlb`/`u_tmq` 与 `e3__store_wmb_handoff_fire` 等事件名，5 个 TB 文件）；2026-12-23：HTIF host mirror 支持（见 §9） |
| 模型 | 与基线相同：cad1（glibc 2.39）构建的旧 `.so`，两个副本 md5 均为 `2af22d6f129254d390d4b3ca9dad948f`（8963264 B，最高 GLIBC_2.38） |

`src/core_final/`（`or_mcpu` 平台顶层）**不在本快照**，理由见 §6。

`src/core/be/fu/` 在本快照里是**开源算子替换版**（`mul_simple`→CVA6 multiplier、`div_simple`→CVA6 serdiv、
`fpu_simple`→CVFPU FPnew）；来源、commit、许可证与最小改动记录在 `src/core/be/fu/third_party/README.md`
与 `third_party/cvfpu/README.md`。基线行为级版本在 `../core-cosim/src/core/be/fu/`。

## 1. 依赖

- Verilator ≥ 5.020（cad1 实测 5.049 / 5.050，cad12 5.050）
- g++ ≥ 9（`libisa_dpi.so` 用到 C++17）
- make、Python 3
- 参考模型：包内预编译 `isa_model/build/lib_ISA_api.so`（glibc 2.39 构建，最高符号 `GLIBC_2.38`，与上一版相同；glibc <2.38 的机器需按 `isa_model/model-patches.diff` 重编）、头文件 `isa_model/src/libs/IsaApi.h`、用例 `isa_model/isa_case/`（236 个 ELF）

## 2. 怎么跑

```bash
cd core-cosim-fu-swap
unset CASE_ROOT                      # 避免外部环境变量把用例根指错
export VERILATOR=/path/to/verilator   # 或 source 你机器上的环境脚本
bash scripts/env_check.sh            # 自检：工具链 / 模型 / 清单
bash scripts/build.sh <tag>          # 构建（约 60–95 s）
bash scripts/run_smoke.sh <tag>      # 5 条冒烟，期望 5/5
bash scripts/regress_237.sh <tag> 16 # 期望 PASS=236 FAIL=0
```

单条：`bash scripts/run_one.sh rv64ua/rv64ua-v-amoadd_d.riscv <tag>`

> 脚本 `regress_237.sh` 的名字是历史遗留，**清单里是 236 条**（官方删除 `rv64mi-p-access` 后没有改名）。
> 每个新 tag 必须先 `build` 再 `regress`；`regress` 只跑不建。

## 3. 目录

| 路径 | 内容 |
|---|---|
| `src/core/` | 整核 RTL（BE FU 已换开源算子）；`core.f` 是唯一入口，内部引 `cache/cache.f`；`be/fu/third_party/` 为 CVA6/CVFPU 最小抽取及 provenance |
| `or_cosim/tb/` | 测试平台 `be_tb_top`；`top/mem_server.svh` 是行内存服务器 |
| `or_cosim/cfg/filelist/tb_core.f` | TB 文件清单 |
| `or_cosim/cfg/cases/cases_237.list` | 默认回归清单（236 条） |
| `or_cosim/cfg/cases/embench_baremetal/` | 19 条原版 Embench bare-metal ELF（带 `mcycle`）+ `MANIFEST.sha256` |
| `or_cosim/docs/` | 计数器注入、HTIF/Embench 基线说明、变更记录等文档；`docs/coverage/TB_CAPABILITY.md` 是 TB 能力与覆盖说明（谁在检查什么、不检查什么） |
| `isa_model/` | 预编译参考模型、头文件、236 条用例 ELF、模型补丁 |
| `scripts/` | `env_check` / `build` / `run_one` / `run_smoke` / `regress_237` / `regress_embench` / 事件检查 |

输出按 tag 分目录：`or_cosim/sim/verilator_<tag>/regress/rtl_core/cases_237/`。

## 4. 常见问题

| 现象 | 先检查 |
|---|---|
| `Verilator simulator executable is not readable` | 该 tag 没 build，或 build 失败；先 `bash scripts/build.sh <tag>` |
| 加载 ISA 库报 `GLIBC_2.2x not found` | 选错 verilator/模型了：本包模型按 glibc 2.17 构建，不要混用别处更新的 `.so` |
| `no is_good=1 in log` | 看 `or_cosim/sim/verilator_<tag>/log/rtl_core/<case>_1/sim.log` 尾部 |
| 用例找不到 | `CASE_ROOT` 被外部污染；`unset CASE_ROOT` 后重跑 |
| 提示清单 237 与 236 不一致 | 以清单实际条目数为准，本包为 236 |

## 5. Embench（19 条 bare-metal）

```bash
bash scripts/regress_embench.sh <tag> 16    # 约 1.5–3 h
```

基线是**原版** `embench_elf/bin/embench/orbe-baremetal/` 的 19 个 ELF（带 `setStats()` 的 `csrr mcycle`
与 `printf`/HTIF 调用），已随快照放在 `or_cosim/cfg/cases/embench_baremetal/`，校验见
`MANIFEST.sha256`。原版 runtime 的 HTIF host 响应由 TB 镜像支持（`core_dut_glue.svh` +
`cache_agent_dside_rtl.svh`，见 §9）；`mcycle`/`cycle` 由环境注入 DUT 退休值，写回内存的计数器值
由 `counter_store_patch` 同步（见 `or_cosim/docs/COSIM_COUNTERS.md`）。

2026-12-23 已把快照内 19 个 ELF 换回原版；原版 `statemate`（带 `mcycle`/`printf`）已通过
（tag `core1222htif1`，`is_good=1 commits=2794146`）；原版 19 条全量回归 `PASS=19 FAIL=0`（2026-12-23，wall 5877 s）。
2026-11-28 曾用于绕开计数器不一致的“重建为不读 `mcycle`” ELF 不再作为基线，其说明已从快照移除。

## 6. 边界与历史

**为什么不含 `src/core_final/`。** `or_mcpu` 引入了 `pygmy_cfg`、`pygmy_typedef`、`pygmy_intf_typedef`、
`dm_cfg`、`regblk_core_pkg` 等平台包（本仓库不含），并把六路 router（IC/DC/WB/PTW/FE_IO/LSU_IO）、
`mem_noc`、AXI/AHB 桥、Debug Router 缝进同一层。它属于 SoC 集成验证，超出 core 内 cosim 的边界；
本环境 DUT 固定为 `or_core_top`。

**2026-12-22 换新 core。** `src/core/` 已整体替换为 `timing-diagram-rules` 顶层 `src/core/`（新 cache RTL）；`src/core/cache/` 下的旧 `Cache_top.sv`/`E1.sv`/`WMB_allocation_control.sv` 等已被新小写模块 `cache_top.sv`/`e1.sv`/`wmb_allocation_controller.sv` 等替换，TB 同步适配。

**cache 升级（9 文件，历史）。** v5 此前的 cache 落后主线一个修复：`E2_evict_reg` 只暂存 `pa_line`，
dirty eviction 在 NoC 反压下会丢数据。`68107d7` 改成 `pa_line` + `evict_line` 成对暂存，
`schema_pkg` 新增 `e2_evict_reg_allocate_t`。升级后 236/236 双引擎通过。

**TB 的 park 记账（2026-12-15 已改，见 §7）。** 2026-12-11 曾把 parked 记录改成按 `{epoch, tag}` 索引的数组
`dc_drain[1<<(LSU_TAG_W+1)]`、并保留"同一 `(epoch,tag)` 重复 park 即报错"；2026-12-15 发现 RTL 的 1-bit `epoch`
只是 5-bit age code `{epoch_bit, self_tag}` 的高位（每 32 次分配绕一圈），同一 `{epoch, tag}` 可以合法地欠多笔 drain，
所以改为按程序顺序 `order` 的队列 `dc_park[$]`。

**上一快照**：`../v5-cosim-20261202/`（237 条时代，cache 未升级）。

## 7. 2026-12-15 TB 更新：park 记账与 evict 比较时机

两项都是检查器（`or_cosim/tb/agents/cache/cache_agent_dside_rtl.svh`）的假失败；`src/core/` 一字未动。

**1) parked 记账：`dc_drain[32]` → `dc_park[$]`（程序顺序队列）。**
RTL 发给 cache 的 1-bit `epoch_bit` 只是 5-bit age code `{epoch_bit, self_tag}` 的高位（`Completion_controller`），
每 32 次 ROB 分配（16 tag × 2 代）绕一圈；同一个 `{epoch, tag}` 可以合法地欠多笔 drain。
旧表按 `{epoch, tag}` 索引、假设一格至多一笔，于是撞 key 时误报：
- 10 条 `parked record capacity exceeded tag=… epoch=…`
- 8 条 `flush would park tag=… epoch=… twice; that (epoch,tag) already owes a drain`

现在 parked 记录进队列 `dc_park[$]`；drain 以 `(tag, epoch)` 找 `order` 最小的匹配（`find_park`）。
删掉"同 `(epoch,tag)` 重复 park 即报错"与"drain 重复"两项断言；保留
`issue tag=%0d while an earlier request with this tag is still live`。

**2) evict 比较时机：`dc_evict_cut` 由 `next_order` 改为 `0`。**
被淘汰的行是 cache 分配淘汰时冻结的快照（E2 的 `allocate_eviction_fire` 那条路），而参考模型要到 store 的
drain（WMB 接受）到达才知道这笔写。旧做法等 `order < next_order` 的 store 全部 drain 再比，会把本不在快照里的
store 塞进模型，误报 `[CACHE_EQUIV] evicted line pa=… byte … = 0x.., model memory 0x..`。
改为观察到 evict 的当拍立即比较（`cut=0` → `dside_store_pending_before(0)==0`），并加了一行 verbosity=3 的
`[DC_RTL][EVICT] pa=… cut=… pending=…` 打印。

**实测（2026-12-15，cad1 `~/stress-corpus`，4 组随机语料各 500 条 × 5000 指令，只跑 mem+mixed 共 1500 条）：**

| | tlbp2（只含 1） | tlbp4（1+2） |
|---|---|---|
| TOTAL | 1500 | 1500 |
| PASS | 1288 | **1493** |
| FAIL | 212 | **7** |
| 失败构成 | EVICT 208 / ARF 3 / SC 1 | SC 3 / ARF 4 |

7 条都是 LR/SC 语义类（3 条 `[CACHE_EQUIV] SC tag=N RTL success=1 model success=0`；4 条提交处 `INT_ARF_MISMATCH`，
`mnemonic=SC_W/SC_D`、`commit_result 1 (dut) vs 0 (model)`），归因于 DUT 的 reservation 粒度（64B line）与
模型（精确地址）不一致；2026-12-17 已对齐，见 §8。

## 8. 2026-12-17 更新：LR/SC reservation 语义对齐

§7 末尾遗留的 7 条 LR/SC 假失败在 2026-12-17 处理完，`src/core/` 一字未动，改的是参考模型 + TB/DPI。

**根因。** DUT cache 的 reservation 按 64B line 记账（`L1D_SRAM__L1D_control` 的 `reservation_line_q == pa[55:6]`），
并且会在全局 flush、SC 失败、被接受的同 line store 时清除 reservation；参考模型此前按精确地址匹配、且
看不到 DUT 侧因 pipeline flush 丢掉的 reservation，于是 DUT 的 SC 成功而模型失败（或反之）。

**改动。**
- 参考模型（`isa_model/model-patches.diff` 已从模型仓库重新导出）：
  - `ISA_RISCV.hpp` 的 `STORE_CND` 改为同一 64B line 即匹配；**任何**完成的 SC 都清 `reserve.valid`（无论成功与否）。
  - `clearReserveOnStore`（`FuncMultiCore.cpp` / `FuncSim.cpp` / `FuncSingleCore.cpp`）改为 64B line 粒度；
    `FuncMultiCore::storeCommit` 在 store 被接受时调用 `clearAllCoreReservesOnStore`。
  - 其余既有补丁（trigger、CSR 只读早判、mcycle 注入等）保持不变；补丁导出含全部 13 个文件。
- TB/DPI：
  - `or_cosim/dpi/isa_dpi_wrapper.cc` 新增 `isa_cosim_dpi_clear_mem_reserve()`（经 `funcMultiCore_clearMemReserve` 清 cosim 句柄上的 reservation；`IsaApi.h` 原有该 API）。
  - `or_cosim/tb/pkg/isa_cosim_dpi_pkg.sv` 导入 `isa_cosim_dpi_clear_mem_reserve`。
  - `or_cosim/tb/agents/cache/cache_agent_dside_rtl.svh`：`dside_flush` 在非复位时同时清 RTL 参考和 cosim 参考的 reservation；
    删掉 drain 路径里 `store_commit` 之后的手工 `isa_dpi_clear_mem_reserve`（改由模型 `storeCommit` 按 line 自动清）。
- 模型 `.so` 在 cad1 上用 `/usr/bin/g++`（13.3）重编，两个副本同步更新：
  `isa_model/build/lib_ISA_api.so` 与 `or_cosim/dpi/lib_ISA_api.so`，md5 `2af22d6f129254d390d4b3ca9dad948f`（8963264 B，最高 GLIBC_2.38，与上一版相同）。
- `or_cosim/tb/probes/structure_probes.sv` 保持按 `+PROBE_AUDIT` 开关（cad1 本地曾把 `audit_en` 临时改为常开，未纳入快照）。

**验证（cad1，tag `tlbp7`）。** `regress_237.sh`：`PASS=236 FAIL=0`；`regress_embench.sh`：`PASS=19 FAIL=0`。

## 9. 2026-12-23 TB 更新：HTIF host mirror（原版 Embench 基线）

**现象。** 原版 `statemate`（带 `mcycle` 与 `printf`）在 `printstr` 的 `fromhost` 轮询处报
`[CORE_TRAINING]`：DUT 读到 `fromhost=0` 继续轮询，参考模型读到 `fromhost=1` 离开循环。
`fromhost` 是 HTIF host 回写的内存字，DUT 的 L1D 会缓存整行；只改内存模型不会让 DUT 看到
host 包响应。旧的 `htif_defer`/hold/replay 机制在 `rtl_core` 中被关闭（`rtl_done_vld` tie 0，
`htif_hold` 无消费者），因此原版 Embench 无法通过。

**改动（仅 TB/DPI，`src/core/` 与参考模型未改）。**

- `core_dut_glue.svh`：在 tohost store issue 时记录 `magic_mem` 指针；每拍 negedge 读取 golden
  （`isa_cosim_dpi_read_mem`）的 `fromhost`，当 golden 的 host 把 `fromhost` 置 1 时，把 host-owned
  字（`fromhost` 及 `magic_mem` 结果）通过 `isa_dpi_write_mem` 写回 g_sim，并直接更新 DUT L1D 的
  tag/data 阵列（`u_l1d_sram.u_tag_ram` / `u_data_ram`）使缓存行刷新。
- `cache_agent_dside_rtl.svh` + `cache_agent.sv`：对命中 `htif_owned` 的 load/LR/AMO 延迟参考模型
  执行（`htif_defer_q[$]`、`dc_rec[t].htif_defer`），等 golden 的 HTIF 响应可见后再同步模型内存并执行；
  同一时刻若存在尚未提交的 tohost store（`htif_wait_host`/`htif_defer_age`），先等 store 提交；
  `dside_data` 对 deferred load 不提前判写回/旁路值，dside 的 WMB/evict 比较跳过 host-owned 字。
- `be_config.sv` + `be_agent.sv`：`htif_defer_pending` 阻止 BE worker 在延迟期间把该 LSU 项标记为已执行
  并推进更年轻的模型指令；cache agent 在 posedge `#2` 调用 `htif_defer_tick()`。

**验证。** 同 tag `core1222htif1`：HTIF 小用例通过；smoke 5/5；236 条 `PASS=236 FAIL=0`；
原版 `statemate`（含 `mcycle`/`printf`）`is_good=1`、`CACHE_EQUIV mismatch=0`；
原版 Embench 19 条全量回归 `PASS=19 FAIL=0`（2026-12-23，cad1 tag `core1222htif1`，wall 5877 s）；压力语料 `PASS=2000 FAIL=0`。

## 10. 2026-12-28 BE FU 开源算子替换版

本目录相对 `../core-cosim/` 的唯一差异在 `src/core/be/fu/`（同步到仓库顶层 `src/core_fu_swap/`）：

- `mul_simple.sv`：改用 CVA6 `multiplier` 本体（`be/fu/third_party/cva6_multiplier.sv` + `cva6_multiplier_pkg.sv`）；保留输出寄存器，固定 3 拍完成延迟（issue T → `request_valid` T+3）、4 拍连发间隔、`winner_grant`/`loser_hold` 与 flush 语义不变；MUL/MULH/MULHU/MULHSU/MULW/C.MUL 全覆盖。
- `div_simple.sv`：改用 CVA6 `serdiv` 串行迭代器（`third_party/cva6_serdiv.sv`，`WIDTH=64`、`TRANS_ID_BITS=1`、`STABLE_HANDSHAKE=1`）；wrapper 四态 `IDLE/SEND/WAIT_RESULT/RESULT`，`FU_ready=ST_IDLE && !loser_hold`，延迟随迭代次数（约 1–64 拍）变化，结果在 `ST_RESULT` 保持到 `winner_grant`；DIV/DIVU/REM/REMU/DIVW/DIVUW/REMW/REMUW（含除零/溢出）逐条定向通过。
- `fpu_simple.sv`：改用 OpenHW CVFPU FPnew `fpnew_top`（`third_party/cvfpu/`，Features Width=64/EnableVectors=0/EnableNanBox=1/FpFmtMask=RVF|RVD/IntFmtMask=INT32|INT64/DivSqrtSel=THMULTI，PipeRegs 全组一级）；wrapper 四态，无 G2 仲裁；F/D 算术、FMA、DIV/SQRT、比较、分类、符号注入、FMV、F2I/I2F/F2F 及 fflags 映射；DIV/SQRT 可变多周期，II 不再固定 2。wrapper 文档与 timing/context 更新待定，本版先交付三份 FU module spec。
- 对应文档：`docs/BE/module_spec/json_new_fu/` 与 `markdown_new_fu/`（`mul_simple`/`div_simple`/`fpu_simple`）；旧 `json/`、`markdown/` 不改。

**验证（cad1，Verilator 5.050，tag `fuswap-div1`，参考模型仍为旧基线 `.so` md5 `2af22d6f129254d390d4b3ca9dad948f`）**：

- build OK（186 modules，32.98 s）；smoke 5/5；ISA 236/236（wall 20 s，零 mismatch）；
- Embench 原版 19 条：`PASS=19 FAIL=0`（wall 6881 s；结果 `or_cosim/sim/verilator_fuswap-div1/regress/rtl_core/cases_embench/results.txt`）；
- 压力语料 2000 条：`TOTAL=2000 PASS=2000 FAIL=0`（与 Embench 并发，wall 6881 s；`~/stress-corpus/results_fuswap-div1.tsv`）。
- 已知差异/风险：variable latency 使 FU `publish_offset`/II 与旧文档不同（以新 `json_new_fu` 为准）；BE control context、timing diagram 和 wrapper 补充文档尚未同步更新；本版未复跑 VCS（新 core 基线同样未复跑）。
