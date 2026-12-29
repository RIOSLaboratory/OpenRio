#!/usr/bin/env python3
# 生成随机压力测试语料：4 个侧重 × N 条 × 每条 M 条指令
#   python3 make_corpus.py --root ~/stress-corpus --count 500 --instrs 5000 --jobs 16
#   python3 make_corpus.py --smoke            # 4 档 × 2 条，用来验证分布与可跑性
import argparse
import hashlib
import os
import shutil
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor, as_completed

# 换机器时只需改这三个（也可用环境变量覆盖）
SNIPPY = os.path.expanduser(os.environ.get("SNIPPY", "~/snippy-work/llvm-snippy"))
# branch 组的最终 500 个种子（2026-12-18 spike 预筛后的集合）：100000-100499 去掉 77 个死循环种子，
# 补入 100500-100597 中 spike rc=0 的 77 个。--count 500 且没给 --seeds-file 时默认读它。
BRANCH_SEEDS_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                 "branch_seeds_20261218.txt")
LLD_DIR = os.environ.get("LLD_DIR", "/work/stu/swhu/projects/mctoll5/build/bin")  # ld.lld 所在目录
GCC = os.environ.get("RISCV_GCC", "/work/stu/dyzhang/opt/riscv/bin/riscv64-unknown-elf-gcc")
CFLAGS = ["-march=rv64imafdc_zicsr", "-mabi=lp64d", "-nostdlib", "-nostartfiles",
          "-mno-relax"]

# 各组的默认指令条数：branch 组控制流密集、状态空间大，单条跑起来是其它组的 10~30 倍，
# 2026-12-15 起单独减负到 1000 条（其余三组保持 5000）。
DEFAULT_INSTRS = {"compute": 5000, "branch": 1000, "mem": 5000, "mixed": 5000}

HIST = {
    "compute": """  - ["ADD|ADDI|SUB|AND|OR|XOR|SLL|SRL|SRA|SLT|SLTU|LUI|AUIPC|SLLI|SRLI|SRAI|ANDI|ORI|XORI|SLTI|SLTIU|ADDIW|ADDW|SUBW|SLLW|SRLW|SRAW", 4.0]
  - ["MUL|MULH|MULHSU|MULHU|DIV|DIVU|REM|REMU|MULW|DIVW|DIVUW|REMW|REMUW", 2.5]
  - ["FADD_S|FSUB_S|FMUL_S|FDIV_S|FSQRT_S|FADD_D|FSUB_D|FMUL_D|FDIV_D|FSQRT_D", 1.5]
  - ["FMADD_S|FMSUB_S|FNMSUB_S|FNMADD_S|FMADD_D|FMSUB_D|FNMSUB_D|FNMADD_D", 0.6]
  - ["FSGNJ_S|FSGNJN_S|FSGNJX_S|FSGNJ_D|FSGNJN_D|FSGNJX_D|FMIN_S|FMAX_S|FMIN_D|FMAX_D", 0.3]
  - ["FCVT_W_S|FCVT_WU_S|FCVT_L_S|FCVT_LU_S|FCVT_W_D|FCVT_WU_D|FCVT_L_D|FCVT_LU_D|FCVT_S_W|FCVT_S_WU|FCVT_S_L|FCVT_S_LU|FCVT_D_W|FCVT_D_WU|FCVT_D_L|FCVT_D_LU|FCVT_S_D|FCVT_D_S", 0.3]
  - ["FMV_X_W|FMV_W_X|FMV_X_D|FMV_D_X|FCLASS_S|FCLASS_D|FEQ_S|FLT_S|FLE_S|FEQ_D|FLT_D|FLE_D", 0.3]
  - ["BEQ|BNE|BLT|BGE|BLTU|BGEU|JAL|JALR", 0.3]
""",
    "branch": """  - ["BEQ|BNE|BLT|BGE|BLTU|BGEU|JAL|JALR", 6.0]
  - ["C_BEQZ|C_BNEZ|C_J|C_JAL|PseudoC_JRB", 1.5]
  - ["ADD|ADDI|SUB|AND|OR|XOR|SLT|SLTU|LUI|AUIPC", 1.5]
  - ["LB|LH|LW|LD|LBU|LHU|LWU|SB|SH|SW|SD", 0.4]
  - ["FEQ_S|FLT_S|FLE_S|FEQ_D|FLT_D|FLE_D|FCVT_W_S|FCVT_W_D|FCVT_L_D", 0.6]
""",
    "mem": """  - ["LB|LH|LW|LD|LBU|LHU|LWU|SB|SH|SW|SD", 6.0]
  - ["FLW|FSW|FLD|FSD", 1.2]
  - ["ADD|ADDI|SUB|AND|OR|XOR|SLL|SRL|SRA|SLT|SLTU|LUI|AUIPC", 2.0]
  - ["LR_W|SC_W|AMOSWAP_W|AMOADD_W|AMOAND_W|AMOOR_W|AMOXOR_W|LR_D|SC_D|AMOSWAP_D|AMOADD_D|AMOAND_D|AMOOR_D|AMOXOR_D", 0.8]
  - ["BEQ|BNE|BLT|BGE|BLTU|BGEU|JAL|JALR", 0.8]
""",
    "mixed": """  - ["ADD|ADDI|SUB|AND|OR|XOR|SLL|SRL|SRA|SLT|SLTU|LUI|AUIPC", 1.0]
  - ["MUL|MULH|MULHSU|MULHU|DIV|DIVU|REM|REMU", 0.5]
  - ["LB|LH|LW|LD|LBU|LHU|LWU|SB|SH|SW|SD", 1.0]
  - ["FLW|FSW|FLD|FSD", 0.3]
  - ["FADD_S|FSUB_S|FMUL_S|FDIV_S|FADD_D|FSUB_D|FMUL_D|FDIV_D", 0.5]
  - ["FMADD_S|FMSUB_S|FMADD_D|FMSUB_D|FSGNJ_S|FSGNJ_D|FMIN_S|FMIN_D|FMAX_S|FMAX_D", 0.2]
  - ["FEQ_S|FLT_S|FLE_S|FEQ_D|FLT_D|FLE_D|FMV_X_D|FMV_D_X|FCVT_D_W|FCVT_W_D", 0.2]
  - ["LR_W|SC_W|AMOSWAP_W|AMOADD_W|AMOAND_W|AMOOR_W|AMOXOR_W", 0.2]
  - ["LR_D|SC_D|AMOSWAP_D|AMOADD_D|AMOAND_D|AMOOR_D|AMOXOR_D", 0.2]
  - ["C_ADD|C_ADDI|C_AND|C_BEQZ|C_BNEZ|C_J|C_LI|C_LW|C_MV|C_NOP|C_SLLI|C_SRLI|C_SUB|C_SW|C_LD|C_SD", 0.5]
  - ["BEQ|BNE|BLT|BGE|BLTU|BGEU|JAL|JALR", 1.0]
  - ["FENCE|FENCE_I", 0.05]
""",
}

SECTIONS = """sections:
  - name: code
    VMA: 0x80010000
    SIZE: 0x20000
    LMA: 0x80010000
    ACCESS: rx
  - name: rodata
    VMA: 0x80030000
    SIZE: 0x10000
    LMA: 0x80030000
    ACCESS: r
  - name: data
    VMA: 0x80040000
    SIZE: 0x10000
    LMA: 0x80040000
    ACCESS: rw
  - name: stack
    VMA: 0x80060000
    SIZE: 0x10000
    LMA: 0x80060000
    ACCESS: rw
"""

OPTIONS = """options:
  mtriple: "riscv64-unknown-elf"
  mcpu: "generic-rv64"
  march: "rv64imafdc_zicsr"
  mabi: "lp64d"
  model-plugin: None
  init-regs-in-elf: true
  honor-target-abi: true
"""


def yaml_text(flavor):
    return ("# %s 侧重（自动生成）\n" % flavor) + SECTIONS + "\nhistogram:\n" + HIST[flavor] + "\n" + OPTIONS


def build_one(args):
    flavor, seed, instrs, root, cfg = args
    name = "%s_s%d_n%d" % (flavor, seed, instrs)
    work = os.path.join(root, "tmp")
    outdir = os.path.join(root, "corpus", flavor)
    dst = os.path.join(outdir, name + ".elf")
    if os.path.exists(dst) and os.path.getsize(dst) > 4096:
        return (name, flavor, seed, "skip", os.path.getsize(dst))
    raw = os.path.join(work, name)
    env = dict(os.environ)
    env["PATH"] = os.path.dirname(SNIPPY) + ":" + env.get("PATH", "")
    cmd = [SNIPPY, cfg, "--num-instrs=%d" % instrs, "--seed=%d" % seed, "-o", raw,
           "--lld-dir=" + LLD_DIR, "--riscv-disable-misaligned-access=all"]
    if flavor == "branch":
        cmd += ["--function-number=8", "--call-graph-force-connect"]
    r = subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode != 0 or not os.path.exists(raw + ".elf"):
        return (name, flavor, seed, "gen_fail", r.stdout.decode("utf-8", "replace")[-300:])
    boot = os.path.join(root, "scripts", "boot.S")
    lds = os.path.join(root, "scripts", "linker.ld")
    r2 = subprocess.run([GCC] + CFLAGS + ["-T", lds, boot, raw + ".elf", "-o", dst],
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r2.returncode != 0:
        return (name, flavor, seed, "link_fail", r2.stdout.decode("utf-8", "replace")[-300:])
    for ext in (".elf", ".ld", ".map"):
        p = raw + ext
        if os.path.exists(p):
            os.remove(p)
    return (name, flavor, seed, "ok", os.path.getsize(dst))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=os.path.expanduser("~/stress-corpus"))
    ap.add_argument("--count", type=int, default=500)
    ap.add_argument("--instrs", type=int, default=None,
                    help="指令条数；不给就用 DEFAULT_INSTRS（compute/mem/mixed=5000，branch=1000）")
    ap.add_argument("--jobs", type=int, default=16)
    ap.add_argument("--smoke", action="store_true")
    ap.add_argument("--flavors", default="compute,branch,mem,mixed")
    ap.add_argument("--seeds-file", default=None,
                    help="从文件读种子（每行一个），替代默认种子集合（覆盖所有 --flavors 组）；"
                         "用于补种/换种子（如 branch 组 spike 预筛后的候选）")
    a = ap.parse_args()
    root = os.path.expanduser(a.root)
    flavors = a.flavors.split(",")
    count = 2 if a.smoke else a.count
    os.makedirs(os.path.join(root, "tmp"), exist_ok=True)
    os.makedirs(os.path.join(root, "cfg"), exist_ok=True)
    for f in flavors:
        os.makedirs(os.path.join(root, "corpus", f), exist_ok=True)
        open(os.path.join(root, "cfg", f + ".yaml"), "w").write(yaml_text(f))

    def instrs_of(f):
        if a.smoke:
            return 400
        if a.instrs is not None:
            return a.instrs
        return DEFAULT_INSTRS.get(f, 5000)

    override_seeds = None
    if a.seeds_file:
        override_seeds = [int(x) for x in open(os.path.expanduser(a.seeds_file)).read().split()]
    tasks = []
    for f in flavors:
        if override_seeds is not None:
            seeds = override_seeds
        elif f == "branch" and not a.smoke and a.count == 500 and os.path.exists(BRANCH_SEEDS_FILE):
            # branch 组默认用 spike 预筛后的 500 个种子（2026-12-18），保证从零生成的就是当前 2000 条
            seeds = [int(x) for x in open(BRANCH_SEEDS_FILE).read().split()]
        else:
            seeds = [100000 + i for i in range(count)]
        tasks += [(f, s, instrs_of(f), root, os.path.join(root, "cfg", f + ".yaml"))
                  for s in seeds]
    ok = fail = skip = 0
    bad = []
    with ProcessPoolExecutor(max_workers=a.jobs) as ex:
        futs = [ex.submit(build_one, t) for t in tasks]
        for k, fu in enumerate(as_completed(futs), 1):
            name, flavor, seed, st, info = fu.result()
            if st == "ok":
                ok += 1
            elif st == "skip":
                skip += 1
            else:
                fail += 1
                bad.append((name, st, info))
            if k % 50 == 0 or k == len(tasks):
                print("[%d/%d] ok=%d skip=%d fail=%d" % (k, len(tasks), ok, skip, fail), flush=True)
    for b in bad[:10]:
        print("FAIL", b[0], b[1], b[2])
    print("DONE ok=%d skip=%d fail=%d" % (ok, skip, fail))


if __name__ == "__main__":
    main()
