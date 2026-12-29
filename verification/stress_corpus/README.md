# 随机压力测试语料（stress corpus）

本目录是 or_core_top 的**随机指令流压力测试**环境：用 [llvm-snippy](https://github.com/syntacore/llvm-snippy)
生成 2000 条互不相同的随机程序，链接成 bare-metal ELF，逐条跑 cosim，判定核与 ISA 参考模型是否**存在mismatch**。

> **语料不入库**。仓库里只有生成脚本、启动代码和链接脚本，2000 个 ELF（约 40 MB）由 §5 的步骤在本地一键复现——
> 生成是确定性的（同名同种子，同一版本 snippy 下逐字节一致），所以复现比存 elf 更可靠且节约空间。

---

## 1. 为什么要做随机压力测试

现有 daily regression 是 **236 条 ISA case**（riscv-tests + 定点/浮点/原子/中断）。
定向用例回答的是「**某个功能点对不对**」，它有两个天然边界：

1. **只测它想到的组合**：每条用例的指令序列固定，缺乏随机性；
2. **单条长度只有几十到几千条**：测试压力不够。

随机压力测试换一个角度回答另一个问题：**「在任意指令序列下，核的行为是否仍然与架构定义一致」**。

注：本次压力测试不追求覆盖率。

---

## 2. 语料构成：4 Groups；每个 Group 500 条；`branch` 组每条 1000 条指令，其余组每条 5000 条

| 组 | 侧重 | 直方图主要成分 | 测试方向 |
|---|---|---|---|
| `compute` | 计算密集 | ALU 4.0 / MUL·DIV 2.5 / F·D 算术 1.5 / F·D 乘加 0.6 / F·D 符号·minmax 0.3 / F·D 转换 0.3 / F·D 比较·FMV 0.3 / 分支 0.3 | ALU、MUL、DIV、F/D FPU、bypass 通路、RAW data hazard |
| `branch` | 控制流密集 | Branch + JAL/JALR 6.0 / 压缩分支 1.5 / ALU 1.5 / 访存 0.4 / F·D 比较 0.6 / 调函数 | Instruction Fetch、BTB/RAS、Redirect、Compressed Instruction、FP 比较分支 |
| `mem` | 访存密集 | load/store 6.0 / FLW·FSW·FLD·FSD 1.2 / ALU 2.0 / AMO·LR·SC 0.8 / 分支 0.8 | LSU、store buffer、cache line、WCB、cache miss、F/D 访存 |
| `mixed` | 混合 | ALU 1.0 / MUL + DIV 0.5 / LSU 1.0 / FP 访存 0.3 / FP 算术 0.5 / FP 乘加·符号 0.2 / FP 比较·转换 0.2 / AMO 0.4 / Compressed 0.5 / Branch 1.0 / FENCE 0.05 | 真实负载形态下的综合交互 |

- 每条都是**随机指令**，种子不同、互不重复；文件名 `corpus/<组>/<组>_s<seed>_n<instrs>.elf`（如 `mem_s100000_n5000.elf`、`branch_s100000_n1000.elf`），可精确复现。
- 种子规则固定：`compute` / `mem` / `mixed` 用 `seed = 100000 + i`（`i = 0..499`），所以**同名文件在所有机器上对应同一段程序**。
  `branch` 组 2026-12-18 起改用 `scripts/branch_seeds_20261218.txt` 的 500 个种子（100000–100499 去掉 77 个
  spike rc=124 的死循环种子，补入 100500–100597 中 spike 预筛通过的 77 个，见 §2.1）；`make_corpus.py`
  在 `--count 500` 且未给 `--seeds-file` 时默认读这个文件，从零生成即得到当前这 500 条。
- 4 组 `march` 统一为 `rv64imafdc_zicsr`、`mabi` 为 `lp64d`（含压缩指令 C 与单/双精度浮点 F/D；不含向量——见 §8 局限）。
- **指令条数按组定**：`compute` / `mem` / `mixed` 每条 5000 条；`branch` 每条 **1000 条**。
  `branch` 是控制流密集生成模式（`--function-number=8 --call-graph-force-connect`），一次后退/重定向就把动态指令数放大几十倍，
  5000 条版本单条要跑 2~6 分钟、且 5000 条里有 27 条 20M 拍超时；减到 1000 条后单条耗时回到几十秒量级。
  （默认值在 `scripts/make_corpus.py` 的 `DEFAULT_INSTRS`，可用 `--instrs N` 统一覆盖。）
- 生成时统一加 `--riscv-disable-misaligned-access=all`：未对齐访存会让 DUT 走陷阱路径，而参考模型未建模，
  会产生大量与核无关的噪声（见 §6）。
- **寄存器初值必须确定**（2026-12-15 起）：`boot.S` 在 `call SnippyFunction` 前把 `f0..f31` 清成 0.0 并
  `csrw fcsr, x0`；yaml 里 `init-regs-in-elf: true` 打开后，snippy 还会在 `SnippyFunction` 前插入一段
  寄存器初始化前缀（GPR 与 FPR 都被赋成由种子决定的初值）。两者都是为了让程序对「复位后寄存器内容」不敏感
  ——规范里复位后 FPR 内容 unconstrained，不设初值就会出现 DUT 与 spike 从第一条浮点指令起分岔（见 §9 第 7 条）。

### 2.1 `branch` 组 spike 预筛（2026-12-18）

`branch` 组用 `--function-number=8 --call-graph-force-connect` 生成，部分种子会形成**永不返回的函数互调循环**：
这样的程序 cosim 只能靠 `SIM_TIMEOUT=2000000` 拍杀掉记 TIMEOUT（spike 同样不终止），属于语料噪声，与 DUT 无关。
2026-12-18 对 `branch` 组做了一次**只换种子**的重采样（生成参数、RTL/TB、判定口径均未变）：

| 步骤 | 数量 / 结果 | 证据文件 |
|---|---|---|
| 上轮 `results_tlbp4_afterfix.tsv` 中 branch 失败 | 79 = 77 条 2M 拍超时 + 2 条日志丢失的假失败（`s100003`、`s100012`，spike rc=0、`results_tlbp7.tsv` 已 PASS → 保留） | `branch_replace_20261218.tsv` 只含前 77 条 |
| spike 复核 79 条 | **rc=124 77 条**（30 s 不终止 ⇒ 死循环，弃用）/ **rc=0 2 条**（保留） | `spike_probe_branch_fail79_20261218.tsv` |
| 新候选种子 | 100500–100619 共 120 个（生成参数不变，仅换 seed） | `spike_probe_branch_cand_20261218.tsv` |
| spike 预筛（30 s 上限） | **rc=0 96 个 / rc=124 24 个**（淘汰率 20.0%） | 同上 |
| 采用 | spike rc=0 的**前 77 个**（升序，100500–100597 间跳过 24 个被淘汰种子）；old→new 对照见 `branch_replace_20261218.tsv`，种子清单 `branch_extra_seeds_20261218.txt` | |
| 归档（不删） | 77 条旧 ELF → `attic_branch_timeout_20261218/`；未用的 43 个候选（24 淘汰 + 19 多余通过）→ `attic_branch_cand_20261218/` | |
| 复跑（tag `tlbp4`，32 并发） | `branch.list` 500 条 → `results_branch_tlbp4_resampled_20261218.tsv`：**PASS=500 FAIL=0 TIMEOUT=0**（2026-12-18 10:44:55–10:56:21，wall=686 s；全部 rc=0、is_good=1） | |
| 最终 500 条 spike 复核 | **500/500 rc=0**（单个最长 1 s） | `spike_probe_branch_final500_20261218.tsv` |

spike 预筛工具：`scripts/spike_check.py`（默认 spike `/work/home/blqiu/spike/riscv-isa-sim/build/spike`，
约 5.1M 条/秒；**ISA 串必须带 F/D 的 `fd`**，用 `rv64imac` 会把 FP 指令当非法指令、得到假「终止」）：

```bash
# 预筛一组 ELF / 目录 / 清单（自动 timeout + 并发，输出 TSV: name rc secs seed）
python3 scripts/spike_check.py --out spike_probe_branch.tsv --jobs 16 corpus/branch
python3 scripts/spike_check.py branch.list --timeout 30          # 清单文件也可直接传

# 等价的单条命令（手工排查时用）：
SP=/work/home/blqiu/spike/riscv-isa-sim/build/spike
timeout 30 $SP --isa=rv64imafdc_zicsr -m0x80000000:0x4000000 <elf> >/dev/null 2>&1
rc=$?    # rc=0 → 走到 tohost 正常结束（可判定）；rc=124 → 30 s 不终止（弃用）；其他 rc 需检查
```

判读只看 **rc 列**：`rc=0` 在超时内正常终止（可判定）；`rc=124` 超时（语料死循环，换种子）；其他 rc 是
spike 自身报错或被信号杀掉，先查 spike/ELF。**TIMEOUT 不并进 PASS**，cosim 结果仍按 PASS/FAIL/TIMEOUT 三态统计。

---

## 3. 判定与失败分类

失败按**首个致命报错**分类（`scripts/triage.sh` 自动归类）：

| 分类 | 日志特征 | 含义 |
|---|---|---|
| `CSR_MISMATCH` | `[COSIM][CSR_MISMATCH] cycle=… addr=…` | CSR 值不一致（含 MPP/MPRV/FS 等） |
| `ARF_MISMATCH` | `[COSIM][INT_ARF_MISMATCH] reg=…` | 通用寄存器不一致 |
| `FPR_MISMATCH` | `[COSIM][FP_ARF_MISMATCH]` | 浮点寄存器不一致 |
| `CACHE_EQUIV` | `[CACHE_EQUIV] … mismatch` | 驱逐出的缓存行与模型内存不一致 |
| `TRAP_MISMATCH` | `[BE_TB] Trap mismatch epc=… cause=…` | 陷阱行为不一致（多为语料越界，见 §6） |
| `TOHOST` | `Expected DUT tohost=1, observed …` | 程序没跑到正常出口（跑飞/自伤） |
| `TIMEOUT` | 日志无 `is_good`，被超时杀掉 | 死循环或极慢 |

---

## 4. 目录结构

```
verification/stress_corpus/          # 入库内容（本目录）
├── README.md                        # 本文件
├── DEBUG-LOG.md                     # cad1 调试记录（含 branch timeout ELF 处理方法）
├── scripts/
│   ├── make_corpus.py               # 生成器：YAML → llvm-snippy → 链接成 bare-metal ELF
│   ├── spike_check.py               # spike 预筛：rc=0 可判定 / rc=124 超时
│   ├── branch_seeds_20261218.txt    # branch 组当前 500 个种子（spike 预筛后的最终集合）
│   ├── run_corpus.sh                # 并发跑批（调用 $COSIM_ROOT/scripts/run_one.sh；需把 COSIM_ROOT 指向 verification/）
│   ├── run_one_case.sh              # 单条跑 + 抽取 rc / is_good / commits / 耗时
│   ├── triage.sh                    # 失败归类
│   ├── boot.S                       # bare-metal 启动 + tohost 退出协议
│   └── linker.ld                    # 段布局
└── cfg/                             # 首次生成时自动写下 4 份 YAML（不入库，可再生成）

# 运行期产物（不入库）
<root>/corpus/<组>/*.elf             # 2000 个语料
<root>/results_<tag>.tsv             # 跑批结果
<root>/fail/*.log                    # 失败日志
<root>/attic_branch_*/               # 弃用的 branch ELF（n5000 旧版 / 死循环 / 未用候选）
<root>/spike_probe_branch_*.tsv      # 2026-12-18 branch 预筛记录（fail79 复核 / 120 候选 / 最终 500；cad1 上保留）
<root>/branch_replace_20261218.tsv   # 被弃 77 条 → 替换 77 条（old_name → new_name；cad1 上保留）
<root>/branch_extra_seeds_20261218.txt   # 本轮新增的 77 个替换种子（脚本里完整的 500 种子见
                                         #   scripts/branch_seeds_20261218.txt）
```

内存布局（与 `linker.ld` 一致）：`.text.init 0x80000000`、`.tohost 0x80001000`、`.text 0x80010000`
（code 段 128 KiB，给 `init-regs-in-elf` 的前缀留余量）、`.rodata 0x80030000`、`.data 0x80040000`、
`.bss 0x80050000`、snippy `stack` 段 `0x80060000`（段大小 64 KiB，栈顶 0x80070000）。

---

## 5. 复现步骤（git pull 之后，从零生成这 2000 条）

### 5.1 前置条件

| 组件 | 要求 | cad1 上的实际路径 |
|---|---|---|
| llvm-snippy | 已验证 **LLVM 20.1.7 / Snippy 2.1.0** | `~/snippy-work/llvm-snippy` |
| ld.lld | snippy 链接器，**必须有** | `/work/stu/swhu/projects/mctoll5/build/bin`（LLD 12.0.1） |
| riscv gcc | 能编 `rv64imafdc_zicsr`（-mabi=lp64d） | `/work/stu/dyzhang/opt/riscv/bin/riscv64-unknown-elf-gcc` |
| python3 | ≥ 3.6（用到 `subprocess` / 并发） | `/usr/bin/python3` |
| spike | 仅 spike 预筛时需要（branch 组超时筛查） | `/work/home/blqiu/spike/riscv-isa-sim/build/spike` |

三个路径都可以用环境变量覆盖（`scripts/make_corpus.py` 顶部）：
`SNIPPY`、`LLD_DIR`、`RISCV_GCC`；spike 路径可用 `SPIKE` 环境变量或 `spike_check.py --spike` 覆盖。
换机器只改这几个，脚本其余部分不动。

### 5.2 生成

```bash
# 1) 把仓库里的 verification/stress_corpus 放到工作目录（或直接在其中操作）
cp -r <repo>/verification/stress_corpus ~/stress-corpus
cd ~/stress-corpus

# 2) 若有路径不同，先导出环境变量（cad1 上可跳过，默认值就是这些）
export SNIPPY=$HOME/snippy-work/llvm-snippy
export LLD_DIR=/work/stu/swhu/projects/mctoll5/build/bin
export RISCV_GCC=/work/stu/dyzhang/opt/riscv/bin/riscv64-unknown-elf-gcc

# 3) 生成 4 组 × 500 条（compute/mem/mixed 每条 5000 指令，branch 每条 1000 指令；32 并发，cad1 上约 2~3 分钟）
#    branch 组默认读 scripts/branch_seeds_20261218.txt（spike 预筛后的 500 个种子，见 §2.1），
#    compute/mem/mixed 仍用 100000+i；两者合并即当前 2000 条。
python3 scripts/make_corpus.py --count 500 --jobs 32

# 只重生成 branch 组：
python3 scripts/make_corpus.py --count 500 --flavors branch --jobs 32

# 以后再换 branch 种子（先 spike 预筛候选，再只生成通过的；用新 seed 号，见 §9 第 10 条）：
python3 scripts/spike_check.py --out spike_probe_cand.tsv corpus/branch
python3 scripts/make_corpus.py --flavors branch --seeds-file <通过筛选的 seed 列表>.txt --jobs 32
```

期望输出（最后一行）：

```
DONE ok=2000 skip=0 fail=0
```

`skip` 是断点续跑机制：已存在且大小正常的 ELF 会跳过，中断后重跑同一条命令即可补齐。
`--seeds-file <file>` 从文件读种子（每行一个）替代默认种子集合（覆盖 `--flavors` 指定的组），用于补种/换种子；
不给 `--seeds-file` 时 `branch` 读 `scripts/branch_seeds_20261218.txt`、其余三组用 `100000+i`，
四组合并即当前 `branch.list` / `all_abs.list` 里的 500 / 2000 条（§2.1）。

### 5.3 校验生成结果

```bash
find $HOME/stress-corpus/corpus -name '*.elf' | wc -l                       # 必须是 2000
find $HOME/stress-corpus/corpus -name '*.elf' | sed 's|.*/corpus/||;s|/.*||' | sort | uniq -c
#   500 branch
#   500 compute
#   500 mem
#   500 mixed
ls $HOME/stress-corpus/corpus/branch | grep -c '_n1000.elf'                 # 必须是 500
ls $HOME/stress-corpus/corpus/branch | grep -c '_n5000.elf'                 # 必须是 0（旧的减负前版本已删）

# 记录一份校验和，便于跨机器比对（可选）
find $HOME/stress-corpus/corpus -name '*.elf' | sort | xargs sha256sum > manifest.sha256
sha256sum manifest.sha256
```

> 确定性说明：同名文件对应同一 `(group, seed)`，在**同一版本 llvm-snippy** 下逐字节一致；
> 换 snippy 版本会得到不同的机器码（但用例集合、判定标准不变），此时 `manifest.sha256` 不同于本机即可解释。

### 5.4 先冒烟（30 秒）

```bash
python3 scripts/make_corpus.py --smoke --jobs 8          # 4 组 × 2 条 × 400 指令
find $HOME/stress-corpus/corpus -name '*.elf' | sort > smoke.list
bash scripts/run_corpus.sh smoke.list <verilator-tag> 8
```

`<verilator-tag>` 是当前验证环境里已构建好的 tag（先在 `<repo>/verification` 下
`bash scripts/build.sh <tag>`）。`run_one_case.sh` 通过 `$COSIM_ROOT/scripts/run_one.sh` 调用验证环境，
请先把 `COSIM_ROOT` 指向仓库中的 `verification/`（例如 `export COSIM_ROOT=<repo>/verification`）；
未设置时会回退到旧布局 `$HOME/v5`。

### 5.5 跑全量

```bash
find $HOME/stress-corpus/corpus -name '*.elf' | sort > all.list
bash scripts/run_corpus.sh all.list <verilator-tag> 32   # 结果写 results_<tag>.tsv
bash scripts/triage.sh results_<tag>.tsv                  # 失败归类
```

只跑某一组（例如减负后的 `branch`）：

```bash
find $HOME/stress-corpus/corpus/branch -name '*_n1000.elf' | sort > branch.list   # 必须是绝对路径：相对路径会被解析到 or_cosim 下，报 ELF is not readable
bash scripts/run_corpus.sh branch.list tlbp1 32 results_branch_n1000.tsv
```

跑批脚本会：逐条调 `$COSIM_ROOT/scripts/run_one.sh`（默认 `../core-cosim`，带 `--no-build`），抽出 `rc / is_good / commits / 耗时` 写入 TSV，
删掉单条 sim 日志以省空间，失败日志保留在 `fail/`。

### 5.6 规模与时间（cad1，48 核，32 并发）

| 阶段 | 实测 |
|---|---|
| 生成 2000 条（32 并发） | 2 min 59 s（`branch` 改 1000 指令后重生成约 40 s） |
| 单条跑批 | `compute` 数十秒（commit 数百~数千）；`mem`/`mixed` 数十秒~数分钟；`branch`（n5000）119~343 s（commit 22 万~66 万） |
| 全套跑批（32 并发） | 非 `branch` 1500 条约 3.5 小时；**`branch` 减负后 500 条 × 1000 指令：见 §7 实测** |
| `branch` 减负前 | 5000 条 × 500 条跑到 19:35 只完成 184 条，27 条 20M 拍超时 |
| `branch` 预筛重采样（2026-12-18） | 生成 120 候选 ~1 s（32 并发）；spike 预筛 120 个 ~65 s（16 并发）；`branch` 500 条 cosim 复跑（tag `tlbp4`，32 并发）**11 min 26 s**，PASS=500；最终 500 条 spike 复核 2 s（全 rc=0） |

> 机器空闲时快得多；`branch` 组占大头（每条 20 万+ 条指令、需要展开几十倍），
> 想先看到覆盖面可先跑 `compute` / `mixed` 两组（`grep -E 'compute|mixed' all.list`）。
> 2026-12-15 起 `branch` 改为 1000 指令/条（其余三组仍 5000），见 §2。
> 2026-12-18 起 `branch` 的 500 条全部经 spike 预筛（`scripts/branch_seeds_20261218.txt`），
> 当前整合后的总清单 `all_abs.list` = branch 500 + compute/mem/mixed 各 500 = 2000 条。

---

## 6. 已知噪声（读结果时先排除）

随机语料**不保证程序语义合理**，以下两类失败属于语料自身问题，不是核的缺陷：

1. **越界访问**：随机地址算术可能落到 RAM 之外（如 `0x40012acf0`）。DUT 正确地报 access fault，
   而 ISA 参考模型**没有建模 PMA/访问权限**，于是报 `Trap mismatch`。
2. **程序自伤**：随机 store 可能写穿到栈或代码段，导致返回地址被改写、PC 跑飞，
   表现为 `cause=2 illegal instruction` 或 `tohost=3`。

判别方法：看 `tval`/`epc` 是否落在合法段外，或 `epc` 处的指令是否为数据。
生成期已加 `--riscv-disable-misaligned-access=all`，但上述两类无法在生成期完全排除。

---

## 7. 怎么读结果

```bash
awk -F'\t' 'NR>1{tot++; if($4==1) ok++} END{printf "TOTAL=%d PASS=%d FAIL=%d\n",tot,ok+0,tot-ok}' results_<tag>.tsv
awk -F'\t' 'NR>1 && $4!=1' results_<tag>.tsv | head     # 失败清单
bash scripts/triage.sh results_<tag>.tsv                # 按类别聚合
```

关注三件事：
1. **通过率**（理想 100%，扣除 §6 噪声后应接近 100%）；
2. **失败类别分布**——某一类集中在某个组，往往指向该组压的那个结构；
3. **可复现性**——同一 ELF 重跑应得到同一失败点（`cycle=` 一致），不确定的即为时序相关。

---

## 8. 局限（明确不覆盖的部分）

- **不含向量**：`march` 为 `rv64imafdc_zicsr`，已含 F/D 浮点；向量（V）未纳入。
- **浮点只走 FS=Dirty 路径**：boot.S 预置 `mstatus.FS=Dirty`；`FS=Off` 时执行 FP 非法指令的路径不由本语料覆盖。
- **不含中断/异常返回**：随机序列不注入中断；中断路径由 `software_irq.S`、`sleep_order.S` 等定向用例覆盖。
- **不含虚拟内存**：Sv39 需页表，随机生成器不构造；TLB/页表压力由专用 `tlb_stress` 用例覆盖。
- **单核、无外设**：只在 hart0 上跑，不访问 CLINT/PLIC/UART。
- **不替代定向回归**：本套通过 ≠ 功能正确，只是「没有发现不一致」。

---

## 9. 生成链路的技术约束（踩过的坑，改脚本前先看）

1. **llvm-snippy 需要 `ld.lld`**：默认在自己安装目录旁找，找不到报
   `Could not find ld.lld`。用 `--lld-dir=<dir>` 指定；指定后 snippy 退化为 **relocatable 输出 + 自带链接脚本**，
   因此必须再用自己的 `linker.ld` 链一次（本脚本就是这个流程）。
2. **`--num-instrs` 不能同时出现在 YAML 和命令行**（报 `specified twice`），本脚本只用命令行。
3. **`C_JR` / `C_JALR` / `C_RET` 目前不被支持**（报 `use PseudoC_JRB instead`），直方图里用 `PseudoC_JRB` 替代。
4. **`addi` 只有 12 位立即数**，启动代码里大于 2047 的常数必须先 `li` 再 `add`。
5. **函数体要显式 `.section .text`**，否则会落进 `.text.init` 把 `0x80001000` 的 `.tohost` 顶掉
   （ld 报 `section .tohost LMA overlaps section .text.init`）。
6. **SV `$display` 只进 `sim.log`**，外层 `run_one.sh` 的 stdout 里看不到探针输出，grep 要找
   `or_cosim/sim/verilator_<tag>/log/rtl_core/<case>_1/sim.log`。
7. **寄存器初值从哪来**：`yaml` 的 `init-regs-in-elf: false`（最初的设置）⇒ snippy 不在 ELF 里放初始化，
   程序读的是运行时给的寄存器值，而**复位后 FPR 内容规范未定义**。`branch_s100111_n1000` 的第一条浮点指令
   `feq.d s3, ft9, ft5` 就撞上了：DUT/ISA 模型（0.0==0.0）得 1，spike 得 0，之后控制流彻底分岔
   （DUT 进 `0x80011288` 的 186 条原地循环直到 20M 拍超时；修好初值后 spike 也进同一个循环，
   两边一致地超时，不再是分歧）。
   现在的做法：`boot.S` 先清 FPR/fcsr + `init-regs-in-elf: true`（2026-12-15 起）。
   验证：`llvm-snippy --help` 有 `--init-regs-in-elf`（"include registers initialization in final elf file"）。
8. **打开 `init-regs-in-elf` 后 `code` 段要加大到 128 KiB**：snippy 会在函数头插一段寄存器初始化
   （约 0.5 KiB），原来 `SIZE: 0x10000` 的 code 段对 5000 条指令的 `mem` 组会溢出 6 字节，报
   `Function 'SnippyFunction' won't fit into assigned section 'code' of size 65536 after epilogue insertion`
   （`Total function size: 65542`）。2026-12-15 起布局整体上移：`code 0x80010000/0x20000`、
   `rodata 0x80030000`、`data 0x80040000`、`stack 0x80060000`，`linker.ld` 的 `.rodata/.data/.bss`
   同步改为 `0x80030000 / 0x80040000 / 0x80050000`，`boot.S` 的 GPR 预置地址改为 `0x80040000`。
9. **同名 ELF 不是逐字节可复现**：同一 `(组, seed)` 重新生成时，`.text.init/.tohost/.text/.rodata/.data/
   .riscv.attributes/.symtab` 等全部一致，只有 `.strtab` 里 gcc 临时对象名那 6 个字节（如 `/tmp/ccVg6Cgv.o`）
   不同；比较两份 ELF 是否同源时忽略这 6 字节即可。
10. **同名 ELF 已存在会被 skip**（断点续跑）：换种子重采样必须用**新 seed 号**，不能覆盖同名文件；
    被淘汰的旧 ELF 移到 `attic_*`（不要删），否则 `find corpus -name '*.elf'` 仍会把它们扫进总清单。
    `branch` 组默认已改为读 `scripts/branch_seeds_20261218.txt`，所以从零生成不会再生成那 77 个死循环种子；
    若要复现旧版 branch 500，可显式 `--seeds-file` 给一份 100000–100499 的种子清单。
