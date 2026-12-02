#!/usr/bin/env python3
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
"""Application results of E5.

HPCG writes its rating into a separate YAML-like file per run (HPCG-Benchmark_3.1_<date>.txt) in the
output directory. The successful runs in hpcg.txt and these files are matched by order.
LULESH was run with -q, which suppresses its timing output, so its time is the wall time between the
'### cfg' and '### end' markers (includes launch and MPI_Init/Finalize).

usage: apps.py <e5 result dir>...   -> CSV: dir,app,cfg,np,run,metric,value
"""
import csv, glob, os, re, sys

def blocks(path):
    cur = None
    for line in open(path, errors="replace"):
        if line.startswith("### cfg="):
            h = dict(kv.split("=", 1) for kv in line[4:].split() if "=" in kv)
            cur = {"hdr": h}
        elif line.startswith("### end") and cur:
            m = re.search(r"rc=(\d+) t=([\d.]+)", line)
            cur["rc"], cur["t_end"] = int(m.group(1)), float(m.group(2))
            yield cur
            cur = None

w = csv.writer(sys.stdout)
w.writerow(["dir", "app", "cfg", "np", "run", "metric", "value"])
for d in sys.argv[1:]:
    tag = os.path.basename(d.rstrip("/"))
    # HPCG
    ok = [b for b in blocks(os.path.join(d, "hpcg.txt")) if b["rc"] == 0] if os.path.exists(os.path.join(d, "hpcg.txt")) else []
    files = sorted(glob.glob(os.path.join(d, "HPCG-Benchmark_3.1_*.txt")))
    if len(ok) != len(files):
        sys.exit(f"{d}: {len(ok)} successful HPCG runs but {len(files)} result files")
    runs = {}
    for b, f in zip(ok, files):
        txt = open(f).read()
        if "result is VALID" not in txt:
            sys.exit(f"{f}: not valid")
        g = float(re.search(r"GFLOP/s rating of=([\d.]+)", txt).group(1))
        c = b["hdr"]["cfg"]; runs[c] = runs.get(c, 0) + 1
        w.writerow([tag, "hpcg", c, b["hdr"]["np"], runs[c], "gflops", g])
    # LULESH wall time
    p = os.path.join(d, "lulesh.txt")
    if os.path.exists(p):
        runs = {}
        for b in blocks(p):
            if b["rc"] != 0:
                continue
            c = b["hdr"]["cfg"]; runs[c] = runs.get(c, 0) + 1
            w.writerow([tag, "lulesh", c, b["hdr"]["np"], runs[c], "wall_s", b["t_end"] - float(b["hdr"]["start"])])
