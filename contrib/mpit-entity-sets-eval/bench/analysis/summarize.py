#!/usr/bin/env python3
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
"""Median and nonparametric 95 % confidence interval (Le Boudec) per (file, cfg, key, metric),
and overhead relative to cfg 'none' of the same file.   usage: summarize.py parsed.csv > summary.csv"""
import csv, math, sys
from collections import defaultdict

def median_ci(v):
    v = sorted(v); n = len(v)
    med = v[n // 2] if n % 2 else 0.5 * (v[n // 2 - 1] + v[n // 2])
    if n < 6:                                  # too few runs for a 95 % CI: report min/max
        return med, v[0], v[-1]
    lo = int(math.floor((n - 1.96 * math.sqrt(n)) / 2)); hi = int(math.ceil(1 + (n + 1.96 * math.sqrt(n)) / 2))
    return med, v[max(lo - 1, 0)], v[min(hi - 1, n - 1)]

data = defaultdict(list)
for r in csv.DictReader(open(sys.argv[1])):
    if r["metric"] in ("text", "rc"): continue
    data[(r["file"], r["cfg"], r["np"], r["key"], r["metric"])].append(float(r["value"]))
w = csv.writer(sys.stdout)
w.writerow(["file", "cfg", "np", "key", "metric", "n", "median", "lo", "hi", "rel_to_none"])
for (f, c, np_, k, m), v in sorted(data.items()):
    med, lo, hi = median_ci(v)
    ref = data.get((f, "none", np_, k, m))
    rel = med / median_ci(ref)[0] if ref and median_ci(ref)[0] else ""
    w.writerow([f, c, np_, k, m, len(v), f"{med:.6g}", f"{lo:.6g}", f"{hi:.6g}", f"{rel:.4f}" if rel != "" else ""])
