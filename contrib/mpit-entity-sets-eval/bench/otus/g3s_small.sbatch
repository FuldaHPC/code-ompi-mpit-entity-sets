#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
# Campaign G: f3s_small.sbatch with the library complete (raiseplain + completion of the sets for ucx and libnbc) and the
# harness tool-g; configurations, rounds, and sizes unchanged. Comments below refer to campaign F.
#SBATCH -J mpit-g3s
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
# Approved by the author 2026-12-05: 16-byte collectives on N nodes with long measurement windows.
# F3 on 8 nodes showed single runs 2-10x slower in every configuration (incl. base, PMPI): a run measured only 500
# iterations (~10 ms), so one transient disturbance of the shared system spoils a whole run. Here: 20,000 iterations
# after 2,000 warm-up iterations per run (~0.4-1 s), 20 rounds; same configurations as F3.
# submit: sbatch -N <nodes> -t <limit> f3s_small.sbatch   (nodes: 8, 16)
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-g RUN_TIMEOUT=${RUN_TIMEOUT:-900}
R=${R:-20}
CFGS=${CFGS:-"base none@complete pmpi@complete nop@complete attr@complete"}
NP=$((SLURM_JOB_NUM_NODES * 192))
OUT=$EVAL/results/g3s-n$SLURM_JOB_NUM_NODES-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
export MAPBY="--map-by core"
for b in osu_allreduce osu_bcast osu_iallreduce; do
  blocked $R $CFGS | while read c; do run_cfg $c $NP $OUT/$b-small.txt $C/$b -m 8:16 -i 20000 -x 2000 -f; done
done
for f in $OUT/osu_*.txt; do echo "$(basename $f): $(grep -c '^### end rc=0' $f) ok / $(grep -c '^### end' $f)"; done
echo done
