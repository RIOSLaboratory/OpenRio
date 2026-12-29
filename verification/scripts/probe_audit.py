#!/usr/bin/env python3
"""跑 cases_237 全量，汇总 [PROBE] 结构饱和探针结果 -> probe_audit.tsv"""
import os, re, subprocess, sys, glob

ROOT = "/work/home/danielle/v5"
TAG = "probe1"
LIST = os.path.join(ROOT, "or_cosim/cfg/cases/cases_237.list")
LOGDIR = os.path.join(ROOT, "or_cosim/sim/verilator_%s/log/rtl_core" % TAG)
OUT = os.path.join(ROOT, "probe_audit.tsv")

env = dict(os.environ)
env["PATH"] = "/work/home/thomas/toolchains/verilator-5.049/bin:" + env.get("PATH", "")

cases = []
with open(LIST) as f:
    for line in f:
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        cases.append(line.split()[0])

pat = re.compile(r"\[PROBE\] cyc=(\d+) (\w+)(?:=(\d+)(?:/(\d+))?)?")
keys = ["IB_occ", "ROB_occ", "RAS_occ", "BPF_hold", "ITLB_occ", "DTLB_occ", "L2TLB_occ"]

rows = []
for i, case in enumerate(cases, 1):
    base = os.path.basename(case)
    if base.endswith(".riscv"):
        base = base[:-6]
    log = os.path.join(LOGDIR, base + "_1", "sim.log")
    try:
        os.path.exists(log) and os.remove(log)
    except OSError:
        pass
    rc = "timeout/err"
    try:
        p = subprocess.run(["bash", "scripts/run_one.sh", case, TAG, "--plusargs", "+PROBE_AUDIT"],
                           cwd=ROOT, env=env, timeout=420, capture_output=True, text=True)
        m = re.search(r"is_good=(\d+)", p.stdout)
        rc = m.group(1) if m else "?"
    except subprocess.TimeoutExpired:
        rc = "TIMEOUT"
    vals = {k: 0 for k in keys}
    flags = []
    n = 0
    if os.path.exists(log):
        with open(log, errors="ignore") as f:
            for line in f:
                m = pat.search(line)
                if not m:
                    continue
                n += 1
                cyc, key, val, _den = m.group(1), m.group(2), m.group(3), m.group(4)
                if val is not None and key in vals:
                    vals[key] = max(vals[key], int(val))
                else:
                    flags.append(key)
    rows.append([case, rc] + [str(vals[k]) for k in keys] +
                ["1" if "RAS_EMPTY_ACCEPT" in flags else "0",
                 "1" if "TMQ_BUSY" in flags else "0", str(n)])
    print("%3d/%d %-38s is_good=%-8s %s" % (i, len(cases), base, rc,
          " ".join("%s=%d" % (k, vals[k]) for k in keys)), flush=True)

with open(OUT, "w") as f:
    f.write("case\tis_good\t" + "\t".join(keys) + "\tras_empty\ttmq_busy\tprobe_lines\n")
    for r in rows:
        f.write("\t".join(r) + "\n")
print("wrote", OUT)
