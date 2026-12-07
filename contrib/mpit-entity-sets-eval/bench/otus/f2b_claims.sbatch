#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-f2b
#SBATCH -p normal
#SBATCH -N 1
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=100G
#SBATCH -t 01:30:00
# Campaign F, step 2b: evidence for single claims of the paper, one node, no collectives, blocked design, 10 rounds.
# (a) evcost, 1 thread: lifetime events of internal requests (lf1 vs lf), fast clock off (fastclock0) vs on, final library;
# (b) pull path vs. push: osu_bw with ob1 between two ranks of one node (request-bound pml_ob1_request_bytes bound in
#     REQUEST_CREATED, read and freed in REQUEST_FREEING) against none, PMPI, empty callbacks, attribution.
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-f PULL_TOOL=$EVAL/install/tool-f/libmpitlite.so
R=${R:-10}
OUT=$EVAL/results/f2b-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
md5sum $EVAL/install/tool-f/libmpitlite.so > $OUT/TOOL_MD5
( export MAPBY="--map-by ppr:1:node:PE=64"
  blocked $R pmpi nop@lf1 nop@lf nop@fastclock0 nop@fastclock nop@raiseplain none none@raiseplain | while read c; do
    run_cfg $c 1 $OUT/evcost-t1.txt $EVAL/install/micro/evcost 200000 1; done )
( export PML=ob1 MAPBY="--map-by core"
  blocked $R none@raiseplain pmpi@raiseplain nop@raiseplain attr@raiseplain pull@raiseplain | while read c; do
    run_cfg $c 2 $OUT/osu_bw-ob1.txt $EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/pt2pt/osu_bw -m 4:65536; done )
grep -h "MPITL pull" $OUT/osu_bw-ob1.txt | head -3
for f in $OUT/*.txt; do echo "$(basename $f): $(grep -c '^### end rc=0' $f) ok / $(grep -c '^### end' $f)"; done
echo done
