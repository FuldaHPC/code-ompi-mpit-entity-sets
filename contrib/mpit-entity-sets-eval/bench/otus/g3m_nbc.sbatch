#!/bin/bash
# Copyright (c) 2026      Hochschule Fulda.  All rights reserved.
# SPDX-License-Identifier: BSD-3-Clause-Open-MPI
#SBATCH -J mpit-g3m
#SBATCH -p normal
#SBATCH --exclusive
#SBATCH --ntasks-per-node=192
#SBATCH --mem=200G
# Campaign G, step 3m (author's request 2026-12-08): OSU non-blocking collectives on N full nodes (UCX, han/libnbc
# decide), library complete, harness tool-g; as F3: base, none, PMPI, empty callbacks, attribution; blocked design,
# 10 rounds; the first size of each sweep is not evaluated.
# Iterations: Ibcast and Ireduce as F3 (500 after 5000 warm-up). Ialltoall and Iallgather take milliseconds per
# operation at 384 ranks and more (Iallgather 16 B: 7.2 ms on 2 nodes, job 4703734), so their warm-up is shorter
# than ten times the iterations but still lasts seconds: Ialltoall 100 after 200, Iallgather 50 after 50.
# Order: cheap benchmarks first, the least predictable (Iallgather) last. If a run hits RUN_TIMEOUT, the remaining
# runs of that benchmark are skipped instead of each waiting for the timeout.
# submit: sbatch -N <nodes> -t <limit> g3m_nbc.sbatch          (BENCH="..." restricts the benchmarks)
set -uo pipefail
source $MPIT_EVAL/bench/otus/env.sh
source $EVAL/bench/otus/cfg.sh
export TOOL_DIR=tool-g RUN_TIMEOUT=${RUN_TIMEOUT:-600}
R=${R:-10}
CFGS=${CFGS:-"base none@complete pmpi@complete nop@complete attr@complete"}
BENCH=${BENCH:-"osu_ibcast osu_ireduce osu_ialltoall osu_iallgather"}
NP=$((SLURM_JOB_NUM_NODES * 192))
OUT=$EVAL/results/g3m-n$SLURM_JOB_NUM_NODES-$SLURM_JOB_ID; mkdir -p $OUT; cd $OUT
md5sum $EVAL/install/$TOOL_DIR/libmpitlite.so > $OUT/TOOL_MD5
C=$EVAL/install/osu/libexec/osu-micro-benchmarks/mpi/collective
export MAPBY="--map-by core"
#        benchmark       tag    sizes (first not evaluated)  iterations  warm-up
SPECS="osu_ibcast       small  8:16                         500         5000
osu_ireduce      small  8:16                         500         5000
osu_ialltoall    small  512:1024                     100         200
osu_iallgather   small  8:16                         50          50"
echo "$SPECS" | while read b tag m i x; do
  case " $BENCH " in *" $b "*) ;; *) continue ;; esac
  f=$OUT/$b-$tag.txt
  blocked $R $CFGS | while read c; do
    run_cfg $c $NP $f $C/$b -m $m -i $i -x $x -f
    rc=$(grep '^### end rc=' $f | tail -1 | sed 's/.*rc=\([0-9]*\).*/\1/')
    if [ "$rc" = 124 ] || [ "$rc" = 137 ]; then echo "### skipped: run hit RUN_TIMEOUT=$RUN_TIMEOUT" >> $f; break; fi
  done
done
for f in $OUT/osu_*.txt; do echo "$(basename $f): $(grep -c '^### end rc=0' $f) ok / $(grep -c '^### end' $f)"; done
echo done
