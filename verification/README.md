# verification — core 内 cosim 环境

本快照是**自包含**的：RTL + 测试平台 + 预编译参考模型 + 用例清单 + 脚本，克隆仓库后可直接运行。
唯一支持的 DUT kind 是 `rtl_core`，被测整核是 `or_core_top`（FE + BE + Cache + MMU）。
当前整核 RTL 位于本目录下的 `src/core/`；其中 `src/core/be/fu/` 的三个 BE 执行单元已换为开源算子本体
（CVA6 `multiplier` / CVA6 `serdiv` / OpenHW CVFPU FPnew），TB、参考模型、用例与基线状态见下表。
本仓库只包含这一个 FU 替换版的整核验证环境。

## 0. 本版状态

| 项 | 值 |
|---|---|
| RTL 来源 | 本仓库 `verification/src/core/`（`core.f` 为编译入口）；与仓库顶层 `src/core/` 完全同步（同一 tree，2026-12-29 更新），包含 BE FU 三个执行单元的开源算子替换 |
| cache | 新版 cache RTL（`src/core/cache/`，小写模块名，顶层 `cache_top.sv`） |
| 算子替换 | `mul_simple`→CVA6 `multiplier`（`be/fu/third_party/cva6_multiplier.sv`）；`div_simple`→CVA6 `serdiv`；`fpu_simple`→OpenHW CVFPU FPnew `fpnew_top` |
| ISA 用例 | **236 条**（见 §6） |
| Verilator | `PASS=236 FAIL=0`（smoke 5/5，wall 20 s） |
| VCS | `PASS=236 FAIL=0`（旧 core 快照记录；新 core 待复跑） |
| Embench | **原版带 `mcycle` 基线**：`PASS=19 FAIL=0`，wall 6881 s（见 §5） |
| 压力测试 | **2000/2000 PASS**（见 §7） |
| 模型 | 与基线相同（glibc 2.39 构建） |

`src/core_final/`（`or_mcpu` 平台顶层）**不在本快照**。

`src/core/be/fu/` 在本快照里是**开源算子替换版**（`mul_simple`→CVA6 multiplier、`div_simple`→CVA6 serdiv、
`fpu_simple`→CVFPU FPnew）；来源、commit、许可证与最小改动记录在 `src/core/be/fu/third_party/README.md`
与 `src/core/be/fu/third_party/cvfpu/README.md`。

## 1. 依赖

- Verilator 5.049 / 5.050
- g++ ≥ 9（`libisa_dpi.so` 用到 C++17）
- make、Python 3
- 参考模型：包内预编译 `isa_model/build/lib_ISA_api.so`（glibc 2.39 构建，最高符号 `GLIBC_2.38`；glibc <2.38 的机器需按 `isa_model/model-patches.diff` 重编）、头文件 `isa_model/src/libs/IsaApi.h`、用例 `isa_model/isa_case/`（236 个 ELF）

## 2. 怎么跑

```bash
cd verification
unset CASE_ROOT                      # 避免外部环境变量把用例根指错
export VERILATOR=/path/to/verilator   # 或 source 你机器上的环境脚本
bash scripts/env_check.sh            # 自检：工具链 / 模型 / 清单
bash scripts/build.sh <tag>          # 构建（约 60–95 s）
bash scripts/run_smoke.sh <tag>      # 5 条冒烟，期望 5/5
bash scripts/regress_237.sh <tag> 16 # 期望 PASS=236 FAIL=0
```

单条：`bash scripts/run_one.sh rv64ua/rv64ua-v-amoadd_d.riscv <tag>`

> 脚本 `regress_237.sh` 的名字是历史遗留，**清单里是 236 条**（不含 `rv64mi-p-access`）。
> 每个新 tag 必须先 `build` 再 `regress`；`regress` 只跑不建。

## 3. 目录

| 路径 | 内容 |
|---|---|
| `src/core/` | 整核 RTL（BE FU 已换开源算子）；`core.f` 是唯一入口，内部引 `cache/cache.f`；`be/fu/third_party/` 为 CVA6/CVFPU 最小抽取及 provenance |
| `or_cosim/tb/` | 测试平台 `be_tb_top`；`top/mem_server.svh` 是行内存服务器 |
| `or_cosim/cfg/filelist/tb_core.f` | TB 文件清单 |
| `or_cosim/cfg/cases/cases_237.list` | 默认回归清单（236 条） |
| `or_cosim/cfg/cases/embench_baremetal/` | 19 条原版 Embench bare-metal ELF |
| `or_cosim/docs/` | 计数器注入、HTIF/Embench 基线说明、变更记录等文档；`docs/coverage/TB_CAPABILITY.md` 是 TB 能力与覆盖说明 |
| `isa_model/` | 预编译参考模型、头文件、236 条用例 ELF、模型补丁 |
| `scripts/` | `env_check` / `build` / `run_one` / `run_smoke` / `regress_237` / `regress_embench` / 事件检查 |
| `stress_corpus/` | 2000 条随机压力测试的生成/跑批脚本、启动与链接脚本及说明（语料不入库，见 §7） |

输出按 tag 分目录：`or_cosim/sim/verilator_<tag>/regress/rtl_core/cases_237/`。

## 4. 常见问题

| 现象 | 先检查 |
|---|---|
| `Verilator simulator executable is not readable` | 该 tag 没 build，或 build 失败；先 `bash scripts/build.sh <tag>` |
| 加载 ISA 库报 `GLIBC_2.2x not found` | 选错 verilator/模型了：本包模型在 glibc 2.39 构建（最高符号 `GLIBC_2.38`）；glibc 更老的机器请按 `isa_model/model-patches.diff` 重编，不要混用别处更新的 `.so` |
| `no is_good=1 in log` | 看 `or_cosim/sim/verilator_<tag>/log/rtl_core/<case>_1/sim.log` 尾部 |
| 用例找不到 | `CASE_ROOT` 被外部污染；`unset CASE_ROOT` 后重跑 |
| 提示清单 237 与 236 不一致 | 以清单实际条目数为准，本包为 236 |

## 5. Embench（19 条 bare-metal）

```bash
bash scripts/regress_embench.sh <tag> 16    # 约 1.5–3 h
```

基线是**原版** 19 个 bare-metal ELF（带 `setStats()` 的 `csrr mcycle` 与 `printf`/HTIF 调用），
已随快照放在 `or_cosim/cfg/cases/embench_baremetal/`。原版 runtime 的 HTIF host 响应由 TB 镜像支持
（`or_cosim/tb/top/core_dut_glue.svh` + `or_cosim/tb/agents/cache/cache_agent_dside_rtl.svh`）；
`mcycle`/`cycle` 由环境注入 DUT 退休值，写回内存的计数器值由 `counter_store_patch` 同步
（见 `or_cosim/docs/COSIM_COUNTERS.md`，另见 `or_cosim/docs/embench/README.md`）。

## 6. 236 条 ISA 用例（`isa_case`）

默认回归的 236 条用例来自 **RISC-V 官方 [riscv-tests](https://github.com/riscv-software-src/riscv-tests)** 的 RV64 ISA 测试，
预编译成 ELF 后放在 `isa_model/isa_case/`（文件扩展名为 `.riscv`），清单为 `or_cosim/cfg/cases/cases_237.list`
（`# expected=236`，清单文件名 `cases_237` 是历史遗留）。`isa_case/` 中的 236 个用例与清单逐条对应，
当前清单不包含 `rv64mi-p-access`。各目录条数如下：

| 目录 | 条数 | 覆盖 |
|---|---:|---|
| `rv64ui` | 102 | 整数（RV64I、user mode） |
| `rv64um` | 26 | 乘除（M） |
| `rv64ua` | 38 | 原子（A） |
| `rv64uc` | 2 | 压缩指令（C） |
| `rv64uf` | 22 | 单精度浮点（F） |
| `rv64ud` | 24 | 双精度浮点（D） |
| `rv64mi` | 15 | 机器模式 CSR / 异常 / 非对齐 / Zicntr |
| `rv64si` | 7 | 监督模式 CSR / 异常 / WFI |
| **合计** | **236** | |

这些定向用例逐条回答“某个功能点是否正确”；随机指令流的压力测试见 §7。

## 7. 随机压力测试（2000 条）

2000 条压力语料由 [llvm-snippy](https://github.com/syntacore/llvm-snippy) 生成，分为 **4 组 × 500 条**：
`compute`（计算密集）、`branch`（控制流密集）、`mem`（访存密集）、`mixed`（混合）；
均为随机指令的 bare-metal ELF（`rv64imafdc_zicsr`，含 F/D、不含向量）。语料本身不入库，
生成与跑批脚本在 `stress_corpus/`；完整参数、种子规则、spike 预筛、目录结构和排障见
[`stress_corpus/README.md`](stress_corpus/README.md)。

生成前需要 `llvm-snippy`（已验证 LLVM 20.1.7 / Snippy 2.1.0）、`ld.lld` 和 RISC-V GCC；
生成脚本默认读取 `stress_corpus/scripts/branch_seeds_20261218.txt` 作为 `branch` 组种子：

```bash
cp -r <repo>/verification/stress_corpus ~/stress-corpus
cd ~/stress-corpus
export SNIPPY=/path/to/llvm-snippy
export LLD_DIR=/path/to/ld.lld-dir
export RISCV_GCC=/path/to/riscv64-unknown-elf-gcc
python3 scripts/make_corpus.py --count 500 --jobs 32   # 期望末行 DONE ok=2000 skip=0 fail=0
```

跑全量前先在 `<repo>/verification` 执行 `bash scripts/build.sh <tag>`，再设置 `COSIM_ROOT` 指向该目录：

```bash
export COSIM_ROOT=<repo>/verification
find $HOME/stress-corpus/corpus -name '*.elf' | sort > $HOME/stress-corpus/all.list
bash scripts/run_corpus.sh $HOME/stress-corpus/all.list <tag> 32
```

结果写入 `~/stress-corpus/results_<tag>.tsv`。当前 2000/2000 PASS 基线见 §0。
