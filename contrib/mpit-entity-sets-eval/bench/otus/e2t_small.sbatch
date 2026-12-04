#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-e2t
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
#SBATCH -t 04:00:00
#SBATCH -o slurm-%x-%j.out
# E2T (optional measurement of 2026-12-04): small collectives between nodes with 10 repetitions, because with 5 runs
# the small sizes on 2 and 4 nodes were dominated by run-to-run variation (E2h: none -13..+188 % for a 16-byte
# Allreduce on 2 nodes). Allreduce, Iallreduce, Bcast from 1 B to 1 KiB (1 B is the first size and not evaluated),
# 500 iterations after 5,000 warm-up iterations, final library with fast clock.
# submit: sbatch -N <nodes> e2t_small.sbatch   (nodes: 2, 4)
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
R=${R:-10}
CFGS=${CFGS:-"none base pmpi attr@fastclock scorep-prof scorep-trace"}
NP=$((SLURM_JOB_NUM_NODES * 192))
OUT=$EVAL/results/e2t-n$SLURM_JOB_NUM_NODES-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
export MAPBY="--map-by core"
for b in osu_allreduce osu_iallreduce osu_bcast; do
  shuffled $R $CFGS | while read c; do run_cfg $c $NP $OUT/$b.txt $C/$b -m 1:1024 -i 500 -x 5000 -f; done
done
for b in osu_allreduce osu_iallreduce osu_bcast; do
  echo "$b: $(grep -c '^### end rc=0' $OUT/$b.txt) runs ok, $(grep -c '^### end' $OUT/$b.txt) runs"
done
echo done
