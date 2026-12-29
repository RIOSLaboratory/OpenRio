#!/usr/bin/env python3
# spike 预筛：对随机压力测试 ELF 逐个跑 spike，判断程序能否在超时内走到 tohost 正常退出。
#
#   python3 scripts/spike_check.py corpus/branch
#   python3 scripts/spike_check.py --out spike_probe.tsv --jobs 16 corpus/branch/*.elf
#   python3 scripts/spike_check.py branch.list --timeout 30
#
# 输入：ELF 文件、目录（展开 *.elf），或 .list/.txt 文件（每行一个路径，# 开头跳过）。
# 输出：TSV，列 name rc secs seed（按 name 排序）；--out 不给时写到 stdout。
# 判读看 rc 列（不看 spike 的 stdout/stderr，spike 输出都被丢弃）：
#   rc=0   -> 在 --timeout 秒内正常终止（走到 tohost，可判定）
#   rc=124 -> 超过 --timeout 秒仍未终止（语料死循环；换种子，不当作 DUT 失败）
#   其他   -> spike 自身报错 / 被信号杀掉，需要单独查
# 退出码只表示工具是否正常执行（0=跑完）；个案结果看 TSV 的 rc 列。
import argparse
import os
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

# 默认 spike（cad1 上的构建）；可用环境变量 SPIKE 或 --spike 覆盖
DEFAULT_SPIKE = os.environ.get("SPIKE", "/work/home/blqiu/spike/riscv-isa-sim/build/spike")
# ISA 串必须带 F/D（imafdc）；用 rv64imac 会把浮点指令当非法指令、得到假“终止”
DEFAULT_ISA = "rv64imafdc_zicsr"
DEFAULT_MEM = "0x80000000:0x4000000"


def collect_inputs(items):
    """把文件 / 目录 / 清单展开成去重后的绝对路径列表。"""
    elfs = []
    for item in items:
        p = os.path.expanduser(item)
        if os.path.isdir(p):
            for n in sorted(os.listdir(p)):
                if n.endswith(".elf"):
                    elfs.append(os.path.join(p, n))
        elif p.endswith((".list", ".txt")) and os.path.isfile(p):
            with open(p) as f:
                for line in f:
                    line = line.strip()
                    if line and not line.startswith("#"):
                        elfs.append(line)
        elif os.path.isfile(p):
            elfs.append(p)
        else:
            raise SystemExit("error: no such file or directory: %s" % item)
    seen = set()
    out = []
    for e in elfs:
        e = os.path.abspath(os.path.expanduser(e))
        if e not in seen:
            seen.add(e)
            out.append(e)
    return out


def seed_of(name):
    m = re.search(r"_s(\d+)_", name)
    return m.group(1) if m else "-"


def probe(elf, spike, timeout, isa, mem):
    name = os.path.basename(elf)
    if name.endswith(".elf"):
        name = name[:-4]
    if not os.path.isfile(elf):
        return name, -2, 0, seed_of(name)   # -2: 文件不存在
    if not os.access(elf, os.R_OK):
        return name, -3, 0, seed_of(name)   # -3: 文件不可读
    t0 = time.monotonic()
    with open(os.devnull, "wb") as devnull:
        r = subprocess.run(
            ["timeout", str(timeout), spike,
             "--isa=" + isa, "-m" + mem, elf],
            stdout=devnull, stderr=devnull,
        )
    secs = int(round(time.monotonic() - t0))
    return name, r.returncode, secs, seed_of(name)


def main():
    ap = argparse.ArgumentParser(description="spike 预筛 stress corpus ELF（rc=0 可判定，rc=124 超时）")
    ap.add_argument("inputs", nargs="+",
                    help="ELF 文件、目录（展开 *.elf）或 .list/.txt 清单")
    ap.add_argument("--spike", default=DEFAULT_SPIKE, help="spike 可执行文件（默认 %(default)s）")
    ap.add_argument("--isa", default=DEFAULT_ISA, help="ISA 串（默认 %(default)s；必须带 F/D）")
    ap.add_argument("--mem", default=DEFAULT_MEM, help="内存布局 -m（默认 %(default)s）")
    ap.add_argument("--timeout", type=int, default=30, help="单条超时秒数（默认 %(default)s）")
    ap.add_argument("--jobs", type=int, default=16, help="并发数（默认 %(default)s）")
    ap.add_argument("--out", default=None, help="输出 TSV 路径；不给则写到 stdout")
    a = ap.parse_args()

    spike = os.path.expanduser(a.spike)
    if not os.path.isfile(spike) or not os.access(spike, os.X_OK):
        raise SystemExit("error: spike is not executable: %s" % spike)
    elfs = collect_inputs(a.inputs)
    if not elfs:
        raise SystemExit("error: no ELF found in inputs")

    with ThreadPoolExecutor(max_workers=a.jobs) as ex:
        rows = list(ex.map(lambda e: probe(e, spike, a.timeout, a.isa, a.mem), elfs))
    rows.sort(key=lambda r: r[0])

    lines = ["name\trc\tsecs\tseed"]
    lines += ["%s\t%d\t%d\t%s" % r for r in rows]
    text = "\n".join(lines) + "\n"
    if a.out:
        with open(a.out, "w") as f:
            f.write(text)
    else:
        sys.stdout.write(text)

    rc0 = sum(1 for r in rows if r[1] == 0)
    rc124 = sum(1 for r in rows if r[1] == 124)
    other = len(rows) - rc0 - rc124
    print("SPIKE_CHECK total=%d rc0=%d rc124=%d other=%d -> %s"
          % (len(rows), rc0, rc124, other, a.out or "stdout"), file=sys.stderr)


if __name__ == "__main__":
    main()
