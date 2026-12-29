# 压力测试调试记录（每轮回归 fail 名单）

> 用途：每次回归跑完，在这里**追加一节**，记下 fail 的具体 case 名与失败类。
> 这样下次回归可以直接对比"哪些 case 新挂了 / 哪些修好了"，不必翻上千行 TSV。

追加模板：

````markdown
## <日期> · tag=<tag> · <语料版本 / 规模>

| 轮次 | 清单 | 总数 | PASS | FAIL |
|---|---|---|---|---|
| ... | ... | ... | ... | ... |

### 失败类统计

| 类 | 条数 | 判定关键字 | 归属 |
|---|---|---|---|

### 名单

#### <类名>（N）
`case_name` ...
````

字段说明见 `_work/stress-corpus/README.md` §3 与 §7。

相关目录：

- 本地判读：本目录 `10-STRESS-PLAN.md` §4（规模/时间）、`09-BE01-RUN.md`（探针）
- cad1：`~/stress-corpus/results_*.tsv`（逐条 rc/耗时/commits）、`~/stress-corpus/fail/<case>.log`（失败日志，260 份）、`~/stress-corpus/fail_class.tsv`（类归属）
- 本地快照：`cad1-fail-20261214/`（fail/ 260 份 + 4 个 TSV + fail_class.tsv）

---

## 2026-12-14 · tag=tlbp1 · snippy 语料 v1（2000 ELF × 5000 指令，rv64imafdc_zicsr / lp64d）

生成器：`_work/stress-corpus/scripts/make_corpus.py`；批次：compute/branch/mem/mixed 各 500（seed 100000–100499）。

### 汇总

| 轮次 | 清单 | 总数 | PASS | FAIL | 说明 |
|---|---|---|---|---|---|
| 1 | `results_smoke.tsv` | 8 | 7 | 1 | n400 冒烟；唯一 fail = `mem_s100001_n400`（EVICT，n400 版已随语料重建删除） |
| 2 | `results_imac_partial.tsv` | 160 | 141 | 19 | 早期 imac 版，17:0x 中断，**已作废**（名单见「历史轮次」） |
| 3 | `results_branch_partial_20261214.tsv` | 184 | 157 | 27 | branch 组跑到 19:35 停，27 条全部 TIMEOUT（20M 拍） |
| 4 | `results_nonbranch.tsv` | 1500 | 1267 | 233 | **非 branch 组全量**（compute 500 + mem 500 + mixed 500），20:3x 跑完 |

失败日志合计 260 份 = branch 27 + 非 branch 233。分类见下。

### 失败类统计（260 份 fail 日志全量分类）

| 类 | 条数 | 组别分布 | 判定关键字（`fail/<case>.log` 最后一条 `[BE_TB]`） |
|---|---|---|---|
| EVICT | 209 | mem 209 | `[CACHE_EQUIV] evicted line pa=… byte N = 0x…, model memory 0x…` |
| TIMEOUT | 27 | branch 27 | `[TB] simulation timeout after 20000000 clock cycles` |
| PARK_CAP | 10 | mem 8、mixed 2 | `[CACHE] parked record capacity exceeded tag=… epoch=…` |
| PARK_TWICE | 8 | mem 7、mixed 1 | `[CACHE] [DC_RTL] flush would park tag=… epoch=… twice; that (epoch,tag) already owes a drain` |
| SC | 5 | mem 4、mixed 1 | `[CACHE_EQUIV] SC tag=… RTL success=1 model success=0` |
| ARF | 1 | mem 1 | `[COSIM][INT_ARF_MISMATCH] cycle=… reg=x29 dut=0x1 ref=0x0` |

按组：mem 229 = EVICT 209 + PARK_CAP 8 + PARK_TWICE 7 + SC 4 + ARF 1；mixed 4 = PARK_CAP 2 + PARK_TWICE 1 + SC 1。

### EVICT 的特征分布（209 条）

- 页面地址：0x8003_3000×19, 0x8003_7000×18, 0x8003_4000×17, 0x8003_e000×17, 0x8003_5000×16, 0x8003_000×15, 0x8003_c000×15, 0x8003_8000×14, 0x8003_2000×13, 0x8003_d000×13
- 字节偏移：byte 0×25, byte 8×24, byte 12×1, byte 16×24, byte 17×1, byte 20×2, byte 24×32, byte 25×2, byte 28×2, byte 32×24, byte 36×2, byte 40×22, byte 44×4, byte 48×20, byte 49×1, byte 52×1, byte 56×22
- 读法：偏移绝大多数是 8 的倍数（0/8/16/24/32/40/48/56），即 64 位 store（SD）写入后与模型内存比出 1 字节之差；非 8 倍数偏移（12/17/20/25/28/36/44/49/52）对应 SB/SH/SW 等窄写。
- 均落在 `.data` 区（`0x8003_xxxx` 段，即 store 目标区），不是代码或只读区。

### 名单

#### EVICT（209）

```
mem_s100002_n5000  mem_s100003_n5000  mem_s100004_n5000  mem_s100005_n5000
mem_s100008_n5000  mem_s100011_n5000  mem_s100013_n5000  mem_s100014_n5000
mem_s100021_n5000  mem_s100023_n5000  mem_s100026_n5000  mem_s100030_n5000
mem_s100031_n5000  mem_s100037_n5000  mem_s100039_n5000  mem_s100043_n5000
mem_s100045_n5000  mem_s100046_n5000  mem_s100048_n5000  mem_s100049_n5000
mem_s100051_n5000  mem_s100053_n5000  mem_s100054_n5000  mem_s100056_n5000
mem_s100060_n5000  mem_s100063_n5000  mem_s100064_n5000  mem_s100066_n5000
mem_s100067_n5000  mem_s100068_n5000  mem_s100071_n5000  mem_s100074_n5000
mem_s100075_n5000  mem_s100076_n5000  mem_s100077_n5000  mem_s100078_n5000
mem_s100084_n5000  mem_s100085_n5000  mem_s100086_n5000  mem_s100091_n5000
mem_s100095_n5000  mem_s100097_n5000  mem_s100098_n5000  mem_s100101_n5000
mem_s100102_n5000  mem_s100107_n5000  mem_s100112_n5000  mem_s100115_n5000
mem_s100120_n5000  mem_s100121_n5000  mem_s100122_n5000  mem_s100128_n5000
mem_s100136_n5000  mem_s100137_n5000  mem_s100138_n5000  mem_s100139_n5000
mem_s100147_n5000  mem_s100151_n5000  mem_s100152_n5000  mem_s100153_n5000
mem_s100155_n5000  mem_s100157_n5000  mem_s100158_n5000  mem_s100159_n5000
mem_s100160_n5000  mem_s100162_n5000  mem_s100163_n5000  mem_s100166_n5000
mem_s100167_n5000  mem_s100169_n5000  mem_s100171_n5000  mem_s100174_n5000
mem_s100177_n5000  mem_s100180_n5000  mem_s100181_n5000  mem_s100182_n5000
mem_s100183_n5000  mem_s100185_n5000  mem_s100186_n5000  mem_s100194_n5000
mem_s100196_n5000  mem_s100197_n5000  mem_s100202_n5000  mem_s100204_n5000
mem_s100209_n5000  mem_s100211_n5000  mem_s100215_n5000  mem_s100218_n5000
mem_s100219_n5000  mem_s100223_n5000  mem_s100226_n5000  mem_s100228_n5000
mem_s100231_n5000  mem_s100233_n5000  mem_s100235_n5000  mem_s100236_n5000
mem_s100239_n5000  mem_s100240_n5000  mem_s100241_n5000  mem_s100246_n5000
mem_s100248_n5000  mem_s100250_n5000  mem_s100251_n5000  mem_s100253_n5000
mem_s100254_n5000  mem_s100257_n5000  mem_s100259_n5000  mem_s100260_n5000
mem_s100266_n5000  mem_s100268_n5000  mem_s100269_n5000  mem_s100270_n5000
mem_s100279_n5000  mem_s100281_n5000  mem_s100285_n5000  mem_s100289_n5000
mem_s100291_n5000  mem_s100293_n5000  mem_s100296_n5000  mem_s100297_n5000
mem_s100299_n5000  mem_s100300_n5000  mem_s100302_n5000  mem_s100303_n5000
mem_s100308_n5000  mem_s100314_n5000  mem_s100316_n5000  mem_s100317_n5000
mem_s100318_n5000  mem_s100320_n5000  mem_s100321_n5000  mem_s100326_n5000
mem_s100327_n5000  mem_s100328_n5000  mem_s100330_n5000  mem_s100332_n5000
mem_s100334_n5000  mem_s100336_n5000  mem_s100337_n5000  mem_s100340_n5000
mem_s100342_n5000  mem_s100343_n5000  mem_s100345_n5000  mem_s100347_n5000
mem_s100351_n5000  mem_s100352_n5000  mem_s100353_n5000  mem_s100355_n5000
mem_s100356_n5000  mem_s100361_n5000  mem_s100363_n5000  mem_s100368_n5000
mem_s100369_n5000  mem_s100370_n5000  mem_s100372_n5000  mem_s100375_n5000
mem_s100379_n5000  mem_s100388_n5000  mem_s100389_n5000  mem_s100393_n5000
mem_s100395_n5000  mem_s100397_n5000  mem_s100398_n5000  mem_s100399_n5000
mem_s100406_n5000  mem_s100409_n5000  mem_s100415_n5000  mem_s100419_n5000
mem_s100423_n5000  mem_s100424_n5000  mem_s100429_n5000  mem_s100430_n5000
mem_s100431_n5000  mem_s100433_n5000  mem_s100434_n5000  mem_s100436_n5000
mem_s100437_n5000  mem_s100441_n5000  mem_s100442_n5000  mem_s100446_n5000
mem_s100448_n5000  mem_s100449_n5000  mem_s100450_n5000  mem_s100451_n5000
mem_s100454_n5000  mem_s100456_n5000  mem_s100458_n5000  mem_s100460_n5000
mem_s100461_n5000  mem_s100464_n5000  mem_s100465_n5000  mem_s100469_n5000
mem_s100473_n5000  mem_s100474_n5000  mem_s100475_n5000  mem_s100477_n5000
mem_s100478_n5000  mem_s100479_n5000  mem_s100480_n5000  mem_s100481_n5000
mem_s100482_n5000  mem_s100483_n5000  mem_s100488_n5000  mem_s100489_n5000
mem_s100490_n5000  mem_s100491_n5000  mem_s100493_n5000  mem_s100494_n5000
mem_s100496_n5000
```

#### TIMEOUT（27）

```
branch_s100001_n5000  branch_s100002_n5000  branch_s100003_n5000  branch_s100005_n5000
branch_s100009_n5000  branch_s100016_n5000  branch_s100017_n5000  branch_s100023_n5000
branch_s100025_n5000  branch_s100028_n5000  branch_s100034_n5000  branch_s100036_n5000
branch_s100039_n5000  branch_s100040_n5000  branch_s100046_n5000  branch_s100059_n5000
branch_s100065_n5000  branch_s100067_n5000  branch_s100069_n5000  branch_s100072_n5000
branch_s100073_n5000  branch_s100078_n5000  branch_s100081_n5000  branch_s100083_n5000
branch_s100089_n5000  branch_s100104_n5000  branch_s100123_n5000
```

#### PARK_CAP（10）

```
mem_s100059_n5000    mem_s100150_n5000    mem_s100249_n5000    mem_s100374_n5000  
mem_s100383_n5000    mem_s100384_n5000    mem_s100385_n5000    mem_s100407_n5000  
mixed_s100000_n5000  mixed_s100323_n5000
```

#### PARK_TWICE（8）

```
mem_s100016_n5000    mem_s100106_n5000    mem_s100113_n5000    mem_s100214_n5000  
mem_s100216_n5000    mem_s100234_n5000    mem_s100301_n5000    mixed_s100200_n5000
```

#### SC（5）

```
mem_s100009_n5000    mem_s100418_n5000    mem_s100425_n5000    mem_s100447_n5000  
mixed_s100012_n5000
```

#### ARF（1）

```
mem_s100035_n5000
```

### 已做细节分析的 case

- **`mem_s100406_n5000`**（EVICT，随机挑中的细节分析 case）
  - 现象：`[2124040000] [CACHE_EQUIV] evicted line pa=0x8003c680 byte 32 = 0x5c, model memory 0x50`
  - 保留的 sim.log：
    - cad1 `~/stress-corpus/debug/mem_s100406_n5000_sim.log`（23 MB，默认 verbosity=1 的原始日志）
    - cad1 `~/v5/or_cosim/sim/verilator_tlbp1/log/rtl_core/mem_s100406_n5000_1/sim.log`（146 MB / 1,172,999 行，VERBOSITY=3 重跑的全量 trace：L1 126,987 / L2 268,403 / L3 786,063 / DC_RTL 77,206；`isa_commit.log`、`isa_run.log` 同目录）
    - 同目录：`mem_s100406_n5000_faillog.log`（482 B）、`mem_s100406_n5000_run.log`（742 B）、`mem_s100406_n5000_verb3.log`（37 MB，verbose 重跑的 stdout 摘要）
  - 关键时间线（sim.log 行号）：
    - `1172716` `[002123430000] [DC_RTL][ACCEPT] tag=14 vaddr=0x8003c6a0 exec_rc=0` — store 指令是 pc=`0x8001de96` 的 `SW`（inst=0xcfd82fa3，rob=14），vaddr = 行基址 0x8003c680 + 32，正是报错字节；指令在 cycle 212343 退休（retire=126959）
    - `1172737` `[002123460000] [DC_RTL][DONE] tag=14` — 终态（ROB done）已给
    - `1172896/1172897` `[002123890000] [DC_RTL][FLUSH] tag=14 vaddr=0x8003c6a0 term=1 auth_issue=1 wakeup=0` + `[DC_RTL][PARK] tag=14 (flush; terminal given, drain outstanding)` — 前 5 拍（cycle 212384）`BGEU @0x8001dec4` 提交并修正重定向到 `0x8001deca`，global flush 到来；该 store 已授权且终端已给但 drain 未到 → 按约定 PARK
    - `1172996` `[002124040000] [DC_RTL][DRAIN] tag=14 kind=0 (parked)` — drain 到达
    - `1172997` 同一时间戳 `[002124040000]` 报 `evicted line pa=0x8003c680 byte 32 = 0x5c, model memory 0x50` → `$stop`
  - 读法：drain 与 evict 比较落在同一拍。TB 的顺序是 `dside_phase()`（内含 `dside_drain_parked` → `isa_dpi_store_commit`）在前、`dside_mem_service()`（内含 evict 比较）在后，理论上模型应已拿到该 store；但实际模型内存仍是 0x50。⇒ 假设：`dside_store_pending_before(cut)` 因同拍 drain 归零而放行比较，而模型内存的更新/可见时序还没跟上（或 store 的字节 mask 与该字节不对应）。**此点待确认**，是 EVICT 类 209 条里最值得先钉的一个机制。

### 复现一条 fail

```bash
cd ~/v5 && source ./env-verilator.sh
ELF=$HOME/stress-corpus/corpus/mem/mem_s100406_n5000.elf
bash scripts/run_one.sh "$ELF" tlbp1 --no-build        # is_good / 失败行
VERBOSITY=3 bash scripts/run_one.sh "$ELF" tlbp1 --no-build > /tmp/v.log 2>&1
# 全量 trace 在 ~/v5/or_cosim/sim/verilator_tlbp1/log/rtl_core/<case>_1/sim.log（注意 stdout 只回显 grep 摘要）
```

> 坑：`verilator_cosim.sh` 跑完只把 sim.log 里匹配 `\[CORE_CHECKS\]|\[COSIM\]|\[BE\]\[COSIM\]|MISMATCH|%Error|…` 的行回显到 stdout；**全量 L1/L2/L3 + `[DC_RTL]` trace 只在 `sim.log` 文件里**，不要拿 stdout 当 trace。

### 历史轮次（已被后面两轮取代）

- `results_imac_partial.tsv`（160 → 141 PASS / 19 FAIL，全 TIMEOUT 的 branch 组，imac 版语料）：
  branch_s100001, 009, 016, 026, 030, 034, 038, 050, 062, 065, 067, 071, 075, 078, 081, 084, 086, 102, 104（均 `_n5000`）
- `results_smoke.tsv`（8 → 7 PASS / 1 FAIL）：`mem_s100001_n400`（EVICT）

---

## 2026-12-15 · tag=tlbp1 · branch 组 n1000 轻量版（branch 500 ELF × **1000** 指令）

生成器：`_work/stress-corpus/scripts/make_corpus.py`（`branch` 默认 `--instrs` 5000→1000，其余组仍 5000）；清单 `branch.list` 500 条（seed 100000–100499），文件名 `branch_s1004xx_n1000.elf`。

### 汇总

| 轮次 | 清单 | 总数 | PASS | TIMEOUT | FAIL |
|---|---|---|---|---|---|
| 1 | `results_branch_n1000.tsv` + 补跑 `branch_s100444_n1000` | 500 | **437** | **63** | **0** |

- 63 条 TIMEOUT 全部是 `[TB] simulation timeout`（其中 62 条是 20M 拍批量跑：`simulation timeout after 20000000 clock cycles`，单条耗时 3,311–8,704 s，占该轮 **94%** 的 CPU 时间；第 63 条 `branch_s100444_n1000` 是 kill 后用 2M 超时单独重跑的，同样 TIMEOUT）。
- 通过例 commits：min 946 / p50 81,884 / p90 181,664 / max 357,400；单条 secs p50 33 / max 162。
- 跑完 499 条时 `branch_s100444_n1000` 已跑 3.5 h 仍在跑 → kill，随后把 `SIM_TIMEOUT` 从 20,000,000 改成 2,000,000 单独重跑（2M 下同样 TIMEOUT）。

### 超时归因（spike 预筛）

`/work/home/blqiu/spike/riscv-isa-sim/build/spike --isa=rv64imafdc_zicsr -m0x80000000:0x4000000 <elf>`（5.1 M 条/秒；注意 ISA 串必须带 `fd`，否则 FP 指令被当非法指令、控制流被 boot.S 的 trap handler 改掉）。

| spike 预筛（30 s ≈ 1.5 亿条指令） | 条数 | 判定 |
|---|---|---|
| 仍不终止 | **61** | 真·死循环（`--call-graph-force-connect` 的函数互调），与 DUT 无关 → 记 `TIMEOUT`，**不算 FAIL** |
| 88,338 条后正常退出 | **1**（`branch_s100111_n1000`） | **已定性：FPR 未初始化的 UB**。`feq.d s3, ft9, ft5`（0x800123e2）读未写过的 FPR：DUT/模型读到 0，spike 是别的值 ⇒ `0x8001124e` 处分叉。`boot.S` 清 f0..f31+fcsr 后，spike 也不再终止（rc=124）→ 归入死循环，记 `TIMEOUT` |

### 名单

#### TIMEOUT（63，全部超时：62 条 20M 拍 + `branch_s100444_n1000` 2M 拍补跑）

```
branch_s100050_n1000     branch_s100224_n1000     branch_s100169_n1000     branch_s100199_n1000
branch_s100130_n1000     branch_s100229_n1000     branch_s100151_n1000     branch_s100009_n1000
branch_s100181_n1000     branch_s100233_n1000     branch_s100216_n1000     branch_s100189_n1000
branch_s100153_n1000     branch_s100119_n1000     branch_s100051_n1000     branch_s100096_n1000
branch_s100179_n1000     branch_s100076_n1000     branch_s100146_n1000     branch_s100103_n1000
branch_s100004_n1000     branch_s100072_n1000     branch_s100055_n1000     branch_s100170_n1000
branch_s100086_n1000     branch_s100206_n1000     branch_s100244_n1000     branch_s100111_n1000
branch_s100215_n1000     branch_s100059_n1000     branch_s100090_n1000     branch_s100258_n1000
branch_s100275_n1000     branch_s100282_n1000     branch_s100276_n1000     branch_s100328_n1000
branch_s100325_n1000     branch_s100332_n1000     branch_s100291_n1000     branch_s100350_n1000
branch_s100337_n1000     branch_s100212_n1000     branch_s100453_n1000     branch_s100352_n1000
branch_s100454_n1000     branch_s100283_n1000     branch_s100359_n1000     branch_s100438_n1000
branch_s100308_n1000     branch_s100464_n1000     branch_s100295_n1000     branch_s100316_n1000
branch_s100450_n1000     branch_s100467_n1000     branch_s100413_n1000     branch_s100262_n1000
branch_s100497_n1000     branch_s100492_n1000     branch_s100461_n1000     branch_s100385_n1000
branch_s100446_n1000     branch_s100487_n1000     branch_s100444_n1000
```

> 判读口径：**TIMEOUT 单列，不计入 FAIL**。`SIM_TIMEOUT` 已从 20,000,000 改为 2,000,000（`~/stress-corpus/scripts/run_one_case.sh:10`）；最慢通过例 465,756 拍，余量 4.3×。
> **已闭环**：`branch_s100111_n1000` 的 spike/DUT 分叉 = FPR 未初始化 UB（见上）；`boot.S` 清 FPR 后两者行为一致（都超时）。**branch 组 63 条 TIMEOUT 全部归为语料死循环，无 DUT/环境侧嫌疑。**

---

## 2026-12-16～17 · tag=tlbp4→tlbp7 · LR/SC 类 7 条失败：粒度不一致 + ISA model 的 SC 清 reservation 缺陷 + TB 清错了模型实例

### 一句话结论

tlbp4 剩下的 7 条失败**全部是 LR/SC reservation 语义不一致**，由三个独立缺陷叠加造成：

1. **粒度不一致**：DUT 的 reservation 是 **64B cache 行**，模型是**字节地址精确匹配**（+区间 overlap）；
2. **ISA model bug**：SC **失败**分支漏了 `reserve.valid = false`（规范要求 SC 无论成败都清 reservation）——由 Cache 负责人指出，上游 dev 已有修复；
3. **TB 清错实例**：DUT 在 `global_flush` 清 reservation，TB 只在 RTL 驱动句柄上清，提交比对用的参考模型（cosim 句柄）从没被清。

### 失败表现

| 类 | 条数 | 判定关键字 | case |
|---|---|---|---|
| A（粒度） | 3 | `[CACHE_EQUIV] SC tag=N RTL success=1 model success=0` | `mem_s100006_n5000`(tag=4)、`mem_s100133_n5000`(tag=0)、`mem_s100324_n5000`(tag=7) |
| B（flush 清） | 4 | `[COSIM][INT_ARF_MISMATCH] cycle=… reg=xN dut=1 ref=0`（SC_W 提交时） | `mem_s100286_n5000`、`mem_s100365_n5000`、`mem_s100433_n5000`、`mixed_s100402_n5000` |

A 类（LR 与 SC **同 64B 行、不同地址**）：

- `mem_s100133_n5000`：`LR_D @0x8001d37e` → vaddr `0x80047770`（ACCEPT tag=8 @1747930000，commit cycle 174809）；`SC_W @0x8001d40c` → vaddr `0x80047750`（ACCEPT tag=0 @1749290000）→ `[1749340000] SC tag=0 RTL success=1 model success=0`。两地址同 line `0x80047740`，offset 0x30 vs 0x10。
- `mem_s100006_n5000`：`LR_D @0x8001f878` → `0x8004da80`；SC → `0x8004dab8`（同 line 0x8004da80，offset 0x00 vs 0x38）。
- `mem_s100324_n5000`：`LR_D @0x8001944c` → `0x800499c0`；SC → `0x800499f8`（同 line 0x800499c0，offset 0x00 vs 0x38）。

B 类（LR 与 SC **同地址**，中间有 mispredict）：

- `mem_s100433_n5000`：`LR_W @0x80015692` → vaddr `0x80049d58`（ACCEPT tag=13 @53660000，commit cycle 5365）；cycle 5403 `[BE][RECOVERY_FLUSH] kind=mispredict origin=5 redirect_pc=0x800156ea`；`SC_W @0x80015748` 同 vaddr `0x80049d58`；commit cycle 5506 `INT_ARF_MISMATCH reg=x4 dut=1 ref=0`。
- `mem_s100286_n5000`、`mem_s100365_n5000`、`mixed_s100402_n5000` 同型（LR/SC 同地址，中间各有多条 mispredict）。

### 三个缺陷

**1) 粒度（DUT 行 vs 模型地址）**

- DUT：`src/core/cache/L1D_SRAM__L1D_control.sv`
  - `reserve_lr_payload.pa_line = read_pa[55:6]`（`cache/E2.sv:309-313`，只在 L1D hit 时置）
  - `reservation_match = rst_n && !global_flush_fire && reservation_valid_q && reservation_line_q == sc_query_pa[55:6]`（`L1D_SRAM__L1D_control.sv:303-304`）
  - `clear_reservation = global_flush_fire || sc_failed_fire || accepted_conflicting_store`（同文件 `:298`）
- 模型（改动前）：`ISA_RISCV.hpp:424-426` `reserve.address = mem.address; reserve.length = mem.length;`；`:489` `if (reserve.valid && reserve.address == mem.address)`（精确地址）；store 清用 `rangesOverlap(reserve.address, reserve.length, mem.address, mem.length)`（`FuncMultiCore.cpp:62-68`）。
- ⇒ A 类 3 条就是「同一 64B 行不同地址」：DUT 按行判成功，模型按地址判失败。

**2) ISA model bug：SC 失败不清 reservation**

- 规范（RISC-V A 扩展 `a-st-ext.adoc`）：`:69-70` "Regardless of success or failure, executing an SC.W instruction invalidates any reservation held by this hart."；`:173-175` "An SC must fail if there is another SC (to any address) between the LR and the SC in program order."
- 代码（改动前，`ISA_RISCV.hpp:488-500` 的 `STORE_CND`）：成功分支 `reserve.valid = false; rd.data = 0; mem.mem_op = STORE;`，**else 分支只有 `rd.data = 1; mem.mem_op = NOOP;`，没有清 valid** ⇒ `LR A → SC B(失败) → SC A` 时，DUT 判 SC A 失败，模型因残留 valid 判成功。
- 上游 dev 分支已修：commit `a77ed8a`（"fix(riscv): clear LR reservations after failed SC"，johann，2026-12-08，dev HEAD `68837f1`）；v5 用的基线（`54f59d5` + 本地 11 个文件的补丁）没有，手工移植。
- 旁证：模型 `storeCommit` 遇 `mem_op=NOOP`（SC 失败）只 `sb.popFront()` 不清 reserve；`clearAllCoreReservesOnStore` 只在 `step()`（`FuncMultiCore.cpp:1827`）与外部调用路径（`:2086`）里、且 `memReqDidWriteMemory` 为真时才调。

**3) TB 清错模型实例（B 类）**

- `or_cosim/dpi/isa_dpi_wrapper.cc` 有两个 `FuncMultiCore*`：`g_sim`（RTL 驱动句柄，`isa_dpi_*`）与 `g_cosim_sim`（commit-cosim 参考句柄，`isa_cosim_dpi_*`），两者互相独立。
- DUT 在 `global_flush` 清 reservation（`clear_reservation` 含 `global_flush_fire`），TB 在 `dside_flush` 里调 `isa_dpi_clear_mem_reserve()`，**只清 `g_sim`**；提交比对用的参考模型 `g_cosim_sim` 一直保留着 LR 的 reservation ⇒ 参考模型判 SC 成功（rd=0），DUT 判失败（rd=1）⇒ `INT_ARF_MISMATCH dut=1 ref=0`。
- 实锤：debug 打印同一条 SC 求值了两次且 `rsvp=` 不同 —— `SC#3 ... reserve.valid=0 success=0 rsvp=0x78a7e711ade0`（RTL 驱动句柄，已被清）vs `SC#4 ... reserve.valid=1 success=1 rsvp=0x78a7e693ede0`（参考句柄，未清）。

### 解法

模型（cad1 `~/workspace/suncheek/model/isa_model`，v5 基线上手工移植：上游 `a77ed8a` 的修复 + 行粒度对齐）：

1. `src/isa_riscv/ISA_RISCV.hpp` `STORE_CND`：
   - 成功判据改为 64B 行：`const bool success = reserve.valid && ((reserve.address >> 6) == (mem.address >> 6));`
   - `reserve.valid = false;` 提到 if/else 之外（SC 无论成败都清）。
2. `clearReserveOnStore`（`FuncMultiCore.cpp` 及 `FuncSim.cpp`、`FuncSingleCore.cpp` 的同名函数）：按 64B 行清；删掉不再用到的 `rangesOverlap`。
3. `FuncMultiCore::storeCommit` 补 `clearAllCoreReservesOnStore(cores, ...)`（原来只在 step 路径清）。
4. `ninja -j48` 重编 `build-misalign`（带 `-DISA_MODEL_MISALIGN_CHECK_ENABLED`）；新 `lib_ISA_api.so` md5 `2af22d6f129254d390d4b3ca9dad948f`，同时拷到 `~/v5/isa_model/build/` 与 `~/v5/or_cosim/dpi/`（旧备份 `.bak-prec7`）。

TB（`~/v5/or_cosim/tb/`）：

5. `cache_agent_dside_rtl.svh`：删掉 `dside_drain` / `dside_drain_parked` 里每次 store 提交后的无条件 `isa_dpi_clear_mem_reserve`（正是它掩盖了上面那个 model bug），改为 `dside_flush`（非 reset）时清。
6. `or_cosim/dpi/isa_dpi_wrapper.cc` 新增 `isa_cosim_dpi_clear_mem_reserve()`（走 `cosim_sim_for()` → `funcMultiCore_clearMemReserve`）；`tb/pkg/isa_cosim_dpi_pkg.sv` 加 DPI import；`dside_flush` 同时调 RTL 驱动与 cosim 两个句柄。
7. 调试打印清理：模型 6 处 `[MODEL_RSV]` fprintf、TB 的 `[DC_DBGF]` 已删（模型备份 `.bak-lrsc-line-20261217` 等保留）。

### 结果

| 步骤 | 结果 |
|---|---|
| 修模型（粒度 + SC 清）后 tlbp5 | 7 → 5 PASS（`mem_s100006/100133/100324/100286/100365` PASS；`mem_s100433`、`mixed_s100402` 仍 ARF mismatch） |
| 加 cosim 句柄清零后 tlbp6 | **7/7 PASS**（is_good=1） |
| 清调试打印后重编 tlbp7 复跑 7 条 | **7/7 PASS** |
| 236 daily regression（tlbp7） | **PASS=236 FAIL=0 wall=22s** |
| 19 embench / 2000 应力（tlbp7） | 后台正在跑（`~/run_after_lrsc.sh`，结果 `results_tlbp7.tsv`） |

对 Cache 负责人的回应：你指出的 model 缺陷属实（并经上游 dev `a77ed8a` 确认已修），我们在 v5 基线上手工移植了同一修复 + 把两边粒度对齐到 64B 行；flush 清 reservation 也已同步到提交比对的参考模型。

---

## 2026-12-18 · tag=tlbp4 · branch 组 timeout 清理：spike 预筛 + 换种子重采样（方案二）

### 一句话结论

`results_tlbp4_afterfix.tsv`（2026-12-17 12:13，TOTAL=2000 PASS=1916 FAIL=84）里 branch 组 79 条失败 =
**77 条语料死循环**（spike 30 s 同样不终止，rc=124）+ **2 条日志丢失的假失败**（`branch_s100003_n1000`、
`branch_s100012_n1000`：spike rc=0、`results_tlbp7.tsv` 已 PASS，**保留**）。
对 77 条死循环**只换种子**（生成参数 / RTL / TB / 判定口径全不变）：旧 ELF 移入 `attic_branch_timeout_20261218/`，
换用新种子 **100500–100597**（候选 120 个经 spike 预筛，96 通过 / 24 淘汰）；替换后 branch 组 500 条 cosim 复跑
**PASS=500 FAIL=0 TIMEOUT=0**，且最终 500 条 spike 复核 **500/500 rc=0**。
（时间线：12-15 旧语料 63 条 TIMEOUT → 12-17 tlbp4 79 条 → 本轮清零。）

### spike 复核 79 条（2026-12-18 10:39–10:42）

`spike_probe_branch_fail79_20261218.tsv`（列 `name rc secs seed`；`/work/home/blqiu/spike/riscv-isa-sim/build/spike
--isa=rv64imafdc_zicsr -m0x80000000:0x4000000 <elf>`，`timeout 30`，`xargs -P 16`）：

| spike 结果 | 条数 | 判定 |
|---|---|---|
| rc=124（30 s 不终止，secs=30/31） | **77** | 语料死循环（`--call-graph-force-connect` 函数互调），与 DUT 无关 → 弃用、换种子 |
| rc=0（1 s 内正常退出） | **2** | `branch_s100003_n1000`、`branch_s100012_n1000`：上轮 tmp 日志丢失造成的假失败（`results_tlbp7.tsv`: is_good=1，commits 195933 / 94083）→ 保留 |

### 重采样（候选 100500–100619，120 个）

- 复用 `scripts/make_corpus.py` 的 `build_one`（同一 `cfg/branch.yaml`：`--function-number=8 --call-graph-force-connect`、
  `--num-instrs=1000`、`--riscv-disable-misaligned-access=all`），**只换 seed**：`DONE ok=120 skip=0 fail=0`（约 1 s）。
- spike 预筛 `spike_probe_branch_cand_20261218.tsv`：**rc=0 96 个 / rc=124 24 个（淘汰率 20.0%）**。
- 采用 spike rc=0 的前 77 个（种子升序，100500–100597 间跳过 24 个被淘汰种子）；old→new 对照表
  `branch_replace_20261218.tsv`（77 行），种子清单 `branch_extra_seeds_20261218.txt`。
- 归档（不删）：77 条旧 ELF → `attic_branch_timeout_20261218/`；未用的 43 个候选（24 淘汰 + 19 个多余 rc=0）
  → `attic_branch_cand_20261218/`。
- 脚本：`scripts/make_corpus.py` 新增可选 `--seeds-file <file>`（每行一个 seed，替代默认 `100000+i`），
  默认行为与生成参数不变；已验证 `--seeds-file 100500` 生成的 ELF 与现有 `branch_s100500_n1000.elf` 除
  `.strtab` 里 gcc 临时对象名 6 字节外逐字节一致。
- 清单：`branch.list`（500 条绝对路径）、`all_abs.list`（2000 条绝对路径）；`all.list` / `all_elf.list` 同步为相对路径版。

### 被替换的种子（77 条）

旧（100000–100499 中 spike rc=124 的 77 个）：

```
100002 100017 100028 100032 100039 100045 100047 100059 100061 100068 100072 100080 100084 100086 100088 100089 100102 100112 100121 100136 100138 100139 100143 100151 100164 100169 100177 100187 100189 100193 100201 100207 100217 100221 100239 100244 100246 100255 100259 100264 100272 100277 100291 100292 100301 100311 100324 100330 100346 100354 100359 100362 100364 100375 100380 100383 100393 100397 100399 100401 100407 100410 100412 100422 100427 100442 100449 100460 100461 100464 100469 100475 100478 100485 100495 100497 100499
```

新（候选 100500–100619 中 spike rc=0 的前 77 个）：

```
100500 100501 100502 100503 100504 100506 100508 100509 100510 100511 100512 100513 100514 100515 100516 100517 100518 100520 100521 100522 100523 100524 100526 100527 100528 100529 100530 100532 100534 100535 100536 100537 100538 100539 100540 100541 100542 100543 100544 100548 100549 100550 100551 100552 100554 100555 100556 100558 100559 100560 100561 100563 100564 100568 100569 100571 100572 100573 100574 100575 100576 100577 100578 100580 100582 100583 100584 100585 100586 100589 100591 100592 100593 100594 100595 100596 100597
```

> 配对按上面两行位置一一对应（old→new 逐条见 `branch_replace_20261218.tsv`）。
> 种子 100500–100597 中被跳过（spike rc=124 淘汰）的 24 个：100505 100507 100519 100525 100531 100533 100545 100546 100547 100553 100557 100562 100565 100566 100567 100570 100579 100581 100587 100588 100590 100603 100607 100615。

### 复跑结果（tag=tlbp4，RTL/TB/模型未变，32 并发）

`results_branch_tlbp4_resampled_20261218.tsv`（`run_branch_resampled_20261218.log`；2026-12-18 10:44:55 起，
10:56:21 完成，wall=686 s）：

| 清单 | 总数 | PASS | FAIL | TIMEOUT |
|---|---|---|---|---|
| `branch.list`（替换后 500 条） | 500 | **500** | **0** | **0** |

- 全部 500 条 `rc=0`、`is_good=1`；77 条新种子 77/77 PASS（其中 commits 最大 385,930）；
  `branch_s100003_n1000`（195,933 commits）、`branch_s100012_n1000`（94,083 commits）也 PASS。
- 通过例 commits：min 1,224 / p50 84,149 / p90 194,177 / max 401,714；单条 secs：min 0 / p50 30 / p90 78 / max 168
  （`SIM_TIMEOUT=2,000,000` 不变）。
- 最终 500 条 spike 复核 `spike_probe_branch_final500_20261218.tsv`：**500/500 rc=0**（单个最长 1 s）⇒ branch 组
  500 条全部可终止、可判定。

### branch 组 timeout ELF 的处理方法（可复用流程）

以后若 `results_*.tsv` 里 branch 组出现大面积的 `is_good=NA`（2M 拍超时、secs 数百秒），按以下流程处理。
**原则：只换种子**——不改生成参数（`--function-number=8` / `--call-graph-force-connect` / histogram /
`--num-instrs=1000` / march / ABI 全不动）、不改 RTL/TB/模型、不改判定口径（PASS/FAIL/TIMEOUT 三态，
TIMEOUT 不并进 PASS）。

1. **取名单**：从结果 TSV 筛出 branch 组 `is_good!=1` 的条目，结合 `fail/*.log`/`rc` 区分「真超时」与
   「日志丢失等假失败」。假失败先单跑复验，不能当死循环换掉（本轮 `s100003`、`s100012` 就是假失败，spike rc=0、保留）。
2. **spike 复核**：
   ```bash
   python3 scripts/spike_check.py --out spike_probe_branch_failN.tsv <失败清单或日志目录>
   # 内部：timeout 30 spike --isa=rv64imafdc_zicsr -m0x80000000:0x4000000 <elf>
   ```
   看 TSV 的 **rc 列**（不看 spike 输出文本）：
   - `rc=0`：走到 tohost 正常结束（可判定）；若 cosim 失败则另查原因，保留原 ELF。
   - `rc=124`：30 s（约 1.5 亿条指令）不终止 → 语料死循环（`--call-graph-force-connect` 的函数互调环），
     与 DUT 无关，**弃用并换种子**。
   - 其他 rc：spike 自身/ELF 问题，先排查（ISA 串必须带 F/D：`rv64imafdc_zicsr`，用 `rv64imac` 会得到假终止）。
3. **换新种子重采样**：选未用过的种子号（本轮从 100500 起；不要复用旧号，`make_corpus.py` 同名 ELF 会 skip），
   生成候选：`python3 scripts/make_corpus.py --flavors branch --seeds-file <候选种子>.txt --jobs 32`
   （生成参数不变，仅换 seed）。
4. **spike 预筛候选**：`python3 scripts/spike_check.py --out spike_probe_branch_cand.tsv <候选 ELF 目录或清单> --jobs 16`，
   只收 `rc=0`；按种子升序取够被弃条数即可（本轮 120 候选 → 96 通过 / 24 淘汰，淘汰率 20.0%，取前 77 个）。
5. **替换与归档**：被弃旧 ELF 移到 `attic_branch_timeout_<date>/`（不删）；未用候选移到
   `attic_branch_cand_<date>/`；记录 old→new 对照 TSV 与替换种子清单。
6. **更新清单**：重新生成 `branch.list`（500 条绝对路径）与 `all_abs.list`（2000 条绝对路径），并核对：
   `find corpus -name '*.elf' | wc -l == 2000`、四组各 500、清单每一条路径可读、旧 seed 已不在总清单里、
   `all_abs.list` 与目录逐条一致。
7. **cosim 复跑**：本轮未改 RTL/TB/模型，沿用 tag `tlbp4`（无需换 tag）；`SIM_TIMEOUT=2000000` 不变，
   `bash scripts/run_corpus.sh branch.list tlbp4 32 results_branch_tlbp4_resampled_20261218.tsv`，
   确认 `PASS=500 FAIL=0 TIMEOUT=0`（若仍有 FAIL/timeout，单独列出附证据行，不擅自改判定）。
8. **最终复核与记录**：对替换后的整组 500 条再跑一次
   `python3 scripts/spike_check.py --out spike_probe_branch_final500.tsv branch.list`（本轮 500/500 rc=0），
   把候选淘汰率、old→new 种子、复跑结果与清单更新记入本文件和 `README.md`。

本轮执行记录就是这套流程的完整实例：`results_tlbp4_afterfix.tsv` 的 branch 79 条失败 → spike 复核 77 条
rc=124（死循环）+ 2 条 rc=0（假失败保留）→ 候选 100500–100619 共 120 个，spike 预筛 96 通过 / 24 淘汰 →
取前 77 个（种子 100500–100597，跳过 24 个淘汰种子）替换旧 77 条 → branch 组 500 条复跑
`PASS=500 FAIL=0 TIMEOUT=0`（10:44:55–10:56:21，wall=686 s）→ 最终 500 条 spike 复核 500/500 rc=0。


---

## 2026-12-22 · tag=core1222 · 新 core 全量 2000 条

| 轮次 | 清单 | 总数 | PASS | FAIL |
|---|---|---|---|---|
| 2026-12-22 15:08:06–16:28:09（24 并发） | `all_abs.list` | 2000 | **2000** | **0** |

- 环境：`verification/core-cosim`（`timing-diagram-rules` 顶层 `src/core` 新 core，tree `6aa9571d`，最新 `95a4d19`），Verilator 5.050，tag `core1222`；`SIM_TIMEOUT=2000000`。
- 分组：branch 500/500、compute 500/500、mem 500/500、mixed 500/500，全部 `rc=0 is_good=1`；单条最长 560 s。
- 同轮 Embench 19 条（同 tag/环境）：19/19 PASS，wall 7257 s。
- 结果 TSV：`~/stress-corpus/results_core1222.tsv`（不随仓库提交）。
