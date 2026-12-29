# TB 能力与覆盖说明（core-cosim）

本文回答三个问题：**这套测试平台提供了什么服务**、**它到底在检查什么**、**它不检查什么**。
配合 `README.md`（怎么跑）和 `docs/COSIM_COUNTERS.md`（计数器口径）阅读。

---

## 1. DUT 与边界

| 项 | 内容 |
|---|---|
| 被测对象 | `or_core_top` = `OR_FE_top` + `backend_top` + `Cache_top` + `MMU_Ctrl` + `or_access_config` + `NoC_arb` + `or_io_arb` + `or_sleep_ctrl` |
| RTL 入口 | `src/core/core.f`（内部 `-F cache/cache.f`） |
| 出口 | 单个 NoC 口：`noc_req_pa_line[49:0]` / `noc_req_*` / `noc_resp_data[511:0]`（**512-bit，一行一个 beat**） |
| 内存侧 | `tb/top/mem_server.svh`：行内存服务器，读方向 1 个在途，写方向 1 个在途 |
| 明确不包含 | `src/core_final/`（`or_mcpu` 平台顶层，依赖 `pygmy_*` / `dm_cfg` / `regblk_core_pkg` 与 NoC/AHB，属 SoC 集成验证） |

> **范围提示**：本快照的 `src/core/be/fu/` 只有 `alu_simple` / `csr_unit` / `div_simple` / `fpu_simple` / `mul_simple`
> 五个行为级文件，**不含**内网换入的 MUL/DIV/FPU 算子 IP。行为级 FU 足以跑完整回归与 Embench；
> IP 版在 cad12 上单独维护（该版本才有 `div_top` 的 4 根 tie-0 与 `EXCP_CAUSE_W=63` 两处修改）。

`mem_server` 不是 NoC 模型：它只按行应答取指/回填/PTW 读，并把脏行写回交给 `cache_agent` 的
`dc_raw_vif.evict_*`，由后者逐字节比对——**写回路径不能短路**，否则 WMB / 脏行契约就没人看。

---

## 2. 谁在检查（四个 agent + 四个 monitor）

| 组件 | 文件 | 职责 |
|---|---|---|
| `initial_agent` | `tb/agents/initial/initial_agent.sv` | 一次性：创建模型实例、载入 yaml + ELF、取入口 PC |
| `be_agent` | `tb/agents/be/be_agent.sv` | 按提交推进参考模型；每笔提交比对 ARF/CSR；`+NO_STOP` 等控制 |
| `cache_agent` | `tb/agents/cache/cache_agent.sv` + `cache_agent_dside_rtl.svh` | D 侧 RTL 服务、`CACHE_EQUIV`、WMB / 脏行整行比对、计数器 store 补写 |
| `cosim_agent` | `tb/agents/cosim/cosim_agent.sv` + `tb/pkg/cosim_pkg.sv` | 提交票（commit ticket）级金标准比对，打印 `is_good` |
| `fe_dispatch_checker` | `tb/top/fe_dispatch_checker.sv` | FE 出队与 BE 接收的握手等式；统计 `single/dual/blocked/serial_blocked` |
| `structure_probes` | `tb/probes/structure_probes.sv` | `BLOCK/CMT_TICK/SCB` 事件与层次锚点宏（`BE_SCOPE`/`DC_SCOPE`/`SCB_SCOPE`） |
| `core_retire_checks` | `tb/top/core_retire_checks.svh` | 分支训练、WFI 进入/退出、断点；`[CORE_CHECKS]` 汇总 |
| `core_counter_checks` | `tb/top/core_counter_checks.svh` | `mcycle_q` 每拍 +1、`minstret_q` 每拍 +commit_count（纯 RTL 侧，模型不参与） |

---

## 3. 检查器清单与判据

| 检查 | 触发点 | 判据 | 失败表现 |
|---|---|---|---|
| 提交级 ISA 比对 | 每笔 commit | RTL 退休的 GPR/FPR/CSR/内存副作用 == 模型执行同一指令后的结果 | `[COSIM][INT_ARF_MISMATCH]` / `FP_ARF_MISMATCH` / `CSR_MISMATCH` / `PC_MISMATCH` |
| trap 比对 | 每次异常/中断 | `cause/tval/epc` 一致；模型按规范 trap 流程走 | `COMMIT_TRAP` 相关 mismatch |
| 计数器注入 | CSR 读 `0xB00/0xC00` 且 `rd != x0` | 把 DUT 退休值喂给模型，**该指令的 rd 不参与比对** | `+NO_COUNTER_INJECT` 下应复现差异（负向对照） |
| 计数器自检 | 每拍 | `mcycle_q` +1；`minstret_q` +`commit_count` | `[CORE_COUNTERS] mcycle_q changed by something other than +1` |
| Cache 等价 | 每次 D 侧访问 | 地址/数据/异常与模型内存一致 | `[CACHE_EQUIV] … mismatch=1` |
| WMB / 脏行 | 每次写回 | 整行逐字节比对 | `WMB line mismatch pa=… byte=… stored=… expected=…` |
| 同 tag 冲突 | 每次 accept/flush/drain | 同一 tag 已有在途记录时，parked 记录按程序顺序 `order` 匹配（同一 `(tag, epoch)` 可同时欠多笔 drain） | `issue tag=%0d while an earlier request with this tag is still live` |
| FE/BE 握手 | 每拍 | `valid & ready` 侧带一致；IB 出队 == BE 接收 | `[FE_DISPATCH_CHECK]` 计数异常 / fatal |
| 分支训练 | 每次提交 | 有分支退休时 `valid` 不得为 X | `Branch training valid=x with 0 retiring branches` |
| WFI | 进入/退出 | `sleep` 期间 FE/Cache/Mem/NoC/MMU 全 idle | `[WFI_EDGE]` 断言 |

---

## 4. 覆盖矩阵（按 RTL 功能）

| 功能 | 覆盖手段 | 状态 |
|---|---|---|
| 取指 / IB / FE↔BE 握手 | `fe_dispatch_checker` + `core_retire_checks` | ✅ 每拍监控 |
| 分支预测 / 重定向 / 冲刷 | `be_commit_br` 8 根 + `core_retire_checks` | ✅ |
| 译码 / 发射 / 重命名 / ROB | 提交级 ARF/CSR 比对（32 GPR + 32 FPR + 16 CSR） | ✅ |
| ALU / 分支 / 跳转 | 提交级比对 | ✅ |
| MUL / DIV / FPU | 提交级比对 + `rv64um-*` / `rv64uf-*` / `rv64ud-*` 用例。**本快照的 `src/core/be/fu/` 是行为级实现**；内网 cad12 换入的算子 IP 未回传到本快照 | ✅ 行为级 / IP 版另行维护 |
| LSU / 访存 / WMB | `lsu_if` 侧带 + `CACHE_EQUIV` + 整行写回比对 | ✅ |
| Cache I/D、MSHR、替换、脏行 | `CACHE_EQUIV`（`checked/drain/evict`）+ WMB | ✅ |
| MMU / TLB / SFENCE.VMA | 走页表用例 + `COMMIT_TRAP` 比对 | ✅ |
| CSR / trap / 中断 / 特权切换 | 提交级 + `COMMIT_TRAP` | ✅ |
| WFI / sleep / resume | `[CORE_CHECKS] sleep/resumed` | ✅ |
| HTIF（tohost/fromhost） | `[HTIF_SYNC]` + 结束条件 | ✅ |
| 计数器（mcycle/minstret/cycle/instret） | 注入 + 自检断言 | ✅（见 `docs/COSIM_COUNTERS.md`） |
| C 扩展（RVC） | `tb/agents/fe/riscv_rvc_pkg.sv` + `rv64uc-*` | ✅ |

---

## 5. 明确不覆盖（不要在这里找证据）

| 方向 | 原因 | 归属 |
|---|---|---|
| `or_router` 之后的 MA/SA/DA_IF/DA_LSU/TCM/debug 出口 | `mem_server` 只服务单 NoC 口 | SoC 集成验证 |
| NoC 协议（tagged NoC / AHB / AXI） | TB 不是总线模型 | 集成验证 |
| ITCM / DTCM / Debug 从口 | 本环境容量 0、未接 | 集成验证 |
| 8 段 PMA 全表 | `tb/top/cache_platform_pma.svh` 只镜像 yaml 的 RAM 区间 | 需扩展 |
| 多核 / 多线程 / Coherence | 单核 | — |
| `or_mcpu` 平台（pygmy / dm_cfg / router） | 依赖仓库外包，elaborate 不通过 | — |

---

## 6. 判读

一次通过的必要条件（四个都要满足）：

1. `[COSIM] is_good=1`；
2. `[CACHE_EQUIV] … mismatch=0`；
3. `[REPORTER_SUMMARY] … error=0 fatal=0`；
4. 无 `Assertion failed` / `%Error` / `%Fatal` / `simulation timeout`。

`is_good=1` 但 `fatal=1` = 检查器发现了模型/环境问题（不是 DUT 错），按消息里给的位置查。

---

## 7. 已知限制与减轻措施

| 限制 | 影响 | 减轻 |
|---|---|---|
| 参考模型按指令步进，无时间概念 | 读 `mcycle/cycle` 必然不同 | 注入 DUT 退休值 + `core_counter_checks` 补偿断言 |
| 模型无地址范围 PMA | 越界访问 DUT 报 fault、模型照读 | 视为 `MODEL-GAP`，不算 DUT bug |
| 模型 SRET 不清 MPRV | M→SRET→S→… 序列有分歧 | 已知，未修 |
| `mem_server` 单在途 | 不模拟总线排队 | 不追求时序等价 |
| 计数器 store 补写 | 只对"注入值"的 store 生效 | `docs/COSIM_COUNTERS.md` §Route-2 |

---

## 8. 维护约定

- **检查点只加在 `tb/` 下**，不要改 `src/core/**` 去迁就 TB。
- 要区分同 tag 的多笔记录时按程序顺序 `order`（队列）记账，不要用 `{epoch, tag}` 当唯一键：1-bit epoch 只是 age code 高位，32 次分配就绕回来（见 README §7）。
- 新检查先给"负向对照"（`+NO_XXX`）证明它能红，再进回归。
- 任何"关掉比较"的开关都要在 `docs/` 里写清楚它移除了什么保证。
