#!/usr/bin/env python3
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
"""Parse run files written by cfg.sh (blocks starting with '### cfg=...') into tidy CSV rows.

usage: parse.py <result files...>  > out.csv
columns: file,cfg,np,nodes,job,run,key,metric,value
  OSU:    key = message size, metric = first data column (latency/bandwidth/avg) and, for non-blocking
          collectives, also overall/compute/comm/overlap
  apps:   key = app, metric = time_s | gflops | fom
  tool:   MPITL lines are passed through as metric=mpitl:<text> for event counts
"""
import csv, re, sys

def blocks(path):
    cur = None
    for line in open(path, errors="replace"):
        if line.startswith("### cfg="):
            if cur: yield cur
            h = dict(kv.split("=", 1) for kv in line[4:].split() if "=" in kv)
            cur = {"hdr": h, "lines": [], "rc": None}
        elif line.startswith("### end") and cur:
            m = re.search(r"rc=(\d+)", line); cur["rc"] = int(m.group(1)) if m else None
        elif line.startswith("### scorep_bytes=") and cur:
            cur["scorep_bytes"] = int(line.split("=", 1)[1])
        elif cur:
            cur["lines"].append(line.rstrip("\n"))
    if cur: yield cur

def osu_rows(lines):
    cols = None
    for l in lines:
        if l.startswith("# Size"):
            cols = [c.strip() for c in re.split(r"\s{2,}", l[2:].strip())]
            continue
        f = l.split()
        if cols and f and f[0].isdigit() and len(f) >= 2:
            try: vals = [float(x) for x in f[1:]]
            except ValueError: continue
            for c, v in zip(cols[1:], vals):
                yield f[0], c, v

def app_rows(lines):
    for l in lines:
        m = re.search(r"Time in seconds\s*=\s*([\d.]+)", l)              # NPB
        if m: yield "is", "time_s", float(m.group(1))
        m = re.search(r"Elapsed time\s*=\s*([\d.]+)", l)                  # LULESH
        if m: yield "lulesh", "time_s", float(m.group(1))
        m = re.search(r"FOM\s*=\s*([\d.]+)", l)
        if m: yield "lulesh", "fom", float(m.group(1))
        m = re.search(r"GFLOP/s rating of[=:]\s*([\d.]+)", l)             # HPCG (stdout or yaml)
        if m: yield "hpcg", "gflops", float(m.group(1))

def main():
    w = csv.writer(sys.stdout)
    w.writerow(["file", "cfg", "np", "nodes", "job", "run", "key", "metric", "value"])
    for path in sys.argv[1:]:
        runs = {}
        for b in blocks(path):
            h = b["hdr"]; cfg = h.get("cfg")
            runs[cfg] = runs.get(cfg, 0) + 1
            base = [path.split("/")[-1], cfg, h.get("np"), h.get("nodes"), h.get("job"), runs[cfg]]
            if b["rc"] not in (0, None):
                w.writerow(base + ["", "rc", b["rc"]]); continue
            for k, m, v in osu_rows(b["lines"]): w.writerow(base + [k, m, v])
            for k, m, v in app_rows(b["lines"]): w.writerow(base + [k, m, v])
            if "scorep_bytes" in b: w.writerow(base + ["", "scorep_bytes", b["scorep_bytes"]])
            for l in b["lines"]:
                if l.startswith("MPITL ") or l.startswith("EVCOST ") or l.startswith("OVERLAP "):
                    w.writerow(base + ["", "text", l])

if __name__ == "__main__":
    main()
